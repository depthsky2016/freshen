import Foundation

/// 把清点和各来源串起来：每个 App 按可信度依次试来源，第一个能给出答案的为准。
public final class Checker: @unchecked Sendable {
    public var roots: [URL]
    public let ignore: IgnoreStore

    public init(roots: [URL] = Inventory.defaultRoots, ignore: IgnoreStore = .shared) {
        self.roots = roots; self.ignore = ignore
    }

    public struct Progress: Sendable { public let done: Int; public let total: Int; public var last: CheckResult? = nil }

    /// trigger：open（打开窗口时）/ timer（开着时定时查，多半窗口没开）/ manual（点了重新检查）/ cli
    public func run(trigger: String = "cli", progress: (@Sendable (Progress) -> Void)? = nil) async -> [CheckResult] {
        let catalog = await HomebrewCatalog.load()
        let brewTokens = Brew.installedCasks()
        let apps = Inventory.scan(roots: roots, brewCasks: catalog.installedCaskApps(tokens: brewTokens))

        // App Store 一次批量查完
        let masIDs = apps.filter { $0.hints.isAppStore }.map(\.bundleID)
        let mas = await AppStoreSource.lookup(masIDs)

        let counter = Counter()
        let total = apps.count
        let start = Date()
        FeedHealth.shared.beginRun()
        let results = await concurrentMap(apps, limit: 16) { app in
            let r = await self.check(app, catalog: catalog, mas: mas)
            let n = counter.increment()
            progress?(Progress(done: n, total: total, last: r))
            return r
        }
        var safe = 0, major = 0, fresh = 0, ignored = 0, store = 0, unknown = 0, failed = 0
        for r in results {
            switch r.status {
            case .updateAvailable(let i):
                switch Verdict.of(r.app, i).kind { case .safe: safe += 1; case .major: major += 1; case .newRelease: fresh += 1 }
            case .ignored: ignored += 1
            case .managedByAppStore(let i): if i != nil { store += 1 }
            case .unknown: unknown += 1
            case .failed: failed += 1
            default: break
            }
        }
        let timeouts = FeedHealth.shared.endRun()
        Telemetry.shared.track(.checkDone(apps: results.count, updates: safe + major + fresh, safe: safe, major: major, fresh: fresh,
                                          ignored: ignored, appStore: store, unknown: unknown, failed: failed, timeouts: timeouts,
                                          seconds: Date().timeIntervalSince(start), trigger: trigger))
        return results
    }

    public func check(_ app: InstalledApp, catalog: HomebrewCatalog, mas: [String: AppStoreSource.Hit]) async -> CheckResult {
        await HTTP.on(app.bundleID) { await checkInner(app, catalog: catalog, mas: mas) }
    }

    func checkInner(_ app: InstalledApp, catalog: HomebrewCatalog, mas: [String: AppStoreSource.Hit]) async -> CheckResult {
        let h = app.hints
        if h.isSetapp { return CheckResult(app: app, status: .managedBySetapp) }
        if h.isAppStore {
            guard let hit = mas[app.bundleID] else {
                return CheckResult(app: app, status: h.isApple ? .system : .managedByAppStore(nil))
            }
            let outdated = Version.isOutdated(installedVersion: app.version, installedBuild: app.build, remoteVersion: hit.version, remoteBuild: nil)
            let info = UpdateInfo(source: .appStore, version: hit.version, storeURL: hit.url, releaseDate: hit.releaseDate, notes: hit.notes)
            return CheckResult(app: app, status: .managedByAppStore(outdated ? info : nil))
        }
        if h.isApple && !h.hasSparkleFramework { return CheckResult(app: app, status: .system) }

        var lastError: String? = nil

        if let feed = h.sparkleFeed {
            do {
                if let info = try await SparkleSource.check(app, feed: feed, maxMajor: ignore.heldMajor(app.bundleID)) {
                    var item = SparkleSource.Item(shortVersion: info.version, version: info.build, url: info.downloadURL)
                    item.pubDate = info.releaseDate
                    return finish(app, info, outdated: SparkleSource.isOutdated(app, item))
                }
            } catch { lastError = "Sparkle: \(error.localizedDescription)" }
        }

        if let yml = h.electronUpdateYML {
            do {
                if let info = try await ElectronSource.check(app, appUpdateYML: yml) {
                    let out = Version.isOutdated(installedVersion: app.version, installedBuild: app.build, remoteVersion: info.version, remoteBuild: nil)
                    return finish(app, info, outdated: out)
                }
            } catch { lastError = "Electron: \(error.localizedDescription)" }
        }

        if let cask = catalog.cask(for: app), let out = HomebrewCatalog.isOutdated(app, caskVersion: cask.version) {
            let info = UpdateInfo(source: .homebrew,
                                  version: HomebrewCatalog.displayVersion(cask.version, near: app),
                                  downloadURL: HomebrewCatalog.downloadFix(token: cask.token, version: cask.version) ?? cask.url, brewToken: cask.token, homepage: cask.homepage)
            return finish(app, info, outdated: out)
        }

        if let e = lastError { return CheckResult(app: app, status: .failed(e)) }
        return CheckResult(app: app, status: .unknown)
    }

