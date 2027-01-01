import SwiftUI
import AppKit
import Network
import UniformTypeIdentifiers
import UpkeepCore

// 随手用（第四十一轮，12-26 作者「小的工具可以再多一点」「争取让他从周活变日活」）。
// 主场在菜单栏面板：点一下图标、再点一下就办完，不用开窗口。主窗口里那一页是同一套，给人认识它们用。

enum Tool: String, CaseIterable, Identifiable {
    case mic, awake, wrap, net, ip, check, drives, wipe, battery, color
    case sound, desk, off, traffic, qr
    case translate, timer, password
    case ai, pure, site
    case convert, zones, days, words, opens, fix, about, pixels, typing
    /// 摆出来的九个：有电池的看电池，台式机换成取色
    static let shown: [Tool] = [.mic, .awake, .wrap, .net, .ip, .check, .drives, .wipe, Battery.exists ? .battery : .color]
    /// 菜单栏面板第二屏：位置固定，前九个不挪地方，手熟的人不用重新找
    static let deskWorks = Env.snapshot ? ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_NODESK"] == nil : DeskIcons.works
    static let canTranslate: Bool = { if #available(macOS 15, *) { return true }; return false }()
    static let more: [[Tool]] = [[.ai, .pure, .site, .traffic], (canTranslate ? [.translate] : []) + [.words, .convert, .zones, .days, .timer, .qr, .password] + (Battery.exists ? [.color] : []), [.typing, .fix, .opens, .about, .pixels, .sound, .off] + (deskWorks ? [.desk] : [])]
    /// 主窗口里按场合分的四组；测网速、文件、固定输入法、AI 服务在最上面单独放
    static let online: [Tool] = [.check, .traffic, .pure]
    static let away: [Tool] = [.mic] + (deskWorks ? [.desk] : []) + [.sound, .awake, .off, .wrap]
    static let daily: [Tool] = (canTranslate ? [.translate] : []) + [.words, .convert, .zones, .days, .timer, .qr, .password, .color]
    static let cares: [Tool] = [.fix, .drives, .wipe, .opens, .about, .pixels]
    static let listed = online + away + daily + cares
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .mic: return "mic"
        case .awake: return "cup.and.saucer"
        case .wrap: return "moon.stars"
        case .drives: return "eject"
        case .wipe: return "sparkles.rectangle.stack"
        case .net: return "gauge.with.dots.needle.67percent"
        case .ip: return "network"
        case .check: return "stethoscope"
        case .battery: return "battery.75percent"
        case .color: return "eyedropper"
        case .sound: return "speaker.wave.2"
        case .desk: return "menubar.dock.rectangle"
        case .off: return "display"
        case .traffic: return "arrow.up.arrow.down"
        case .qr: return "qrcode"
        case .translate: return "character.bubble"
        case .timer: return "timer"
        case .ai: return "bubble.left.and.text.bubble.right"
        case .pure: return "checkmark.shield"
        case .site: return "globe"
        case .password: return "key"
        case .convert: return "arrow.left.arrow.right"
        case .zones: return "clock"
        case .days: return "calendar"
        case .words: return "text.alignleft"
        case .opens: return "cursorarrow.click.2"
        case .fix: return "bandage"
        case .about: return "laptopcomputer"
        case .pixels: return "circle.grid.3x3"
        case .typing: return "keyboard"
        }
    }
    var lit: String { self == .mic ? "mic.slash.fill" : self == .awake ? "cup.and.saucer.fill" : self == .wrap ? "moon.stars.fill" : icon }
    var name: String {
        switch self {
        case .mic: return L10n.t("麦克风静音", "Mute Mic")
        case .awake: return L10n.t("保持唤醒", "Stay Awake")
        case .wrap: return L10n.t("全部退出", "Quit All")
        case .drives: return L10n.t("推出磁盘", "Eject Disks")
        case .wipe: return L10n.t("擦屏幕", "Clean Screen")
        case .net: return L10n.t("测网速", "Speed Test")
        case .ip: return L10n.t("IP 地址", "IP Address")
        case .check: return L10n.t("断网自查", "Network Check")
        case .battery: return L10n.t("电池", "Battery")
        case .color: return L10n.t("取色", "Pick Color")
        case .sound: return L10n.t("声音输出", "Sound Output")
        case .desk: return L10n.t("藏桌面图标", "Hide Desktop Icons")
        case .off: return L10n.t("关屏幕", "Screen Off")
        case .traffic: return L10n.t("谁在用网", "Network Use")
        case .qr: return L10n.t("二维码", "QR Code")
        case .translate: return L10n.t("翻译", "Translate")
        case .timer: return L10n.t("倒计时", "Timer")
        case .password: return L10n.t("生成密码", "New Password")
        case .ai: return L10n.t("AI 服务", "AI Services")
        case .pure: return L10n.t("IP 纯净度", "IP Reputation")
        case .site: return L10n.t("查网站", "Check a Site")
        case .convert: return L10n.t("换算", "Converter")
        case .zones: return L10n.t("那边几点", "Time Zones")
        case .days: return L10n.t("算日子", "Count Days")
        case .words: return L10n.t("整理文字", "Tidy Text")
        case .opens: return L10n.t("默认用谁打开", "Default Apps")
        case .fix: return L10n.t("小毛病", "Quick Fixes")
        case .about: return L10n.t("本机信息", "About This Mac")
        case .pixels: return L10n.t("查屏幕", "Check Screen")
        case .typing: return L10n.t("固定输入法", "Keep My Keyboard")
        }
    }
    /// 主窗口里多说一句：什么时候用、会怎样
    var story: String {
        switch self {
        case .mic: return L10n.t("哪个会议软件都听不到你，换了耳机也一样", "No meeting app can hear you, even if you switch headsets")
        case .awake: return L10n.t("下载、演示、看长文时屏幕一直亮着，到点自己停", "Keeps the screen on for downloads, slides or long reads, then stops on time")
        case .wrap: return L10n.t("开着的 App 一次退完，明天一起开回来", "Quit everything at once, then bring it all back tomorrow")
        case .drives: return L10n.t("移动硬盘、U 盘和安装盘一次推出，拔线就走", "Eject every external drive and installer disk, then unplug and go")
        case .wipe: return L10n.t("屏幕全黑，灰尘看得清；擦键盘时也不会乱打字", "A black screen shows the dust, and wiping the keys types nothing")
        case .net: return L10n.t("十秒看出是网慢还是网站慢，一次用一两百兆流量", "Ten seconds to tell if it’s your network. Uses 100 to 200 MB")
        case .ip: return L10n.t("本机、公网、路由器的地址和信号强弱，点一下就拷贝", "Local, public and router addresses plus signal strength. Click to copy")
        case .check: return L10n.t("打不开网页时，看断在 Wi‑Fi、宽带还是代理", "When pages won’t load, see if it’s Wi‑Fi, your provider or a proxy")
        case .battery: return L10n.t("充电有多快、还能用多久、电池老了多少", "How fast it charges, how long it lasts and how it has aged")
        case .color: return L10n.t("点屏幕上任何一处，颜色值就拷贝好了", "Click anywhere on screen to copy its color value")
        case .sound: return L10n.t("在音箱、耳机和显示器之间换", "Switch between speakers, headphones and displays")
        case .desk: return L10n.t("投屏、截图时桌面是干净的，文件都还在", "A clean desktop for sharing and screenshots. Your files stay put")
        case .off: return L10n.t("屏幕马上黑，接着电源时下载和任务接着跑", "The screen goes dark at once. On power, downloads and tasks keep running")
        case .traffic: return L10n.t("看哪个 App 正在占着网速", "See which apps are using your bandwidth")
        case .qr: return L10n.t("粘贴一个网址，手机一扫就打开", "Paste a link, then scan it with your phone")
        case .translate: return L10n.t("粘贴一段外语，马上看懂；写中文就翻成外语", "Paste foreign text to read it, or write yours to translate it")
        case .timer: return L10n.t("菜单栏里倒着数，到点在屏幕上叫你", "Counts down in the menu bar and tells you on screen when time’s up")
        case .ai: return L10n.t("ChatGPT、Claude、Gemini 这些现在能不能用，一次看完", "See at once which AI services work from this Mac right now")
        case .pure: return L10n.t("看你的 IP 会不会被网站当成机房、代理或坏人", "See if sites may treat your IP as a server, a proxy or an attacker")
        case .site: return L10n.t("某个网站打不开，看是它坏了还是你这边的事", "When one site won’t open, see if it’s them or you")
        case .password: return L10n.t("随机生成一个好密码，拷贝走就行，常新不留底", "Make a strong random password and copy it. Freshen never keeps it")
        case .convert: return L10n.t("汇率、尺寸、重量、温度，填个数就换好", "Currency, size, weight and temperature. Type a number and it’s done")
        case .zones: return L10n.t("几个城市一起看，拖一下就知道约几点合适", "See several cities at once and drag to find a time that works")
        case .days: return L10n.t("两个日子隔几天，过多少天是哪天", "Days between two dates, or the date after so many days")
        case .words: return L10n.t("去掉格式、接上断行、数字数", "Drop formatting, join broken lines and count words")
        case .opens: return L10n.t("双击 PDF、图片、网页时，由你定用哪个 App", "Choose which app opens PDFs, images, web pages and more")
        case .fix: return L10n.t("输入法、访达、粘贴卡住了，只重启那一处，不用重启 Mac", "When input, Finder or paste gets stuck, restart just that part, not the Mac")
        case .about: return L10n.t("型号、芯片、内存、序列号，报修和转卖时一次拷走", "Model, chip, memory and serial number to copy for repairs or resale")
        case .typing: return L10n.t("切到哪个 App，都先换成你要的输入法", "Switch to any app and your input source is already selected")
        case .pixels: return L10n.t("整屏换颜色，坏点和漏光看得清，买新屏时用", "Full‑screen colors reveal dead pixels and glow. Handy for a new display")
        }
    }
}

