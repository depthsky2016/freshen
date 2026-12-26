import SwiftUI
import AppKit
import Network
import UniformTypeIdentifiers
import UpkeepCore

// 随手用（第四十一轮，12-26 作者「小的工具可以再多一点」「争取让他从周活变日活」）。
// 主场在菜单栏面板：点一下图标、再点一下就办完，不用开窗口。主窗口里那一页是同一套，给人认识它们用。

enum Tool: String, CaseIterable, Identifiable {
    case mic, awake, wrap, net, ip, check, drives, wipe, battery, color
    /// 摆出来的九个：有电池的看电池，台式机换成取色
    static let shown: [Tool] = [.mic, .awake, .wrap, .net, .ip, .check, .drives, .wipe, Battery.exists ? .battery : .color]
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
    @Published var ejected = 0
    @Published var testing = false
    @Published var net: NetSpeed?
    @Published var netAsk = false
    @Published var netFailed = false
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
        readMic()
        Mic.watch { MainActor.assumeIsolated {
            // 静音时新接上的耳机也跟着静音
            if Mic.held, ToolBox.shared.muted, Mic.muted == false { _ = Mic.mute() }
            ToolBox.shared.readMic()
        } }
    }
    private func readMic() { let m = Mic.muted; if micReady != (m != nil) { micReady = m != nil }; if muted != (m == true) { muted = m == true } }

    /// 每次打开面板看一眼现在的样子
    func refresh() {
        readMic()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
        if !wrapping { comeBack = WrapUp.toReopen(WrapUp.last, running: running) }
        if focus == .wrap, !wrapping { readOpen() }
        copied = nil
        if Battery.exists { readBattery() }
        // 上次看的地址、上次查的结果可能已经不对了
        if focus == .ip || focus == .check { focus = nil }
        let wantRecent = recentOn, wantBattery = Date().timeIntervalSince(batteryAt) > 180
        if wantBattery { batteryAt = Date() }
        Task {
            let (d, r) = await Task.detached(priority: .userInitiated) { (Drives.look(), wantRecent ? Recent.look() : []) }.value
            if !ejecting { drives = d }
            recent = r
            if wantBattery { accessories = await Task.detached(priority: .utility) { Accessory.look() }.value }
        }
    }

    func isOn(_ t: Tool) -> Bool { t == .mic ? muted : t == .awake ? awake : false }
    func isBusy(_ t: Tool) -> Bool { t == .drives ? ejecting : t == .net ? testing : t == .ip ? asking : t == .check ? checking : t == .wrap ? wrapping : false }
    /// 图标底下那行：现在的样子
    func state(_ t: Tool) -> String {
        switch t {
        case .mic: return !micReady ? L10n.t("这只不支持", "Not supported") : muted ? L10n.t("已静音", "Muted") : L10n.t("开着", "On")
        case .awake: return awake ? until.map { L10n.t("到 \(Fmt.time($0))", "Until \(Fmt.time($0))") } ?? L10n.t("一直开着", "Always") : L10n.t("关着", "Off")
        case .wrap: return comeBack.isEmpty ? L10n.t("下班时用", "End of day") : L10n.t("可开回 \(comeBack.count) 个", "\(comeBack.count) to reopen")
        case .drives: return drives.isEmpty ? L10n.t("没有插着", "None") : L10n.t("插着 \(drives.count) 个", "\(drives.count) connected")
        case .wipe: return L10n.t("和键盘", "And keys")
        case .net: return testing ? L10n.t("正在测", "Testing") : net.map { L10n.t("\(Int($0.down)) 兆", "\(Int($0.down)) Mbps") } ?? L10n.t("十秒", "10 seconds")
        case .ip: return info?.local ?? L10n.t("点开看", "Show")
        case .check: return checking ? L10n.t("正在查", "Checking") : checked.map { if case .fine = $0 { return L10n.t("正常", "Fine") }; return L10n.t("有问题", "Problem") } ?? L10n.t("断在哪", "Find the break")
        case .battery: return battery.map { $0.charging ? L10n.t("\($0.percent)% 充电中", "\($0.percent)% charging") : "\($0.percent)%" } ?? L10n.t("点开看", "Show")
        case .color: return hex ?? L10n.t("拷贝色值", "Copy value")
        }
    }
    /// 侧栏那一行
    var line: String {
        if muted { return L10n.t("麦克风已静音", "Mic muted") }
        if awake { return L10n.t("屏幕一直亮着", "Staying awake") }
        return L10n.t("静音、网速、IP", "Mute, speed, IP")
    }

    func tap(_ t: Tool) {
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
        if muted { Mic.unmute() } else if !Mic.mute() { focus = .mic }
        readMic()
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
            withAnimation(.snappy(duration: 0.25)) { ejected = r.0 - r.1.count; stuck = r.1.map(\.name); drives = r.1; ejecting = false }
        }
    }

    func test() {
        guard !testing else { return }
        ui(.tool_net); netAsk = false; netFailed = false; net = nil; testing = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { NetSpeed.measure() }.value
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
    func copy(_ s: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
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
        info = s == "ip" ? i : nil
        battery = .init(percent: 64, plugged: true, charging: true, watts: 41.2, adapter: 70, minutes: 52, health: 86, cycles: 248)
        checked = s == "check" ? .deadProxy("127.0.0.1:7890") : nil
        if s == "net" { net = .init(down: 234, up: 81, delay: 32, proxied: false) }
        if s == "drives" { ejected = 1; drives = []; stuck = [] }
        if s == "wrap" || s == "back" {
            open = ["Safari", "Mail", "Notes", "Calendar", "Music", "Preview", "Maps", "Photos"].map { n in OpenApp(path: "/System/Applications/\(n).app", name: n, busy: n == "Music") }
                .map { $0.name == "Safari" ? OpenApp(path: "/Applications/Safari.app", name: "Safari", busy: false) : $0 }
            going = Set(open.filter { !$0.busy }.map(\.path))
        }
        comeBack = s == "back" ? open.map(\.path) : []
        if s == "back" { focus = .wrap }
    }
}