    func finish(_ app: InstalledApp, _ info: UpdateInfo, outdated: Bool) -> CheckResult {
        guard outdated else { return CheckResult(app: app, status: .upToDate(info.source)) }
        // 下载过、发现和本机是同一版（来源的版本号写法和 App 里不同，如 iStat Menus 7.50.3 / 7.50）
        if KnownSame.contains(app, info.version) { return CheckResult(app: app, status: .upToDate(info.source)) }
        if ignore.blocking(app: app, version: info.version) != nil { return CheckResult(app: app, status: .ignored(info)) }
        return CheckResult(app: app, status: .updateAvailable(info))
    }
}

final class Counter: @unchecked Sendable {
    private var n = 0
    private let lock = NSLock()
    func increment() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
}

/// 忽略规则：跳过某个版本 / 停在当前大版本 / 不更新这个 App。App 与 upk 共用 dev.local.freshen 偏好域。
public struct IgnoreRule: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case version, majorHold, app }
    public var kind: Kind
    public var bundleID: String
    public var appName: String
    /// version：跳过的版本号；majorHold：停在的主版本号（"3"）；app：忽略时本机的版本
    public var version: String
    public var date: Date
    public var by: String            // 手动 / 命令行 / AI 客户端名
    public var id: String { "\(kind.rawValue)|\(bundleID)|\(kind == .app ? "" : version)" }

    public init(kind: Kind, bundleID: String, appName: String, version: String, date: Date = Date(), by: String) {
        self.kind = kind; self.bundleID = bundleID; self.appName = appName; self.version = version; self.date = date; self.by = by
    }

    /// 给人看的一句话
    public var summary: String {
        switch kind {
        case .version: return L10n.t("跳过 \(version)，有更新的版本时再提示", "Skipping \(version); newer versions will show")
        case .majorHold: return L10n.t("停在 \(version).x，只装 \(version).x 的更新", "Staying on \(version).x")
        case .app: return L10n.t("不更新", "Never update")
        }
    }
}

public final class IgnoreStore: @unchecked Sendable {
    public static let shared = IgnoreStore(defaults: Bundle.main.bundleIdentifier == "dev.local.freshen"
                                           ? .standard : (UserDefaults(suiteName: "dev.local.freshen") ?? .standard))
    let defaults: UserDefaults
    public init(defaults: UserDefaults) { self.defaults = defaults; migrate() }

    public static let didChange = Notification.Name("UpkeepIgnoreDidChange")

    public var rules: [IgnoreRule] {
        guard let d = defaults.data(forKey: "ignoreRules"),
              let r = try? JSONDecoder().decode([IgnoreRule].self, from: d) else { return [] }
        return r.sorted { $0.date > $1.date }
    }
    func save(_ r: [IgnoreRule]) {
        if let d = try? JSONEncoder().encode(r) { defaults.set(d, forKey: "ignoreRules") }
        NotificationCenter.default.post(name: IgnoreStore.didChange, object: nil)
    }

