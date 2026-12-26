import AppKit
import IOKit.pwr_mgt

// 顺手减负（第三十八轮，12-26 作者「有哪些是能够帮用户确实能够减轻 Mac 的负担？」）。
// 只收真有东西在占着的：装完没推出的安装盘、一直不让 Mac 睡的 App、要边翻译边跑的 Intel 版 App。没有就不出现。
public enum Chores {
    public struct Disk: Hashable, Sendable {
        public let name: String, mount: String, dev: String
        public init(name: String, mount: String, dev: String) { self.name = name; self.mount = mount; self.dev = dev }
    }
    public struct Awake: Hashable, Sendable {
        public let app: String, since: Date
        public init(app: String, since: Date) { self.app = app; self.since = since }
        public func hours(_ now: Date = Date()) -> Int { Int(now.timeIntervalSince(since) / 3600) }
    }

    // MARK: 没推出的安装盘

    /// `hdiutil info -plist` 里，用户自己双击打开、只读、盘里放着 App 或安装包的。系统和模拟器挂的盘不在 /Volumes，不会算进来
    public static func disks(info: Data, contents: (String) -> [String]) -> [Disk] {
        guard let p = try? PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any], let images = p["images"] as? [[String: Any]] else { return [] }
        return images.compactMap { i in
            guard let file = i["image-path"] as? String, file.lowercased().hasSuffix(".dmg"), !file.hasPrefix("/System/"), i["writeable"] as? Bool != true,
                  let parts = i["system-entities"] as? [[String: Any]], let dev = parts.first?["dev-entry"] as? String,
                  let mount = parts.compactMap({ $0["mount-point"] as? String }).first(where: { $0.hasPrefix("/Volumes/") }),
                  contents(mount).contains(where: { ["app", "pkg", "mpkg"].contains(($0 as NSString).pathExtension.lowercased()) }) else { return nil }
            return Disk(name: (mount as NSString).lastPathComponent, mount: mount, dev: dev)
        }
    }
    public static func disks() -> [Disk] {
        guard let r = Shell.run("/usr/bin/hdiutil", ["info", "-plist"], timeout: 15), r.status == 0 else { return [] }
        return disks(info: Data(r.stdout.utf8)) { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
    }
    /// 不强推：里面的 App 正开着，系统会拒绝，那就留着
    public static func eject(_ d: Disk) -> Bool { Shell.run("/usr/bin/hdiutil", ["detach", d.dev], timeout: 60)?.status == 0 }

    // MARK: 谁不让 Mac 睡

    /// 专门用来不让睡的工具，是用户自己要的
    static let onPurpose = ["amphetamine", "caffein", "keepingyouawake", "lungo", "theine", "jolt", "sleepless", "coca"]
    /// held：每个进程从什么时候起拦着。同一个 App 取最早的，满两小时才提
    public static func awake(_ held: [(app: String, id: String, since: Date)], now: Date = Date()) -> [Awake] {
        var first: [String: Date] = [:]
        for h in held where !h.app.hasPrefix("/System/") && !onPurpose.contains(where: { h.id.lowercased().contains($0) }) { first[h.app] = min(first[h.app] ?? h.since, h.since) }
        return first.filter { now.timeIntervalSince($0.value) >= 7200 }.map { Awake(app: $0.key, since: $0.value) }.sorted { $0.since < $1.since }
    }
    public static func awake() -> [Awake] {
        var raw: Unmanaged<CFDictionary>?
        IOPMCopyAssertionsByProcess(&raw)
        var held: [(app: String, id: String, since: Date)] = []
        for (pid, l) in (raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]]) ?? [:] {
            guard let app = AppLoad.app(of: pid.int32Value) else { continue }
            for a in l where a["AssertionTrueType"] as? String == "PreventUserIdleSystemSleep" {
                if let t = a["AssertStartWhen"] as? Date { held.append((app, Bundle(path: app)?.bundleIdentifier ?? "", t)) }
            }
        }
        return awake(held)
    }

    // MARK: Intel 版

    /// Apple 芯片的 Mac 上，只有 Intel 代码、近 90 天还在用的。久没用的不催，它们在「卸载 App」里
    /// 苹果的说明：macOS 28 起 Rosetta 只留给一部分老游戏（support.apple.com/102527，12-26 查）
    public static func intel(_ apps: [InstalledApp], now: Date = Date()) -> [InstalledApp] {
        guard ElectronSource.isArm else { return [] }
        return apps.filter { a in
            guard !a.hints.isApple, !a.path.hasPrefix("/System/"), let b = Bundle(path: a.path), onlyIntel(b.executableArchitectures?.map(\.intValue) ?? []) else { return false }
            return AppFootprint.lastUsed(a.url).map { now.timeIntervalSince($0) < 90 * 86400 } ?? false
        }
    }
    static func onlyIntel(_ a: [Int]) -> Bool { a.contains(NSBundleExecutableArchitectureX86_64) && !a.contains(NSBundleExecutableArchitectureARM64) }
}

