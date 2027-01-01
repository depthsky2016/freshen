import Foundation

/// 把清点和各来源串起来：每个 App 按可信度依次试来源，第一个能给出答案的为准。
public final class Checker: @unchecked Sendable {
    public var roots: [URL]
    public let ignore: IgnoreStore

    public init(roots: [URL] = Inventory.defaultRoots, ignore: IgnoreStore = .shared) {
        self.roots = roots; self.ignore = ignore
    }

    /// 开放目录（每轮检查开头装一次）
    /// 开放目录。几轮检查可能同时在跑（打开时只查变了的、用户又点了重新检查），读写都过锁
    public var open: OpenCatalog {
        get { openLock.withLock { _open } }
        set { openLock.withLock { _open = newValue } }
    }
    private let openLock = NSLock()
    /// 自己找官网的那一步；测试里设成 nil 不联网
    public var siteFinder: SiteFinder? = .shared
    nonisolated(unsafe) private var _open = OpenCatalog()

    /// 目录过期不到 3 天时先用旧的、后台下新的（常新 App 设成 true；upk 不设）
    public var useStaleCatalog = false

    /// 最近一轮各段到哪一刻做完（秒），量速度时看
    nonisolated(unsafe) public private(set) var phases: [(String, Double)] = []

    /// 上一轮连目录都没拿到（断网的新用户）：没有可信的结论
    public private(set) var blind: Bool {
        get { openLock.withLock { _blind } }
        set { openLock.withLock { _blind = newValue } }
    }
    nonisolated(unsafe) private var _blind = false

    public struct Progress: Sendable { public let done: Int; public let total: Int; public var last: CheckResult? = nil }

    /// 同时查多少个 App。大多数时间在等对方服务器回话，不占本机：12-24 本机 164 个要联网的 App 分在 125 个主机上，
    /// 16 个一起查 15.9 秒，64 个一起 8.4 秒。取 40。
    public static let parallel = 40

    /// trigger：open（打开窗口时）/ timer（开着时定时查，多半窗口没开）/ login（开机拉起）/ manual（点了重新检查）/ cli
    public func run(trigger: String = "cli", progress: (@Sendable (Progress) -> Void)? = nil) async -> [CheckResult] {
        let t0 = Date(); var marks: [(String, Double)] = []
        func mark(_ n: String) { marks.append((n, Date().timeIntervalSince(t0))) }
        async let openLoad = OpenCatalog.load(allowStale: useStaleCatalog)
        let catalog = await HomebrewCatalog.load(allowStale: useStaleCatalog)
        mark("brew")
        open = await openLoad
        mark("open")
        blind = catalog.count == 0
        let brewTokens = Brew.installedCasks()
        mark("tokens")
        let apps = Inventory.scan(roots: roots, brewCasks: catalog.installedCaskApps(tokens: brewTokens))
        mark("scan"); phases = marks
        let start = Date()
        FeedHealth.shared.beginRun()
        let results = await check(apps, catalog: catalog, progress: progress)
        report(results, seconds: Date().timeIntervalSince(start), trigger: trigger)
        return results
    }

    /// 只查变了的（打开时用）：上次的结果对照本机现状，没变的沿用，新装的、换了版本的才联网查。
    /// 什么都没变返回 nil。不发 check_done（那个事件记的是整轮检查）。
    /// 只交回变了的那几个和没了的那几个，由调用方并进手上的结果：查的这几秒里用户可能忽略、卸载、装了别的，整张表换掉会把这些冲回去。
    public struct Delta: Sendable {
        public var changed: [CheckResult] = []
        public var gone: Set<String> = []
    }
    public func refresh(cached: [CheckResult]) async -> Delta? {
        let quick = Inventory.scan(roots: roots)
        let d = CheckCache.diff(cached: cached, now: quick)
        guard d.changed else { return nil }
        var out = Delta(gone: d.gone)
        if !d.recheck.isEmpty {
            // 这几个要完整的来源标记（是不是 Homebrew 装的），带着目录重读一遍
            async let openLoad = OpenCatalog.load(allowStale: useStaleCatalog)
            let catalog = await HomebrewCatalog.load(allowStale: useStaleCatalog)
            open = await openLoad
            let casks = catalog.installedCaskApps(tokens: Brew.installedCasks())
            let apps = d.recheck.map { Inventory.read($0.url, brewCasks: casks) ?? $0 }
            out.changed = await check(apps, catalog: catalog, progress: nil)
        }
        return out
    }

