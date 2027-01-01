import SwiftUI
import AppKit
import UserNotifications
import UpkeepCore

// 0.8.16：照看这条链接上（12-11 首周留存分析，docs/research/2026-12-11-首周留存分析.md）。
// 原来关窗就退出、没有菜单栏、开机启动没人开，常新在两次打开之间不存在，用户装完一次就再没理由想起它。
// 现在：关窗后留在菜单栏继续查（Dock 里不占位）；有新版本时图标旁出数字；第一次查完问一句要不要开机时在菜单栏照看；
// 答应的同时请求通知。通知怎么发 0.9.1 起改了，见 Reminders.swift。

/// 菜单栏面板（12-24 作者「还是要让用户能够有畅快感」）。
/// 原来是一张四行菜单：写着 33 个有新版本，按钮却只能更新 4 个，点了菜单就收起来，数字从 33 变成 29，永远清不干净。
/// 现在数字只算点一下就能装好的；点了面板不收，看着一个个图标打上勾，数字归零。
/// 归 App Store 装的、刚发布还在等的，写成底下一行小字，不算欠着的活。
struct MenuBarPanel: View {
    @EnvironmentObject var model: Model
    let delegate: AppDelegate

    var phase: MenuGlance.Phase { model.menuPhase }
    var failed: Int { model.failedInstalls.count }
    var waiting: Int { model.waitingForQuit.count }
    var tiles: [String] { phase == .ready ? model.safeUpdates.map(\.result.id) : phase == .clean ? [] : model.batchIDs }