@MainActor final class ToolBox: ObservableObject {
    static let shared = ToolBox()
    /// 正展开在说的那一个
    @Published var focus: Tool?
    @Published var awake = false
    @Published var until: Date?
    @Published var muted = false
    @Published var micReady = true
    @Published var drives: [Drives.Drive] = []
    @Published var ejecting = false
    @Published var stuck: [String] = []
    /// 推不出时是谁占着
    @Published var holders: [String] = []
    @Published var ejected = 0
    @Published var testing = false
    @Published var net: NetSpeed?
    @Published var netAsk = false
    @Published var netFailed = false
    @Published var netLast: NetSpeed.Last?
    @Published var users: [NetUse.User]?
    @Published var usersFailed = false
    @Published var outs: [SoundOut.Device] = []
    @Published var out: String?
    @Published var deskHidden = false
    @Published var deskFailed = false
    @Published var qrText = ""
    /// 菜单栏面板翻到第二屏
    @Published var second = false
    /// 正在量谁在用网
    @Published var measuring = false
    private var glancing = false, glancedAt = Date.distantPast
    @Published var accessories: [Accessory] = []
    @Published var recent: [Recent.File] = []
    @Published var recentOn = UserDefaults.standard.bool(forKey: "toolRecent") || UserDefaults.standard.bool(forKey: Model.spaceDownloadsKey)
    @Published var open: [OpenApp] = []
    @Published var going = Set<String>()
    @Published var wrapping = false
    @Published var unsaved: [String] = []
    @Published var comeBack: [String] = []
    @Published var info: NetInfo?
    @Published var asking = false
    @Published var checked: NetCheck.Result?
    @Published var checking = false
    @Published var battery: Battery?
    @Published var hex: String?
    @Published var copied: String?
    struct OpenApp: Identifiable, Equatable { let path: String, name: String, busy: Bool; var id: String { path } }

    var shownAt = Date.distantPast
    private var batteryAt = Date.distantPast, timer: Timer?, began = false
    private let path = NWPathMonitor()
    static let hoursKey = "toolAwakeHours"
    /// 0 是一直开着
    var hours: Double { get { UserDefaults.standard.object(forKey: Self.hoursKey) as? Double ?? 2 } set { UserDefaults.standard.set(newValue, forKey: Self.hoursKey) } }

    func ui(_ a: TelemetryEvent.UIAction) { Telemetry.shared.track(.ui(a)) }