    /// 上次留下的结果过一遍本机的规则（不联网）：常新关着时 upk / AI 加的忽略、取消的忽略、下载后发现和本机同版的
    public func relocal(_ results: [CheckResult]) -> [CheckResult] {
        results.map { r in
            switch r.status {
            case .updateAvailable(let i), .ignored(let i), .manual(let i): return finish(r.app, i, outdated: true)
            default: return r
            }
        }
    }

    func check(_ apps: [InstalledApp], catalog: HomebrewCatalog, progress: (@Sendable (Progress) -> Void)?) async -> [CheckResult] {
        // App Store 一次批量查完。只有从 App Store 装的要等它，别的先查（2027-01-01 实测：原来全体等它，头 2.4 秒一个都没开始）
        let masIDs = apps.filter { $0.hints.isAppStore }.map(\.bundleID)
        async let mas = AppStoreSource.lookup(masIDs)
        let counter = Counter(), clock = slow, pace = Pace.shared
        let total = apps.count
        @Sendable func one(_ app: InstalledApp, _ mas: [String: AppStoreSource.Hit]) async -> CheckResult {
            let t = Date()
            let r = await self.check(app, catalog: catalog, mas: mas)
            clock?.add(app.name, Date().timeIntervalSince(t))
            pace.note(app.bundleID, Date().timeIntervalSince(t))
            let n = counter.increment()
            progress?(Progress(done: n, total: total, last: r))
            return r
        }
        // 位置跟着原来的顺序走，交回去的次序不变
        let store = apps.indices.filter { apps[$0].hints.isAppStore }
        // 上一轮慢的早点开始，不然排在后面的那几个会把整轮拖长
        let rest = Pace.order(apps.indices.filter { !apps[$0].hints.isAppStore }, by: pace.last) { apps[$0].bundleID }
        async let others = concurrentMap(rest, limit: Checker.parallel) { i in (i, await one(apps[i], [:])) }
        let hits = await mas
        let stored = await concurrentMap(store, limit: Checker.parallel) { i in (i, await one(apps[i], hits)) }
        let done = await others + stored
        pace.save()
        return done.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// 每个 App 上一轮查了多久（只记一秒以上的），存在缓存目录
    public final class Pace: @unchecked Sendable {
        static let shared = Pace(file: HomebrewCatalog.cacheURL.deletingLastPathComponent().appendingPathComponent("pace.json"))
        private let file: URL?, l = NSLock(); private var now: [String: Double]?
        public init(file: URL?) { self.file = file }
        private func loaded() -> [String: Double] {
            if let n = now { return n }
            let m = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Double].self, from: $0) } ?? [:]
            now = m; return m
        }
        public var last: [String: Double] { l.withLock { loaded() } }
        public func note(_ id: String, _ s: Double) { l.withLock { var m = loaded(); m[id] = s >= 1 ? (s * 10).rounded() / 10 : nil; now = m } }
        public func save() { l.withLock { if let f = file, let n = now, let d = try? JSONEncoder().encode(n) { try? d.write(to: f, options: .atomic) } } }
        /// 慢的和快的一个隔一个开始：慢的不拖尾，进度也不会停在开头不动
        public static func order<T>(_ xs: [T], by last: [String: Double], id: (T) -> String) -> [T] {
            let slow = xs.enumerated().compactMap { x in last[id(x.element)].map { (x.offset, x.element, $0) } }.sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }.map(\.1)
            let rest = xs.filter { last[id($0)] == nil }
            var out: [T] = []; out.reserveCapacity(xs.count)
            for i in 0..<max(slow.count, rest.count) { if i < slow.count { out.append(slow[i]) }; if i < rest.count { out.append(rest[i]) } }
            return out
        }
    }

    /// 量速度时记每个 App 查了多久；平时是 nil
    public final class Slow: @unchecked Sendable {
        private let l = NSLock(); private var all: [(String, Double)] = []
        public init() {}
        func add(_ n: String, _ s: Double) { l.withLock { all.append((n, s)) } }
        public var top: [(String, Double)] { l.withLock { Array(all.sorted { $0.1 > $1.1 }.prefix(25)) } }
    }
    nonisolated(unsafe) public var slow: Slow?

    func report(_ results: [CheckResult], seconds: TimeInterval, trigger: String) {
        var safe = 0, major = 0, fresh = 0, ignored = 0, store = 0, unknown = 0, failed = 0, manual = 0, catalogHits = 0, sited = 0
        for r in results {
            switch r.status {
            case .updateAvailable(let i):
                switch Verdict.of(r.app, i).kind { case .safe: safe += 1; case .major, .unsigned: major += 1; case .newRelease: fresh += 1 }
            case .ignored: ignored += 1
            case .managedByAppStore(let i): if i != nil { store += 1 }
            case .unknown: unknown += 1
            case .external(let o):
                // unknown 沿用原来的意思：版本不由常新查、也不归 Setapp 和 App Store 的那些；自带地址连不上的仍记 failed
                if o.feedError != nil { failed += 1 } else { unknown += 1 }
                if o.homepage != nil { sited += 1 }
            case .manual: manual += 1
            case .upToDate(let src): if src == .catalog { catalogHits += 1 }
            case .failed: failed += 1
            default: break
            }
        }
        let timeouts = FeedHealth.shared.endRun()
        siteFinder?.endRun()
        Telemetry.shared.track(.checkDone(apps: results.count, updates: safe + major + fresh, safe: safe, major: major, fresh: fresh,
                                          ignored: ignored, appStore: store, unknown: unknown, failed: failed, timeouts: timeouts,
                                          seconds: seconds, trigger: trigger, manual: manual, catalog: catalogHits + manual, sited: sited))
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

        // 用安装包装的 App：cask 里没有 .app，按 Bundle ID 对
        if let cask = catalog.pkgCask(for: app), let out = HomebrewCatalog.isPkgOutdated(app, caskVersion: cask.version) {
            let info = UpdateInfo(source: .homebrew, version: HomebrewCatalog.displayVersion(cask.version, near: app),
                                  downloadURL: cask.url, brewToken: cask.token, homepage: cask.homepage, viaInstaller: true)
            return finish(app, info, outdated: out)
        }

        // 开放目录：有机读地址的现查，没有的用目录里核对过的版本号
        let entry = open.entry(for: app)
        // 目录没给能机读的地址：先看 App 自己程序里写的更新地址
        if entry?.feed == nil, !h.isApple, h.isWebApp != true, h.sparkleFeed == nil, h.electronUpdateYML == nil, let r = await checkOwn(app, entry) { return r }
        if let e = entry, let r = await checkOpen(app, e) { return r }

        var o = origin(app, entry: entry, feedError: lastError)
        // 目录里还没有的：从 App 自己身上找官网（Info.plist 里的网址、Bundle ID 反过来的域名），页面上有它的名字才认
        if o.homepage == nil, o.kind != .browserApp, let finder = siteFinder, let u = await finder.find(app) {
            o.homepage = u
            if o.kind == .developer { o.kind = .site }   // 没有开发者签名的留在原来那栏，只多一个官网
        }
        return CheckResult(app: app, status: .external(o))
    }

    /// 开放目录里的一条。查得到版本就给结论；只有官网的返回 nil，由调用方归到「知道来处」。
    func checkOpen(_ app: InstalledApp, _ e: OpenCatalog.Entry) async -> CheckResult? {
        // 本机版本号是工程默认值（1.0 / build 1）的分不出新旧，只给官网
        if Self.placeholderVersion(app) { return nil }
        // 目录给的地址只用来读版本号；安装包不是从 App 自己写明的地址来的，常新不替它装，带去官网（.manual）
        // 本机这份有开发者签名的例外：把包取来，和本机这份是同一个开发者签的才换（Installer.verify），地址本身不当依据
        let signed = Signature.read(app.url).released
        func site(_ version: String, _ date: Date?, page: URL? = nil, from i: UpdateInfo? = nil) -> UpdateInfo {
            var x = UpdateInfo(source: .catalog, version: version, build: i?.build, downloadURL: signed ? i?.downloadURL : nil, edSignature: i?.edSignature, sha512: i?.sha512,
                               releaseNotesURL: i?.releaseNotesURL, releaseDate: date ?? e.date.flatMap(OpenCatalog.day), homepage: page ?? e.downloadPage, notes: i?.notes)
            x.selfUpdates = e.selfUpdates == true || app.hints.ownUpdater != nil ? true : nil
            return x
        }
        if let f = e.feed {
            // 读到了、但没有这台 Mac 能装的版本：不拿目录里手填的版本号顶上，归到官网那栏。只有没连上才退回手填的
            do {
                switch f.type {
                case "sparkle":
                    guard let info = try await SparkleSource.check(app, feed: f.url, maxMajor: ignore.heldMajor(app.bundleID)) else { return nil }
                    var item = SparkleSource.Item(shortVersion: info.version, version: info.build, url: info.downloadURL)
                    item.pubDate = info.releaseDate
                    // 只有 build 不同、版本号一样的不报：到官网手动下的人分不出 1.0 和 1.0
                    guard let o = Self.openVerdict(app, remote: info.version) else { return nil }
                    return await reach(app, site(info.version, info.releaseDate, from: info), outdated: SparkleSource.isOutdated(app, item) && o, page: true)
                case "electron":
                    guard let info = try await ElectronSource.check(app, appUpdateYML: "provider: generic\nurl: \(f.url)\n") else { return nil }
                    guard let o = Self.openVerdict(app, remote: info.version) else { return nil }
                    return await reach(app, site(info.version, info.releaseDate, from: info), outdated: o, page: true)
                case "github":
                    guard let hit = try await GitHubSource.latest(repo: f.url) else { return nil }
                    guard let o = Self.openVerdict(app, remote: hit.version) else { return nil }
                    var i = site(hit.version, nil, page: hit.page)
                    if o, let f = await GitHubSource.package(hit.page) {
                        if signed { i = i.with(file: f.url, sha256: f.sha256) }
                        else if let t = await trace(app, repo: f.url) { i = i.with(file: f.url, sha256: f.sha256, trace: t) }
                    }
                    return finish(app, i, outdated: o)
                default: break
                }
            } catch {}
        }
        guard let v = OpenCatalog.usableVersion(e), let o = Self.openVerdict(app, remote: v) else { return nil }
        return await reach(app, site(v, nil), outdated: o, page: true)
    }

    /// 知道有新版本、还没有安装包的：去它的下载页上找（第四十轮，原来要用户自己到网页上点）。
    /// 有开发者签名的，下回来核对是同一个开发者；没有签名的，下载页的域名要写在 App 自己的程序里才取
    func reach(_ app: InstalledApp, _ info: UpdateInfo, outdated: Bool, page: Bool) async -> CheckResult {
        guard page, outdated, info.downloadURL == nil, let p = info.homepage, p.host != "github.com", p.host != "apps.apple.com",
              ignore.blocking(app: app, version: info.version) == nil else { return finish(app, info, outdated: outdated) }
        var t: String? = nil
        if !Signature.read(app.url).released {
            guard let h = p.host, OwnFeed.mentions(app.url, host: h) else { return finish(app, info, outdated: outdated) }
            t = h
        }
        guard let f = await PageSource.find(app, page: p) else { return finish(app, info, outdated: outdated) }
        // 页面上的版本号比目录里手填的新，用页面上的；比本机还旧的不要
        var v = info.version
        if let pv = PageSource.version(f) {
            guard Self.openVerdict(app, remote: pv) == true else { return finish(app, info, outdated: outdated) }
            v = pv
        }
        var i = info.with(version: v, file: f, trace: t)
        i.referer = p.host.map { "https://\($0)/" }
        return finish(app, i, outdated: true)
    }

    /// 没有开发者签名的 App，这个 GitHub 仓库是不是它自己写明的：程序里写着这个仓库，或写着旧名字、GitHub 自己会转到这里（FlClash 换过主人），
    /// 或写着这个主人的 github.io 网站。都不是就不替用户取
    func trace(_ app: InstalledApp, repo file: URL) async -> String? {
        let p = file.pathComponents
        guard file.host == "github.com", p.count > 3 else { return nil }
        let repo = "\(p[1])/\(p[2])"
        if OwnFeed.mentions(app.url, repo: repo) || OwnFeed.mentions(app.url, host: "\(p[1].lowercased()).github.io") { return "github.com/\(repo)" }
        for r in OwnFeed.Cache.shared.clues(app).repos.prefix(2) {
            if let hit = try? await GitHubSource.latest(repo: r), hit.page.pathComponents.count > 3,
               "\(hit.page.pathComponents[1])/\(hit.page.pathComponents[2])".lowercased() == repo.lowercased() { return "github.com/\(repo)" }
        }
        return nil
    }

    /// 照 App 自己程序里写的更新地址查。读不懂、连不上、版本号对不上的一律当没有，回到原来的路
    func checkOwn(_ app: InstalledApp, _ e: OpenCatalog.Entry?) async -> CheckResult? {
        if Self.placeholderVersion(app) { return nil }
        let c = OwnFeed.Cache.shared.clues(app), signed = Signature.read(app.url).released
        func done(_ v: String, _ date: Date?, _ notes: String?, home: URL?, file: URL?, sha256: String?, ed: String? = nil, from: String) -> CheckResult? {
            guard let o = Self.openVerdict(app, remote: v) else { return nil }
            // 清单里的比本机还旧：这个地址早就不更新了，不能据此说「已是最新」
            if !o, Version.components(v) != Version.components(app.version) { return nil }
            let info = UpdateInfo(source: .catalog, version: v, edSignature: ed, releaseDate: date, homepage: e?.downloadPage ?? home, notes: notes)
            return finish(app, file.map { info.with(file: $0, sha256: sha256, trace: signed ? nil : from) } ?? info, outdated: o)
        }
        for f in c.feeds.prefix(2) {
            guard let u = URL(string: f), let host = u.host else { continue }
            let root = URL(string: "https://\(SiteFinder.root(host))")
            if f.hasSuffix(".xml") {
                guard let i = try? await SparkleSource.check(app, feed: f, maxMajor: ignore.heldMajor(app.bundleID)), i.downloadURL?.scheme == "https" else { continue }
                if let r = done(i.version, i.releaseDate, i.notes, home: root, file: i.downloadURL, sha256: nil, ed: i.edSignature, from: host) { return r }
            } else if let d = try? await HTTP.get(u, timeout: 12), let m = OwnFeed.manifest(d) {
                // 有的只许它自己的更新器来取（闪电说，403）：版本号照用，安装包去它的下载页找
                var file = m.file
                if let x = file, Self.openVerdict(app, remote: m.version) == true, !(await ElectronSource.reachable(x)) { file = nil }
                let from = m.file.flatMap { $0.host == "github.com" && $0.pathComponents.count > 3 ? "github.com/\($0.pathComponents[1])/\($0.pathComponents[2])" : nil } ?? host
                guard let r = done(m.version, m.date, m.notes, home: root, file: file, sha256: m.sha256, from: from) else { continue }
                if file == nil, case .manual(let i) = r.status { return await reach(app, i, outdated: true, page: e?.download != nil) }
                return r
            }
        }
        for repo in c.repos.prefix(1) {
            guard let hit = try? await GitHubSource.latest(repo: repo), let o = Self.openVerdict(app, remote: hit.version) else { continue }
            let f = o ? await GitHubSource.package(hit.page) : nil
            if let r = done(hit.version, nil, nil, home: hit.page, file: f?.url, sha256: f?.sha256, from: "github.com/\(repo)") { return r }
        }
        return nil
    }

    static func placeholderVersion(_ app: InstalledApp) -> Bool {
        let v = Version.components(app.version)
        return (v == [1, 0] || v == [1, 0, 0] || v == [1]) && ["", "1", "1.0", "1.0.0"].contains(app.build)
    }

    /// 开放目录的版本号是从官网上读来的，和 App 里写的不一定是同一套：
    /// 本机版本号是它的开头（7.3 对 7.3.7）或主版本号差得离谱（1.0 对 6.4.8）时分不出新旧，不报新版本。
    public static func openOutdated(_ app: InstalledApp, remote: String) -> Bool { openVerdict(app, remote: remote) == true }
    /// true 有新版本、false 已是最新、nil 分不出（不报新版本，也不说已是最新，归到「到官网看新版本」）
    public static func openVerdict(_ app: InstalledApp, remote: String) -> Bool? {
        let iv = Version.components(app.version), rv = Version.components(remote)
        guard let a = iv.first, let b = rv.first else { return nil }
        if iv == rv { return false }
        // 官网挂着的预览版、测试版不当新版本报（本机装的就是测试版的除外）
        if Self.isPrerelease(remote) && !Self.isPrerelease(app.version) { return nil }
        if rv.count > iv.count, Array(rv.prefix(iv.count)) == iv { return nil }
        if b > a * 2 + 2 && !(a >= 2000 && b >= 2000) { return nil }
        return Version.isOutdated(installedVersion: app.version, installedBuild: app.build, remoteVersion: remote, remoteBuild: nil)
    }

    static func isPrerelease(_ v: String) -> Bool {
        v.range(of: #"(?i)(alpha|beta|preview|nightly|canary|dev|rc\.?\d*)\b"#, options: .regularExpression) != nil
    }

    /// 查不到版本的 App 归谁更新、从哪来。
    func origin(_ app: InstalledApp, entry: OpenCatalog.Entry?, feedError: String?) -> Origin {
        let h = app.hints
        if h.isWebApp == true { return Origin(kind: .browserApp) }
        let sig = Signature.read(app.url)
        var o = Origin(kind: .developer, developer: sig.developer, homepage: entry?.homepage, ended: entry?.ended, feedError: feedError)
        if entry != nil { o.listed = true }
        // 自带更新地址、只是这次没连上的，仍是「自己会更新」，不因为签名跳到别的栏
        if feedError != nil || h.sparkleFeed != nil || h.electronUpdateYML != nil { o.kind = .selfUpdating }
        else if !sig.released && entry == nil { o.kind = .localBuild }
        else if h.ownUpdater != nil || entry?.selfUpdates == true { o.kind = .selfUpdating }
        else if entry?.homepage != nil { o.kind = .site }
        return o
    }

    func finish(_ app: InstalledApp, _ info: UpdateInfo, outdated: Bool) -> CheckResult {
        guard outdated else { return CheckResult(app: app, status: .upToDate(info.source)) }
        // 下载过、发现和本机是同一版（来源的版本号写法和 App 里不同，如 iStat Menus 7.50.3 / 7.50）
        if KnownSame.contains(app, info.version) { return CheckResult(app: app, status: .upToDate(info.source)) }
        if ignore.blocking(app: app, version: info.version) != nil { return CheckResult(app: app, status: .ignored(info)) }
        // 开放目录只给了版本号和官网、没有安装包的：常新不替他装，带他到官网
        if info.source == .catalog && info.downloadURL == nil { return CheckResult(app: app, status: .manual(info)) }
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
        // 用自己的线程读：几处同时跑命令会把系统的工作线程占满，再问系统要线程来读就互相等死
        g.enter(); Thread.detachNewThread { o = out.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        g.enter(); Thread.detachNewThread { e = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning { p.terminate() }
        g.wait()
        p.waitUntilExit()
        return Result(status: p.terminationStatus, stdout: String(decoding: o, as: UTF8.self), stderr: String(decoding: e, as: UTF8.self))
    }
}

/// 头一轮检查边查边攒的结果，够九成以后过一会儿就能先摆出来
public final class EarlyResults: @unchecked Sendable {
    private let lock = NSLock()
    /// 查到九成以后再等这么久就先摆出来（2027-01-01 从 3 秒减到 1.5 秒：剩下的多半卡在连不上的服务器上）
    public static let grace: TimeInterval = 1.5
    public init() {}
    private var got: [CheckResult] = [], total = 0, nearlyAt: Date?
    public func add(_ p: Checker.Progress, now: Date = Date()) {
        lock.withLock {
            if let r = p.last { got.append(r) }
            total = p.total
            if nearlyAt == nil, total > 0, Double(got.count) >= Double(total) * 0.9 { nearlyAt = now }
        }
    }
    public func ready(now: Date = Date()) -> [CheckResult]? {
        lock.withLock { nearlyAt.map { now.timeIntervalSince($0) >= EarlyResults.grace } == true && got.count < total ? got : nil }
    }
}

public extension CheckResult {
    /// 本机版本跟上了就是已是最新；没跟上是 nil
    func caughtUp(_ now: InstalledApp) -> CheckResult? {
        switch status {
        case .manual(let i):   // 到官网装好的
            guard now.version != app.version || now.build != app.build, !Checker.openOutdated(now, remote: i.version) else { return nil }
            return CheckResult(app: now, status: .upToDate(i.source))
        case .managedByAppStore(let i?):
            return Version.isOutdated(installedVersion: now.version, installedBuild: now.build, remoteVersion: i.version, remoteBuild: nil) ? nil : CheckResult(app: now, status: .managedByAppStore(nil))
        default: return nil
        }
    }
}