/// 「没在用的自动退出」：默认关。比一键加速更谨慎，因为没人在旁边看着
public enum AutoQuit {
    public static let hours = 3.0
    static let key = "autoQuitIdle", logKey = "autoQuitLast"
    public static var on: Bool { get { UserDefaults.standard.bool(forKey: key) } set { UserDefaults.standard.set(newValue, forKey: key) } }
    public struct Last: Codable, Equatable, Sendable {
        public var names: [String], at: Date
        public init(names: [String], at: Date) { self.names = names; self.at = at }
    }
    public static var last: Last? {
        get { UserDefaults.standard.data(forKey: logKey).flatMap { try? JSONDecoder().decode(Last.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: logKey) }
    }
    /// 一个窗口都没有（收起来的、在别的桌面上的也算有）、三小时没碰过、没在忙，也不是聊天播放这类
    public static func ready(_ a: IdleApps.Open, windows: Bool, cores: Double, now: Date = Date()) -> Bool {
        guard !windows, cores < 0.05, let u = a.used, now.timeIntervalSince(u) >= hours * 3600 else { return false }
        return IdleApps.canYield(a)
    }
    /// touched：常新亲眼看到它上次在最前面是什么时候。常新没看着的那段时间说不准，从开始看的那一刻算起
    public static func look(_ l: [(pid: Int32, path: String, id: String, launched: Date?, active: Bool)], touched: [String: Date], since: Date) async -> Set<Int32> {
        guard Date().timeIntervalSince(since) >= hours * 3600 else { return [] }
        let all = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var windowed = Set<Int32>()
        for w in all where (w[kCGWindowLayer as String] as? Int) == 0 {
            // 每个 App 都有几条菜单栏大小的，不是窗口
            if let p = w[kCGWindowOwnerPID as String] as? Int32, let b = w[kCGWindowBounds as String] as? [String: Double], (b["Width"] ?? 0) >= 160, (b["Height"] ?? 0) >= 100 { windowed.insert(p) }
        }
        let still = l.filter { !$0.active && !windowed.contains($0.pid) }
        guard !still.isEmpty else { return [] }
        let load = Dictionary(await AppLoad.sample(seconds: 3).loads.map { ($0.app, $0.cores) }, uniquingKeysWith: +)
        let awake = IdleApps.held()
        return Set(still.filter { a in
            let u = URL(fileURLWithPath: a.path)
            let o = IdleApps.Open(path: a.path, id: a.id, category: Bundle(url: u)?.infoDictionary?["LSApplicationCategoryType"] as? String ?? "", awake: awake.contains(a.pid),
                                  used: [AppFootprint.lastUsed(u), a.launched, touched[a.path], since].compactMap { $0 }.max())
            return ready(o, windows: false, cores: load[a.path] ?? 0)
        }.map(\.pid))
    }
}