    func begin() {
        guard !began else { return }
        began = true
        path.start(queue: .global(qos: .utility))
        readAudio(); Clock.shared.resume(); TypingBox.shared.begin()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in ScreenOff.shared.release() }
        AudioWork.queue.async {
            SoundOut.watch(on: AudioWork.queue) { AudioWork.read() }
            Mic.watch(on: AudioWork.queue) {
                // 静音时新接上的耳机也跟着静音
                if Mic.held, AudioWork.wasMuted, Mic.muted == false { _ = Mic.mute() }
                AudioWork.read()
            }
        }
    }
    /// 麦克风静没静音、声音从哪出来。要隔着进程问系统的声音服务，刚插拔耳机、蓝牙刚连上时能等一两秒，所以都在后台那一条线上问
    func readAudio() { AudioWork.queue.async { AudioWork.read() } }
    fileprivate func heard(_ m: Bool?, _ l: [SoundOut.Device], _ c: String?) {
        if micReady != (m != nil) { micReady = m != nil }
        if muted != (m == true) { muted = m == true }
        if outs != l { outs = l }
        if out != c { out = c }
    }
    var outName: String? { outs.first { $0.id == out }?.name }
    func play(_ d: SoundOut.Device) { ui(.tool_sound); AudioWork.queue.async { SoundOut.use(d.id); AudioWork.read() } }

    func setDesk(_ on: Bool) {
        ui(.tool_desk)
        let ok = DeskIcons.hide(on)
        withAnimation(.snappy(duration: 0.2)) { deskFailed = !ok; deskHidden = DeskIcons.hidden }
    }
    /// 接着电源才让任务接着跑；没接电源照常睡，不把电池耗光
    var onPower: Bool { battery?.plugged ?? !Battery.exists }
    func screenOff() {
        ui(.tool_off)
        if Battery.exists ? Battery.look(health: battery?.health ?? 0)?.plugged == true : true { ScreenOff.shared.hold() }
        // 等手离开鼠标，不然刚黑就又亮了
        Task { try? await Task.sleep(nanoseconds: 1_200_000_000); await Task.detached { ScreenOff.dark() }.value }
    }
    /// 谁在用网：点开量一次，不一直跟着量
    func lookUsers(after: Double = 0) {
        guard !measuring, !Env.snapshot else { return }
        measuring = true
        if after == 0 { users = nil; usersFailed = false }
        Task {
            if after > 0 { try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000)) }
            let r = await Task.detached(priority: .userInitiated) { NetUse.look() }.value
            withAnimation(.snappy(duration: 0.3)) { usersFailed = r == nil; users = r ?? users; measuring = false }
        }
    }
    func quit(_ u: NetUse.User) {
        ui(.tool_traffic_quit)
        NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == u.id }.forEach { $0.terminate() }
        lookUsers(after: 1.5)
    }
    func canQuit(_ u: NetUse.User) -> Bool {
        u.app && u.id != Bundle.main.bundlePath && NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == u.id && $0.activationPolicy == .regular }
    }
    /// 主窗口那一页打开时：通不通、信号怎么样自己看好，不用点。半分钟内不重查；公网地址要问外面，等他点
    func glance() {
        guard !Env.snapshot, !glancing, !checking, Date().timeIntervalSince(glancedAt) > 30 else { return }
        glancing = true
        Task {
            var i = await Task.detached(priority: .userInitiated) { NetInfo.look() }.value
            if let o = info, o.local == i.local, o.router == i.router { i.wide = o.wide; i.country = o.country }
            info = i
            let r = await NetCheck.quick()
            withAnimation(.snappy(duration: 0.25)) { checked = r }
            glancing = false; glancedAt = Date()
        }
    }

    /// 每次打开面板看一眼现在的样子
    func refresh() {
        readAudio()
        deskFailed = false
        if netLast == nil { netLast = NetSpeed.last }
        if focus == .wrap, !wrapping { readOpen() }
        copied = nil
        if Battery.exists { readBattery() }
        // 上次看的地址、上次查的结果可能已经不对了
        if focus == .ip || focus == .check { focus = nil }
        let wantRecent = recentOn, wantBattery = Date().timeIntervalSince(batteryAt) > 180
        if wantBattery { batteryAt = Date() }
        Task {
            let (h, b) = await Task.detached(priority: .userInitiated) { (DeskIcons.hidden, WrapUp.toReopen(WrapUp.last, running: Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }))) }.value
            if !wrapping, comeBack != b { comeBack = b }
            if deskHidden != h { deskHidden = h }
            let (d, r) = await Task.detached(priority: .userInitiated) { (Drives.look(), wantRecent ? Recent.look() : []) }.value
            if !ejecting { drives = d }
            recent = r
            if wantBattery { accessories = await Task.detached(priority: .utility) { Accessory.look() }.value }
        }
    }

    func isOn(_ t: Tool) -> Bool { t == .mic ? muted : t == .awake ? awake : t == .desk ? deskHidden : t == .timer ? Clock.shared.left != nil : t == .typing ? TypingBox.shared.rules.on : false }
    func isBusy(_ t: Tool) -> Bool { t == .drives ? ejecting : t == .net ? testing : t == .ip ? asking : t == .check ? checking : t == .wrap ? wrapping : t == .ai ? NetDesk.shared.aiBusy : t == .traffic ? measuring : t == .pure ? NetDesk.shared.pureBusy : t == .site ? NetDesk.shared.siteBusy : false }
    /// 图标底下那行：现在的样子
    func state(_ t: Tool) -> String {
        switch t {
        case .mic: return !micReady ? L10n.t("这只不支持", "Not supported") : muted ? L10n.t("已静音", "Muted") : L10n.t("开着", "On")
        case .awake: return awake ? until.map { L10n.t("到 \(Fmt.time($0))", "Until \(Fmt.time($0))") } ?? L10n.t("一直开着", "Always") : L10n.t("关着", "Off")
        case .wrap: return comeBack.isEmpty ? L10n.t("下班时用", "End of day") : L10n.t("可开回 \(comeBack.count) 个", "\(comeBack.count) to reopen")
        case .drives: return drives.isEmpty ? L10n.t("没有插着", "None") : L10n.t("插着 \(drives.count) 个", "\(drives.count) connected")
        case .wipe: return L10n.t("和键盘", "And keys")
        case .net: return testing ? L10n.t("正在测", "Testing") : net.map { L10n.t("\(Int($0.down)) 兆", "\(Int($0.down)) Mbps") } ?? L10n.t("十秒", "10 seconds")
        case .sound: return outName ?? L10n.t("没有", "None")
        case .desk: return deskHidden ? L10n.t("藏着", "Hidden") : L10n.t("关着", "Off")
        case .off: return onPower ? L10n.t("任务接着跑", "Tasks keep going") : L10n.t("省电", "Saves power")
        case .traffic: return focus == .traffic && !measuring ? users?.first.map(name) ?? L10n.t("点开看", "Show") : L10n.t("点开看", "Show")
        case .qr: return L10n.t("网址传到手机", "Link to phone")
        case .translate: return L10n.t("粘贴就翻", "Paste and read")
        case .timer: return Clock.shared.left.map(Countdown.text) ?? L10n.t("到点叫你", "Alerts you")
        case .password: return L10n.t("不留底", "Never kept")
        case .ai: return NetDesk.shared.aiLine
        case .pure: return NetDesk.shared.pureLine
        case .site: return L10n.t("它坏了还是我", "Them or you")
        case .convert: return L10n.t("汇率和单位", "Money and units")
        case .zones: return L10n.t("约时间用", "Plan a call")
        case .days: return L10n.t("隔几天", "Days between")
        case .words: return L10n.t("去格式、接断行", "Plain and joined")
        case .opens: return L10n.t("双击归谁", "Who opens what")
        case .fix: return L10n.t("哪卡重启哪", "Restart one part")
        case .about: return L10n.t("报配置用", "Specs to share")
        case .pixels: return L10n.t("找坏点", "Find dead pixels")
        case .typing: return TypingBox.shared.rules.on ? L10n.t("开着", "On") : L10n.t("关着", "Off")
        case .ip: return info?.local ?? L10n.t("点开看", "Show")
        case .check: return checking ? L10n.t("正在查", "Checking") : checked.map { if case .fine = $0 { return L10n.t("正常", "Fine") }; return L10n.t("有问题", "Problem") } ?? L10n.t("断在哪", "Find the break")
        case .battery: return battery.map { $0.charging ? L10n.t("\($0.percent)% 充电中", "\($0.percent)% charging") : "\($0.percent)%" } ?? L10n.t("点开看", "Show")
        case .color: return hex ?? L10n.t("拷贝色值", "Copy value")
        }
    }
    func name(_ u: NetUse.User) -> String { u.system ? L10n.t("系统后台", "macOS") : u.app ? Model.current?.appName(u.id) ?? PermissionsPage.fileName(u.id) : u.id }
    /// 侧栏那一行
    var line: String {
        if muted { return L10n.t("麦克风已静音", "Mic muted") }
        if awake { return L10n.t("屏幕一直亮着", "Staying awake") }
        if deskHidden { return L10n.t("桌面图标藏着", "Desktop icons hidden") }
        return L10n.t("网络、文件、换算", "Network, files, more")
    }

    func tap(_ t: Tool) {
        Tips.shared.used(t)
        withAnimation(.snappy(duration: 0.25)) {
            switch t {
            case .mic: toggleMic()
            case .awake: if awake { stopAwake(); focus = nil } else { startAwake(hours); focus = .awake }
            case .wrap:
                if focus == .wrap, !wrapping { focus = nil } else { focus = .wrap; unsaved = []; if !wrapping { readOpen() } }
            case .drives: focus = .drives; ejectAll()
            case .wipe: focus = nil; ui(.tool_wipe); WipeScreen.shared.start()
            case .net:
                focus = .net
                if path.currentPath.isExpensive { netAsk = true } else { test() }
            case .ip: if focus == .ip { focus = nil } else { focus = .ip; readInfo() }
            case .check: focus = .check; checkNet()
            case .sound: focus = focus == .sound ? nil : .sound; readAudio()
            case .desk: setDesk(!deskHidden); focus = deskFailed ? .desk : nil
            case .off: focus = nil; screenOff()
            case .traffic: if focus == .traffic { focus = nil } else { focus = .traffic; ui(.tool_traffic); lookUsers() }
            case .qr: if focus == .qr { focus = nil } else { focus = .qr; ui(.tool_qr) }
            case .translate: if focus == .translate { focus = nil } else { focus = .translate; ui(.tool_translate) }
            case .timer: focus = focus == .timer ? nil : .timer
            case .password: if focus == .password { focus = nil } else { focus = .password; ui(.tool_password); PasswordPane.fresh() }
            case .ai: if focus == .ai { focus = nil } else { focus = .ai; NetDesk.shared.openAI() }
            case .pure: if focus == .pure { focus = nil } else { focus = .pure; NetDesk.shared.openPure() }
            case .site: focus = focus == .site ? nil : .site
            case .convert: if focus == .convert { focus = nil } else { focus = .convert; ui(.tool_convert); DeskBox.shared.readRates() }
            case .zones: if focus == .zones { focus = nil } else { focus = .zones; ui(.tool_zones); DeskBox.shared.ahead = 0 }
            case .days: if focus == .days { focus = nil } else { focus = .days; ui(.tool_days) }
            case .words: if focus == .words { focus = nil } else { focus = .words; ui(.tool_words) }
            case .opens: if focus == .opens { focus = nil } else { focus = .opens; ui(.tool_opens); DeskBox.shared.readOpens() }
            case .fix: if focus == .fix { focus = nil } else { focus = .fix; ui(.tool_fix); DeskBox.shared.fixed = [:] }
            case .about: if focus == .about { focus = nil } else { focus = .about; ui(.tool_about); DeskBox.shared.readMac() }
            case .typing: focus = focus == .typing ? nil : .typing
            case .pixels: focus = nil; ui(.tool_pixels); PixelCheck.shared.start()
            case .battery: if focus == .battery { focus = nil } else { focus = .battery; ui(.tool_battery); readBattery() }
            case .color:
                focus = nil; ui(.tool_color)
                NSColorSampler().show { c in
                    guard let c = c?.usingColorSpace(.sRGB) else { return }
                    let h = String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
                    MainActor.assumeIsolated { ToolBox.shared.hex = h; ToolBox.shared.copy(h) }
                }
            }
        }
    }

    func toggleMic() {
        guard micReady else { focus = .mic; return }
        ui(.tool_mic); focus = nil
        let was = muted
        AudioWork.queue.async {
            var ok = true
            if was { Mic.unmute() } else { ok = Mic.mute() }
            AudioWork.read()
            if !ok { DispatchQueue.main.async { MainActor.assumeIsolated { withAnimation(.snappy(duration: 0.25)) { ToolBox.shared.focus = .mic } } } }
        }
    }

    func startAwake(_ h: Double) {
        ui(.tool_awake); hours = h
        timer?.invalidate(); timer = nil
        awake = KeepAwake.shared.start(hours: h > 0 ? h : nil)
        until = awake && h > 0 ? Date().addingTimeInterval(h * 3600) : nil
        if until != nil { timer = .scheduledTimer(withTimeInterval: h * 3600, repeats: false) { _ in MainActor.assumeIsolated { ToolBox.shared.stopAwake() } } }
    }
    func stopAwake() { KeepAwake.shared.stop(); timer?.invalidate(); timer = nil; awake = false; until = nil; if focus == .awake { focus = nil } }

    func ejectAll() {
        guard !ejecting else { return }
        stuck = []; ejected = 0; ejecting = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> (Int, [Drives.Drive]) in let l = Drives.look(); return (l.count, l.isEmpty ? [] : Drives.eject(l)) }.value
            if r.0 > 0 { ui(.tool_drives) }
            holders = await Task.detached(priority: .userInitiated) { Array(NSOrderedSet(array: r.1.flatMap { FileJob.holding(URL(fileURLWithPath: $0.path)) })) as? [String] ?? [] }.value
            withAnimation(.snappy(duration: 0.25)) { ejected = r.0 - r.1.count; stuck = r.1.map(\.name); drives = r.1; ejecting = false }
        }
    }

    func test() {
        guard !testing else { return }
        ui(.tool_net); netAsk = false; netFailed = false; net = nil; testing = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { NetSpeed.measure() }.value
            if let r { netLast = .init(speed: r, at: Date()); NetSpeed.last = netLast }
            withAnimation(.snappy(duration: 0.25)) { net = r; netFailed = r == nil; testing = false }
        }
    }

    func readInfo() {
        guard !asking else { return }
        ui(.tool_ip); asking = true
        Task {
            let old = await Task.detached(priority: .userInitiated) { NetInfo.look() }.value
            info = old
            if let o = await NetInfo.outside() { info?.wide = o.ip; info?.country = o.country }
            asking = false
        }
    }
    func checkNet() {
        guard !checking else { return }
        ui(.tool_check); checking = true; checked = nil
        Task { let r = await NetCheck.run(); withAnimation(.snappy(duration: 0.25)) { checked = r; checking = false } }
    }
    func readBattery() {
        let h = battery?.health
        Task { battery = await Task.detached(priority: .utility) { Battery.look(health: h) }.value }
    }
    /// 密码打上记号，剪贴板历史一类的 App 就不会存下来
    func copy(_ s: String, secret: Bool = false) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        if secret { NSPasteboard.general.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
        withAnimation(.snappy(duration: 0.2)) { copied = s }
        Task { try? await Task.sleep(nanoseconds: 1_600_000_000); if copied == s { withAnimation(.snappy(duration: 0.2)) { copied = nil } } }
    }

    func readOpen() {
        let m = Model.current
        open = WrapUp.open().map { OpenApp(path: $0.path, name: m?.appName($0.path) ?? ($0.path as NSString).lastPathComponent, busy: $0.busy) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let keep = WrapUp.keep
        going = Set(open.filter { !$0.busy && !keep.contains($0.path) }.map(\.path))
    }
    func flip(_ a: OpenApp) {
        var keep = WrapUp.keep
        if going.contains(a.path) { going.remove(a.path); if !a.busy { keep.insert(a.path) } } else { going.insert(a.path); keep.remove(a.path) }
        WrapUp.keep = keep
    }
    /// 只请它们退出，不强退：有没保存的，它自己会问
    func wrapUp() {
        let go = going
        guard !go.isEmpty, !wrapping else { return }
        ui(.tool_wrap); wrapping = true
        Task {
            let l = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && go.contains($0.bundleURL?.path ?? "") }
            l.forEach { $0.terminate() }
            for _ in 0..<48 where l.contains(where: { !$0.isTerminated }) { try? await Task.sleep(nanoseconds: 250_000_000) }
            let left = Set(l.filter { !$0.isTerminated }.compactMap { $0.bundleURL?.path }), gone = go.subtracting(left).sorted()
            if !gone.isEmpty { WrapUp.last = .init(paths: gone, at: Date()) }
            withAnimation(.snappy(duration: 0.3)) {
                unsaved = open.filter { left.contains($0.path) }.map(\.name)
                comeBack = gone; wrapping = false; readOpen()
            }
        }
    }
    func bringBack() {
        ui(.tool_wrap_reopen)
        let c = NSWorkspace.OpenConfiguration(); c.activates = false
        for p in comeBack { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: p), configuration: c) }
        WrapUp.last = nil
        withAnimation(.snappy(duration: 0.25)) { comeBack = []; focus = nil }
    }

    func turnOnRecent() {
        ui(.tool_recent); UserDefaults.standard.set(true, forKey: "toolRecent"); recentOn = true
        Task { recent = await Task.detached(priority: .userInitiated) { Recent.look() }.value }
    }

    /// 出图用的样子
    func sample(_ s: String) {
        let h = NSHomeDirectory(), now = Date()
        focus = s == "mic" ? nil : Tool(rawValue: s); muted = s == "mic"; awake = s == "awake"; until = awake ? now.addingTimeInterval(7200) : nil
        drives = [.init(name: "T7 Shield", path: "/Volumes/T7 Shield")]
        accessories = [.init(id: "1", name: "妙控板", kind: .trackpad, percent: 9), .init(id: "2", name: "妙控键盘", kind: .keyboard, percent: 59), .init(id: "3", name: "AirPods Pro", kind: .headphones, percent: 82)]
        recentOn = s != "off"
        let files: [(String, Double)] = [("户型图.pdf", 300), ("装修预算.xlsx", 5000), ("京都行程.zip", 40000), ("全家福.jpg", 90000)]
        recent = !recentOn ? [] : files.map { f in Recent.File(path: h + "/Downloads/" + f.0, added: now.addingTimeInterval(-f.1)) }
        var i = NetInfo(); i.local = "192.168.1.23"; i.router = "192.168.1.1"; i.wide = "203.0.113.42"; i.country = "CN"; i.signal = -58; i.rate = 866; i.band = 5
        battery = .init(percent: 64, plugged: true, charging: true, watts: 41.2, adapter: 70, minutes: 52, health: 86, cycles: 248)
        checked = s == "check" ? .deadProxy("127.0.0.1:7890") : .fine(ms: 128)
        net = s == "net" ? .init(down: 234, up: 81, delay: 32, proxied: false) : nil
        netLast = s == "first" ? nil : .init(speed: .init(down: 234, up: 81, delay: 32, proxied: false), at: now.addingTimeInterval(-7300))
        if s != "ip" { i.wide = nil; i.country = nil }
        info = i
        users = [("/System/Applications/App Store.app", 18.2, 0.4), ("/Applications/Safari.app", 2.4, 0.2), ("/System/Applications/TV.app", 1.1, 0), ("/System/Applications/Mail.app", 0.1, 0.3)].map { .init(id: $0.0, app: true, system: false, down: $0.1, up: $0.2) }
        outs = [.init(id: "a", name: "AirPods Pro"), .init(id: "b", name: "MacBook Pro 扬声器"), .init(id: "c", name: "LG UltraFine")]; out = "a"
        deskHidden = s == "desk"; qrText = s == "qr" ? "https://freshen.gatheon.com/" : ""; second = s == "more"
        if s == "drives" { ejected = 1; drives = []; stuck = [] }
        if s == "wrap" || s == "back" {
            open = ["Safari", "Mail", "Notes", "Calendar", "Music", "Preview", "Maps", "Photos"].map { n in OpenApp(path: "/System/Applications/\(n).app", name: n, busy: n == "Music") }
                .map { $0.name == "Safari" ? OpenApp(path: "/Applications/Safari.app", name: "Safari", busy: false) : $0 }
            going = Set(open.filter { !$0.busy }.map(\.path))
        }
        comeBack = s == "back" ? open.map(\.path) : []
        if s == "back" { focus = .wrap }
        MoreSample.set(s); DeskBox.shared.sample(s); TypingBox.shared.sample(s); if s == "units" { focus = .convert }; if let f = focus, Tool.more.joined().contains(f) { second = true }; NetDesk.shared.sample(s); Tips.shared.sample(s)
    }
}

