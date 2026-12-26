import Foundation
import AppKit

// 腾空间（第三十二轮，12-26 作者「我们要一个更简单的 Clean My Mac」）。
// 分两类：清了没坏处的（没开着的 App 的缓存、开发工具的缓存），直接清，会自己再生成；
// 不确定要不要的（删掉的 App 留下的、放久了的安装包），用户挑，都能找回。
// 只列说得清是谁的；认不出的不列，也不算进任何总数。

public enum Space {
    public enum Kind: String, Sendable { case cache, dev, leftover, installer }
    public struct Item: Identifiable, Sendable, Equatable {
        public let id: String, kind: Kind, name: String
        /// 图标取自哪个文件；没有的给空
        public let icon: String
        public let urls: [URL]
        public var bytes: Int64
        /// 开着这些程序时不能清
        public var busy: [String] = []
        /// 缓存归哪些 App（路径，装了两份的都算）；有一个开着就不动
        public var apps: [String] = []
        /// 残留属于哪些标识：动手前再看一遍是不是装回来了
        public var ids: [String] = []
        public init(id: String, kind: Kind, name: String, icon: String = "", urls: [URL], bytes: Int64 = 0, busy: [String] = [], apps: [String] = [], ids: [String] = []) {
            self.id = id; self.kind = kind; self.name = name; self.icon = icon; self.urls = urls; self.bytes = bytes; self.busy = busy; self.apps = apps; self.ids = ids
        }
        /// 手机的调试文件：接上同版本的手机才会再有，由用户挑
        public var isDevices: Bool { id == Space.devicesID }
        /// 清了没坏处、会自己再生成的
        public var harmless: Bool { kind == .cache || kind == .dev && !isDevices }
    }

    static let fm = FileManager.default
    static let devicesID = "dev:devices"
    static let minCache: Int64 = 100_000_000, minLeftover: Int64 = 5_000_000
    /// 满这么多才在首页提
    public static let worthIt: Int64 = 1_000_000_000

    // MARK: 量

