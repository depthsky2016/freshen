import Foundation
import AppKit

// 卸载（2026-12-04 作者「照做」「卸载和严选一起做吧」）。
// 底线：只动有出处的路径，全部先挪进常新的备份，3 天内能原样放回；不扫描、不按名字猜。
// 出处两种：Homebrew 条目里写明的卸载路径（zap），以及以 App 的 Bundle ID 命名的偏好、缓存、存档。
// 只动当前用户 ~/Library 下的东西；/Library 系统级的、Containers（会弹「访问其他 App 的数据」授权）不碰。

public struct UninstallPlan: Sendable, Identifiable {
    public var id: String { app.path }
    public struct Item: Sendable, Hashable {
        public let url: URL
        public let bytes: Int64
        public let isApp: Bool
        public var display: String { url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
    }
    public let app: InstalledApp
    public let items: [Item]
    /// 残留清单来自 Homebrew 条目；false 时只按 Bundle ID 找，可能还有残留
    public let fromCatalog: Bool
    /// 要一起挪走的启动文件 → 标签（挪之前先让系统停掉它）
    public var startupLabels: [String: String] = [:]
    /// 装在 /Library 里的启动文件：要管理员才动得了，常新不动，在确认框里说一声
    public var systemStartup: [String] = []
    public var total: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public var leftovers: [Item] { items.filter { !$0.isApp } }
}

/// 一次卸载多个（12-05）：每个 App 还是各自一份计划、各自一条记录
public struct UninstallBatch: Sendable, Identifiable {
    public let id = UUID()
    public let plans: [UninstallPlan]
    public init(plans: [UninstallPlan]) { self.plans = plans }
    public var total: Int64 { plans.reduce(0) { $0 + $1.total } }
    public var leftoverCount: Int { plans.reduce(0) { $0 + $1.leftovers.count } }
}

extension Installer {
    /// 这些 App 不给卸载：系统自带的、常新自己
    public static func canUninstall(_ app: InstalledApp) -> Bool {
        if app.hints.isApple || app.bundleID.hasPrefix("com.apple.") { return false }
        if app.bundleID == Bundle.main.bundleIdentifier || app.bundleID == "dev.local.freshen" { return false }
        return !app.path.hasPrefix("/System/")
    }

    /// others：这台 Mac 上别的 App 的标识，和它们共用的启动文件要留下
    public func planUninstall(_ app: InstalledApp, cask: HomebrewCatalog.Cask?, others: Set<String>) -> UninstallPlan {
        let home = fm.homeDirectoryForCurrentUser.path
        let lib = home + "/Library/"
        var paths: [String] = []
        let id = app.bundleID
        if !id.isEmpty {
            for rel in ["Preferences/\(id).plist", "Application Support/\(id)", "Caches/\(id)", "HTTPStorages/\(id)", "HTTPStorages/\(id).binarycookies",
                        "Saved Application State/\(id).savedState", "Logs/\(id)", "WebKit/\(id)", "Cookies/\(id).binarycookies",
                        "Application Scripts/\(id)", "LaunchAgents/\(id).plist"] {
                paths.append(lib + rel)
            }
        }
        // 开机启动用的文件很少正好叫「标识.plist」：按文件里写的内容认，不然卸了 App、系统还每次开机去找它
        let others = others.subtracting([id])
        let agents = StartupStore.files(of: id, app: app.path, others: others, in: lib + "LaunchAgents")
        paths += agents.map(\.path)
        let shared = ["/Library/LaunchAgents", "/Library/LaunchDaemons"].flatMap { StartupStore.files(of: id, app: app.path, others: others, in: $0) }.map(\.path)
        var fromCatalog = false
        if let c = cask, !c.leftovers.isEmpty {
            fromCatalog = true
            for raw in c.leftovers { paths += Installer.expand(raw, home: home) }
        }
        var seen = Set<String>()
        var items = [UninstallPlan.Item(url: app.url, bytes: Installer.size(of: app.url), isApp: true)]
        for p in paths {
            let std = (p as NSString).standardizingPath
            guard Installer.safeLeftover(std, home: home), !seen.contains(std), fm.fileExists(atPath: std) else { continue }
            // 已经被前面某个目录包含的不重复列
            if seen.contains(where: { std.hasPrefix($0 + "/") }) { continue }
            seen.insert(std)
            items.append(.init(url: URL(fileURLWithPath: std), bytes: Installer.size(of: URL(fileURLWithPath: std)), isApp: false))
        }
        return UninstallPlan(app: app, items: items, fromCatalog: fromCatalog, startupLabels: Dictionary(agents.map { ($0.path, $0.label) }, uniquingKeysWith: { a, _ in a }), systemStartup: shared)
    }