    /// 没有要更新的：更新缩成一行，地方留给随手用的
    var calm: Bool { phase == .clean && waiting == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if calm { calmLine } else { VStack(spacing: 14) {
                if phase == .clean || (phase == .finished && tiles.isEmpty) { CheckSeal(ok: failed == 0) } else { MenuTiles(ids: tiles) }
                VStack(spacing: 3) {
                    Text(title).font(.system(size: 17, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                    if let sub { Text(sub).font(UP.small).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
                }
                if phase == .ready {
                    Button { model.ui(.menubar_update_all); Task { await model.installSafe() } } label: {
                        Text(model.pendingCount == 1 ? L10n.t("更新", "Update") : L10n.t("全部更新", "Update All")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillStyle(prominent: true)).keyboardShortcut(.defaultAction)
                } else if phase != .working, waiting > 0 {
                    Button { model.ui(.quit_and_install); model.quitPendingAndInstall() } label: {
                        Text(L10n.t("退出并更新 \(waiting) 个", "Quit & Update \(waiting)")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillStyle(prominent: true))
                } else if phase == .working, let b = model.batch, b.total > 0 {
                    HStack(spacing: 12) {
                        // 系统进度条在窗口不是焦点时会变灰，自己画一条
                        Capsule().fill(Color.primary.opacity(0.1)).frame(height: 6).overlay(alignment: .leading) {
                            GeometryReader { g in Capsule().fill(UP.accent).frame(width: g.size.width * max(0.03, Double(b.done) / Double(b.total))) }
                        }
                        .animation(.snappy, value: b.done)
                        Button(model.stopRequested ? L10n.t("正在停止", "Stopping") : L10n.t("停止", "Stop")) { model.stopRequested = true; model.ui(.stop) }
                            .buttonStyle(UPLink()).font(UP.small).disabled(model.stopRequested)
                    }
                    .frame(height: 32)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 14)
            .animation(.snappy(duration: 0.3), value: phase) }

            if let rest {
                MenuLine(title: rest, quiet: true) { openMain(.updates) }.padding(.horizontal, 6)
            }
            if phase != .working, model.startupKnown != nil, model.startupNewCount > 0 {
                MenuLine(title: L10n.t("还有 \(model.startupNewCount) 个 App 跟着开机启动", "\(model.startupNewCount) more apps start with this Mac"), quiet: true) { openMain(.startup) }.padding(.horizontal, 6)
            }
            ToolPanel().padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 6)
            Divider().padding(.horizontal, 14).padding(.vertical, 5)
            VStack(spacing: 0) {
                MenuLine(title: L10n.t("打开常新", "Open Freshen")) { openMain(model.pendingCount > 0 ? .mac : nil) }
                MenuLine(title: model.checking ? L10n.t("正在检查…", "Checking…") : L10n.t("现在检查", "Check Now")) {
                    model.ui(.menubar_check)
                    Task { await model.check() }
                }
                .disabled(model.checking || model.installingAll)
                // 退出随时能点、点了就退：不弹确认框（等退出的新版已落盘，下次打开接着换）。见 AppDelegate.applicationShouldTerminate
                MenuLine(title: L10n.t("退出常新", "Quit Freshen"), key: "⌘Q") { model.ui(.menubar_quit); NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .padding(.horizontal, 6).padding(.bottom, 6)
        }
        .frame(width: 288)
        .onAppear { shown() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { n in
            if let w = n.object as? NSWindow, Self.isPanel(w) { shown() }
        }
        // 看完收起来了，下次打开就是清爽的样子，不再重复上一次的结果
        .onDisappear { seen() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { n in
            if let w = n.object as? NSWindow, Self.isPanel(w) { seen() }
        }
    }

    /// 一次打开可能来两声，只算一次
    func shown() {
        guard !Env.snapshot, Date().timeIntervalSince(ToolBox.shared.shownAt) > 2 else { return }
        ToolBox.shared.shownAt = Date()
        TranslatePane.openMain = { openMain(.mac); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.macPart = .tools; ToolBox.shared.focus = .translate } }
        model.ui(.menubar_show)
        ToolBox.shared.refresh()
    }
    var calmLine: some View {
        HStack(spacing: 10) {
            Image(systemName: failed == 0 ? "checkmark" : "exclamationmark").font(.system(size: 12, weight: .bold)).foregroundStyle(failed == 0 ? UP.accent : UP.warning)
                .frame(width: 28, height: 28).background(Circle().fill(failed == 0 ? UP.accentSoft : UP.warning.opacity(0.12)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                if let sub { Text(sub).font(UP.small).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }
    func seen() { if !Env.snapshot, phase == .finished { model.batchIDs = [] } }

    static func isPanel(_ w: NSWindow) -> Bool { w.className.contains("MenuBarExtraWindow") }

    /// 开主窗口时把面板收起来。主窗口一到前面，系统多半已经收了；没收的话照用户点一下图标那样收，图标的按下状态才对得上
    func openMain(_ page: HomePage?) {
        model.ui(.menubar_open_main)
        delegate.showMain(page: page)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard NSApp.windows.contains(where: { Self.isPanel($0) && $0.isVisible }) else { return }
            for w in NSApp.windows where w.className.contains("StatusBar") {
                if let b = Self.button(in: w.contentView) { b.performClick(nil); return }
            }
        }
    }
    static func button(in v: NSView?) -> NSStatusBarButton? {
        guard let v else { return nil }
        if let b = v as? NSStatusBarButton { return b }
        for s in v.subviews { if let b = button(in: s) { return b } }
        return nil
    }

    var title: String {
        switch phase {
        case .ready: return L10n.t("\(model.pendingCount) 个 App 有新版本", "\(model.pendingCount) apps have updates")
        case .working where (model.batch?.total ?? 0) == 0: return L10n.t("正在更新常新", "Updating Freshen")
        case .working: return L10n.t("正在更新 \(model.batch?.done ?? 0) / \(model.batch?.total ?? 0)", "Updating \(model.batch?.done ?? 0) of \(model.batch?.total ?? 0)")
        case .finished:
            guard let r = model.lastRun else { return "" }
            if waiting == 0, failed == 0, model.pendingCount == 0 { return L10n.t("都更新好了", "All Updated") }
            return L10n.t("更新好了 \(r.installed + r.already) 个", "\(r.installed + r.already) updated")
        case .clean:
            if model.lastChecked == nil { return L10n.t("还没检查过", "Not checked yet") }
            if failed > 0 { return L10n.t("\(failed) 个没装上", "\(failed) not installed") }
            if waiting > 0 { return L10n.t("\(waiting) 个等你退出后更新", "\(waiting) waiting for you to quit") }
            // App Store 里还有、刚发布的还在等：能装的都装好了，但不说「都是最新的」
            return rest == nil ? L10n.t("都是最新的", "All up to date") : L10n.t("能装的都装好了", "All caught up")
        }
    }

    var sub: String? {
        switch phase {
        case .ready:
            let n = model.safeUpdates.map { model.displayName($0.result.app) }
            return n.prefix(3).joined(separator: L10n.t("、", ", ")) + (n.count > 3 ? L10n.t("等", " and more") : "")
        case .working: return model.workingLine ?? " "
        case .finished:
            var out: [String] = []
            if waiting > 0 { out.append(L10n.t("\(waiting) 个正在用，退出后自动换上", "\(waiting) in use, updated when you quit them")) }
            if failed > 0 { out.append(L10n.t("\(failed) 个没装上，打开常新看原因", "\(failed) not installed; open Freshen to see why")) }
            return out.isEmpty ? nil : out.joined(separator: "\n")
        case .clean: return model.lastChecked.map { L10n.t("\(Fmt.relative($0))查过", "Checked \(Fmt.relative($0))") }
        }
    }

    /// 不归「一次更新完」管的，说一声各在等什么
    var rest: String? {
        guard phase != .working else { return nil }
        let major = model.toConfirm.filter { $0.verdict.kind == .major }.count, fresh = model.toConfirm.filter { $0.verdict.kind == .newRelease }.count, bare = model.toConfirm.count - major - fresh, store = model.appStoreUpdates.count
        var out: [String] = []
        if major > 0 { out.append(L10n.t("\(major) 个大版本等你看", "\(major) major to review")) }
        if fresh > 0 { out.append(L10n.t("\(fresh) 个刚发布", "\(fresh) just released")) }
        if bare > 0 { out.append(L10n.t("\(bare) 个没有签名", "\(bare) unsigned")) }
        if store > 0 { out.append(L10n.t("\(store) 个归 App Store 更新", "\(store) in the App Store")) }
        return out.isEmpty ? nil : L10n.t("另有 ", "Also: ") + out.joined(separator: L10n.t("，", ", "))
    }
}

/// 要更新的几个图标；装的时候一圈进度，装好打勾
struct MenuTiles: View {
    @EnvironmentObject var model: Model
    let ids: [String]
    var body: some View {
        let shown = ids.count > 10 ? Array(ids.prefix(9)) : ids
        let rows = stride(from: 0, to: shown.count, by: 5).map { Array(shown[$0..<min($0 + 5, shown.count)]) }
        VStack(spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { n, r in
                HStack(spacing: 10) {
                    ForEach(r, id: \.self) { id in MenuTile(path: model.results.first { $0.id == id }?.app.path ?? "", state: model.rowStates[id] ?? .idle) }
                    if n == rows.count - 1, ids.count > shown.count {
                        Text("+\(ids.count - shown.count)").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit().frame(width: 40, height: 40)
                    }
                }
            }
        }
    }
}

struct MenuTile: View {
    let path: String
    let state: RowState
    var size: CGFloat = 40
    var body: some View {
        AppIcon(path: path, size: size)
            .opacity(working == nil ? 1 : 0.45)
            .overlay {
                if let f = working {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.15), lineWidth: 3)
                        Circle().trim(from: 0, to: max(0.06, f)).stroke(UP.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    }
                    .frame(width: 26, height: 26)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let b = badge {
                    Image(systemName: b.0).font(.system(size: 16, weight: .semibold)).symbolRenderingMode(.monochrome).foregroundStyle(b.1)
                        .background(Circle().fill(.white).padding(2.5))   // 勾、钟、叹号是镂空的，底下垫白
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(-1.5))
                        .offset(x: 4, y: 4).transition(.scale(scale: 0.2).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.35, bounce: 0.45), value: state)
    }
    var working: Double? { if case .working(let s, let f) = state { return s == .downloading ? f * 0.8 : 0.9 }; return nil }
    var badge: (String, Color)? {
        switch state {
        case .done: return ("checkmark.circle.fill", UP.accent)
        case .waitingForQuit: return ("clock.fill", Color(nsColor: .systemGray))
        case .failed: return ("exclamationmark.circle.fill", UP.warning)
        default: return nil
        }
    }
}

/// 没有要更新的：一个大勾
struct CheckSeal: View {
    var ok = true
    @State private var on = Env.snapshot
    var body: some View {
        Image(systemName: ok ? "checkmark" : "exclamationmark").font(.system(size: 22, weight: .bold)).foregroundStyle(ok ? UP.accent : UP.warning)
            .frame(width: 52, height: 52).background(Circle().fill(ok ? UP.accentSoft : UP.warning.opacity(0.12)))
            .scaleEffect(on ? 1 : 0.6).opacity(on ? 1 : 0)
            .onAppear { withAnimation(.spring(duration: 0.4, bounce: 0.4)) { on = true } }
    }
}

/// 面板里的一行，样子照系统菜单
struct MenuLine: View {
    let title: String
    var key: String? = nil
    var quiet = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let key { Text(key).foregroundStyle(.tertiary) }
            }
            .font(quiet ? UP.small : UP.body)
            .foregroundStyle(quiet || !enabled ? Color.secondary : Color.primary)
            .padding(.horizontal, 10).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hover && enabled ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

/// 菜单栏图标：哪种样子由 MenuGlance.icon 定
struct MenuBarLabel: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var clock = Clock.shared
    @ObservedObject private var box = ToolBox.shared
    var body: some View {
        let i = MenuGlance.icon(phase: model.menuPhase, pending: model.pendingCount, done: model.batch?.done ?? 0, total: model.batch?.total ?? 0, modern: Self.modern)
        HStack(spacing: 2) {
            Image(systemName: i.symbol)
            if let t = i.text { Text(t) }
            // 静音和不睡开着的时候，不用点开也看得到
            if box.muted { Image(systemName: "mic.slash.fill") }
            if box.awake { Image(systemName: "cup.and.saucer.fill") }
            if let l = clock.left { Text(Countdown.text(l)).monospacedDigit() }
        }
    }
    static let modern: Bool = { if #available(macOS 26, *) { return true }; return false }()
}

/// 通知许可。提醒怎么排、写什么见 Reminders（0.9.1 起不再是查到就当场发，改成大约一周一条）
enum Notify {
    static func request() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge]) { _, _ in
            Task { @MainActor in if let m = Model.current { Reminders.reschedule(m) } }
        }
    }
}

/// 第一次查完问一次：要不要开机时在菜单栏照看（一次性；不要也行，设置里随时能开）
struct LoginPrompt: View {
    @EnvironmentObject var model: Model
    static let askedKey = "loginPromptAsked"
    @AppStorage(LoginPrompt.askedKey) private var asked = false
    @ObservedObject private var login = LoginState.shared
    @State private var error: String?
    /// 离屏出图核对用：不看条件直接出
    var force = false

    static var shouldAsk: Bool { !UserDefaults.standard.bool(forKey: askedKey) && !LoginItem.isOn && !Env.snapshot }

    var body: some View {
        if force || (!asked && login.known && !login.on && !Env.snapshot && model.lastChecked != nil && !model.showIntro) {
            HStack(spacing: 12) {
                Image(systemName: "menubar.arrow.up.rectangle").font(.system(size: 18)).foregroundStyle(UP.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("让这台 Mac 一直这样？", "Keep This Mac Like This?")).font(UP.strong)
                    Text(error ?? L10n.t("常新开机时待在菜单栏里，关掉窗口也会定时检查，有新版本时告诉你。",
                                         "Freshen stays in the menu bar from startup, keeps checking after you close the window, and tells you when updates arrive."))
                        .font(UP.small).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.t("不用", "No Thanks")) { model.ui(.login_prompt_no); asked = true; Reminders.touch(model) }
                Button(L10n.t("好", "Turn On")) {
                    model.ui(.login_prompt_yes)
                    if let e = LoginItem.set(true) { error = e } else { asked = true }
                    Telemetry.shared.track(.settingChanged(key: "open_at_login", on: LoginItem.isOn))
                    Notify.request()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .padding(.horizontal, 24).padding(.bottom, 16)
            .frame(maxWidth: 640)
        }
    }
}

enum LaunchKind {
    /// 是不是被「登录时打开」拉起来的（这时只待在菜单栏，不弹窗口）
    /// 这次是不是开机拉起的（启动时定下来，之后的检查用它标 trigger）
    @MainActor static var atLogin = false
    /// 这次是常新给自己换了新版后重开的（值是换之前的版本）。启动时读一次，Model 读完才清掉那个键
    @MainActor static let selfUpdatedFrom = UserDefaults.standard.string(forKey: Model.justUpdatedKey)
    static var asLoginItem: Bool {
        guard let e = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return e.eventID == kAEOpenApplication && e.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
