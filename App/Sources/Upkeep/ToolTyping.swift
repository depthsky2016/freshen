import SwiftUI
import AppKit
import UpkeepCore

/// 固定输入法：常新开着时一直盯着切换 App
@MainActor final class TypingBox: ObservableObject {
    static let shared = TypingBox()
    @Published var rules = Env.snapshot ? TypingRules() : TypingRules.saved { didSet { if !Env.snapshot { TypingRules.saved = rules } } }
    @Published var sources: [InputSources.Source] = []
    private var watch: NSObjectProtocol?
    /// 别的 App 也在管这件事，两边会来回抢
    static let rivals = ["com.runjuu.Input-Source-Pro": "Input Source Pro", "cn.leaves.KeyboardHolder": "KeyboardHolder"]
    var rival: String? { NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier.flatMap { Self.rivals[$0] } }.first }

    func begin() { guard !Env.snapshot else { return }; arm() }
    private func arm() {
        if rules.on, watch == nil {
            watch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
                let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, id = a?.bundleIdentifier, pid = a?.processIdentifier ?? 0
                MainActor.assumeIsolated { TypingBox.shared.apply(id, pid) }
            }
        } else if !rules.on, let w = watch { NSWorkspace.shared.notificationCenter.removeObserver(w); watch = nil }
        if rules.on, heard == nil {
            last = InputSources.current
            heard = DistributedNotificationCenter.default().addObserver(forName: InputSources.changed, object: nil, queue: .main) { _ in MainActor.assumeIsolated { TypingBox.shared.turned() } }
        } else if !rules.on, let h = heard { DistributedNotificationCenter.default().removeObserver(h); heard = nil; badge?.orderOut(nil) }
    }
    private var heard: NSObjectProtocol?, last: String?, wait: DispatchWorkItem?, badge: NSPanel?
    /// 切 App 时系统和常新会接连各换一次：等它停下来，真和上次不一样才显示
    private func turned() {
        wait?.cancel()
        let w = DispatchWorkItem { MainActor.assumeIsolated {
            let t = TypingBox.shared
            guard let s = InputSources.now, s.id != t.last else { return }
            t.last = s.id
            if t.rules.show { t.flash(s) }
        } }
        wait = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: w)
    }
    private func flash(_ s: InputSources.Source) {
        let p = badge ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .statusBar; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.backgroundColor = .clear; p.isOpaque = false; p.hasShadow = true; p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            return p
        }()
        badge = p
        let h = NSHostingView(rootView: TypingBadge(name: s.name)), z = h.fittingSize, m = NSEvent.mouseLocation
        p.contentView = h; p.setContentSize(z)
        let f = (NSScreen.screens.first { $0.frame.contains(m) } ?? NSScreen.main)?.visibleFrame ?? .zero
        p.setFrameOrigin(NSPoint(x: min(m.x + 14, f.maxX - z.width - 4), y: max(m.y - z.height - 14, f.minY + 4)))
        p.alphaValue = 1; p.orderFrontRegardless()
        hide?.cancel()
        let w = DispatchWorkItem { MainActor.assumeIsolated {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; p.animator().alphaValue = 0 }, completionHandler: { MainActor.assumeIsolated { if p.alphaValue == 0 { p.orderOut(nil) } } })
        } }
        hide = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: w)
    }
    private var hide: DispatchWorkItem?
    /// 请同类 App 退出，只是请，不强关
    func quitRival() {
        NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier.map { Self.rivals[$0] != nil } ?? false }.forEach { $0.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { TypingBox.shared.objectWillChange.send() } }
    }
    private func apply(_ app: String?, _ pid: pid_t, again: Bool = true) {
        guard let t = rules.target(app), InputSources.current != t else { return }
        InputSources.select(t, in: pid) { _ in
            guard again else { return }
            // 刚切过去的 App 有时还没准备好，或者自己又换了一次：隔一下再看一眼，只补一次
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                MainActor.assumeIsolated { if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { TypingBox.shared.apply(app, pid, again: false) } }
            }
        }
    }
    func read() { if !Env.snapshot { sources = InputSources.list() } }
    func flip() {
        read(); ToolBox.shared.ui(.tool_typing)
        // 头一次打开：正在用的是中文这类输入法就用它，不然挑第一个
        if !rules.on, rules.main.map({ m in !sources.contains { $0.id == m } }) ?? true {
            let now = InputSources.current
            rules.main = (sources.first { $0.id == now && $0.method } ?? sources.first(where: \.method) ?? sources.first)?.id
        }
        rules.on.toggle(); arm()
    }
    func name(_ id: String?) -> String? { sources.first { $0.id == id }?.name }
    func add(_ app: String) { ToolBox.shared.ui(.tool_typing_app); rules.apps[app] = (sources.first { !$0.method } ?? sources.first)?.id ?? "" }
    func choose() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.applicationBundle]; p.directoryURL = URL(fileURLWithPath: "/Applications")
        if p.runModal() == .OK, let u = p.url, let b = Bundle(url: u)?.bundleIdentifier { add(b) }
    }
    func sample(_ s: String) {
        sources = [.init(id: "p", name: L10n.t("简体拼音", "Pinyin – Simplified"), method: true), .init(id: "a", name: "ABC", method: false)]
        var r = TypingRules(); r.main = "p"; if s == "typing" { r.on = true; r.apps = ["com.apple.Terminal": "a"] }; rules = r
    }
}