    static func exists(_ u: URL) -> Bool { (try? fm.attributesOfItem(atPath: u.path)) != nil }
    /// 自己、连同一路上的文件夹，都不是指到别处去的链接
    static func isPlain(_ u: URL, under home: String) -> Bool {
        var p = u.path
        guard p.hasPrefix(home + "/") else { return false }
        while p.count > home.count {
            guard let t = try? fm.attributesOfItem(atPath: p)[.type] as? FileAttributeType, t != .typeSymbolicLink else { return false }
            p = (p as NSString).deletingLastPathComponent
        }
        return true
    }
    /// 占多少、最近一次改动是什么时候。不跟着链接走
    static func measure(_ u: URL) -> (bytes: Int64, newest: Date) {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .contentModificationDateKey]
        let own = try? u.resourceValues(forKeys: keys)
        var bytes = Int64(own?.totalFileAllocatedSize ?? 0), newest = own?.contentModificationDate ?? .distantPast
        if let e = fm.enumerator(at: u, includingPropertiesForKeys: Array(keys)) {
            for case let f as URL in e {
                autoreleasepool {
                    let v = try? f.resourceValues(forKeys: keys)
                    bytes += Int64(v?.totalFileAllocatedSize ?? 0)
                    if let d = v?.contentModificationDate, d > newest { newest = d }
                }
            }
        }
        return (bytes, newest)
    }
    /// 几处同时量，最多四路，不把磁盘占满
    static func each<T: Sendable, R: Sendable>(_ l: [T], _ f: @escaping @Sendable (T) -> R) -> [R] {
        // 自己的线程，不问系统要：调用的人可能正占着系统的工作线程在等
        let lock = NSLock(), g = DispatchGroup()
        nonisolated(unsafe) var out: [Int: R] = [:], next = 0
        for _ in 0..<min(4, l.count) {
            g.enter()
            let t = Thread {
                while let i = lock.withLock({ () -> Int? in defer { next += 1 }; return next < l.count ? next : nil }) {
                    let r = autoreleasepool { f(l[i]) }
                    lock.withLock { out[i] = r }
                }
                g.leave()
            }
            t.qualityOfService = .utility; t.stackSize = 4 << 20; t.start()
        }
        g.wait()
        return l.indices.compactMap { out[$0] }
    }

    // MARK: App 的缓存

    /// 离线下载常放在缓存里的几类：音乐、视频、播客。不列
    static func keepsMedia(id: String, category: String) -> Bool {
        if ["music", "video", "entertainment"].contains(where: { category.hasSuffix("app-category." + $0) }) { return true }
        let l = id.lowercased()
        return ["music", "spotify", "video", "podcast", "netflix", "bilibili", "youku", "iqiyi", "qqlive", "player", "audible", "ximalaya", "tidal", "deezer", "plex", "infuse", "movist", "iina"].contains { l.contains($0) }
    }

    static func cacheFolders(id: String, name: String, home: String) -> [URL] {
        let lib = home + "/Library/"
        var p: [String] = []
        if id.split(separator: ".").count >= 2, !id.contains("/") { p += ["Caches/\(id)", "Caches/\(id).ShipIt"] }
        if id == "com.google.Chrome" { p.append("Caches/Google/Chrome") }
        for n in Set([name, id]) where n.count >= 3 && !n.contains("/") && !n.hasPrefix(".") {
            if n != id { p.append("Caches/\(n)") }
            // Electron 一类：缓存和设置放在同一个文件夹里，只认这几个固定名字的子文件夹，且旁边得有它的标志文件
            let base = "Application Support/\(n)/"
            guard fm.fileExists(atPath: lib + base + "Local State") || fm.fileExists(atPath: lib + base + "Preferences"), fm.fileExists(atPath: lib + base + "GPUCache") || fm.fileExists(atPath: lib + base + "Code Cache") else { continue }
            p += ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache", "CachedData"].map { base + $0 }
        }
        return p.map { URL(fileURLWithPath: lib + $0) }.filter { isPlain($0, under: home) }
    }

    public static func caches(_ apps: [InstalledApp], home: String = NSHomeDirectory()) -> [Item] {
        let l = apps.filter { !$0.hints.isApple && !$0.bundleID.hasPrefix("com.apple.") && $0.bundleID != "dev.local.freshen" && $0.bundleID != Bundle.main.bundleIdentifier }
        var taken: [String: Int] = [:]   // 文件夹 → 记在哪一项上
        var found: [Item] = []
        for a in l {
            let info = NSDictionary(contentsOfFile: a.path + "/Contents/Info.plist")
            guard !keepsMedia(id: a.bundleID, category: info?["LSApplicationCategoryType"] as? String ?? "") else { continue }
            // 两个 App 认到同一个文件夹时只算一次，但两个都得关着才清
            var u: [URL] = []
            for f in cacheFolders(id: a.bundleID, name: a.name, home: home) {
                if let i = taken[f.path.lowercased()] { found[i].apps.append(a.path) } else { u.append(f) }
            }
            guard !u.isEmpty else { continue }
            for f in u { taken[f.path.lowercased()] = found.count }
            found.append(Item(id: "cache:" + a.path, kind: .cache, name: a.title, icon: a.path, urls: u, apps: [a.path]))
        }
        return sized(found).filter { $0.bytes >= minCache }
    }
    static func sized(_ l: [Item]) -> [Item] {
        each(l) { i in var i = i; i.bytes = i.urls.reduce(0) { $0 + measure($1).bytes }; return i }.sorted { $0.bytes > $1.bytes }
    }

    // MARK: 开发工具的缓存

    /// 只放工具自己会重新下载或重新编译出来的；模型、浏览器内核、归档、模拟器里的数据不在这里
    static let devFolders: [(name: String, paths: [String], busy: [String])] = [
        ("Xcode", ["Library/Developer/Xcode/DerivedData"], ["Xcode", "xcodebuild"]),
        ("devices", ["Library/Developer/Xcode/iOS DeviceSupport", "Library/Developer/Xcode/watchOS DeviceSupport", "Library/Developer/Xcode/tvOS DeviceSupport"], ["Xcode", "xcodebuild"]),
        ("Swift Package Manager", ["Library/Caches/org.swift.swiftpm"], ["Xcode", "xcodebuild", "swift-build", "swift-package", "swift-test"]),
        ("CocoaPods", ["Library/Caches/CocoaPods"], ["pod"]),
        ("npm", [".npm/_cacache"], ["npm", "npx", "node"]),
        ("Yarn", ["Library/Caches/Yarn"], ["yarn", "node"]),
        ("pip", ["Library/Caches/pip"], ["pip", "pip3"]),
        ("Homebrew", ["Library/Caches/Homebrew"], ["brew"]),
        ("Gradle", [".gradle/caches"], ["java", "gradle"]),
        ("Go", ["Library/Caches/go-build"], ["go"]),
    ]
    public static func dev(home: String = NSHomeDirectory()) -> [Item] {
        let xcode = ["/Applications/Xcode.app", "/Applications/Xcode-beta.app"].first { fm.fileExists(atPath: $0) } ?? ""
        return sized(devFolders.compactMap { d in
            let u = d.paths.map { URL(fileURLWithPath: home + "/" + $0) }.filter { isPlain($0, under: home) }
            guard !u.isEmpty else { return nil }
            return Item(id: "dev:" + d.name, kind: .dev, name: d.name == "devices" ? L10n.t("iPhone 调试文件", "iPhone debugging files") : d.name, icon: d.busy.contains("Xcode") ? xcode : "", urls: u, busy: d.busy)
        }).filter { $0.bytes >= minCache }
    }

    // MARK: 删掉的 App 留下的

    /// 编号前两段认开发者；几家放的是别人的东西（github、electron），多认一段
    static func vendor(_ id: String) -> String? {
        let c = id.lowercased().split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard c.count >= 3, !c.contains(""), (2...6).contains(c[0].count), c[0].allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        let shared = ["github", "gitlab", "electron", "tauri", "googlecode", "example", "yourcompany", "mycompany"].contains(c[1])
        return c.prefix(shared ? 3 : 2).joined(separator: ".")
    }
    /// 不是 App、是组件和命令行工具留下的
    static let notApps: Set<String> = ["com.apple", "com.gatheon", "org.swift", "com.plausiblelabs", "com.crashlytics", "org.sparkle-project", "io.sentry", "com.segment", "com.google", "com.microsoft", "com.adobe", "org.cocoapods", "org.python", "com.firebase"]
    static func names(in dir: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") } }

    /// 除了 App 本身，还可能是谁在用：输入法、插件、屏保、偏好面板、后台程序
    public static func pluginIDs(home: String = NSHomeDirectory()) -> Set<String> {
        var out = Set<String>()
        for root in ["", home] {
            for d in ["Input Methods", "Audio/Plug-Ins/CLAP", "Audio/Plug-Ins/MAS", "Application Support/Avid/Audio/Plug-Ins", "PreferencePanes", "Screen Savers", "QuickLook", "Services", "Internet Plug-Ins", "Audio/Plug-Ins/Components", "Audio/Plug-Ins/VST", "Audio/Plug-Ins/VST3", "Audio/Plug-Ins/HAL", "Extensions"] {
                let dir = root + "/Library/" + d
                for n in names(in: dir) { if let id = NSDictionary(contentsOfFile: dir + "/\(n)/Contents/Info.plist")?["CFBundleIdentifier"] as? String { out.insert(id) } }
            }
            for d in ["LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools"] {
                for n in names(in: root + "/Library/" + d) { out.insert(n.hasSuffix(".plist") ? String(n.dropLast(6)) : n) }
            }
        }
        // 系统扩展放在一层编号文件夹里，文件名就是标识
        for d in names(in: "/Library/SystemExtensions") { for n in names(in: "/Library/SystemExtensions/" + d) { out.insert((n as NSString).deletingPathExtension) } }
        return out
    }

    /// 设置里记着窗口、菜单栏图标的位置，才是有界面的 App；命令行工具也写设置，但没有这些
    static func looksLikeApp(_ plist: String) -> Bool {
        guard let d = NSDictionary(contentsOfFile: plist) as? [String: Any] else { return false }
        return d.keys.contains { k in ["NSWindow Frame", "NSStatusItem", "NSNav", "NSSplitView", "NSToolbar", "NSOSP", "SUEnable", "SUHas", "SULast"].contains { k.hasPrefix($0) } }
    }

    /// installed：这台 Mac 上所有 App、插件、后台程序的标识；knows：系统登记过、现在还在的 App
    public static func leftovers(installed: Set<String>, gone removed: Set<String> = [], home: String = NSHomeDirectory(), now: Date = Date(), knows: @Sendable (String) -> Bool = Space.systemKnows) -> [Item] {
        let lib = home + "/Library/"
        let places: [(dir: String, tail: String)] = [("Application Support", ""), ("Caches", ""), ("HTTPStorages", ""), ("HTTPStorages", ".binarycookies"), ("WebKit", ""), ("Logs", ""), ("Preferences", ".plist"), ("Saved Application State", ".savedState")]
        var byID: [String: [URL]] = [:], isApp = Set<String>()
        for p in places {
            for n in names(in: lib + p.dir) {
                guard n.hasSuffix(p.tail), !(p.tail.isEmpty && [".binarycookies", ".plist", ".savedState"].contains { n.hasSuffix($0) }) else { continue }
                let id = String(n.dropLast(p.tail.count)), full = lib + p.dir + "/" + n
                guard vendor(id) != nil, Installer.safeLeftover(full, home: home), isPlain(URL(fileURLWithPath: full), under: home) else { continue }
                byID[id, default: []].append(URL(fileURLWithPath: full))
                if p.tail == ".savedState" || p.tail == ".plist" && looksLikeApp(full) { isApp.insert(id) }
            }
        }
        let here = Set(installed.compactMap { vendor($0) ?? ($0.contains(".") ? $0.lowercased() : nil) })
        var groups: [String: [String]] = [:]
        for id in byID.keys { if let v = vendor(id), !notApps.contains(v.split(separator: ".").prefix(2).joined(separator: ".")) || v.split(separator: ".").count == 3 { groups[v, default: []].append(id) } }
        let found = byID, apps = isApp
        let gone = groups.filter { v, ids in !here.contains(v) && ids.contains(where: { isApp.contains($0) || removed.contains($0) }) && !ids.contains(where: knows) }.map { ($0.key, $0.value.sorted()) }
        return each(gone) { v, ids -> Item? in
            let urls = ids.flatMap { found[$0] ?? [] }.sorted { $0.path < $1.path }
            let m = urls.map(measure)
            guard let newest = m.map(\.newest).max(), now.timeIntervalSince(newest) > 30 * 86400 || ids.contains(where: removed.contains) else { return nil }
            // 名字取最短的那个：com.foo.Bar 和 com.foo.Bar.helper 里取前者
            let main = ids.filter { apps.contains($0) || removed.contains($0) }.min { ($0.count, $0) < ($1.count, $1) } ?? v
            return Item(id: "left:" + v, kind: .leftover, name: StartupStore.readable(main), urls: urls, bytes: m.reduce(0) { $0 + $1.bytes }, ids: ids)
        }.compactMap { $0 }.filter { $0.bytes >= minLeftover }.sorted { $0.bytes > $1.bytes }
    }
    /// 在废纸篓里的不算还装着
    @Sendable public static func systemKnows(_ id: String) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { !$0.path.contains("/.Trash/") && !$0.path.contains("/.Trashes/") } ?? false }

    /// 见过装在这台 Mac 上、现在不在了的：用户自己拖进废纸篓的。它们留下的文件不用再等 30 天才认得出来
    static let seenKey = "appsSeen"
    public static func removed(now ids: Set<String>, store: UserDefaults = .standard) -> Set<String> {
        let seen = Set(store.stringArray(forKey: seenKey) ?? [])
        if !ids.isSubset(of: seen) { store.set(seen.union(ids).sorted(), forKey: seenKey) }
        return seen.subtracting(ids)
    }

    // MARK: 放久了的安装包

    public static func installers(home: String = NSHomeDirectory(), now: Date = Date()) -> [Item] {
        // 后一个是访达给 iPhone 装系统时下载的安装包
        let l = ["Downloads", "Library/iTunes/iPhone Software Updates", "Library/iTunes/iPad Software Updates"].flatMap { d in
            (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: home + "/" + d), includingPropertiesForKeys: [.addedToDirectoryDateKey, .contentModificationDateKey, .isRegularFileKey], options: .skipsHiddenFiles)) ?? []
        }
        return l.compactMap { u -> Item? in
            guard ["dmg", "pkg", "xip", "ipsw"].contains(u.pathExtension.lowercased()), let v = try? u.resourceValues(forKeys: [.addedToDirectoryDateKey, .contentModificationDateKey, .isRegularFileKey]), v.isRegularFile == true,
                  let d = [v.addedToDirectoryDate, v.contentModificationDate].compactMap({ $0 }).max(), now.timeIntervalSince(d) > 7 * 86400 else { return nil }
            return Item(id: "file:" + u.path, kind: .installer, name: u.lastPathComponent, icon: u.path, urls: [u], bytes: measure(u).bytes)
        }.sorted { $0.bytes > $1.bytes }
    }

    // MARK: 清

    /// 现在开着的 App 和程序，清之前再看一遍
    public struct Running: Sendable {
        public var apps: Set<String>, names: Set<String>
        public init(apps: Set<String>, names: Set<String>) { self.apps = apps; self.names = names }
        public static func now() -> Running {
            let open = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
            let ps = Shell.run("/bin/ps", ["-axww", "-o", "command="], timeout: 10)?.stdout ?? ""
            return Running(apps: open.union(AppLoad.processes().map(\.app)), names: names(ps))
        }
        /// brew、pip、pod 是脚本，进程名是 bash、python、ruby，工具名在后面的参数里：每行前几段都看
        static func names(_ ps: String) -> Set<String> {
            var out = Set<String>()
            for l in ps.split(separator: "\n") {
                for w in l.split(separator: " ").prefix(6) {
                    let n = (String(w) as NSString).lastPathComponent
                    out.insert(n)
                    if n == "brew.rb" || n == "brew.sh" { out.insert("brew") }
                }
            }
            return out
        }
        public func blocks(_ i: Item) -> Bool { i.apps.contains(where: apps.contains) || i.busy.contains(where: names.contains) }
    }

    /// 缓存：清空文件夹里面，文件夹留着。返回真腾出来的
    public static func clear(_ i: Item, running: Running, home: String = NSHomeDirectory()) -> Int64 {
        guard i.kind == .cache || i.kind == .dev, !running.blocks(i) else { return 0 }
        var freed: Int64 = 0
        for u in i.urls where isPlain(u, under: home) {
            let before = measure(u).bytes
            for n in (try? fm.contentsOfDirectory(atPath: u.path)) ?? [] { try? fm.removeItem(at: u.appendingPathComponent(n)) }
            freed += max(0, before - measure(u).bytes)
        }
        return freed
    }

    /// 安装包：进废纸篓
    public static func trash(_ i: Item) -> Bool { i.kind == .installer && i.urls.allSatisfy { (try? fm.trashItem(at: $0, resultingItemURL: nil)) != nil } }
}