// MARK: - 界面

/// 一块能按的：铝，开着是绿玻璃
struct ToolKey: View {
    @ObservedObject private var box = ToolBox.shared
    @ObservedObject private var clock = Clock.shared
    let t: Tool
    @State private var hover = false
    var body: some View {
        let on = box.isOn(t)
        Button { box.tap(t) } label: {
            VStack(spacing: 3) {
                glyph(on, 18).frame(height: 24)
                Text(t.name).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
                Text(box.state(t)).font(.system(size: 10.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 74)
            .background { Slab(radius: 14, lit: on).brightness(hover ? 0.02 : 0) }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressIn()).onHover { hover = $0 }.help(t.story)
        .accessibilityLabel(t.name).accessibilityValue(box.state(t)).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder func glyph(_ on: Bool, _ size: CGFloat) -> some View {
        if box.isBusy(t) { Spinner(line: 2.2).frame(width: size, height: size) }
        else { Image(systemName: on ? t.lit : t.icon).font(.system(size: size, weight: .medium)).foregroundStyle(UP.accent).contentTransition(.symbolEffect(.replace)) }
    }
}
private struct PressIn: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.scaleEffect(configuration.isPressed ? 0.965 : 1).animation(.snappy(duration: 0.15), value: configuration.isPressed) }
}

/// 第二屏里的一格：图标和名字，开着的亮起来
private struct SlimKey: View {
    @ObservedObject private var box = ToolBox.shared
    @ObservedObject private var clock = Clock.shared
    @ObservedObject private var typing = TypingBox.shared
    let t: Tool
    @State private var hover = false
    var body: some View {
        let on = box.isOn(t)
        Button { box.tap(t) } label: {
            HStack(spacing: 7) {
                Group { if box.isBusy(t) { Spinner(line: 2).frame(width: 13, height: 13) } else { Image(systemName: on ? t.lit : t.icon).font(.system(size: 13, weight: .medium)).foregroundStyle(UP.accent) } }.frame(width: 20)
                let n = Text(t == .timer ? clock.left.map(Countdown.text) ?? t.name : t.name).monospacedDigit()
                ViewThatFits(in: .horizontal) {
                    n.font(.system(size: 12, weight: .medium)).lineLimit(1)
                    n.font(.system(size: 11, weight: .medium)).lineLimit(1)
                    n.font(.system(size: 10, weight: .medium)).lineLimit(2).lineSpacing(-1).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7).frame(height: 30).background { Slab(radius: 9, lit: on).brightness(hover ? 0.02 : 0) }.contentShape(Rectangle())
        }
        .buttonStyle(PressIn()).onHover { hover = $0 }.help(t.story).accessibilityLabel(t.name).accessibilityValue(box.state(t)).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 菜单栏面板里的那一段
struct ToolPanel: View {
    @ObservedObject private var box = ToolBox.shared
    /// 第二屏里点开的那一个占住整块，不和二十几个名字挤在一起
    private var open: Tool? { box.second ? box.focus.flatMap { Tool.more.joined().contains($0) && $0 != .off && $0 != .pixels && $0 != .color ? $0 : nil } : nil }
    private func opened(_ f: Tool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) { Image(systemName: f.icon).foregroundStyle(UP.accent); Text(f.name) }.font(.system(size: 14, weight: .semibold))
            ToolNote()
        }
    }
    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(zip([L10n.t("上网", "Online"), L10n.t("手边的事", "Everyday"), L10n.t("这台 Mac", "This Mac")], Tool.more)), id: \.0) { n, l in
                VStack(alignment: .leading, spacing: 4) {
                    Text(n).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 5) { ForEach(l) { SlimKey(t: $0) } }
                }
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !box.second { LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) { ForEach(Tool.shown) { ToolKey(t: $0) } } }
            else if let f = open { opened(f) } else { list }
            Button { if !box.second { box.ui(.tool_more) }; withAnimation(.snappy(duration: 0.25)) { if open != nil { box.focus = nil } else { box.second.toggle(); box.focus = nil } } } label: {
                HStack(spacing: 5) {
                    if box.second { Image(systemName: "chevron.left") }
                    Text(box.second ? L10n.t("返回", "Back") : L10n.t("还有 \(Tool.more.joined().count) 个", "\(Tool.more.joined().count) More Tools"))
                    if !box.second { Image(systemName: "chevron.right") }
                }
                .font(UP.small).foregroundStyle(UP.accent).frame(maxWidth: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open == nil { ToolNote() }
            DownloadRow()
            Batteries()
        }
    }
}