// MARK: - 界面

/// 一块能按的：铝，开着是绿玻璃
struct ToolKey: View {
    @ObservedObject private var box = ToolBox.shared
    let t: Tool
    /// 主窗口里大一些，多一句话
    var large = false
    @State private var hover = false
    var body: some View {
        let on = box.isOn(t)
        Button { box.tap(t) } label: {
            Group {
                if large {
                    HStack(alignment: .top, spacing: 14) {
                        glyph(on, 19).frame(width: 46, height: 46).background(Circle().fill(on ? Color.white.opacity(0.35) : UP.accentSoft))
                        VStack(alignment: .leading, spacing: 4) {
                            // 外语长，一行放不下就把现在的样子挪到名字下面
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 0); now(on) }
                                VStack(alignment: .leading, spacing: 2) { title; now(on) }
                            }
                            Text(t.story).font(UP.body).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, minHeight: 92, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    VStack(spacing: 3) {
                        glyph(on, 18).frame(height: 24)
                        Text(t.name).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
                        Text(box.state(t)).font(.system(size: 10.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 74)
                }
            }
            .background { Slab(radius: large ? 20 : 14, lit: on).brightness(hover ? 0.02 : 0) }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressIn()).onHover { hover = $0 }
        .accessibilityLabel(t.name).accessibilityValue(box.state(t)).accessibilityAddTraits(on ? .isSelected : [])
    }
    var title: some View { Text(t.name).font(.system(size: 16, weight: .semibold)).lineLimit(1) }
    func now(_ on: Bool) -> some View { Text(box.state(t)).font(UP.small).foregroundStyle(on ? UP.accent : .secondary).monospacedDigit().lineLimit(1) }
    @ViewBuilder func glyph(_ on: Bool, _ size: CGFloat) -> some View {
        if box.isBusy(t) { Spinner(line: 2.2).frame(width: size, height: size) }
        else { Image(systemName: on ? t.lit : t.icon).font(.system(size: size, weight: .medium)).foregroundStyle(UP.accent).contentTransition(.symbolEffect(.replace)) }
    }
}
private struct PressIn: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.scaleEffect(configuration.isPressed ? 0.965 : 1).animation(.snappy(duration: 0.15), value: configuration.isPressed) }
}

/// 菜单栏面板里的那一段
struct ToolPanel: View {
    @ObservedObject private var box = ToolBox.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) { ForEach(Tool.shown) { ToolKey(t: $0) } }
            ToolNote()
            DownloadRow()
            Batteries()
        }
    }
}

