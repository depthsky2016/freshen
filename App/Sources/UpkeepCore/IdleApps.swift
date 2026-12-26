import AppKit
import IOKit.pwr_mgt

// 「一键加速」替用户勾上哪些（第三十六轮）：开着、屏幕上没有窗口、一个多小时没碰过的。
// 宁可少勾：关了会漏消息、断服务、停播放的都不勾，用户自己点了才算。
public enum IdleApps {
    public struct Open: Sendable {
        public var path: String, id: String, category: String
        /// 正在最前面，或者有窗口露在屏幕上
        public var visible: Bool
        /// 正拦着电脑不让睡：在播放、下载、导出
        public var awake: Bool
        /// 上次打开或切到它，和它这次启动，取晚的
        public var used: Date?
        public init(path: String, id: String, category: String = "", visible: Bool = false, awake: Bool = false, used: Date? = nil) {
            self.path = path; self.id = id; self.category = category; self.visible = visible; self.awake = awake; self.used = used
        }
    }
    /// 没有窗口也在替人干活的：聊天和邮件要收消息，虚拟机和容器里跑着服务，播放器在放歌
    static let working = ["com.docker.", "dev.orbstack", "dev.kdrag0n.", "com.utmapp.", "com.parallels.", "com.vmware.", "org.virtualbox.", "com.apple.mail", "com.apple.mobilesms", "com.apple.ical", "com.apple.iphonesimulator", "com.apple.music", "com.apple.podcasts",
        "com.tencent.xin", "com.tencent.qq", "com.tencent.wework", "com.tencent.meeting", "com.alibaba.dingtalk", "com.electron.lark", "com.bytedance.", "com.tinyspeck.", "com.hnc.discord", "net.whatsapp.", "ru.keepcoder.telegram", "org.telegram.", "com.microsoft.teams", "com.microsoft.outlook", "com.readdle.", "us.zoom.", "jp.naver.line", "org.whispersystems.",
        "com.spotify.", "com.netease.163music", "com.obsproject.", "org.videolan.", "com.transmissionbt", "org.m0k.transmission", "com.charliemonroe.", "com.colliderli.iina", "com.ollama", "ai.elementlabs.lmstudio", "com.electron.ollama"]
    static let categories = ["social-networking", "music", "video", "entertainment"]

    public static func idle(_ a: Open, now: Date = Date()) -> Bool {
        guard let u = a.used, now.timeIntervalSince(u) > 3600 else { return false }
        return canYield(a)
    }
    /// 看不见、也没在替用户干活的。正忙着的可以让路，闲着的可以退出
    public static func canYield(_ a: Open) -> Bool {
        guard !a.visible, !a.awake else { return false }
        let id = a.id.lowercased()
        guard !id.isEmpty, !working.contains(where: { id.hasPrefix($0) }), !categories.contains(where: { a.category.hasSuffix("app-category." + $0) }) else { return false }
        return StartupStore.caution(bundleID: a.id, path: a.path) == nil
    }

    /// 正拦着电脑不让睡的进程
    static func held() -> Set<Int32> {
        var raw: Unmanaged<CFDictionary>?
        IOPMCopyAssertionsByProcess(&raw)
        return Set(((raw?.takeRetainedValue() as? [NSNumber: Any]) ?? [:]).keys.map(\.int32Value))
    }

    /// 现在开着、在程序坞里的
    @MainActor public static func open() -> [(pid: Int32, path: String, id: String, launched: Date?, active: Bool)] {
        NSWorkspace.shared.runningApplications.compactMap { a in
            guard a.activationPolicy == .regular, !a.isTerminated, let p = a.bundleURL?.path, !p.hasPrefix("/System/"), p != Bundle.main.bundlePath else { return nil }
            return (a.processIdentifier, p, a.bundleIdentifier ?? "", a.launchDate, a.isActive)
        }
    }
    public static func look(_ l: [(pid: Int32, path: String, id: String, launched: Date?, active: Bool)]) -> (idle: Set<String>, hidden: Set<String>) {
        let shown = Set(((CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []).compactMap { w -> Int32? in
            guard (w[kCGWindowLayer as String] as? Int) == 0 else { return nil }
            return w[kCGWindowOwnerPID as String] as? Int32
        })
        let awake = held()
        var idles = Set<String>(), hidden = Set<String>()
        for a in l {
            let u = URL(fileURLWithPath: a.path), last = AppFootprint.lastUsed(u)
            let o = Open(path: a.path, id: a.id, category: Bundle(url: u)?.infoDictionary?["LSApplicationCategoryType"] as? String ?? "",
                         visible: a.active || shown.contains(a.pid), awake: awake.contains(a.pid), used: [last, a.launched].compactMap { $0 }.max())
            if canYield(o) { hidden.insert(a.path) }
            if idle(o) { idles.insert(a.path) }
        }
        return (idles, hidden)
    }
}