/// 点了以后要接着说的、接着挑的
struct ToolNote: View {
    @ObservedObject private var box = ToolBox.shared
    var body: some View {
        if let f = box.focus, ![.wipe, .color, .off, .pixels].contains(f) {
            VStack(alignment: .leading, spacing: 8) { content(f) }
                .font(UP.small).frame(maxWidth: .infinity, alignment: .leading)
                .padding(10).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                .transition(.opacity)
        }
    }
    func say(_ s: String) -> some View { Text(s).monospacedDigit().fixedSize(horizontal: false, vertical: true) }

    @ViewBuilder func content(_ f: Tool) -> some View {
        switch f {
        case .mic: say(L10n.t("正在用的这只麦克风不让系统静音，请在会议软件里静音。", "macOS can’t mute this microphone. Mute yourself in the meeting app instead."))
        case .awake:
            HStack(spacing: 6) {
                ForEach([1.0, 2, 5, 0], id: \.self) { h in
                    let on = box.awake && box.hours == h
                    Button { withAnimation(.snappy(duration: 0.2)) { box.startAwake(h) } } label: {
                        Text(h == 0 ? L10n.t("一直", "Always") : L10n.t("\(Int(h)) 小时", "\(Int(h)) h")).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? UP.accent : .primary)
                            .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 26)
                            .background(Capsule().fill(on ? UP.accentSoft : Color.primary.opacity(0.06))).contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            say(L10n.t("合上盖子还是会睡。", "Closing the lid still puts it to sleep.")).foregroundStyle(.secondary)
        case .drives:
            if box.ejecting { say(L10n.t("正在推出…", "Ejecting…")) }
            else if !box.stuck.isEmpty { say(L10n.t("「\(box.stuck.joined(separator: "、"))」还有文件开着，关掉再推出。", "Files are still open on \(box.stuck.joined(separator: ", ")). Close them, then eject.")).foregroundStyle(UP.warning); if !box.holders.isEmpty { HolderLine(l: box.holders, none: "") }; Button(L10n.t("再推一次", "Eject Again")) { box.ejectAll() }.buttonStyle(UPLink()) }
            else if box.ejected > 0 { say(L10n.t("推出了 \(box.ejected) 个，可以拔了。", "Ejected: \(box.ejected). Safe to unplug.")) }
            else { say(L10n.t("现在没有插着外接磁盘。", "No external disks are connected.")) }
        case .net:
            if box.netAsk {
                say(L10n.t("现在连的是手机热点，测一次要用一两百兆流量。", "You’re on a phone hotspot. A test uses 100 to 200 MB."))
                Button(L10n.t("还是测", "Test Anyway")) { box.test() }.buttonStyle(UPLink())
            } else if box.testing { say(L10n.t("正在测，大约十秒…", "Testing, about ten seconds…")) }
            else if let n = box.net {
                HStack(alignment: .firstTextBaseline, spacing: 18) { rate("arrow.down", n.down); rate("arrow.up", n.up); Spacer(minLength: 0) }
                say(verdict(n)).foregroundStyle(.secondary)
            } else if box.netFailed { say(L10n.t("没测出来，先看看有没有连上网。", "The test didn’t finish. Check that you’re online.")) }
        case .wrap: wrap
        case .wipe, .color, .off, .pixels: EmptyView()
        case .desk: say(L10n.t("系统没有照做，请在系统设置的「桌面与程序坞」里关掉「显示项目」。", "macOS didn’t apply it. In System Settings, open Desktop & Dock and turn off Show Items."))
        case .sound: SoundList()
        case .traffic: NetUsers()
        case .qr: QRPane()
        case .translate: TranslatePane()
        case .timer: TimerPane()
        case .password: PasswordPane()
        case .ai: AIPane()
        case .pure: PurePane()
        case .site: SitePane()
        case .convert: ConvertPane()
        case .zones: ZonesPane()
        case .days: DaysPane()
        case .words: WordsPane()
        case .opens: OpensPane()
        case .fix: FixPane()
        case .about: AboutPane()
        case .typing: TypingPane()
        case .ip:
            if let i = box.info {
                VStack(spacing: 5) {
                    if let v = i.local { address(L10n.t("本机", "This Mac"), v) } else { say(L10n.t("现在没连上网络。", "Not connected to a network.")) }
                    if let v = i.wide { address(place(i), v) } else if box.asking { row(L10n.t("公网", "Public")) { Text(L10n.t("正在问…", "Looking up…")).foregroundStyle(.secondary) } }
                    if let v = i.router { address(L10n.t("路由器", "Router"), v) }
                    if let s = i.strength { row("Wi‑Fi") { Text(signal(s) + (i.band.map { " · " + ($0 == 2 ? "2.4" : "\($0)") + " GHz" } ?? "")) } }
                }
                if i.tunnel || i.proxy != nil { say(L10n.t("开着代理或 VPN，公网地址是它的出口。", "A proxy or VPN is on, so the public address is its exit.")).foregroundStyle(.secondary) }
                if i.wide != nil { Button(L10n.t("查这个 IP 干不干净", "Check This IP’s Reputation")) { box.second = true; box.tap(.pure) }.buttonStyle(UPLink()) }
            } else { say(L10n.t("正在看…", "Looking…")) }
        case .check:
            if let r = box.checked {
                let (t, more, go) = finding(r)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: go || !isFine(r) ? "exclamationmark.circle.fill" : "checkmark.circle.fill").foregroundStyle(isFine(r) ? UP.accent : UP.warning)
                    Text(t).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                }
                say(more).foregroundStyle(.secondary)
                if isFine(r) { SitePane() }
                HStack(spacing: 14) {
                    if go, let g = GuideTask.network(r, then: { box.checkNet() }) { Button(L10n.t("带我去设置", "Show Me How")) { SystemGuide.shared.start(g) }.buttonStyle(UPLink()) }
                    if r == .signIn { Button(L10n.t("打开登录页", "Open Sign‑In Page")) { if let u = URL(string: "http://captive.apple.com") { NSWorkspace.shared.open(u) } }.buttonStyle(UPLink()) }
                    if !isFine(r) { Button(L10n.t("再查一次", "Check Again")) { box.checkNet() }.buttonStyle(UPLink()) }
                }
            } else { say(L10n.t("从 Wi‑Fi 到网站，一段一段看…", "Checking each step from Wi‑Fi to the web…")) }
        case .battery:
            if let b = box.battery {
                VStack(spacing: 5) {
                    row(b.charging ? L10n.t("正在充电", "Charging") : b.plugged ? L10n.t("接着电源", "Plugged In") : L10n.t("正在用电", "Using")) {
                        Text(b.charging || !b.plugged ? L10n.t("\(Int(b.watts.rounded())) 瓦", "\(Int(b.watts.rounded())) W") : L10n.t("没在充", "Not charging"))
                    }
                    if let a = b.adapter { row(L10n.t("充电器", "Charger")) { Text(L10n.t("\(a) 瓦", "\(a) W")) } }
                    if let m = b.minutes, b.charging || !b.plugged { row(b.charging ? L10n.t("充满还要", "Full In") : L10n.t("还能用", "Time Left")) { Text(span(m)) } }
                    if let h = b.health { row(L10n.t("最大容量", "Maximum Capacity")) { Text(L10n.t("新机的 \(h)%", "\(h)% of new")).foregroundStyle(h < 80 ? UP.warning : .primary) } }
                    if let c = b.cycles { row(L10n.t("充电循环", "Charge Cycles")) { Text(L10n.t("\(c) 次", "\(c)")) } }
                }
                if let h = b.health, h < 80 { say(L10n.t("不到 80%，续航明显变短的话可以换电池了。", "Below 80%. If it runs out quickly, consider a new battery.")).foregroundStyle(.secondary) }
            } else { say(L10n.t("正在看…", "Looking…")) }
        }
    }
    func row<V: View>(_ k: String, @ViewBuilder _ v: () -> V) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) { Text(k).foregroundStyle(.secondary).lineLimit(1); Spacer(minLength: 8); v().monospacedDigit().lineLimit(1) }.frame(minHeight: 18)
    }
    /// 点一下就拷贝
    func address(_ k: String, _ v: String) -> some View {
        Button { box.ui(.tool_copy); box.copy(v) } label: {
            row(k) { HStack(spacing: 6) {
                Text(v).font(.system(size: 13, weight: .medium)).monospacedDigit().minimumScaleFactor(0.6)
                Image(systemName: box.copied == v ? "checkmark" : "doc.on.doc").font(.system(size: 11)).foregroundStyle(UP.accent).frame(width: 14)
            } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(L10n.t("拷贝", "Copy")).accessibilityLabel("\(k) \(v)")
    }
    func place(_ i: NetInfo) -> String {
        guard let c = i.country, let n = L10n.locale.localizedString(forRegionCode: c) else { return L10n.t("公网", "Public") }
        return L10n.t("公网（\(n)）", "Public (\(n))")
    }
    func signal(_ s: NetInfo.Signal) -> String { s == .strong ? L10n.t("信号强", "Strong") : s == .fair ? L10n.t("信号一般", "Fair") : L10n.t("信号弱", "Weak") }
    func span(_ m: Int) -> String { m >= 60 ? L10n.t("\(m / 60) 小时 \(m % 60) 分", "\(m / 60) h \(m % 60) min") : L10n.t("\(m) 分钟", "\(m) min") }
    func isFine(_ r: NetCheck.Result) -> Bool { if case .fine = r { return true }; return false }
    /// 结论、怎么办、要不要去网络设置
    func finding(_ r: NetCheck.Result) -> (String, String, Bool) {
        switch r {
        case .fine: return (L10n.t("网络是通的", "Your Network Works"), L10n.t("某个网站打不开，多半是它那边的事。", "If one site won’t open, it’s likely on their end."), false)
        case .noLink: return (L10n.t("没连上网络", "Not Connected"), L10n.t("打开 Wi‑Fi 选一个网络，或插上网线。", "Turn on Wi‑Fi and pick a network, or plug in a cable."), true)
        case .noAddress: return (L10n.t("路由器没给地址", "No Address from the Router"), L10n.t("把 Wi‑Fi 关了再开；还不行就重启路由器。", "Turn Wi‑Fi off and on. If that fails, restart the router."), true)
        case .deadProxy(let p): return (L10n.t("代理没在运行", "The Proxy Isn’t Running"), L10n.t("系统还在走代理 \(p)，可它没开着。打开代理软件，或在网络设置里关掉代理。", "macOS still uses the proxy \(p), but nothing is there. Open your proxy app, or turn the proxy off in Network settings."), true)
        case .signIn: return (L10n.t("这个网络要先登录", "This Network Needs Sign‑In"), L10n.t("酒店、机场常见，登录以后就能用。", "Common in hotels and airports. Sign in to get online."), false)
        case .noInternet: return (L10n.t("Wi‑Fi 连着，宽带没通", "Connected, but No Internet"), L10n.t("重启路由器试试；还不行就找宽带运营商。", "Restart the router. If that fails, contact your provider."), false)
        case .noNames: return (L10n.t("DNS 不工作", "DNS Isn’t Working"), L10n.t("网是通的，只是查不到网站的地址。在网络设置里换一个 DNS。", "The connection works but site names can’t be looked up. Try another DNS server in Network settings."), true)
        case .blocked: return (L10n.t("网页被拦住了", "Web Pages Are Blocked"), L10n.t("多半是代理、VPN 或防火墙。先关掉它们再试。", "Usually a proxy, VPN or firewall. Turn those off and try again."), false)
        }
    }
    func rate(_ icon: String, _ v: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(UP.accent)
            Text(v >= 10 ? "\(Int(v.rounded()))" : String(format: "%.1f", v)).font(.system(size: 20, weight: .semibold)).monospacedDigit()
            Text(L10n.t("兆", "Mbps")).foregroundStyle(.secondary)
        }
    }
    func verdict(_ n: NetSpeed) -> String {
        let s = switch n.verdict {
        case .fast: L10n.t("网很快。某个网站还慢，多半是它那边的事。", "Your network is fast. If one site is still slow, it’s likely on their end.")
        case .fine: L10n.t("看视频、开会够用，下大文件要等一等。", "Fine for video and meetings. Big downloads will take a while.")
        case .slow: NetInfo.look().strength == .weak ? L10n.t("网偏慢，Wi‑Fi 信号也弱，离路由器近一点再测。", "Slow, and Wi‑Fi is weak here. Move closer to the router and test again.")
            : L10n.t("网偏慢，信号没问题，慢在宽带或代理那头。", "Slow, though the signal is fine. The cause is your provider or proxy.")
        }
        return n.proxied ? s + L10n.t("这次走了代理，测的是代理的速度。", " This went through a proxy, so it shows the proxy’s speed.") : s
    }

    @ViewBuilder var wrap: some View {
        if box.wrapping { say(L10n.t("正在退出…", "Quitting…")) }
        else {
            if !box.unsaved.isEmpty { say(L10n.t("\(box.unsaved.joined(separator: "、"))还没退，可能在问你要不要保存。", "\(box.unsaved.joined(separator: ", ")) didn’t quit and may be asking you to save.")).foregroundStyle(UP.warning) }
            if !box.comeBack.isEmpty {
                HStack { say(L10n.t("上次退出了 \(box.comeBack.count) 个", "Closed last time: \(box.comeBack.count)")); Spacer(minLength: 8); Button(L10n.t("全部开回来", "Reopen All")) { box.bringBack() }.buttonStyle(UPLink()) }
            }
            if box.open.isEmpty { say(L10n.t("App 都退完了。", "All apps are closed.")) }
            else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 38), spacing: 6)], spacing: 8) {
                    ForEach(box.open) { a in
                        let on = box.going.contains(a.path)
                        Button { withAnimation(.snappy(duration: 0.15)) { box.flip(a) } } label: {
                            AppIcon(path: a.path, size: 36).opacity(on ? 1 : 0.4).overlay(alignment: .topTrailing) { if on { Tick().scaleEffect(0.6).offset(x: 6, y: -6) } }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(a.busy ? L10n.t("\(a.name)：正在播放、下载或通话，先留着", "\(a.name): playing, downloading or in a call, so it stays") : a.name)
                        .accessibilityLabel(a.name).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                Button { box.wrapUp() } label: { Text(L10n.t("退出 \(box.going.count) 个", "Quit \(box.going.count)")).monospacedDigit().frame(maxWidth: 260) }
                    .buttonStyle(PillStyle(prominent: true)).disabled(box.going.isEmpty)
            }
        }
    }
}