    /// 只认 ~/Library 下第二层以下的具体项：不碰 ~/Library 本身和「Application Support」这类公共目录，不碰文稿、桌面、Containers。
    static func safeLeftover(_ p: String, home: String) -> Bool {
        let lib = home + "/Library/"
        guard p.hasPrefix(lib) else { return false }
        let rel = String(p.dropFirst(lib.count))
        let parts = rel.split(separator: "/")
        guard parts.count >= 2 else { return false }
        let top = String(parts[0])
        if ["Containers", "Group Containers", "Mobile Documents", "Mail", "Messages", "Keychains", "CloudStorage", "Photos", "Accounts"].contains(top) { return false }
        // 「Application Support/Google」这类公司级公共目录只有 Homebrew 写明时才会进来，但也不能是第二层的公共容器本身
        if parts.count == 2 && ["com.apple.sharedfilelist"].contains(String(parts[1])) { return false }
        if p.contains("/com.apple.") { return false }
        return true
    }

    /// 展开 ~ 和通配符（只在最后一段支持 *，和 Homebrew 的写法一致）
    static func expand(_ raw: String, home: String) -> [String] {
        let p = raw.hasPrefix("~") ? home + raw.dropFirst() : raw
        guard p.contains("*") || p.contains("?") else { return [p] }
        let dir = (p as NSString).deletingLastPathComponent, pat = (p as NSString).lastPathComponent
        guard !dir.contains("*"), let list = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        return list.filter { fnmatch(pat, $0, 0) == 0 }.map { dir + "/" + $0 }
    }

