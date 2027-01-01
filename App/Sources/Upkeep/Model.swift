import SwiftUI
import AppKit
import UpkeepCore

/// 单个 App 在界面上的进行状态。
enum RowState: Equatable {
    case idle
    case working(Installer.Stage, Double)
    case waitingForQuit
    case done(String)
    case failed(String)
}

typealias Update = (result: CheckResult, info: UpdateInfo, verdict: Verdict)

@MainActor
final class Model: ObservableObject {
    @Published var openedToUpdate: Set<String> = []
    @Published var results: [CheckResult] = [] { didSet { reindex() } }
    /// 库里列出的 App（Apple 自带的不列），按给人看的名字排好。results 一变就重排一次存着：
    /// 原来是算出来的属性，排序时每比较一次都把全部 App 扫一遍找同名的，650 个 App 排一次 100 多毫秒，
    /// 「我的 App」一次重画排 3 遍、卸载页 5 遍，切标签卡的就是它（12-24）。
    private(set) var libraryApps: [CheckResult] = []
    /// 同一个文件名有几份（装在不同位置的同名 App 要带上文件夹）
    private var nameCounts: [String: Int] = [:]
    private func reindex() {
        var n: [String: Int] = [:]
        for r in results { n[r.app.name, default: 0] += 1 }
        nameCounts = n
        libraryApps = results.filter { $0.status != .system }.map { ($0, displayName($0.app)) }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }.map(\.0)
        if iconsWanted { IconCache.shared.prewarm(results.map(\.app.path)) }
        queueSave()
        Reminders.touch(self)
    }
    /// 主窗口开过才预热图标：开机拉起只待在菜单栏的，不为几百个图标占内存
    private var iconsWanted = false
    func wantIcons() {
        guard !iconsWanted else { return }
        iconsWanted = true
        IconCache.shared.prewarm(results.map(\.app.path))
    }
    func hasNamesake(_ app: InstalledApp) -> Bool { (nameCounts[app.name] ?? 0) > 1 }
    /// 第一屏的内容是上次检查留下的（打开时直接摆出来，后台再对照现状）
    private(set) var restoredFromCache = false
    private var openHandled = false
    private var openTask: Task<Void, Never>?
    private var checkGeneration = 0
    /// 落盘用的时间：只有一轮像样的整轮检查才往前挪（断网、被打断的那一轮不算，见 check 末尾）
    private var cacheDate: Date?
    private var cacheOK = false
    private var saveQueued = false
    @Published var checking = false
    /// 检查进度和「边查边亮」拆到单独的 CheckTick（12-11 卡顿）：原来挂在 Model 上，每跳一次整个窗口都要重新比对，
    /// 现在只有显示进度的地方（开场动画、扫描中那一行）订阅它。这里留读写入口，旧代码不用改。
    var progress: (done: Int, total: Int) { get { CheckTick.shared.progress } set { CheckTick.shared.progress = newValue } }
    @Published var lastChecked: Date?
    @Published var rowStates: [String: RowState] = [:]
    /// 没装上的属于哪一类（决定「仍然更新…」还是「再试一次」）
    @Published var failKinds: [String: FailKind] = [:]
    /// 常新有意拦下的（遥测记 blocked 的那几类）：更新页放进「要你决定」，不算「没装上」
    @Published var safetyStops: Set<String> = []
    @Published var installingAll = false
    @Published var records: [Record] = []
    @Published var selectedRecord: UUID?
    @Published var backupBytes: Int64 = 0
    @Published var notice: String? { didSet { noticeToUpdates = false } }
    /// 这条提示带「去看看」按钮，点了跳到「更新」页（不靠比对文字，换语言也对）
    @Published var noticeToUpdates = false
    /// 用户在清单里取消勾选的（本次运行内记住）
    @Published var deselected: Set<String> = []
    /// 批量更新进度
    @Published var batch: (total: Int, done: Int)?
    @Published var stopRequested = false
    /// 一批装完后的结果卡
    @Published var lastRun: RunSummary?
    /// 这一次「全部更新」里有哪几个，菜单栏面板照着画图标、打勾
    @Published var batchIDs: [String] = []
    @Published var expandedRecord: UUID?
    @Published var settingsTab: SettingsTab = .general
    /// 卸载确认框（有值就弹）
    @Published var uninstallPlan: UninstallPlan?
    /// 一次卸载多个的确认框（12-05 作者「卸载能不能支持多选」）
    @Published var uninstallBatch: UninstallBatch?
    /// 正在算要移走哪些；人走开了就作废
    var uninstallAsk: Task<Void, Never>?
    /// 多个一起卸载时的进度
    @Published var uninstalling: (done: Int, total: Int)?
    /// 卸载页用：每个 App 占多大、上次打开（路径为键）
    @Published var footprints: [String: AppFootprint] = [:]
    // 权限（第十九轮）
    enum PermissionAccess { case unknown, needsAccess, ready, unavailable }
    @Published var permissionAccess: PermissionAccess = .unknown
    @Published var permissions = PermissionOverview()
    /// App 路径 → 上次打开时间（只取时间，不算大小，几百个 App 一两秒）
    @Published var lastOpened: [String: Date] = [:]
    /// 现在正在运行的 App（路径）
    @Published var runningApps: Set<String> = []
    /// 这次打开窗口期间刚收回的（App 路径 → 哪几项），行里原地写「已收回」
    @Published var revoked: [String: Set<Capability>] = [:]
    /// 等用户点头的一次收回（确认框挂在主窗口上，权限页和 App 简介共用）
    @Published var revokeAsk: RevokeAsk?
    /// 点了「去允许」、正在等用户在系统设置里打开开关（期间系统设置旁边有个小窗，见 GrantHelper）
    @Published var granting = Env.snapshotGranting
    /// 收回过的记录（最新在前），「更新」页底部和全部记录里用
    @Published var revokes: [RevokeEntry] = []
    // 启动（第二十二轮）
    @Published var startup = StartupOverview()
    @Published var startupLoaded = false
    /// 启动项的主人（App 路径）→ 上次打开时间。和权限页的分开存：两页各读各的 App
    @Published var startupOpened: [String: Date] = [:]
    /// 关过、开回过、清掉过的记录（最新在前）
    @Published var startupLog: [StartupEntry] = []
    /// 关过之后又自己开了的标签
    @Published var startupBack: Set<String> = []
    @Published var startupAsk: StartupAsk?
    @Published var startupResult: StartupResult?
    /// 正在一次关掉时，已经关好的几个（图标先消失）
    @Published var startupGone: Set<String> = []
    @Published var startupBusy = false
    /// 用户点过的放在哪边：true 是关掉。启动页和「这台 Mac」页共用
    @Published var startupChosen: [String: Bool] = [:]
    /// 「这台 Mac」页：正在焕新、刚焕新完的结果（看过离开就清）
    @Published var freshBusy = false
    @Published var freshRun: FreshRun?
    var loadingStartup = false, startupReported = false, startupStale = false
    private var reportedAccess: PermissionAccess?
    private var loadingPermissions = false, permissionFor: Set<String> = []
    private(set) var measuring = false
    /// 权限页里用户去掉勾的 App：这次打开期间不再替他勾回来
    var capsKept: Set<String> = []
    private var measureStale = false, permissionStale = false
    /// 开场动画（第一次打开放一次，帮助菜单里能再看）
    @Published var showIntro = false
    /// 这一次打开是不是头一回（开场放过的那次）：标题说清要做什么，开机照看等焕新做完再问
    @Published var firstVisit = false
    /// 正在放的是帮助菜单里的重看，不算第一次
    var replaying = false
    /// 这一轮没连上网：查不出有没有新版本，不能说「都装好了」
    @Published private(set) var offline = false
    /// 菜单栏、通知要求主窗口跳到某一页
    @Published var goToPage: HomePage?
    /// 「这台 Mac」点开的是哪一张大卡；nil 是四张都在的首页
    @Published var macPart: HomePage?
    /// 查的过程中逐个出来的结果：路径 → 有没有新版本（开场动画用）
    var live: [String: Bool] { get { CheckTick.shared.live } set { CheckTick.shared.live = newValue } }
    private var brew: HomebrewCatalog?

    struct RunSummary { var installed = 0; var waiting = 0; var failed = 0; var already = 0 }

    let checker = Checker()
    let installer = Installer.shared
    let settings = Settings.shared
    private var timer: Timer?
    private var idleTimer: Timer?
    private var storeLooking = false
    /// 离屏出图时关掉自动安装
    var allowAuto = true

    /// 只发动作、不读状态的视图（严选页、获取按钮、横幅）用它拿 Model，不订阅：
    /// 原来它们用 @EnvironmentObject，检查结果落地、进度跳一下，严选页几百个卡片和按钮全跟着重算（12-11 卡顿）
    private(set) static weak var current: Model?

    init() {
        LaunchClock.mark("model_begin")
        defer { Model.current = self; LaunchClock.mark("model_ready") }
        // 上次是自己更新后重新打开的：告诉用户一声
        if let from = LaunchKind.selfUpdatedFrom {
            UserDefaults.standard.removeObject(forKey: Model.justUpdatedKey)
            let now = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            if !now.isEmpty, now != from { notice = L10n.t("常新已自动更新到 \(now)。", "Freshen updated itself to \(now).") }
        }
        installer.privilegedRunner = { ops in PasswordFree.run(ops) }
        installer.passwordRunner = { ops in PasswordFree.password(ops) }
        checker.useStaleCatalog = true
        if !Env.snapshot, !Env.bench { installer.restorePending() }
        // 上次检查的结果先摆出来（见 CheckCache）。出图自检不用，它每次都现查
        if !Env.snapshot, let snap = CheckCache.load() {
            // 常新关着时本机的规则可能变了（upk / AI 加的忽略、下载后发现和本机同版的），不联网过一遍
            results = checker.relocal(snap.results)
            reindex()   // 构造时赋值不触发 didSet
            lastChecked = snap.date
            cacheDate = snap.date
            staleRules = snap.by != CheckCache.build
            cacheOK = true
            restoredFromCache = true
            HangWatch.log.notice("mark cache_shown \(snap.results.count, privacy: .public)")
            let pending = installer.pendingIDs
            for x in snap.results where pending.contains(x.app.bundleID) { rowStates[x.id] = .waitingForQuit }
        }
        installer.onPendingFinished = { [weak self] app, result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let v):
                    self.rowStates[app.id] = .done(L10n.t("已更新到 \(v)", "Updated to \(v)"))
                    IconCache.shared.forget(app.path)   // 等它退出才真正换上，新图标这时才有
                case .failure(let e): self.setFailed(app.id, e)
                }
                self.reloadRecords()
            }
        }
        NotificationCenter.default.addObserver(forName: RecordStore.didChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reloadRecords() }
        }
        // upk / AI 写了记录也刷新
        DistributedNotificationCenter.default().addObserver(forName: RecordStore.didChangeDistributed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reloadRecords() }
        }
        NotificationCenter.default.addObserver(forName: PasswordFree.didAsk, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard PasswordFree.waitingApproval else { return }
                self?.notice = L10n.t("在打开的系统设置里，把「常新」的开关打开，这次更新会接着装。", "In System Settings, switch on Freshen. This update continues right after.")
            }
        }
        // 从 App Store 回来时看一眼：装好了的从「App Store 的更新」里拿掉
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // 切回常新时，用户可能在别处装了或删了 App：装没装的重问一遍
                // 都在后台看，真有变化才动界面：原来不管变没变都当场重问、整张表重写一遍，窗口就停一下（12-31）
                LoginState.shared.refresh()
                self?.refreshAppStore()
                if await InstalledLookup.shared.recheck() { AppJobs.shared.objectWillChange.send() }
            }
        }
        reloadRecords()
        // 清过期备份要逐个量目录大小，放后台做，不压着启动（12-11 卡顿体检里启动时主线程有 3% 耗在这）
        let inst = installer
        if !Env.bench { Task.detached(priority: .utility) { inst.pruneBackups() } }
        // 开着的时候每 6 小时查一次
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check(trigger: "timer") }
        }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.quitUnused() }
        }
    }

    // MARK: 分组

    var allUpdates: [Update] {
        results.compactMap { r in
            if case .updateAvailable(let i) = r.status { return (r, i, Verdict.of(r.app, i)) }
            return nil
        }
    }
    /// 还没装、也不在装的
    func open(_ u: Update) -> Bool {
        switch rowStates[u.result.id] { case .done, .waitingForQuit, .failed: return false; default: return true }
    }
    /// 菜单栏、「更新」标签、更新页标题下、提醒里都是这一个数：点一下就能装好的。
    /// 原来把归 App Store 的、刚发布还在等的都算进来，点完全部更新还剩一大截，永远清不了零（12-24 作者「没有畅快感」）
    var pendingCount: Int { safeUpdates.count }
    /// 菜单栏现在是哪个样子。常新换自己时不在那一批里（batch 已清），也算正在装
    var menuPhase: MenuGlance.Phase {
        let me = results.first { $0.app.bundleID == Bundle.main.bundleIdentifier }
        var selfWorking = false
        if let me, case .working = rowStates[me.id] { selfWorking = true }
        return MenuGlance.phase(installing: installingAll || selfWorking, pending: pendingCount, batch: batchIDs.count, hasResult: lastRun != nil)
    }
    var safeUpdates: [Update] { allUpdates.filter { $0.verdict.kind == .safe && open($0) } }
    /// 「可以更新」清单：还没处理的、正在装的、刚装好的（装好的留在原处打勾，直到下次检查）
    var listRows: [Update] {
        allUpdates.filter { u in
            guard u.verdict.kind == .safe else { return false }
            switch rowStates[u.result.id] { case .failed, .waitingForQuit: return false; default: return true }
        }.sorted { $0.result.app.title.localizedCaseInsensitiveCompare($1.result.app.title) == .orderedAscending }
    }
    func isSelected(_ u: Update) -> Bool { !deselected.contains(u.result.id) }
    var selectedUpdates: [Update] { safeUpdates.filter(isSelected) }
    func toggle(_ u: Update) {
        if deselected.contains(u.result.id) { deselected.remove(u.result.id) } else { deselected.insert(u.result.id) }
        Telemetry.shared.track(.ui(.toggle_select))
    }
    func selectAll(_ on: Bool) {
        deselected = on ? [] : Set(safeUpdates.map(\.result.id))
        Telemetry.shared.track(.ui(on ? .select_all : .select_none))
    }
    /// 「运行」那一页最近看到的、正在看、正在请它们退出、退出的结果
    @Published var speed: SpeedReport?
    @Published var speedLooking = false
    @Published var speedQuitting = false
    /// 这一次一键加速：正在做和做完的样子都从这里读
    @Published var boost: BoostRun?
    /// 开着没在用的，一键加速替他勾上
    @Published var speedIdle: Set<String> = []
    @Published var chores = ChoreList()
    @Published var finds = Finds.Report()
    @Published var findsBusy = false
    @Published var findsAsk: FindsAsk?
    @Published var autoQuit = AutoQuit.on
    /// 自动退出用：从什么时候开始看着，看到谁在最前面
    var watchSince = Date(), touched: [String: Date] = [:]
    /// 看不见却忙着的，加速时请它们让路
    @Published var speedBusy: Set<String> = []
    /// 正让着路的，切过去就恢复
    @Published var aside: Set<String> = []
    /// 腾空间：找到的、用户不想清的、正在清
    @Published var spaceItems: [Space.Item] = []
    /// 系统插件：nil 是还没看过
    @Published var addons: Addons.Overview?
    @Published var browsers: [BrowserAddons] = []
    /// 替他勾上、他又去掉的；说不准是谁的里他自己勾的
    @Published var addonsKept: Set<String> = []
    @Published var addonsAsked: Set<String> = []
    /// 还在用的 App 里他点了要拿掉的：主人#栏
    @Published var addonsUsed: Set<String> = []
    static let addonsFamiliarKey = "addons.familiar"
    @Published var addonsFamiliar = Set(UserDefaults.standard.stringArray(forKey: Model.addonsFamiliarKey) ?? [])
    @Published var addonsLooking = false
    @Published var addonsBusy = false
    @Published var addonResult: AddonResult?
    var addonsSeen: Date?
    @Published var spaceSkip = Set(UserDefaults.standard.stringArray(forKey: Model.spaceSkipKey) ?? [])
    @Published var spaceDownloads = UserDefaults.standard.bool(forKey: Model.spaceDownloadsKey)
    @Published var spaceLooking = false
    @Published var spaceBusy = false
    /// 要用户挑的那一组也找过了
    @Published var spaceSorted = false
    @Published var spaceFree: Int64?
    @Published var spaceDisk: Int64?
    @Published var spaceResult: SpaceResult?
    var spaceSeen: Date?
    /// 首页那一遍还没找完就点进了空间页：找完接着找全的
    var spaceWantsAll = false
    /// macOS 自己要留意的几条，和用户说过不再提的
    @Published var issues: [SystemHealth.Issue] = []
    @Published var fine: [SystemHealth.Fine] = []
    /// 现在的系统版本，读过一遍才有
    @Published var macVersion: String?
    /// 打开窗口时看一眼：现在哪个 App 占内存最多
    @Published var speedTop: String?
    @Published var memoryTight = false
    var speedGlanced: Date?
    @Published var issueSkip = Set(UserDefaults.standard.stringArray(forKey: Model.issueSkipKey) ?? [])
    /// 大版本、刚发布默认不选，用户在图标墙上勾了的在这里
    @Published var included: Set<String> = []
    /// 「更新」那一页底下的按钮要装的：勾着的安全更新，加上勾了的大版本和刚发布
    var pickedUpdates: [Update] { selectedUpdates + toConfirm.filter { included.contains($0.result.id) } }
    func isPicked(_ u: Update) -> Bool { u.verdict.kind == .safe ? isSelected(u) : included.contains(u.result.id) }
    func pick(_ us: [Update], _ on: Bool) {
        for u in us {
            if u.verdict.kind == .safe { if on { deselected.remove(u.result.id) } else { deselected.insert(u.result.id) } }
            else if on { included.insert(u.result.id) } else { included.remove(u.result.id) }
        }
    }
    func installPicked(_ us: [Update]? = nil) async {
        let us = us ?? pickedUpdates
        guard !us.isEmpty else { return }
        ui(us.contains { $0.verdict.kind == .major } ? .confirm_major : .install_selected)
        await installSafe(only: Set(us.map(\.result.id)), of: us)
        included = included.filter { id in toConfirm.contains { $0.result.id == id } }
    }
    func ui(_ a: TelemetryEvent.UIAction) { Telemetry.shared.track(.ui(a)) }
    var toConfirm: [Update] { allUpdates.filter { $0.verdict.kind != .safe && open($0) } }
    /// 这次没装上的：单独列出来，给原因和下一步。
    var failedInstalls: [(Update, String)] {
        allUpdates.compactMap { u in if case .failed(let m) = rowStates[u.result.id] { return (u, m) }; return nil }
    }
    var waitingForQuit: [CheckResult] {
        results.filter { r in if case .waitingForQuit = rowStates[r.id] { return true }; return false }
    }
    var appStoreUpdates: [(CheckResult, UpdateInfo)] {
        results.compactMap { r in if case .managedByAppStore(let i?) = r.status { return (r, i) }; return nil }
    }
    // MARK: 请常新补上来源（12-24 作者「如果其他用户遇到了这个问题，他们怎么解决」）
    // 开放目录里还没有的 App，用户点一下就把名字和标识发给我们；后台每天搜好官网和最新版本补进目录，所有人下次检查都能看到。
    static let sourceAskKey = "sourceRequests"
    @Published var sourceAsked: Set<String> = {
        let m = UserDefaults.standard.dictionary(forKey: Model.sourceAskKey) as? [String: Double] ?? [:]
        let cutoff = Date().addingTimeInterval(-30 * 86400).timeIntervalSince1970
        return Set(m.filter { $0.value > cutoff }.keys)
    }()
    /// 目录里没有、可以请常新补的（没有开发者签名的不在内：多半是自己构建的）
    func canAskSource(_ r: CheckResult) -> Bool {
        guard case .external(let o) = r.status, o.listed != true, o.kind == .site || o.kind == .developer else { return false }
        return !sourceAsked.contains(r.app.bundleID)
    }
    @Published var sourceSending = false
    @Published var sourceSendFailed = false
    func askSources(_ rs: [CheckResult]) {
        let todo = rs.filter(canAskSource)
        guard !todo.isEmpty, !sourceSending else { return }
        sourceSending = true; sourceSendFailed = false
        ui(.ask_source)
        Task {
            var ok: [String] = []
            for r in todo {
                guard case .external(let o) = r.status else { continue }
                if await Telemetry.shared.deliver(.sourceRequest(bundleID: r.app.bundleID, name: r.app.name, version: r.app.version, developer: o.developer ?? "")) {
                    ok.append(r.app.bundleID)
                } else { break }   // 一条没送到（多半没联网）就停，剩下的留着下次点
            }
            var m = UserDefaults.standard.dictionary(forKey: Model.sourceAskKey) as? [String: Double] ?? [:]
            for b in ok { m[b] = Date().timeIntervalSince1970; sourceAsked.insert(b) }
            UserDefaults.standard.set(m, forKey: Model.sourceAskKey)
            sourceSendFailed = ok.count < todo.count
            sourceSending = false
        }
    }

    /// 官网出了新版本、要到官网下的。不计入标签上的数字和提醒（版本号是从官网读来的，不如更新源准）
    var siteUpdates: [(CheckResult, UpdateInfo)] {
        results.compactMap { r in
            guard case .manual(let i) = r.status else { return nil }
            switch rowStates[r.id] { case .done, .waitingForQuit: return nil; default: return (r, i) }   // 刚从官网装好的、等退出的不再列
        }
    }
    /// 打开 App Store：给了某个 App 的页面就开那一页，否则开「更新」页（那里有「全部更新」）。
    /// 手上的结果是另一版常新查的，打开后要整轮重查
    private var staleRules = false
    func openAppStore(_ page: URL?) {
        let store = page.flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "https://", with: "macappstore://")) }
        if let u = store ?? URL(string: "macappstore://showUpdatesPage") { NSWorkspace.shared.open(u) }
        watchStore()
    }
    private func watchStore() {
        appStoreWatch?.cancel()
        // App Store 装的时候常新可能一直在前台没被切走：每 15 秒看一次，最多 15 分钟
        appStoreWatch = Task { [weak self] in
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.refreshAppStore()
                if self.appStoreUpdates.isEmpty && self.siteUpdates.isEmpty { return }
            }
        }
    }
    private var appStoreWatch: Task<Void, Never>?

    /// 常新拿不到安装包、但它自己会更新的：打开它，让它自己来（第四十轮，12-26 作者「有没有可能比如说启动 app 自己就更新了」）。
    /// 打开以后常新盯着磁盘上的版本，换好了这一行自己消失
    func openToUpdate(_ r: CheckResult) {
        ui(.open_to_update)
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        NSWorkspace.shared.openApplication(at: r.app.url, configuration: c) { _, _ in }
        openedToUpdate.insert(r.id)
        watchStore()
    }
    /// 「手动更新」那一组点下去：自己会更新的打开它，其余从官网装
    func handSite(_ r: CheckResult, _ i: UpdateInfo) { if i.selfUpdates == true, !r.isStorePage(i) { openToUpdate(r) } else { openSite([(r, i)]) } }
    func handHint(_ r: CheckResult, _ i: UpdateInfo) -> String {
        r.isStorePage(i) ? L10n.t("打开 App Store", "Open App Store") : i.selfUpdates == true ? L10n.t("打开它更新", "Open to Update") : L10n.t("从官网装…", "Install from Its Site…")
    }

    /// 重新读一遍磁盘上的版本，App Store 已经装好的改成「已是最新」。
    func refreshAppStore() {
        guard !checking, !storeLooking else { return }
        let wait = results.filter { switch $0.status { case .manual, .managedByAppStore(.some): return true; default: return false } }
        guard !wait.isEmpty else { return }
        storeLooking = true
        Task {
            // 逐个读 App 里的文件，放后台
            let found = await Task.detached(priority: .userInitiated) { () -> [String: (old: CheckResult, new: CheckResult)] in
                var d: [String: (old: CheckResult, new: CheckResult)] = [:]
                for r in wait { if let now = Inventory.read(r.app.url), let n = r.caughtUp(now) { d[r.id] = (r, n) } }
                return d
            }.value
            storeLooking = false
            // 看的工夫里又整轮查了、那一行已经变了的，以新的为准
            guard !checking, !found.isEmpty else { return }
            var cur = results, n = 0, any = false
            for i in cur.indices {
                guard let f = found[cur[i].id], cur[i] == f.old else { continue }
                cur[i] = f.new; any = true
                if case .managedByAppStore = f.new.status { n += 1 }
            }
            if any { results = cur }
            if n > 0 { notice = L10n.t("App Store 刚更新好 \(n) 个 App。", "The App Store just updated \(n) apps.") }
        }
    }
    nonisolated static func hasUpdate(_ s: AppStatus) -> Bool {
        switch s { case .updateAvailable, .managedByAppStore(.some): return true; default: return false }
    }

    func group(_ match: (AppStatus) -> Bool) -> [CheckResult] { results.filter { match($0.status) } }
    var upToDate: [CheckResult] { group { if case .upToDate = $0 { return true }; if case .managedByAppStore(nil) = $0 { return true }; return false } }
    var unknown: [CheckResult] { group { if case .external = $0 { return true }; return $0 == .unknown } }
    /// 自带的更新地址这次没连上的（断网那一轮会多出一大截，check() 靠它判断这轮结果能不能留）
    var failed: [CheckResult] { group { if case .failed = $0 { return true }; if case .external(let o) = $0 { return o.feedError != nil }; return false } }
    var setapp: [CheckResult] { group { $0 == .managedBySetapp } }

    // MARK: 忽略

    var ignoreRules: [IgnoreRule] { IgnoreStore.shared.rules }
    func result(for bundleID: String) -> CheckResult? { results.first { $0.app.bundleID == bundleID } }
    func latestIgnored(_ bundleID: String) -> String? {
        if case .ignored(let i)? = result(for: bundleID)?.status { return i.version }
        return nil
    }

    func ignore(_ u: Update, _ kind: IgnoreRule.Kind) {
        let app = u.result.app
        switch kind {
        case .version: IgnoreStore.shared.ignoreVersion(app.bundleID, u.info.version, name: app.title)
        case .majorHold: IgnoreStore.shared.holdMajor(app)
        case .app: IgnoreStore.shared.ignoreApp(app.bundleID, name: app.title, version: app.version)
        }
        rowStates[u.result.id] = nil
        results = results.map { $0.id == u.result.id ? CheckResult(app: $0.app, status: .ignored(u.info)) : $0 }
    }

    /// 「到官网更新」的那些也能跳过这一版、不再更新
    func ignoreManual(_ r: CheckResult, _ i: UpdateInfo, _ kind: IgnoreRule.Kind) {
        switch kind {
        case .version: IgnoreStore.shared.ignoreVersion(r.app.bundleID, i.version, name: r.app.title)
        case .majorHold: IgnoreStore.shared.holdMajor(r.app)
        case .app: IgnoreStore.shared.ignoreApp(r.app.bundleID, name: r.app.title, version: r.app.version)
        }
        results = results.map { $0.id == r.id ? CheckResult(app: $0.app, status: .ignored(i)) : $0 }
    }

    /// 全部 App 里「不再更新」（可能当下没有更新）
    // 代理（设置 › 网络）
    var proxyApps: [String] { Settings.shared.proxyApps.sorted { appName(bundleID: $0).localizedStandardCompare(appName(bundleID: $1)) == .orderedAscending } }
    func usesProxy(_ id: String) -> Bool { Settings.shared.proxyApps.contains(id) }
    func setProxy(_ id: String, _ on: Bool) {
        Settings.shared.setProxy(id, on)
        Telemetry.shared.track(.settingChanged(key: "proxy_app", on: on))
        objectWillChange.send()
    }
    func appName(bundleID id: String) -> String {
        if let r = results.first(where: { $0.app.bundleID == id }) { return displayName(r.app) }
        if let p = appPath(bundleID: id) { return FileManager.default.displayName(atPath: p).replacingOccurrences(of: ".app", with: "") }
        return id
    }
    func appPath(bundleID id: String) -> String? {
        results.first(where: { $0.app.bundleID == id })?.app.path ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path
    }

    func ignoreApp(_ r: CheckResult) {
        IgnoreStore.shared.ignoreApp(r.app.bundleID, name: r.app.title, version: r.app.version)
        switch r.status {
        case .updateAvailable(let i), .manual(let i):
            results = results.map { $0.id == r.id ? CheckResult(app: $0.app, status: .ignored(i)) : $0 }
        default: break
        }
        objectWillChange.send()
    }

    func unignore(_ rule: IgnoreRule) {
        IgnoreStore.shared.remove(rule.id)
        results = results.map { r in
            guard r.app.bundleID == rule.bundleID, case .ignored(let i) = r.status else { return r }
            guard IgnoreStore.shared.blocking(app: r.app, version: i.version) == nil else { return r }
            // 要到官网下的（没有安装包地址）回到「到官网更新」，不变成能一键装的
            return CheckResult(app: r.app, status: i.source == .catalog && i.downloadURL == nil ? .manual(i) : .updateAvailable(i))
        }
        objectWillChange.send()
    }

    var coverage: (covered: Int, total: Int) {
        let base = results.filter { $0.status != .system && $0.status != .managedBySetapp }
        return (base.filter { if case .external = $0.status { return false }; return $0.status != .unknown }.count, base.count)
    }

    /// 同名多份（装在不同位置）时带上所在文件夹。
    func displayName(_ app: InstalledApp) -> String {
        guard hasNamesake(app) else { return app.title }
        let folder = app.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        return "\(app.title)（\(folder)）"
    }

    var installedToday: Int {
        let cal = Calendar.current
        return records.filter { $0.kind == .update && $0.outcome == .installed && cal.isDateInToday($0.date) }.count
    }

    // MARK: 检查

    /// 打开窗口时走这里（原来是「没有结果就整轮查」）：
    /// 没有上次的结果（第一次用、隔了一个多月）才整轮查、等它查完；有的话内容已经在屏幕上了，
    /// 上次检查在 6 小时以内只对照本机现状、查变了的那几个，更久的整轮在后台重查，查完换上。
    /// 检查挂在 Model 自己的任务上，不跟着窗口：内容秒出以后看一眼就关窗很常见，跟着窗口的话查到一半的请求会被取消，留下一份残缺的结果。
    func openCheck() {
        let trigger = LaunchKind.atLogin ? "login" : "open"
        if openHandled {
            // 第一轮没查出东西（断网）之后再开窗口：照旧再查一次
            if results.isEmpty, !checking { Task { await self.check(trigger: trigger) } }
            return
        }
        openHandled = true
        openTask = Task {
            if self.results.isEmpty {
                Telemetry.shared.track(.openReady(cached: false, ageHours: 0, awayDays: Visit.awayDays ?? 0, rhythm: Visit.rhythm.rawValue))
                await self.check(trigger: trigger)
                return
            }
            guard self.restoredFromCache else { return }
            let age = Date().timeIntervalSince(self.lastChecked ?? .distantPast)
            Telemetry.shared.track(.openReady(cached: true, ageHours: age / 3600, awayDays: Visit.awayDays ?? 0, rhythm: Visit.rhythm.rawValue))
            // 常新刚给自己换了新版重开的：上一个进程把自动规则留给了这一个，要走整轮
            // 0.9.2 以前留下的结果里有「没找到来源」「这次没查成」两种，新版每个 App 都归到来处，要整轮重查一遍才对得上
            let legacy = self.results.contains { if case .failed = $0.status { return true }; return $0.status == .unknown }
            if age > CheckCache.freshFor || LaunchKind.selfUpdatedFrom != nil || legacy || self.staleRules { await self.check(trigger: trigger) } else { await self.quickRefresh() }
        }
    }

    /// 只对照本机现状：新装的、换了版本的重新查，删掉的拿走。不转圈、不动进度，查完悄悄换上。
    func quickRefresh() async {
        guard !checking, !results.isEmpty else { return }
        let gen = checkGeneration
        guard let d = await checker.refresh(cached: results), gen == checkGeneration, !checking else {
            HangWatch.log.notice("mark quick_same")
            return
        }
        InstalledLookup.shared.reset()
        // 并进现在手上的结果，不整张换：查的这几秒里用户忽略的、卸载的、正在装的都留着
        var cur = results.filter { !d.gone.contains($0.id) }
        var at: [String: Int] = [:]
        for (i, r) in cur.enumerated() { at[r.id] = i }
        for c in d.changed {
            if case .working = rowStates[c.id] { continue }
            if let i = at[c.id] { cur[i] = c; rowStates[c.id] = nil } else { cur.append(c) }
        }
        cur.sort { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
        results = cur
        HangWatch.log.notice("mark quick_done \(d.changed.count, privacy: .public) \(d.gone.count, privacy: .public)")
        rowStates = rowStates.filter { k, _ in !d.gone.contains(k) }
    }

    /// results 每次变（查完、忽略、卸载、App Store 那几行刷新）都会走到这里，攒 1 秒写一次
    private func queueSave() {
        guard !saveQueued, cacheOK else { return }
        saveQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            self.saveQueued = false
            self.saveCache()
        }
    }

    private func saveCache() {
        guard !Env.snapshot, !Env.bench, cacheOK, let when = cacheDate else { return }
        let r = results
        Task.detached(priority: .utility) { CheckCache.save(r, date: when) }
    }

    func check(trigger: String = "manual") async {
        guard !checking else { return }
        checking = true
        checkGeneration += 1
        let rowsBefore = rowStates
        let failedBefore = results.isEmpty ? nil : failed.count
        lastRun = nil
        if !freshBusy { freshRun = nil }   // 查出新的一轮，上次焕新的结果就过去了
        progress = (0, 0)
        live = [:]
        // 进度攒一攒再交给界面：原来每查完一个 App 就改一次 progress 和 live，几百个 App 就是几百次整窗重画（12-11 卡顿）。
        // 现在最多每 0.15 秒交一次，最后一个一定交。
        let buffer = ProgressBuffer()
        let early = results.isEmpty && !Env.snapshot ? EarlyResults() : nil
        let peek = early.map { e in Task { @MainActor in await self.showEarly(e) } }
        defer { peek?.cancel() }
        let r = await checker.run(trigger: trigger) { p in
            early?.add(p)
            guard buffer.add(p.done, p.total, p.last.map { ($0.app.path, Model.hasUpdate($0.status)) }) else { return }
            Task { @MainActor in
                let (done, total, lives) = buffer.drain()
                self.progress = (done, total)
                if !lives.isEmpty { self.live.merge(lives) { _, b in b } }
            }
        }
        peek?.cancel()
        let (doneN, totalN, rest) = buffer.drain()
        if totalN > 0 { progress = (doneN, totalN) }
        if !rest.isEmpty { live.merge(rest) { _, b in b } }
        InstalledLookup.shared.reset()
        HangWatch.log.notice("mark check_end \(r.count, privacy: .public)")
        results = r
        HangWatch.log.notice("mark results_set")
        let pending = installer.pendingIDs
        // 有了上次的结果以后，用户不等查完就会点更新：正在装的、这一轮查的过程中装完或没装上的行留着，
        // 不然它们变回可点（同一个 App 能再装一遍），常新给自己更新时也看不到手上还有活。其余照旧清掉。
        rowStates = rowStates.filter { k, v in
            switch v {
            case .working: return true
            case .waitingForQuit: return r.first(where: { $0.id == k }).map { pending.contains($0.app.bundleID) } ?? false
            case .done, .failed: return rowsBefore[k] != v
            case .idle: return false
            }
        }
        // 上次没换上、常新重启后读回来的
        for x in r where pending.contains(x.app.bundleID) { rowStates[x.id] = .waitingForQuit }
        lastChecked = Date()
        checking = false
        // 断网或被打断的一轮查不出东西的会多出一大截：这样的结果不落盘、不算「刚查过」，下次打开照样整轮查。
        // 12-24 本机正常一轮 653 个里查不出的 33 个。
        let failedNow = failed.count
        let broken = Task.isCancelled || failedNow > (failedBefore.map { $0 * 2 + 20 } ?? max(40, r.count / 5))
        cacheOK = !broken
        if offline != (broken || checker.blind) { offline = broken || checker.blind }
        if !broken { cacheDate = lastChecked; saveCache() }
        refreshBackupSize()
        // 提醒按现在查到的数重排（原来是开着时查到就发、一天最多一条；现在一周一条，见 Reminders）
        Reminders.touch(self)
        // 常新自己先更新（装好会重新打开，新版接着跑下面的自动规则）
        if await updateSelfIfDue() { return }
        if allowAuto && settings.autoInstallSafe { await installSafe(initiator: .auto(Settings.autoRuleText)) }
        await installDueNewReleases()
    }

    /// 手上还没有结果的那一轮：查到九成、又过了 1.5 秒，先把查到的摆出来，剩下几个多半卡在连不上的服务器上，查完再补。
    /// 一个能装的都还没有就不提前，免得先说「都好了」又冒出来。
    func showEarly(_ e: EarlyResults) async {
        while !Task.isCancelled {
            if let part = e.ready(), part.contains(where: {
                // 只有能一下装好的才值得提前；大版本、App Store 的不算，不然首页会先说「清爽如新」
                if case .updateAvailable(let i) = $0.status { return Verdict.of($0.app, i).kind == .safe }; return false
            }) {
                guard results.isEmpty else { return }
                results = part.sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
                HangWatch.log.notice("mark early_shown \(part.count, privacy: .public)")
                return
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    /// 常新有新版就自己装上并重新打开（0.8.15 起）。之前只在用户点了自己那一行才装，
    /// 12-11 遥测：有人 12-10 还开着 0.8.3、有人 12-09 还开着 0.8.5，之后修的问题全没到他们手上。
    /// 只在手上没别的事时做：没在装、没在批量装；只换 /Applications 里的正式包；同一版 24 小时内没装上过才试。
    static let selfRule = L10n.t("常新自己的更新", "Freshen's own update")
    static let justUpdatedKey = "selfUpdatedFrom"
    func updateSelfIfDue() async -> Bool {
        guard allowAuto, !Env.snapshot, Bundle.main.bundlePath.hasPrefix("/Applications/"),
              !installingAll, !anyWorking, !freshBusy,
              let u = allUpdates.first(where: { $0.result.app.bundleID == Bundle.main.bundleIdentifier }),
              !failedRecently(u) else { return false }
        let from = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        UserDefaults.standard.set(from, forKey: Model.justUpdatedKey)
        if case .done = await install(u, initiator: .auto(Model.selfRule)) {
            return true
        }
        UserDefaults.standard.removeObject(forKey: Model.justUpdatedKey)
        return false
    }

    func failedRecently(_ u: Update) -> Bool {
        let since = Date().addingTimeInterval(-24 * 3600)
        return records.contains { r in
            guard r.bundleID == u.result.app.bundleID && r.toVersion == u.info.version && r.outcome == .failed else { return false }
            // 改了名的（Hve Notes → Gridea）这一版永远装不上，不再自动重试
            let e = r.error ?? ""
            return r.date > since || r.renamed == true || e.contains("改名") || e.contains("renamed")
        }
    }

    /// 新发布的满 3 天后，按自动规则装上。
    func installDueNewReleases() async {
        guard allowAuto && settings.autoInstallSafe else { return }
        let due = allUpdates.filter { $0.verdict.kind == .newRelease && ($0.verdict.holdUntil ?? .distantFuture) <= Date() && open($0) && $0.1.viaInstaller != true }
        for u in due where !failedRecently(u) { await install(u, initiator: .auto(Settings.autoRuleText)) }
    }

    // MARK: 安装

    @discardableResult
    func install(_ u: Update, initiator: Initiator = .manual, allowTeamChange: Bool = false, allowUnnotarized: Bool = false) async -> RowState {
        let id = u.result.id
        if case .working = rowStates[id] { return rowStates[id]! }
        failKinds[id] = nil; safetyStops.remove(id)
        // 常新给自己更新（0.8.0 起，官网 appcast）：只在用户点了才装，装好就重新打开；自动规则不碰自己
        let isSelf = u.result.app.bundleID == Bundle.main.bundleIdentifier
        if isSelf && initiator.rule != nil && initiator.rule != Model.selfRule { return rowStates[id] ?? .idle }
        rowStates[id] = .working(.downloading, 0)
        defer { reloadRecords(); Reminders.touch(self) }
        do {
            let outcome = try await installer.install(u.result.app, u.info, initiator: initiator, allowTeamChange: allowTeamChange,
                                                      allowUnnotarized: allowUnnotarized, replaceRunning: isSelf) { p in
                Task { @MainActor in
                    if case .working = self.rowStates[id] { self.rowStates[id] = .working(p.stage, p.fraction) }
                }
            }
            switch outcome {
            case .waitingForQuit:
                rowStates[id] = .waitingForQuit
                // 用户点了更新的菜单栏 / 后台 App（Stats、Maccy、Rectangle 这类）：它们一直开着、没人会去退，
                // 「等它退出再换」等于永远不换（12-11 遥测：35 次等退出只看到 1 次装上）。
                // 没有普通窗口、没有要保存的文档，直接退出、换上、重新打开，和它们自带的更新一样。
                if initiator.rule == nil, Installer.isBackgroundOnly(u.result.app.bundleID) {
                    _ = await installer.quitAndUpdate(u.result.app.bundleID)
                }
            default: rowStates[id] = .done(outcome.description)
            }
            IconCache.shared.forget(u.result.app.path)   // 新版图标可能换了
            if isSelf, case .installed = outcome { relaunchSelf() }
        } catch Installer.InstallError.alreadyCurrent {
            rowStates[id] = .done(L10n.t("本机已是这一版", "Already this version"))
        } catch {
            setFailed(id, error)
        }
        return rowStates[id] ?? .idle
    }

    /// 没装上的分三类（12-08 作者「分类有一些可以让用户选择自己继续装上」）
    enum FailKind: Equatable {
        /// 卡在安全检查上、但看得清是怎么回事：开发者换了签名账号、Apple 查不到公证、没连上 Apple 核对。用户确认后可以照样装
        case decide(Installer.InstallError.Override)
        /// 安装包本身对不上（签名坏了、和开发者签的不是一份、改了名），再试也没用
        case blocked
        /// 下载、解包、权限、正在运行这类，再试一次可能就好
        case retry
    }

    func setFailed(_ id: String, _ error: Error) {
        rowStates[id] = .failed("\(error)")
        if let e = error as? Installer.InstallError {
            failKinds[id] = e.override.map { .decide($0) } ?? (e.isPermanent ? .blocked : .retry)
        } else { failKinds[id] = .retry }
        if TelemetryEvent.result(error) == .blocked { safetyStops.insert(id) } else { safetyStops.remove(id) }
    }

    func stoppedBySafety(_ u: Update) -> Bool {
        guard case .failed = rowStates[u.result.id] else { return false }
        return override(u) != nil || safetyStops.contains(u.result.id)
    }

    func failKind(_ u: Update) -> FailKind? {
        guard case .failed = rowStates[u.result.id] else { return nil }
        return failKinds[u.result.id] ?? .retry
    }

    /// 能由用户确认后照样装的那一类
    func override(_ u: Update) -> Installer.InstallError.Override? {
        if case .decide(let o) = failKind(u) { return o }
        return nil
    }

    /// 新版已经换进「应用程序」：等这个进程退干净再打开新版，然后退出
    func relaunchSelf(notify: Bool = true) {
        if notify { notice = L10n.t("常新已更新，正在重新打开。", "Freshen was updated and is reopening.") }
        // 原来在后台（登录时打开、窗口隐藏）的，新版也在后台打开，不弹到前面
        let seen = NSApp.isActive || (!NSApp.isHidden && NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) })
        let flags = seen ? "" : "-g -j "
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "n=0; while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null && [ $n -lt 100 ]; do sleep 0.2; n=$((n+1)); done; /usr/bin/open \(flags)\"$0\"",
                       Bundle.main.bundlePath]
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSApp.terminate(nil) }
    }


    /// 装勾选的修复版和小版本（自动规则时装全部）：一次最多同时 3 个；「停止」只停还没开始的。
    /// 返回这一批的结果；没装成这一批（别处正在装、没有要装的）是 nil
    @discardableResult
    /// only：只装这几个（焕新时按用户按下那一刻看到的，中途新查出来的不带上）
    func installSafe(initiator: Initiator = .manual, only: Set<String>? = nil, of these: [Update]? = nil) async -> RunSummary? {
        guard !installingAll else { return nil }
        let todoAll = (these ?? (initiator.rule == nil ? selectedUpdates : safeUpdates)).filter { u in
            if case .working = rowStates[u.result.id] { return false }
            if let only, !only.contains(u.result.id) { return false }
            // 自动更新：同一版本 24 小时内没装上过就不再反复下载（Hve Notes、Warp 一晚上重试了好几次）
            if initiator.rule != nil, failedRecently(u) { return false }
            // 要过系统安装器的只在用户自己点的时候装
            if initiator.rule != nil, u.1.viaInstaller == true { return false }
            return true
        }
        let mine = initiator.rule == nil ? todoAll.first { $0.result.app.bundleID == Bundle.main.bundleIdentifier } : nil
        let todo = todoAll.filter { $0.result.app.bundleID != Bundle.main.bundleIdentifier }
        guard !todo.isEmpty || mine != nil else { return nil }
        installingAll = true
        stopRequested = false
        batch = (todo.count, 0)
        batchIDs = todo.map(\.result.id)
        Telemetry.shared.track(.installBatch(count: max(safeUpdates.count, todo.count), selected: todo.count, initiator: TelemetryEvent.initiator(initiator)))
        var sum = RunSummary()
        await withTaskGroup(of: RowState.self) { g in
            var it = todo.makeIterator()
            var running = 0
            while running < 3, let u = it.next() { g.addTask { await self.install(u, initiator: initiator) }; running += 1 }
            while let st = await g.next() {
                switch st {
                case .done(let m): if m == L10n.t("本机已是这一版", "Already this version") { sum.already += 1 } else { sum.installed += 1 }
                case .waitingForQuit: sum.waiting += 1
                case .failed: sum.failed += 1
                default: break
                }
                batch = (todo.count, (batch?.done ?? 0) + 1)
                if !stopRequested, let u = it.next() { g.addTask { await self.install(u, initiator: initiator) } }
            }
        }
        installingAll = false
        batch = nil
        if !todo.isEmpty { lastRun = sum }   // 只有常新自己要更新时，没有这一批的结果可报
        refreshBackupSize()
        // 常新自己排在最后装：装好会重新打开，不能打断别的
        if let me = mine, !stopRequested { await install(me, initiator: initiator) }
        return todo.isEmpty ? nil : sum
    }

    var installingNow: [(CheckResult, Installer.Stage, Double)] {
        results.compactMap { r in if case .working(let s, let f) = rowStates[r.id] { return (r, s, f) }; return nil }
    }

    func enableAutoInstall() async {
        settings.autoInstallSafe = true
        Telemetry.shared.track(.settingChanged(key: "auto_install_safe", on: true))
        objectWillChange.send()
        await installSafe(initiator: .auto(Settings.autoRuleText))
    }

    func quitPendingAndInstall() {
        for r in waitingForQuit { quitAndInstall(r) }
    }

    /// 退出并更新：退不掉的（普通 App 可能有没保存的内容）告诉用户，新版继续等它退出
    func quitAndInstall(_ r: CheckResult) {
        Task {
            if await installer.quitAndUpdate(r.app.bundleID) == .refused {
                notice = L10n.t("\(displayName(r.app)) 没有退出，可能有没保存的内容。在它里面退出后，会自动换上新版。",
                                "\(displayName(r.app)) didn’t quit, maybe because of unsaved work. Quit it yourself and the update finishes.")
            }
        }
    }

    func skipVersion(_ u: Update) { ignore(u, .version) }
    func skipSite(_ r: CheckResult, _ i: UpdateInfo) {
        if let u = allUpdates.first(where: { $0.result.id == r.id }) { ignore(u, .version) } else { ignoreManual(r, i, .version) }
    }

    func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }

    // MARK: 记录与还原

    /// 有 App 正在下载或安装
    var anyWorking: Bool { rowStates.values.contains { if case .working = $0 { return true }; return false } }
    /// 菜单栏第二行：手上正在装的是谁、到哪一步（0.8.18）
    var workingLine: String? {
        BatchLine.text(results.compactMap { r in
            if case .working(let s, let f) = rowStates[r.id] { return .init(name: r.app.title, stage: s, fraction: f) }
            return nil
        })
    }

    func reloadRecords() {
        InstalledLookup.shared.reset()   // 装完、卸完、还原后都会走到这里
        records = RecordStore.shared.all()
        Chain.shared.see(records)
        revokes = PermissionLog.shared.all()
        startupLog = StartupLog.shared.all()
        if selectedRecord == nil || !records.contains(where: { $0.id == selectedRecord }) { selectedRecord = records.first?.id }
    }

    func clearBackups() {
        ui(.clear_backups)
        Task.detached {
            Installer.shared.clearBackups()
            let n = Installer.shared.backupBytes()
            await MainActor.run { self.backupBytes = n; self.reloadRecords() }
        }
    }

    func refreshBackupSize() {
        Task.detached {
            let n = Installer.shared.backupBytes()
            await MainActor.run { self.backupBytes = n }
        }
    }

    /// 还原；App 在运行时先让它退出。
    func rollback(_ rec: Record) async {
        if rec.kind == .uninstall { await restoreUninstall(rec); return }
        if Installer.isRunning(rec.bundleID) {
            for r in NSRunningApplication.runningApplications(withBundleIdentifier: rec.bundleID) { r.terminate() }
            for _ in 0..<40 where Installer.isRunning(rec.bundleID) { try? await Task.sleep(nanoseconds: 250_000_000) }
            if Installer.isRunning(rec.bundleID) { notice = L10n.t("\(rec.appName) 没有退出，没有还原。", "\(rec.appName) did not quit; not rolled back."); return }
        }
        do {
            let n = try await Task.detached { try Installer.shared.rollback(rec.id) }.value
            notice = L10n.t("\(rec.appName) 已还原到 \(n.toVersion)，\(rec.toVersion) 记为跳过。", "\(rec.appName) rolled back to \(n.toVersion).")
            selectedRecord = n.id
            reloadRecords()
            refreshBackupSize()
            await check()
        } catch {
            notice = "\(error)"
        }
    }

    // MARK: 卸载

    /// Homebrew 目录（检查时已缓存在本机，这里读缓存）
    func catalog() async -> HomebrewCatalog {
        if let b = brew { return b }
        let c = await HomebrewCatalog.load()
        brew = c
        return c
    }

    /// 算各 App 占多大（有缓存，只有新装和换了版本的要重算）；正在算时再叫不重复算
    func measureFootprints() {
        guard !results.isEmpty else { return }
        // 量的时候清单又变了：记下来，量完再量一遍，后补上的 App 不能漏
        guard !measuring else { measureStale = true; return }
        measuring = true
        let apps = results.map(\.app).filter { Installer.canUninstall($0) && !$0.hints.isApple }
        Task.detached(priority: .utility) {
            let all = AppFootprint.measure(apps) { part in
                Task { @MainActor in
                    // 和手上一样就不动：每发布一次整页几百行都要重算（12-24 切到卸载页卡）
                    if part.contains(where: { self.footprints[$0.key] != $0.value }) { self.footprints.merge(part) { _, new in new } }
                }
            }
            await MainActor.run {
                if self.footprints != all { self.footprints = all }
                self.objectWillChange.send()
                self.measuring = false
                if self.measureStale { self.measureStale = false; self.measureFootprints() }
            }
        }
    }

    // MARK: 权限

    /// 读一遍权限：系统权限库（没有完全磁盘访问时读不到）、每个 App 声明会用什么、上次打开时间、现在在不在运行
    func loadPermissions() {
        Task { await refreshPermissions() }
    }

    /// seen：用户真的打开了权限页或简介。「这台 Mac」页在后台读的不算进「看过权限页」的统计
    func refreshPermissions(seen: Bool = true) async {
        guard !results.isEmpty else { return }
        guard !loadingPermissions else { if Set(results.map(\.id)) != permissionFor { permissionStale = true }; return }
        loadingPermissions = true
        permissionFor = Set(results.map(\.id))
        defer { if permissionStale { permissionStale = false; Task { await refreshPermissions(seen: seen) } } }
        let installed = results.map { (bundleID: $0.app.bundleID, path: $0.app.path) }
        let listed = libraryApps.map(\.app.path)
        let (o, used, needs, runningNow): (PermissionOverview, [String: Date], Bool, Set<String>) = await Task.detached(priority: .userInitiated) {
            _ = SystemNames.current   // 在后台先把系统设置的叫法读进内存，界面用到时不卡
            let snap = Env.snapshotNoAccess ? PermissionSnapshot(needsAccess: true) : PermissionStore.snapshot()
            var declared: [String: Set<Capability>] = [:]
            for p in listed {
                let d = PermissionStore.declared(appPath: p)
                if !d.isEmpty { declared[p] = d }
            }
            let o = PermissionStore.overview(snapshot: snap, installed: installed, declared: declared,
                                             locate: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path })
            var opened: [String: Date] = [:]
            for p in o.apps.keys { if let t = AppFootprint.lastUsed(URL(fileURLWithPath: p)) { opened[p] = t } }
            return (o, opened, snap.needsAccess, PermissionStore.openApps())
        }.value
        // 每进一次权限页、每切回一次常新都会重读；读到的和手上一样就不发布，不让整页白算一遍
        if o != permissions { permissions = o }
        if lastOpened != used { lastOpened = used }
        if runningApps != runningNow { runningApps = runningNow }
        let access: PermissionAccess = Capability.systemLevel.isSubset(of: o.readable) ? .ready : needs ? .needsAccess : .unavailable
        if permissionAccess != access { permissionAccess = access }
        loadingPermissions = false
        // 授权过的，下次不用进权限页，App 简介里也能直接写它有哪些权限
        UserDefaults.standard.set(permissionAccess == .ready, forKey: Model.permissionsReadyKey)
        // 每种状态一次运行只报一回：没授权、授权后读到的现状各一条
        if seen, reportedAccess != permissionAccess {
            reportedAccess = permissionAccess
            let access = permissionAccess == .ready ? "ready" : permissionAccess == .needsAccess ? "needs-access" : "unavailable"
            Telemetry.shared.track(.permissionsSeen(access: access, holding: holdingCount, idle: idleHolding, gone: o.gone.count))
        }
    }

    static let permissionsReadyKey = "permissionsReady"

    /// 去系统设置授权：记下时刻（系统让常新退出重开后，10 分钟内直接回到权限页），打开系统设置，旁边跟一个小窗
    func startGrant() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: PermissionsPage.grantKey)
        granting = true
        GrantHelper.shared.start(model: self)
    }

    func idleDays(_ path: String) -> Int? {
        guard let d = lastOpened[path] else { return nil }
        return max(0, Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0)
    }
    /// 超过 1 个月没打开。正在运行的不算：开机就在后台的 App 没有「上次打开」的记录
    func isIdle(_ path: String) -> Bool { !runningApps.contains(path) && (idleDays(path) ?? 0) >= PermissionStore.idleDays }
    /// 有那四项之一的 App 数，和其中超过 1 个月没打开的
    var holdingCount: Int { permissions.apps.values.filter { !$0.held.isEmpty }.count }
    var idleHolding: Int { permissions.apps.filter { !$0.value.held.isEmpty && isIdle($0.key) }.count }

    /// 收回几个 App 的权限，然后回读权限库：真没了的才记成已收回，还在的告诉用户去系统设置里关。
    /// 查不到状态的（麦克风、摄像头）没法回读，重置命令发出去就算。
    func revoke(_ items: [(path: String, name: String, caps: Set<Capability>)]) async {
        let before = permissions
        await Task.detached(priority: .userInitiated) {
            for i in items {
                guard let a = before.apps[i.path] else { continue }
                PermissionStore.revoke(i.caps, clients: a.bundleClients)
            }
        }.value
        await refreshPermissions()
        var refused = 0, taken = 0, entries: [RevokeEntry] = []
        var asks = false   // 收回的里面有没有系统会重新弹框问的（读所有文件系统从不问）
        for i in items {
            let still = (permissions.apps[i.path]?.held ?? []).intersection(i.caps)
            let gone = i.caps.subtracting(still)
            refused += still.count
            taken += gone.count
            revoked[i.path, default: []].formUnion(gone)
            if gone != [.allFiles], !gone.isEmpty { asks = true }
            if !gone.isEmpty {
                entries.append(RevokeEntry(appName: i.name, bundleID: results.first { $0.app.path == i.path }?.app.bundleID ?? "", path: i.path,
                                           caps: Capability.ordered.filter(gone.contains)))
            }
        }
        PermissionLog.shared.add(entries)
        revokes = PermissionLog.shared.all()
        Telemetry.shared.track(.permissionRevoke(apps: entries.count, caps: taken, refused: refused, idleLeft: idleHolding))
        if refused > 0 {
            notice = L10n.t("有 \(refused) 项系统没让收回，跟着旁边的小窗关掉。", "macOS refused \(refused) of them. Follow the small window to turn those off.")
            let left = items.compactMap { i -> GuideTask.Access? in
                let still = (permissions.apps[i.path]?.held ?? []).intersection(i.caps)
                return still.isEmpty ? nil : .init(id: i.path, name: i.name, path: i.path, caps: still)
            }
            SystemGuide.shared.start(.revoke(left, model: self))
        } else if entries.count == 1, let one = entries.first {
            notice = asks
                ? L10n.t("已收回 \(one.appName) 的权限。它下次要用时，系统会重新问你。", "Permissions taken back from \(one.appName). macOS asks again the next time it needs them.")
                : L10n.t("已收回 \(one.appName) 的权限。要重新给它，到系统设置里打开。", "Permissions taken back from \(one.appName). To give them back, turn them on in System Settings.")
        } else if entries.count > 1 {
            notice = asks
                ? L10n.t("已收回 \(entries.count) 个 App 的权限。它们下次要用时，系统会重新问你。", "Permissions taken back from \(entries.count) apps. macOS asks again the next time they need them.")
                : L10n.t("已收回 \(entries.count) 个 App 的权限。要重新给，到系统设置里打开。", "Permissions taken back from \(entries.count) apps. To give them back, turn them on in System Settings.")
        }
    }

    func askUninstall(_ r: CheckResult) {
        ui(.open_uninstall)
        uninstallAsk?.cancel()
        uninstallAsk = Task {
            let c = await catalog()
            let app = r.app, others = bundleIDs
            let plan = await Task.detached { Installer.shared.planUninstall(app, cask: c.cask(for: app), others: others) }.value
            if !Task.isCancelled { uninstallPlan = plan }
        }
    }

    /// 这台 Mac 上装着的 App 的标识
    var bundleIDs: Set<String> { Set(results.map(\.app.bundleID)) }

    /// 退出了又被它自己的启动项拉起来的（进程换了一个）：先停掉启动项，再等它退。
    /// 没退过的不能这么停，那等于强制退出，会丢没保存的东西
    func stopRespawn(_ plan: UninstallPlan, was: Set<pid_t>) async {
        let now = NSRunningApplication.runningApplications(withBundleIdentifier: plan.app.bundleID)
        guard !now.isEmpty, !was.isEmpty, now.allSatisfy({ !was.contains($0.processIdentifier) }), !plan.startupLabels.isEmpty else { return }
        let labels = Array(plan.startupLabels.values)
        await Task.detached { for l in labels { _ = StartupStore.launchctl(["bootout", "\(StartupStore.userDomain)/\(l)"]) } }.value
        for r in NSRunningApplication.runningApplications(withBundleIdentifier: plan.app.bundleID) { r.terminate() }
        for _ in 0..<20 where Installer.isRunning(plan.app.bundleID) { try? await Task.sleep(nanoseconds: 250_000_000) }
    }
    func pids(_ bundleID: String) -> Set<pid_t> { Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier)) }

    /// App 在运行时先让它退出（和还原一样）；退不掉就不卸载
    func quitFirst(_ bundleID: String, name: String, plan: UninstallPlan? = nil) async -> Bool {
        guard Installer.isRunning(bundleID) else { return true }
        let was = pids(bundleID)
        for r in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) { r.terminate() }
        for _ in 0..<40 where Installer.isRunning(bundleID) { try? await Task.sleep(nanoseconds: 250_000_000) }
        if let plan { await stopRespawn(plan, was: was) }
        if Installer.isRunning(bundleID) {
            notice = L10n.t("\(name) 没有退出，可能有没保存的内容。", "\(name) did not quit, maybe because of unsaved work.")
            return false
        }
        return true
    }

    func uninstall(_ plan: UninstallPlan) async {
        uninstallPlan = nil
        guard await quitFirst(plan.app.bundleID, name: plan.app.title, plan: plan) else { return }
        do {
            _ = try await Task.detached { try Installer.shared.uninstall(plan) }.value
            results.removeAll { $0.app.path == plan.app.path }
            rowStates[plan.app.path] = nil
            notice = L10n.t("已卸载 \(plan.app.title)。3 天内可以在右上角的「记录」里撤销。", "\(plan.app.title) was uninstalled. You can undo it in History for 3 days.")
            noticeToUpdates = true
            reloadRecords()
            refreshBackupSize()
        } catch {
            notice = L10n.t("没卸载：\(error)", "Not uninstalled: \(error)")
        }
    }

    func askUninstall(_ rs: [CheckResult]) {
        let apps = rs.map(\.app).filter { Installer.canUninstall($0) }
        guard !apps.isEmpty else { return }
        if apps.count == 1, let r = rs.first(where: { $0.app.path == apps[0].path }) { askUninstall(r); return }
        ui(.open_uninstall)
        uninstallAsk?.cancel()
        uninstallAsk = Task {
            let c = await catalog()
            let pairs = apps.map { ($0, c.cask(for: $0)) }, others = bundleIDs
            let plans = await Task.detached { pairs.map { Installer.shared.planUninstall($0.0, cask: $0.1, others: others) } }.value
            if !Task.isCancelled { uninstallBatch = UninstallBatch(plans: plans) }
        }
    }

    /// 一个个来：先让在运行的退出，退不掉的跳过；每个都单独记一条，3 天内能逐个撤销。
    /// 返回卸掉了的路径，界面据此退出选择。
    @discardableResult
    func uninstall(_ batch: UninstallBatch) async -> Set<String> {
        uninstallBatch = nil
        ui(.uninstall_many)
        var done = Set<String>(), skipped: [String] = [], failed: [String] = []
        uninstalling = (0, batch.plans.count)
        for (i, plan) in batch.plans.enumerated() {
            let name = displayName(plan.app)
            if Installer.isRunning(plan.app.bundleID) {
                let was = pids(plan.app.bundleID)
                for r in NSRunningApplication.runningApplications(withBundleIdentifier: plan.app.bundleID) { r.terminate() }
                for _ in 0..<40 where Installer.isRunning(plan.app.bundleID) { try? await Task.sleep(nanoseconds: 250_000_000) }
                await stopRespawn(plan, was: was)
            }
            if Installer.isRunning(plan.app.bundleID) { skipped.append(name) }
            else {
                do {
                    _ = try await Task.detached { try Installer.shared.uninstall(plan) }.value
                    done.insert(plan.app.path)
                    results.removeAll { $0.app.path == plan.app.path }
                    rowStates[plan.app.path] = nil
                } catch { failed.append(name) }
            }
            uninstalling = (i + 1, batch.plans.count)
        }
        uninstalling = nil
        var parts = [L10n.t("已卸载 \(done.count) 个 App，3 天内可以在右上角的「记录」里逐个撤销。", "Uninstalled \(done.count) apps. Undo any of them in History for 3 days.")]
        if !skipped.isEmpty { parts.append(L10n.t("\(skipped.joined(separator: "、")) 没有退出，没卸载。", "\(skipped.joined(separator: ", ")) did not quit.")) }
        if !failed.isEmpty { parts.append(L10n.t("\(failed.joined(separator: "、")) 没卸载成。", "\(failed.joined(separator: ", ")) could not be uninstalled.")) }
        notice = parts.joined(separator: " ")
        noticeToUpdates = true
        reloadRecords()
        refreshBackupSize()
        return done
    }

    func restoreUninstall(_ rec: Record) async {
        do {
            _ = try await Task.detached { try Installer.shared.restoreUninstall(rec.id) }.value
            notice = rec.backupPath?.hasPrefix(Addons.box) == true ? L10n.t("\(rec.appName) 的东西已放回，重启后生效。", "\(rec.appName) items are back. Restart to use them.")
                : L10n.t("\(rec.appName) 已放回原处，设置也一起放回了。", "\(rec.appName) is back, with its settings.")
            addonsSeen = nil
            reloadRecords()
            refreshBackupSize()
            await check()
        } catch {
            notice = "\(error)"
        }
    }

}


/// 检查进度的小缓冲：后台线程不停地加，到点了才让主线程取一次
final class ProgressBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var done = 0, total = 0
    private var lives: [String: Bool] = [:]
    private var lastFlush = Date.distantPast
    /// 返回 true 表示该交给界面了
    func add(_ d: Int, _ t: Int, _ live: (String, Bool)?) -> Bool {
        lock.lock(); defer { lock.unlock() }
        done = max(done, d); total = t
        if let (k, v) = live { lives[k] = v }
        let now = Date()
        guard d >= t || now.timeIntervalSince(lastFlush) >= 0.15 else { return false }
        lastFlush = now
        return true
    }
    func drain() -> (Int, Int, [String: Bool]) {
        lock.lock(); defer { lock.unlock() }
        let out = (done, total, lives); lives = [:]
        return out
    }
}


/// 检查进度：只给开场动画和「正在检查」那一行用
final class CheckTick: ObservableObject {
    static let shared = CheckTick()
    @Published var progress: (done: Int, total: Int) = (0, 0)
    @Published var live: [String: Bool] = [:]
}