/// 刚下载的四个：点一下打开，拖出去就能发
struct DownloadRow: View {
    @ObservedObject private var box = ToolBox.shared
    var large = false
    var body: some View {
        if !box.recentOn {
            Button { box.turnOnRecent() } label: {
                HStack(spacing: 8) { Image(systemName: "arrow.down.circle").foregroundStyle(UP.accent); Text(L10n.t("在这里放刚下载的文件", "Show Recent Downloads Here")); Spacer(minLength: 0) }.font(UP.small).padding(.vertical, 4).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else if !box.recent.isEmpty {
            VStack(alignment: .leading, spacing: large ? 12 : 6) {
                if !large { Text(L10n.t("刚下载的", "Recent Downloads")).font(UP.small).foregroundStyle(.secondary) }
                HStack(alignment: .top, spacing: 6) { ForEach(box.recent) { cell($0) } }
            }
        } else if large { Text(L10n.t("最近七天没有下载过文件。", "Nothing downloaded in the past seven days.")).font(UP.body).foregroundStyle(.secondary) }
    }
    func cell(_ f: Recent.File) -> some View {
        let u = URL(fileURLWithPath: f.path)
        return Button { box.ui(.tool_recent_open); NSWorkspace.shared.open(u) } label: {
            VStack(spacing: 4) {
                Image(nsImage: Env.snapshot ? NSWorkspace.shared.icon(for: UTType(filenameExtension: u.pathExtension) ?? .data) : NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: large ? 52 : 34, height: large ? 52 : 34)
                Text(f.name).font(.system(size: large ? 12 : 10.5)).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(f.name + "\n" + Fmt.relative(f.added))
        .onDrag { NSItemProvider(contentsOf: u) ?? NSItemProvider() }
        .contextMenu {
            Button(L10n.t("在访达里显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
            Button(L10n.t("拷贝", "Copy")) { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([u as NSURL]) }
        }
    }
}

/// 蓝牙配件的电量，快没电的排最前
struct Batteries: View {
    @ObservedObject private var box = ToolBox.shared
    var large = false
    var body: some View {
        if !box.accessories.isEmpty {
            HStack(spacing: large ? 28 : 12) {
                ForEach(box.accessories.prefix(4)) { a in
                    HStack(spacing: large ? 8 : 4) {
                        Image(systemName: icon(a.kind)).font(.system(size: large ? 17 : 12)).foregroundStyle(a.low ? UP.warning : .secondary)
                        if large { Text(a.name).font(UP.body).lineLimit(1) }
                        Text("\(a.percent)%").font(large ? UP.body : UP.small).monospacedDigit().foregroundStyle(a.low ? UP.warning : large ? .secondary : .primary)
                    }
                    .help(a.name).accessibilityElement(children: .ignore).accessibilityLabel("\(a.name) \(a.percent)%")
                }
                Spacer(minLength: 0)
            }
        }
    }
    func icon(_ k: Accessory.Kind) -> String {
        switch k { case .headphones: return "headphones"; case .mouse: return "magicmouse"; case .trackpad: return "rectangle.and.hand.point.up.left"; case .keyboard: return "keyboard"; case .other: return "dot.radiowaves.left.and.right" }
    }
}

/// 跟系统声音服务打交道的都排在这一条后台线上，读完才回主线程
enum AudioWork {
    static let queue = DispatchQueue(label: "freshen.audio", qos: .userInitiated)
    /// 上次读到的是不是静音。只在那条线上碰
    nonisolated(unsafe) static var wasMuted = false
    static func read() {
        let m = Mic.muted, l = SoundOut.list().sorted { ($0.made ? 1 : 0, $0.name) < ($1.made ? 1 : 0, $1.name) }, c = SoundOut.current
        wasMuted = m == true
        DispatchQueue.main.async { MainActor.assumeIsolated { ToolBox.shared.heard(m, l, c) } }
    }
}

extension MacDetail {
    @ViewBuilder var tools: some View {
        stage(L10n.t("常用工具", "Quick Tools"), L10n.t("点菜单栏上的常新图标，随时都在", "Click Freshen in the menu bar to use them anytime")) { EmptyView() } act: { ToolKeep() } content: { to in
            ToolPage(to: to)
        }
        .onAppear { if !Env.snapshot {
            // 每次进来都是收着的，想看哪个再点
            if let f = ToolBox.shared.focus, f == .ai || f == .typing || Tool.online.contains(f) { ToolBox.shared.focus = nil }
            ToolBox.shared.refresh(); ToolBox.shared.glance() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if !Env.snapshot { ToolBox.shared.refresh(); ToolBox.shared.glance() } }
    }
}
/// 开机不在菜单栏里的人，天天就用不上：在这里一下打开
private struct ToolKeep: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var login = LoginState.shared
    @State private var error: String?
    var body: some View {
        if login.known && !login.on || Env.snapshot {
            VStack(alignment: .trailing, spacing: 6) {
                Button { error = LoginItem.set(true); model.ui(.login_prompt_yes); Telemetry.shared.track(.settingChanged(key: "open_at_login", on: LoginItem.isOn)) } label: { Text(L10n.t("开机就在菜单栏", "Keep in the Menu Bar")).padding(.vertical, 4) }.buttonStyle(PillStyle(prominent: true)).fixedSize()
                if let error { Text(error).font(UP.small).foregroundStyle(.secondary).multilineTextAlignment(.trailing).frame(maxWidth: 260, alignment: .trailing) }
            }
        }
    }
}
// MARK: - 擦屏幕

/// 每块屏幕盖一层黑。按住 Esc 两秒结束；怎么都会在两分钟后自己结束，不会把人关在里面。
/// 键都收在这层窗口里，不要辅助功能权限；音量、亮度、电源这几个键归系统，拦不住，如实说。
@MainActor final class WipeScreen: ObservableObject {
    static let shared = WipeScreen()
    static let limit = 120.0, hold = 2.0
    @Published var holding = false
    private var windows: [NSWindow] = [], monitor: Any?, end: Timer?, press: Timer?, wasRegular = false
    private final class Cover: NSWindow { override var canBecomeKey: Bool { true }; override var canBecomeMain: Bool { false } }

    func start() {
        guard windows.isEmpty, !Env.snapshot else { return }
        for (n, s) in NSScreen.screens.enumerated() {
            let w = Cover(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver; w.backgroundColor = .black; w.isReleasedWhenClosed = false; w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = NSHostingView(rootView: WipeView(words: n == 0))
            w.setFrame(s.frame, display: true); w.orderFrontRegardless(); windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKeyAndOrderFront(nil)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching]
        NSCursor.hide()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .scrollWheel, .swipe, .magnify]) { e in
            let down = e.type == .keyDown, up = e.type == .keyUp, esc = (down || up) && e.keyCode == 53, again = down && e.isARepeat
            if esc, !again { MainActor.assumeIsolated { WipeScreen.shared.key(down) } }
            return nil
        }
        end = .scheduledTimer(withTimeInterval: Self.limit, repeats: false) { _ in MainActor.assumeIsolated { WipeScreen.shared.stop() } }
    }
    private func key(_ down: Bool) {
        press?.invalidate(); press = nil; holding = down
        if down { press = .scheduledTimer(withTimeInterval: Self.hold, repeats: false) { _ in MainActor.assumeIsolated { WipeScreen.shared.stop() } } }
    }
    func stop() {
        guard !windows.isEmpty else { return }
        end?.invalidate(); press?.invalidate(); end = nil; press = nil; holding = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NSApp.presentationOptions = []
        NSCursor.unhide()
        windows.forEach { $0.orderOut(nil); $0.close() }
        windows = []
    }
}
struct WipeView: View {
    @ObservedObject private var s = WipeScreen.shared
    let words: Bool
    var body: some View {
        ZStack {
            Color.black
            if words {
                VStack(spacing: 14) {
                    Text(L10n.t("可以擦屏幕和键盘了", "Ready to Wipe the Screen and Keyboard")).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white.opacity(0.62))
                    Text(L10n.t("按住 Esc 两秒结束，两分钟后也会自己结束", "Hold Esc for two seconds to finish. It also ends by itself after two minutes")).font(.system(size: 14)).foregroundStyle(.white.opacity(0.42))
                    Text(L10n.t("音量、亮度和电源键还会起作用", "Volume, brightness and power keys still work")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.3))
                    Capsule().fill(.white.opacity(0.12)).frame(width: 160, height: 4).overlay(alignment: .leading) { Capsule().fill(.white.opacity(0.7)).frame(width: s.holding ? 160 : 0) }
                        .animation(.linear(duration: s.holding ? WipeScreen.hold : 0.15), value: s.holding).padding(.top, 10)
                }
                .multilineTextAlignment(.center).padding(40)
            }
        }
        .ignoresSafeArea()
    }
}