    /// 卸载：App 和残留全部挪进备份目录里的一个文件夹，记一条「卸载」记录，3 天内可还原。
    public func uninstall(_ plan: UninstallPlan, initiator: Initiator = .manual) throws -> Record {
        let app = plan.app
        if Installer.isRunning(app.bundleID) { throw InstallError.appRunning }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let box = backupDir.appendingPathComponent("\(app.name) \(app.version) \(L10n.t("卸载", "uninstalled")) \(stamp)")
        try fm.createDirectory(at: box, withIntermediateDirectories: true)
        var manifest: [String: String] = [:]
        var rec = Record(app: app, to: app.version, initiator: initiator, source: nil)
        rec.kind = .uninstall
        let team = Installer.teamInfo(app.url)
        rec.teamID = team.id; rec.teamName = team.name

        // 权限登记趁 App 还在原处时收回：挪走以后系统不认它的标识，登记就留在系统设置里清不掉了
        let permissionsReset = resetPermissions(PermissionStore.bundleIDs(inApp: app.path).union([app.bundleID]))
        // 再挪 App 本体：挪不动就整个作罢
        let appDest = box.appendingPathComponent(app.url.lastPathComponent)
        do { try fm.moveItem(at: app.url, to: appDest) }
        catch {
            guard let runner = privilegedRunner,
                  runner([.move(app.path, appDest.path), .chown(appDest.path)]) else {
                try? fm.removeItem(at: box)
                throw InstallError.permissionDenied(app.path)
            }
        }
        manifest[appDest.lastPathComponent] = app.path
        var moved = 1, skipped = 0
        for (i, item) in plan.leftovers.enumerated() {
            let d = box.appendingPathComponent("\(i)-\(item.url.lastPathComponent)")
            if let label = plan.startupLabels[item.url.path] { Shell.run("/bin/launchctl", ["bootout", "\(StartupStore.userDomain)/\(label)"], timeout: 20) }
            if (try? fm.moveItem(at: item.url, to: d)) != nil { manifest[d.lastPathComponent] = item.url.path; moved += 1 } else { skipped += 1 }
        }
        try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted]).write(to: box.appendingPathComponent("manifest.json"))
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: box.path)
        // 偏好设置有 cfprefsd 缓存，挪走后让它忘掉
        Shell.run("/usr/bin/defaults", ["delete", app.bundleID], timeout: 10)
        Shell.run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-u", app.path], timeout: 30)
        // brew 装的：只让 brew 忘掉它（App 已经不在原处，brew 不会再删东西）
        if let token = app.hints.brewCask, let brew = Installer.brewPath {
            Shell.run(brew, ["uninstall", "--cask", "--force", token], timeout: 120)
        }
        rec.backupPath = box.path
        rec.dataSnapshotBytes = plan.total
        rec.keptUntil = Date().addingTimeInterval(Installer.keepDays * 86400)
        rec.note = skipped == 0
            ? L10n.t("移走 App 和 \(moved - 1) 项残留，共 \(ByteCountFormatter.string(fromByteCount: plan.total, countStyle: .file))", "Moved the app and \(moved - 1) leftovers")
            : L10n.t("移走 App 和 \(moved - 1) 项残留，\(skipped) 项没挪动（可能没有权限）", "Moved the app and \(moved - 1) leftovers; \(skipped) could not be moved")
        if permissionsReset { rec.note = (rec.note ?? "") + L10n.t("；系统权限已一并收回", "; its permissions were taken back") }
        records.upsert(rec)
        Telemetry.shared.track(.uninstall(leftovers: moved - 1, fromCatalog: plan.fromCatalog, initiator: TelemetryEvent.initiator(initiator)))
        pruneBackups(sparing: [box.path])
        return rec
    }

    /// 还原一次卸载：备份里的东西按原路放回；原处已经有同名的就跳过那一项。
    public func restoreUninstall(_ recordID: UUID, initiator: Initiator = .manual) throws -> Record {
        guard var orig = records.all().first(where: { $0.id == recordID }), orig.kind == .uninstall,
              orig.canRollBack, let boxPath = orig.backupPath else {
            throw InstallError.shell(L10n.t("备份已经不在了，无法还原", "The backup is gone"))
        }
        if boxPath.hasPrefix(Addons.box + "/") {
            guard let run = passwordRunner else { throw InstallError.permissionDenied(orig.path) }
            return try unstow(orig, run: run)
        }
        let box = URL(fileURLWithPath: boxPath)
        guard let d = try? Data(contentsOf: box.appendingPathComponent("manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: d) as? [String: String] else {
            throw InstallError.shell(L10n.t("备份清单读不到，无法还原", "Backup manifest is unreadable"))
        }
        if orig.leftover != true, fm.fileExists(atPath: orig.path) {
            throw InstallError.shell(L10n.t("「应用程序」里已经有 \(URL(fileURLWithPath: orig.path).lastPathComponent)，先删掉它再还原", "\(orig.appName) is already installed"))
        }
        for (name, original) in manifest.sorted(by: { $0.value.hasSuffix(".app") && !$1.value.hasSuffix(".app") }) {
            let src = box.appendingPathComponent(name), dst = URL(fileURLWithPath: original)
            guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) else { continue }
            try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try fm.moveItem(at: src, to: dst)
                // 启动文件带着隔离标记时系统不加载；放回后下次登录生效
                if original.contains("/Library/LaunchAgents/") { removexattr(original, "com.apple.quarantine", 0) }
            }
            catch {
                if original == orig.path, let runner = privilegedRunner,
                   runner([.move(src.path, dst.path)]) { continue }
                if original == orig.path { throw InstallError.permissionDenied(dst.path) }
            }
        }
        if orig.leftover == true {
            // 原处已经有新的、没放回去的：备份留着，不替用户丢掉
            let day = (orig.keptUntil ?? Date()).formatted(date: .abbreviated, time: .omitted)
            if manifest.keys.contains(where: { fm.fileExists(atPath: box.appendingPathComponent($0).path) }) { throw InstallError.shell(L10n.t("有几项没放回：原来的位置已经有新的文件。备份留到 \(day)，在「记录」里可以打开它。", "Some items weren’t put back because newer files are in their place. The backup is kept until \(day); you can open it from History.")) }
        } else { Shell.run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-f", orig.path], timeout: 30) }
        try? fm.removeItem(at: box)
        var rec = orig
        rec.id = UUID(); rec.date = Date(); rec.kind = .rollback; rec.rollbackOf = orig.id
        rec.initiator = initiator; rec.backupPath = nil; rec.keptUntil = nil; rec.dataSnapshotBytes = nil
        rec.fromVersion = "—"; rec.note = orig.leftover == true ? L10n.t("留下的文件放回原处", "Leftover files put back") : L10n.t("撤销卸载，App 和设置放回原处", "Uninstall undone")
        records.upsert(rec)
        orig.rolledBackAt = Date()
        records.upsert(orig)
        Telemetry.shared.track(.uninstallRestored(hoursSince: Date().timeIntervalSince(orig.date) / 3600))
        return rec
    }

    static var brewPath: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