/// 点了以后要接着说的、接着挑的
struct ToolNote: View {
    @ObservedObject private var box = ToolBox.shared
    var body: some View {
        if let f = box.focus, f != .wipe {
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
            else if !box.stuck.isEmpty { say(L10n.t("「\(box.stuck.joined(separator: "、"))」还有文件开着，关掉再推出。", "Files are still open on \(box.stuck.joined(separator: ", ")). Close them, then eject.")).foregroundStyle(UP.warning) }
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
        case .wipe, .color: EmptyView()
        case .ip:
            if let i = box.info {
                VStack(spacing: 5) {
                    if let v = i.local { address(L10n.t("本机", "This Mac"), v) } else { say(L10n.t("现在没连上网络。", "Not connected to a network.")) }
                    if let v = i.wide { address(place(i), v) } else if box.asking { row(L10n.t("公网", "Public")) { Text(L10n.t("正在问…", "Looking up…")).foregroundStyle(.secondary) } }
                    if let v = i.router { address(L10n.t("路由器", "Router"), v) }
                    if let s = i.strength { row("Wi‑Fi") { Text(signal(s) + (i.band.map { " · " + ($0 == 2 ? "2.4" : "\($0)") + " GHz" } ?? "")) } }
                }
                if i.tunnel || i.proxy != nil { say(L10n.t("开着代理或 VPN，公网地址是它的出口。", "A proxy or VPN is on, so the public address is its exit.")).foregroundStyle(.secondary) }
            } else { say(L10n.t("正在看…", "Looking…")) }
        case .check:
            if let r = box.checked {
                let (t, more, go) = finding(r)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: go || !isFine(r) ? "exclamationmark.circle.fill" : "checkmark.circle.fill").foregroundStyle(isFine(r) ? UP.accent : UP.warning)
                    Text(t).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                }
                say(more).foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    if go { Button(L10n.t("打开网络设置", "Open Network Settings")) { if let u = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") { NSWorkspace.shared.open(u) } }.buttonStyle(UPLink()) }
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
                Button { box.wrapUp() } label: { Text(L10n.t("退出 \(box.going.count) 个", "Quit \(box.going.count)")).monospacedDigit().frame(maxWidth: .infinity) }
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

extension MacDetail {
    @ViewBuilder var tools: some View {
        stage(L10n.t("常用工具", "Quick Tools"), L10n.t("点菜单栏上的常新图标，随时都在", "Click Freshen in the menu bar to use them anytime")) { EmptyView() } act: { ToolKeep() } content: { _ in
            ToolGrid(narrow: narrow)
            ToolShelf()
        }
        .onAppear { if !Env.snapshot { ToolBox.shared.refresh() } }
    }
}
/// 开机不在菜单栏里的人，天天就用不上：在这里一下打开
private struct ToolKeep: View {
    @EnvironmentObject var model: Model
    @State private var on = LoginItem.isOn
    @State private var error: String?
    var body: some View {
        if !on || Env.snapshot {
            VStack(alignment: .trailing, spacing: 6) {
                Button { error = LoginItem.set(true); on = LoginItem.isOn; model.ui(.login_prompt_yes); Telemetry.shared.track(.settingChanged(key: "open_at_login", on: on)) } label: { Text(L10n.t("开机就在菜单栏", "Keep in the Menu Bar")).padding(.vertical, 4) }.buttonStyle(PillStyle(prominent: true)).fixedSize()
                if let error { Text(error).font(UP.small).foregroundStyle(.secondary).multilineTextAlignment(.trailing).frame(maxWidth: 260, alignment: .trailing) }
            }
        }
    }
}
private struct ToolGrid: View {
    @ObservedObject private var box = ToolBox.shared
    let narrow: Bool
    var body: some View {
        VStack(spacing: 14) {
            ForEach(0..<3, id: \.self) { r in
                let row = Array(Tool.shown[(r * 3)..<(r * 3 + 3)])
                HStack(spacing: 14) { ForEach(row) { ToolKey(t: $0, large: true) } }.fixedSize(horizontal: false, vertical: true)
                // 结果紧跟在点的那一格底下
                if let f = box.focus, let c = row.firstIndex(of: f) {
                    ToolNote().frame(maxWidth: 440).frame(maxWidth: .infinity, alignment: c == 0 ? .leading : c == 1 ? .center : .trailing)
                }
            }
        }
    }
}
private struct ToolShelf: View {
    @ObservedObject private var box = ToolBox.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.t("刚下载的", "Recent Downloads")).font(.system(size: 17, weight: .semibold))
                DownloadRow(large: true)
            }
            if !box.accessories.isEmpty { Divider(); Batteries(large: true) }
        }
        .padding(22).frame(maxWidth: .infinity, alignment: .topLeading).plate(22)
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