/// 鼠标旁的那一小块：输入法的名字
struct TypingBadge: View {
    let name: String
    var body: some View { Text(name).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 9).frame(height: 24).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))).overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.12))) }
}

struct TypingPane: View {
    @ObservedObject private var t = TypingBox.shared
    @ObservedObject private var login = LoginState.shared
    /// 主窗口里开关在上面那一行
    var bare = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !bare { HStack { Text(t.rules.on ? L10n.t("开着", "On") : L10n.t("关着", "Off")).foregroundStyle(.secondary); Spacer(); GlassSwitch(on: t.rules.on, label: Tool.typing.name) { t.flip() } } }
            if t.rules.on {
                HStack(spacing: 8) {
                    Text(L10n.t("平时用", "Normally")).lineLimit(1); Spacer(minLength: 6)
                    menu(t.name(t.rules.main) ?? L10n.t("选一个", "Choose"), t.rules.main, leave: false) { t.rules.main = $0 }
                }
                if t.rules.main != nil, t.name(t.rules.main) == nil { Text(L10n.t("原来选的输入法不在了，重新选一个。", "That input source is gone. Choose another.")).foregroundStyle(UP.warning) }
                ForEach(t.rules.apps.keys.sorted(), id: \.self) { a in
                    let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: a)
                    HStack(spacing: 8) {
                        if let u { AppIcon(path: u.path, size: 18) }
                        Text(u.map { Model.current?.appName($0.path) ?? PermissionsPage.fileName($0.path) } ?? a).lineLimit(1).truncationMode(.middle); Spacer(minLength: 6)
                        menu(t.rules.apps[a] == "" ? L10n.t("不管它", "Leave as is") : t.name(t.rules.apps[a]) ?? L10n.t("选一个", "Choose"), t.rules.apps[a], leave: true) { t.rules.apps[a] = $0 }
                        Button { withAnimation(.snappy(duration: 0.2)) { _ = t.rules.apps.removeValue(forKey: a) } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(L10n.t("拿掉", "Remove"))
                    }
                }
                Menu(L10n.t("给某个 App 单独指定", "Set One App Differently")) {
                    ForEach(running, id: \.0) { a in Button(a.1) { withAnimation(.snappy(duration: 0.2)) { t.add(a.0) } } }
                    Divider()
                    Button(L10n.t("选别的 App…", "Choose Another App…")) { t.choose() }
                }.menuStyle(.button).buttonStyle(UPLink()).menuIndicator(.hidden).fixedSize()
                if let r = Env.snapshot ? nil : t.rival { Text(L10n.t("\(r) 也在切输入法，两个留一个就好。", "\(r) also switches input sources. Keep only one of them on.")).foregroundStyle(UP.warning).fixedSize(horizontal: false, vertical: true); Button(L10n.t("请它退出", "Quit \(r)")) { t.quitRival() }.buttonStyle(UPLink()) }
                Toggle(L10n.t("换了就在鼠标旁显示一下", "Show the change next to the pointer"), isOn: $t.rules.show).toggleStyle(.checkbox)
                Text(L10n.t("同一个 App 里你自己换了就听你的。常新开着时有效。", "If you switch by hand within an app, that stays. Works while Freshen is running.")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !login.on { Button(L10n.t("开机就在菜单栏", "Keep in the Menu Bar")) { _ = LoginItem.set(true) }.buttonStyle(UPLink()) }
            } else if !bare { Text(Tool.typing.story).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .onAppear { t.read() }
    }
    var running: [(String, String)] {
        var seen = Set(t.rules.apps.keys)
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { a in a.bundleIdentifier.flatMap { seen.insert($0).inserted ? ($0, a.localizedName ?? $0) : nil } }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }
    func menu(_ now: String, _ id: String?, leave: Bool, _ set: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(t.sources) { s in Toggle(s.name, isOn: Binding(get: { s.id == id }, set: { _ in set(s.id) })) }
            if leave { Divider(); Toggle(L10n.t("不管它", "Leave as is"), isOn: Binding(get: { id == "" }, set: { _ in set("") })) }
        } label: { Down(now) }.menuStyle(.button).buttonStyle(PillStyle()).fixedSize()
    }
}