extension Installer {
    /// 删掉的 App 留下的：移进备份，3 天内能放回，和卸载走同一套记录和还原
    public func clearLeftover(_ i: Space.Item, initiator: Initiator = .manual, knows: (String) -> Bool = Space.systemKnows) throws -> Record {
        guard i.kind == .leftover, let first = i.urls.first else { throw InstallError.shell("—") }
        // 列出来以后又装回来、打开了的，不动
        if i.ids.contains(where: { knows($0) || Installer.isRunning($0) }) { throw InstallError.appRunning }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let box = backupDir.appendingPathComponent("\(i.name.replacingOccurrences(of: "/", with: "-")) \(L10n.t("卸载", "uninstalled")) \(stamp) \(UUID().uuidString.prefix(4))")
        try fm.createDirectory(at: box, withIntermediateDirectories: true)
        // 先写清单再挪：挪到一半断了也知道该放回哪
        var manifest: [String: String] = [:]
        for (n, u) in i.urls.enumerated() { manifest["\(n)-\(u.lastPathComponent)"] = u.path }
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted]).write(to: box.appendingPathComponent("manifest.json"))
        fm.createFile(atPath: box.appendingPathComponent(Installer.keepMark).path, contents: nil)
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: box.path)
        let app = InstalledApp(path: first.path, name: i.name, bundleID: "", version: "—", build: "", minimumSystem: nil, hints: .init())
        var rec = Record(app: app, to: "—", initiator: initiator, source: nil)
        rec.kind = .uninstall; rec.leftover = true
        rec.backupPath = box.path; rec.dataSnapshotBytes = i.bytes
        rec.keptUntil = Date().addingTimeInterval(Installer.keepDays * 86400)
        // 挪成一个就先记下，中途退出也能从记录里放回
        var moved = 0, bytes: Int64 = 0
        for (n, p) in manifest.sorted(by: { $0.key < $1.key }) where Installer.safeLeftover(p, home: fm.homeDirectoryForCurrentUser.path) {
            let to = box.appendingPathComponent(n)
            guard (try? fm.moveItem(atPath: p, toPath: to.path)) != nil else { continue }
            moved += 1; bytes += Space.measure(to).bytes
            if moved == 1 { records.upsert(rec) }
        }
        guard moved > 0 else { try? fm.removeItem(at: box); throw InstallError.permissionDenied(first.path) }
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: box.path)
        rec.dataSnapshotBytes = bytes
        rec.note = L10n.t("移走 \(moved) 项，共 \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))", "Moved \(moved) items, \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
        records.upsert(rec)
        return rec
    }
}
