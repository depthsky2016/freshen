import AppKit
import os
import UpkeepCore

/// 「这个 App 本机装没装」的缓存（2026-12-11 常新卡顿）。
/// 严选页每次重画都要问 200 多个 App 装没装，原来每次都同步调 LaunchServices（urlForApplication）和查文件，
/// 检查、下载时界面每秒重画几十次，主线程大半时间耗在这上面。现在同一个问题只问一次，
/// 本机装卸有可能变了的时候（检查完、装完、卸完、切回常新）整个清掉重问。
final class InstalledLookup: @unchecked Sendable {
    static let shared = InstalledLookup()
    private let lock = NSLock()
    private var byID: [String: URL?] = [:]
    private var byPath: [String: Bool] = [:]

    func url(bundleID id: String) -> URL? {
        lock.lock()
        if let hit = byID[id] { lock.unlock(); return hit }
        lock.unlock()
        let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        lock.lock(); byID[id] = .some(u); lock.unlock()
        return u
    }

    func exists(_ path: String) -> Bool {
        lock.lock()
        if let hit = byPath[path] { lock.unlock(); return hit }
        lock.unlock()
        let e = FileManager.default.fileExists(atPath: path)
        lock.lock(); byPath[path] = e; lock.unlock()
        return e
    }

    func reset() {
        lock.lock(); byID.removeAll(keepingCapacity: true); byPath.removeAll(keepingCapacity: true); lock.unlock()
    }
}

/// 读过的图片留在内存里：严选卡片的图标原来每次重画都从磁盘读一遍 PNG。只记读到的，没读到的下次再试（图标可能刚下载好）。
enum MemImage {
    private static let cache = NSCache<NSString, NSImage>()
    static func load(_ url: URL) -> NSImage? {
        let k = url.path as NSString
        if let hit = cache.object(forKey: k) { return hit }
        guard let img = NSImage(contentsOf: url) else { return nil }
        cache.setObject(img, forKey: k)
        return img
    }
}

/// 出图用的环境开关，启动时读一次。ProcessInfo.environment 每读一次都把全部环境变量重建成字典，
/// 原来在「装没装」里每个 App 每次重画都读，是 12-11 卡顿里最大的一块。
enum Env {
    private static let all = ProcessInfo.processInfo.environment
    static let snapshot = all["UPKEEP_SNAPSHOT"] != nil || CommandLine.arguments.contains("--snapshot-selftest")
    static let snapshotFresh = all["UPKEEP_SNAPSHOT_FRESH"] != nil
    static let familyPreview = all["UPKEEP_FAMILY_PREVIEW"] != nil
    /// 出图核对「还没授权常新」的权限页
    static let snapshotNoAccess = all["UPKEEP_SNAPSHOT_NOACCESS"] != nil
    /// 出图核对权限页的筛选和勾选：筛哪一项、勾前几行
    static let snapshotPermFilter = all["UPKEEP_SNAPSHOT_PERM_FILTER"]
    static let snapshotPermPick = Int(all["UPKEEP_SNAPSHOT_PERM_PICK"] ?? "")
    /// 出图核对总览里取消勾选后的样子（取消最后几个）、点了「去允许」之后等开关的样子
    static let snapshotPermSkip = Int(all["UPKEEP_SNAPSHOT_PERM_SKIP"] ?? "")
    static let snapshotGranting = all["UPKEEP_SNAPSHOT_GRANTING"] != nil
    /// 出图核对两种系统上的授权引导：review（27.3 起）、toggle（更早）；不设就跟本机系统
    static let snapshotGrantFlow = all["UPKEEP_SNAPSHOT_GRANT_FLOW"]
    /// 出图核对权限页的整张表（不设就是总览）、简介小窗里的权限一行（挑一个有权限的 App）
    static let snapshotPermTable = all["UPKEEP_SNAPSHOT_PERM_TABLE"] != nil
    /// 出图核对启动页：装作没有完全磁盘访问、把很久没打开的凑几个出来、脚本那栏展开、确认框里的字打印出来
    static let snapshotStartupNoList = all["UPKEEP_SNAPSHOT_STARTUP_NOLIST"] != nil
    static let snapshotStartupFake = all["UPKEEP_SNAPSHOT_STARTUP_FAKE"] != nil
    static let snapshotStartupOpen = all["UPKEEP_SNAPSHOT_STARTUP_OPEN"] != nil
    /// 出图核对别的机型长什么样（填机型代号，如 Mac16,10）
    static let sceneModel = all["UPKEEP_SNAPSHOT_MODEL"]
    /// 出图时换一张壁纸看底色
    static let sceneWall = all["UPKEEP_SNAPSHOT_WALL"]
    /// 出图核对模块页里展开的那一组：major、site、failed、timed、cap-control……
    static let snapshotOpen = all["UPKEEP_SNAPSHOT_OPEN"]
    static let snapshotPermInspector = all["UPKEEP_SNAPSHOT_PERM_INSPECTOR"] != nil
}

/// 卡顿看门狗（2026-12-11 作者「常新太卡了」，之前数据里看不到卡不卡）：
/// 后台线程每 0.1 秒往主线程丢一个空活，主线程超过 0.5 秒才接到就记一次 ui_hang（时长分桶、当时在检查 / 在装没有）。
/// 一次打开最多记 20 次，只发布构建发（DEBUG 不装 sink）。
final class HangWatch: @unchecked Sendable {
    static let shared = HangWatch()
    static let log = Logger(subsystem: "dev.local.freshen", category: "hang")
    private var started = false
    private var sent = 0

    /// 启动就开（applicationDidFinishLaunching），第一次铺窗口也算进去
    @MainActor func start() {
        guard !started, !Env.snapshot else { return }
        started = true
        let t = Thread {
            var wasSeen = false
            while true {
                // 前 0.1 秒内主线程本来就会接到，接到后再等 0.1 秒发下一个；卡顿时长以「丢出去到接到」计
                let t0 = Date()
                let sem = DispatchSemaphore(value: 0)
                var state = (false, false)
                var seen = false
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        state = Model.current.map { ($0.checking, $0.installingAll || $0.anyWorking) } ?? (false, false)
                        seen = !NSApp.isHidden && NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) }
                    }
                    sem.signal()
                }
                sem.wait()
                let dt = Date().timeIntervalSince(t0)
                // 超过 0.1 秒的都写系统日志，给 scripts/perf_check.sh 读（只有毫秒数，不带任何内容）
                if dt >= 0.1 { HangWatch.log.notice("stall \(Int(dt * 1000), privacy: .public) ms\(seen ? "" : " hidden", privacy: .public)") }
                // 只上报用户看得见的卡顿：窗口隐藏或被完全挡住时系统会让 App 小睡（App Nap），主线程排队本来就慢，
                // 12-11 本机一个 open -g 拉起、从没显示过的进程 20 分钟里报了 15 次 1～4 秒，全是这个
                let counts = seen && wasSeen
                wasSeen = seen
                if counts, dt >= 0.5, self.sent < 20 {
                    self.sent += 1
                    Telemetry.shared.track(.uiHang(seconds: dt, checking: state.0, installing: state.1))
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        t.name = "freshen.hangwatch"
        t.qualityOfService = QualityOfService.utility
        t.start()
    }
}