    /// 0.2.0 之前存的两张表并进来
    func migrate() {
        let apps = defaults.stringArray(forKey: "ignoredApps") ?? []
        let vers = defaults.stringArray(forKey: "ignoredVersions") ?? []
        guard !apps.isEmpty || !vers.isEmpty else { return }
        var r = rules
        for b in apps { r.append(IgnoreRule(kind: .app, bundleID: b, appName: b, version: "", by: L10n.t("手动", "Manual"))) }
        for v in vers {
            let p = v.split(separator: "|", maxSplits: 1).map(String.init)
            if p.count == 2 { r.append(IgnoreRule(kind: .version, bundleID: p[0], appName: p[0], version: p[1], by: L10n.t("手动", "Manual"))) }
        }
        save(Array(Dictionary(r.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }).values))
        defaults.removeObject(forKey: "ignoredApps"); defaults.removeObject(forKey: "ignoredVersions")
    }

    public func add(_ rule: IgnoreRule) {
        let ini: TelemetryEvent.Initiator = rule.by == Initiator.manual.name ? .manual : (rule.by == Initiator.cli.name ? .cli : .ai)
        Telemetry.shared.track(.ignoreSet(kind: rule.kind.rawValue, initiator: ini))
        var r = rules.filter { $0.id != rule.id }
        // 同一个 App 只留一条：新规则替换旧的
        r.removeAll { $0.bundleID == rule.bundleID }
        r.append(rule)
        save(r)
    }
    public func remove(_ id: String) {
        if let r = rules.first(where: { $0.id == id }) { Telemetry.shared.track(.ignoreRemoved(kind: r.kind.rawValue)) }
        save(rules.filter { $0.id != id })
    }
    public func rule(for bundleID: String) -> IgnoreRule? { rules.first { $0.bundleID == bundleID } }

    public func heldMajor(_ bundleID: String) -> Int? {
        guard let r = rule(for: bundleID), r.kind == .majorHold else { return nil }
        return Int(r.version)
    }

    /// 这个版本被哪条规则挡住（没挡住返回 nil）。
    public func blocking(app: InstalledApp, version: String) -> IgnoreRule? {
        guard let r = rule(for: app.bundleID) else { return nil }
        switch r.kind {
        case .app: return r
        case .version: return r.version == version ? r : nil
        case .majorHold:
            guard let held = Int(r.version), let m = Version.components(version).first else { return nil }
            return m > held ? r : nil
        }
    }

    // 旧接口
    public func ignoreApp(_ bundleID: String, name: String? = nil, version: String = "", by: String = L10n.t("手动", "Manual")) {
        add(IgnoreRule(kind: .app, bundleID: bundleID, appName: name ?? bundleID, version: version, by: by))
    }
    public func ignoreVersion(_ bundleID: String, _ version: String, name: String? = nil, by: String = L10n.t("手动", "Manual")) {
        add(IgnoreRule(kind: .version, bundleID: bundleID, appName: name ?? bundleID, version: version, by: by))
    }
    public func holdMajor(_ app: InstalledApp, by: String = L10n.t("手动", "Manual")) {
        let m = Version.components(app.version).first ?? 0
        add(IgnoreRule(kind: .majorHold, bundleID: app.bundleID, appName: app.name, version: "\(m)", by: by))
    }
}

/// 下载核对后发现「来源说的新版就是本机这一版」：记下来，之后不再列为更新。
public enum KnownSame {
    static var d: UserDefaults { Bundle.main.bundleIdentifier == "dev.local.freshen" ? .standard : (UserDefaults(suiteName: "dev.local.freshen") ?? .standard) }
    static func key(_ app: InstalledApp, _ remote: String) -> String { "\(app.bundleID)|\(app.version)|\(app.build)|\(remote)" }
    public static func contains(_ app: InstalledApp, _ remote: String) -> Bool { (d.stringArray(forKey: "knownSame") ?? []).contains(key(app, remote)) }
    public static func add(_ app: InstalledApp, _ remote: String) {
        var a = d.stringArray(forKey: "knownSame") ?? []
        a.append(key(app, remote)); d.set(Array(Array(Set(a)).suffix(500)), forKey: "knownSame")
    }
}

/// Homebrew 命令行（可能没装）。
public enum Brew {
    public static var path: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func installedCasks() -> [String] {
        guard let p = path, let out = Shell.run(p, ["list", "--cask", "-1"], timeout: 30)?.stdout else { return [] }
        return out.split(separator: "\n").map(String.init)
    }
}

public enum Shell {
    public struct Result { public let status: Int32; public let stdout: String; public let stderr: String }

    @discardableResult
    public static func run(_ exe: String, _ args: [String], timeout: TimeInterval = 120, env: [String: String]? = nil) -> Result? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let env { p.environment = ProcessInfo.processInfo.environment.merging(env) { _, b in b } }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { return nil }
        // 先读完管道再等退出，避免输出大时卡死
        var o = Data(), e = Data()
        let g = DispatchGroup()
        g.enter(); DispatchQueue.global().async { o = out.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        g.enter(); DispatchQueue.global().async { e = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning { p.terminate() }
        g.wait()
        p.waitUntilExit()
        return Result(status: p.terminationStatus, stdout: String(decoding: o, as: UTF8.self), stderr: String(decoding: e, as: UTF8.self))
    }
}
