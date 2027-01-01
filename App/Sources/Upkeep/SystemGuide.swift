import SwiftUI
import AppKit
import ServiceManagement
import UserNotifications
import UpkeepCore

// 凡是要用户自己去系统设置里点的，都走这一个小窗（第四十四轮，12-26 作者「你这个细节就做得很好，按照这个思路，需要引导用户去系统里关的地方都做一遍」）。
// 直接开到那一页，旁边写明点哪几样、它们在那里叫什么；常新一直看着，做好一样打一个勾，全好了收起，带回常新。
// 他试 (77) 时多出来的一步：系统设置里开着别的小窗时，直达链接会被忽略，那一稿就先请用户点「完成」，哪怕开着的正是要去的那个。
// 现在由常新把系统设置退出重开，三秒左右直接到位；换下一类也是这样，中间不用用户点。

struct GuideRow: Identifiable, Equatable {
    let id: String
    /// 它在系统设置里的名字
    let name: String
    var note: String? = nil
    /// 有图标的 App
    var path: String? = nil
}

struct GuideStage: Identifiable {
    let id: String
    let title: String
    /// 系统设置里那一页的名字，说「接着去哪」用
    let pane: String
    let url: URL
    let steps: [GrantStep]
    var rows: [GuideRow] = []
}

@MainActor
struct GuideTask {
    var stages: [GuideStage]
    /// 现在已经办好的那几行。nil 是看不到结果的，用户自己关小窗
    var check: (@MainActor () async -> Set<String>)? = nil
    var done = L10n.t("都办好了", "All done")
    var doneNote = L10n.t("带你回常新", "Back to Freshen")
    var finished: @MainActor () -> Void = {}
}

@MainActor
final class GuideState: ObservableObject {
    enum Phase: Equatable { case busy, closeFirst, done }
    @Published var stages: [GuideStage] = []
    @Published var at = 0
    @Published var off: Set<String> = []
    @Published var phase: Phase = .busy
    @Published var checks = true
    var done = "", doneNote = ""
    var stage: GuideStage? { stages.indices.contains(at) ? stages[at] : nil }
    /// 排在后面、还有没办好的那一类
    var next: Int? { stages.indices.first { $0 != at && !finished($0) } }
    func finished(_ i: Int) -> Bool { !stages[i].rows.isEmpty && stages[i].rows.allSatisfy { off.contains($0.id) } }
}

@MainActor
final class SystemGuide {
    static let shared = SystemGuide()
    let state = GuideState()
    private var panel: NSPanel?
    private var timer: Timer?
    private var task: GuideTask?
    private var started = Date(), placed: CGPoint?, moving = false, checking = false
    /// 系统设置本来没开着的，办完顺手关掉
    private var opened = false
    /// 换一件事时，前一件还没跑完的动作作废
    private var run = 0

    func start(_ t: GuideTask) {
        guard !t.stages.isEmpty, !Env.snapshot else { return }
        run += 1
        Telemetry.shared.track(.ui(.guide_start))
        task = t
        started = Date(); placed = nil; moving = false; checking = false
        opened = Self.settings == nil
        state.stages = t.stages; state.at = 0; state.off = []; state.phase = .busy; state.checks = t.check != nil
        state.done = t.done; state.doneNote = t.doneNote
        if panel == nil { panel = make() }
        fit(); panel?.orderFrontRegardless()
        go(0)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    }

    func stop() {
        run += 1
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
        let t = task; task = nil
        t?.finished()
    }

    /// 打开这一类。系统设置里正盖着小窗的，先让它退出再开，不然链接会被忽略
    func go(_ i: Int) {
        guard state.stages.indices.contains(i) else { return }
        let url = state.stages[i].url, mine = run
        moving = true
        Task { @MainActor in
            defer { if mine == run { moving = false; started = Date() } }
            if let app = Self.settings, Self.sheetOpen() {
                app.terminate()
                for _ in 0..<30 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(100)) }
                guard mine == run else { return }
                if !app.isTerminated {   // 它不肯退（多半正等着输密码）：请用户关一下
                    app.activate()
                    state.at = i; state.phase = .closeFirst
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard mine == run else { return }
            withAnimation(.snappy(duration: 0.3)) { state.at = i; state.phase = .busy }
            // 刚退出的那一下系统还没收拾完，会说打不开，隔一会儿再试
            for _ in 0..<6 {
                if (try? await NSWorkspace.shared.open(url, configuration: .init())) != nil { break }
                try? await Task.sleep(for: .milliseconds(250))
                guard mine == run else { return }
            }
        }
    }

    private func tick() {
        guard state.phase != .done else { return }
        let age = Date().timeIntervalSince(started)
        if age > 900 || !moving && age > 6 && Self.settings == nil { stop(); return }
        fit()
        guard !moving else { return }
        if state.phase == .closeFirst { if !Self.sheetOpen() { go(state.at) }; return }
        guard !checking, let check = task?.check else { return }
        checking = true
        let mine = run
        Task { @MainActor in
            let off = await check()
            guard mine == run else { return }
            if off != state.off { withAnimation(.snappy(duration: 0.3)) { state.off = off } }
            if state.finished(state.at) {
                // 让他看见最后一个勾打上，再往下走
                try? await Task.sleep(for: .milliseconds(700))
                guard mine == run else { return }
                if let n = state.next { go(n) } else { await finish(mine); return }
            }
            checking = false
        }
    }

    private func finish(_ mine: Int) async {
        Telemetry.shared.track(.ui(.guide_done))
        withAnimation(.snappy(duration: 0.3)) { state.phase = .done }
        fit()
        try? await Task.sleep(for: .milliseconds(1500))
        guard mine == run else { return }
        if opened { Self.settings?.terminate() }
        AppDelegate.shared?.showMain()
        stop()
    }

    // MARK: 系统设置的窗口

    static var settings: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first }
    /// 屏幕上的窗口：主窗口，加上可能盖在上面的小窗。只取位置和大小，不读内容
    private static func frames() -> [CGRect] {
        guard let pid = settings?.processIdentifier, let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return l.compactMap { w in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid, (w[kCGWindowLayer as String] as? Int) == 0, let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.width > 300, r.height > 200 else { return nil }
            return r
        }.sorted { $0.width * $0.height > $1.width * $1.height }
    }
    static func sheetOpen() -> Bool { let f = frames(); return f.count > 1 && f[0].insetBy(dx: -4, dy: -4).contains(f[1]) }

    private func make() -> NSPanel {
        let p = GrantPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true; p.level = .floating; p.hidesOnDeactivate = false
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView: SystemGuideView(state: state, again: { [weak self] in guard let self, !self.moving else { return }; self.go(self.state.at) }, close: { [weak self] in self?.stop() }))
        return p
    }

    /// 内容会变高变矮，大小和位置一起跟
    private func fit() {
        guard let panel, let v = panel.contentView else { return }
        let moved = placed.map { panel.frame.origin != $0 } ?? false, size = v.fittingSize, top = panel.frame.maxY
        if size != panel.frame.size { panel.setContentSize(size); if moved { panel.setFrameOrigin(CGPoint(x: panel.frame.minX, y: top - size.height)); placed = .zero; return } }
        guard !moved, let primary = NSScreen.screens.first else { return }
        let s = Self.frames().first.map { GrantPanelLayout.flipped($0, primaryHeight: primary.frame.height) }
        if s == nil, placed != nil { return }   // 退出重开的那两秒待在原地，不跳来跳去
        let screen = s.flatMap { f in NSScreen.screens.first { $0.frame.contains(CGPoint(x: f.midX, y: f.midY)) } } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        panel.setFrameOrigin(GrantPanelLayout.place(settings: s, screen: visible, size: size).origin)
        placed = panel.frame.origin
    }
}

struct SystemGuideView: View {
    @ObservedObject var state: GuideState
    var again: () -> Void = {}
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: state.phase == .done ? "checkmark" : "hand.point.up.left.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(UP.accent))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 14, weight: .semibold)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    if let under { Text(under).font(UP.tiny).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(minHeight: 34)
                Spacer(minLength: 8)
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 20, height: 20).background(Circle().fill(Color.primary.opacity(0.08))).contentShape(Circle()) }
                    .buttonStyle(.plain).help(L10n.t("关闭", "Close"))
            }
            if state.phase == .busy, let s = state.stage {
                GrantStepsView(steps: s.steps)
                if !s.rows.isEmpty {
                    let tall = s.rows.count > 7
                    Group { if tall { ScrollView { list(s.rows) }.frame(height: 300) } else { list(s.rows) } }
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                }
                Button(L10n.t("没看到那个窗口？再打开一次", "Can’t see the window? Open it again"), action: again).buttonStyle(.plain).font(UP.small).foregroundStyle(UP.accent)
            }
        }
        .padding(14).frame(width: 330, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
    }

    func list(_ rows: [GuideRow]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { r in
                let off = state.off.contains(r.id)
                HStack(spacing: 10) {
                    if state.checks { Image(systemName: off ? "checkmark.circle.fill" : "circle").font(.system(size: 17)).foregroundStyle(off ? UP.accent : Color.secondary.opacity(0.6)).contentTransition(.symbolEffect(.replace)) }
                    if let p = r.path { AppIcon(path: p, size: 24) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.name).font(.system(size: 13, weight: .semibold)).strikethrough(off).lineLimit(1).truncationMode(.middle)
                        if let n = r.note { Text(n).font(UP.tiny).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    }
                    .opacity(off ? 0.5 : 1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 7).accessibilityElement(children: .combine).accessibilityAddTraits(off ? .isSelected : [])
                if r.id != rows.last?.id { Divider().padding(.leading, state.checks ? 27 : 0) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 3)
    }

    var title: String {
        switch state.phase {
        case .busy: return state.stage?.title ?? ""
        case .closeFirst: return L10n.t("先点「\(ExtensionSheet.done)」关掉那个小窗", "First click \(ExtensionSheet.done) to close that sheet")
        case .done: return state.done
        }
    }
    var under: String? {
        let pane = state.stage?.pane ?? ""
        switch state.phase {
        case .busy:
            if let n = state.next { return L10n.t("办完接着去「\(state.stages[n].pane)」", "Next: \(state.stages[n].pane)") }
            return state.checks ? L10n.t("办好了，这里会打勾", "Freshen checks it off when it’s done") : nil
        case .closeFirst: return L10n.t("马上带你到「\(pane)」", "You’ll go straight to \(pane)")
        case .done: return state.doneNote
        }
    }
}

// MARK: - 各处要办的事

extension GuideTask {
    private static func prefs(_ s: String) -> URL { URL(string: "x-apple.systempreferences:" + s)! }
    private static var switchOff: String { L10n.t("关掉它右边的开关", "Turn off the switch on the right") }
    private static var switchOn: String { L10n.t("打开它右边的开关", "Turn on the switch on the right") }
    private static var find: String { L10n.t("在列表里找到下面这几个", "Find these in the list") }
    private static func off(_ n: Int, _ pane: String) -> String { L10n.t("在「\(pane)」里关掉 \(n) 个", "Turn off \(n) in \(pane)") }
    private static func on(_ name: String) -> String { L10n.t("打开「\(name)」", "Turn on \(name)") }
    private static func list(_ s: [(String, String?)]) -> [GrantStep] { s.enumerated().map { GrantStep(id: $0.offset + 1, text: $0.element.0, note: $0.element.1) } }

    // 系统扩展
    static func extensions(_ owners: [Addons.Owner], model: Model) -> GuideTask {
        let all: [(ExtensionSheet, Bool, GuideRow)] = owners.flatMap { w in w.items.filter(\.system).map { i in
            let who = w.app.map(model.nameFor) ?? w.name, name = i.shown ?? i.label
            return (ExtensionSheet(i.kind), w.app == nil, GuideRow(id: i.key, name: name, note: name == who ? nil : w.app == nil ? L10n.t("\(who) 留下的", "From \(who)") : L10n.t("属于 \(who)", "Belongs to \(who)"), path: nil))
        } }
        let new = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15
        let stages = ExtensionSheet.allCases.compactMap { s -> GuideStage? in
            let l = all.filter { $0.0 == s }
            guard !l.isEmpty else { return nil }
            let gone = l.allSatisfy(\.1)
            return GuideStage(id: s.rawValue, title: off(l.count, s.title), pane: s.title, url: new ? s.url : prefs("com.apple.Network-Settings.extension"), steps: list([
                gone ? (L10n.t("往下滑，到最底下「**Unknown**」那一组", "Scroll to the **Unknown** group at the very bottom"), L10n.t("App 删了，系统不认得它们，都归在那里", "macOS puts them there once their app is gone")) : (find, nil),
                (switchOff, ExtensionSheet.delete.map { L10n.t("想连它一起删掉：点 ⋯，选「\($0)」", "To delete it too, click ⋯ and choose \($0)") })]), rows: l.map(\.2))
        }
        let ids = Set(all.map(\.2.id))
        return GuideTask(stages: stages, check: { await Task.detached { ids.subtracting(Addons.live()) }.value },
                         done: L10n.t("都关掉了", "All turned off"), doneNote: L10n.t("重启以后就不会再运行", "They won’t run after your next restart")) { Task { await model.loadAddons(force: true) } }
    }

    // 开机启动：只有系统设置里能拨的那几个
    static func startup(_ owners: [StartupOwner], on want: Bool, model: Model) -> GuideTask {
        let pane = StartupNames.pane, ids = Set(owners.map(\.id))
        return GuideTask(stages: [GuideStage(id: "startup", title: want ? (owners.count == 1 ? on(model.startupName(owners[0])) : L10n.t("在「\(pane)」里打开 \(owners.count) 个", "Turn on \(owners.count) in \(pane)")) : off(owners.count, pane), pane: pane, url: prefs("com.apple.LoginItems-Settings.extension"), steps: list([
            (L10n.t("在「**\(StartupNames.background)**」那一段找到它", "Find it under **\(StartupNames.background)**"), L10n.t("App 按名字排，往下滑", "Apps are in alphabetical order. Scroll down.")),
            (want ? switchOn : switchOff, nil)]), rows: owners.map { GuideRow(id: $0.id, name: model.startupName($0), path: $0.path) })],
            check: {
                await model.refreshStartup(seen: false)
                try? await Task.sleep(for: .seconds(1))
                return Set(model.startup.owners.filter { ids.contains($0.id) && ($0.startsAtLogin || $0.scheduled) == want }.map(\.id)).union(want ? [] : ids.subtracting(model.startup.owners.map(\.id)))
            }, done: want ? L10n.t("打开了", "Turned on") : L10n.t("都关掉了", "All turned off"), doneNote: L10n.t("下次开机生效", "Takes effect the next time you log in"))
    }

    // 权限
    struct Access { let id: String, name: String, path: String?, caps: Set<Capability> }

    /// 27.3 起「控制电脑」那一页没有开关，只能选中以后点减号
    private static func removeOnly(_ c: Capability) -> Bool { c == .control && SystemNames.controlIsList }
    private static func enter(_ c: Capability) -> [(String, String?)] {
        // 这一项的链接在 27.3 上只到「隐私与安全」那一层，要自己点进去
        c == .allFiles && SystemNames.grant.flow == .review ? [(L10n.t("点「**\(c.systemName)**」这一行", "Click the **\(c.systemName)** row"), nil)] : []
    }
    private static func permissionDone(_ model: Model, _ pick: @escaping @MainActor () -> Set<String>) -> (@MainActor () async -> Set<String>)? {
        guard model.permissionAccess == .ready else { return nil }
        return { await model.refreshPermissions(seen: false); try? await Task.sleep(for: .seconds(1)); return pick() }
    }

    static func revoke(_ l: [Access], model: Model) -> GuideTask {
        func key(_ a: Access, _ c: Capability) -> String { a.id + "|" + c.rawValue }
        let stages = Capability.ordered.compactMap { c -> GuideStage? in
            let mine = l.filter { $0.caps.contains(c) }
            guard !mine.isEmpty else { return nil }
            return GuideStage(id: c.rawValue, title: off(mine.count, c.systemName), pane: c.systemName, url: c.settingsURL,
                steps: list(enter(c) + [removeOnly(c) ? (L10n.t("在列表里点一下它，再点列表下面的 **−**", "Click it in the list, then click **−** below the list"), nil) : (mine.count == 1 ? L10n.t("在列表里找到它，关掉右边的开关", "Find it in the list and turn off its switch") : L10n.t("在列表里找到下面这几个，关掉右边的开关", "Find these in the list and turn off their switches"), nil)]),
                rows: mine.map { GuideRow(id: key($0, c), name: $0.name, path: $0.path) })
        }
        let known = l.allSatisfy { $0.caps.isSubset(of: Capability.systemLevel) }
        return GuideTask(stages: stages, check: known ? permissionDone(model) {
            Set(l.flatMap { a in a.caps.filter { !(model.permissions.apps[a.id]?.held ?? model.permissions.tools[a.id] ?? []).contains($0) }.map { key(a, $0) } })
        } : nil, done: L10n.t("都关掉了", "All turned off"))
    }

    /// 已经删掉的 App 还列在那里
    static func clearGone(_ caps: [Capability], model: Model) -> GuideTask {
        let gone = model.permissions.gone
        let stages = caps.compactMap { c -> GuideStage? in
            let ids = gone.filter { $0.value.contains(c) }.keys.sorted()
            guard !ids.isEmpty else { return nil }
            return GuideStage(id: c.rawValue, title: L10n.t("在「\(c.systemName)」里清掉 \(ids.count) 个", "Clear \(ids.count) from \(c.systemName)"), pane: c.systemName, url: c.settingsURL,
                steps: list(enter(c) + [(L10n.t("在列表里点一下它，再点列表下面的 **−**", "Click it in the list, then click **−** below the list"), L10n.t("App 已经删了，名字可能是下面小字那样的", "The app is gone, so it may be listed by the name in small print"))]),
                rows: ids.map { let n = PermissionsPage.prettyName($0); return GuideRow(id: $0 + "|" + c.rawValue, name: n, note: n == $0 ? nil : $0) })
        }
        return GuideTask(stages: stages, check: permissionDone(model) {
            Set(stages.flatMap(\.rows).map(\.id)).subtracting(model.permissions.gone.flatMap { g in g.value.map { g.key + "|" + $0.rawValue } })
        }, done: L10n.t("都清掉了", "All cleared"))
    }

    /// 收回以后又想给它
    static func allow(_ e: RevokeEntry, model: Model) -> GuideTask {
        let stages = e.caps.map { c in
            GuideStage(id: c.rawValue, title: L10n.t("重新允许\(e.appName)", "Allow \(e.appName) again"), pane: c.systemName, url: c.settingsURL,
                steps: list(enter(c) + (removeOnly(c) ? [(L10n.t("点列表下面的 **+**，选「**\(e.appName)**」", "Click **+** below the list and choose **\(e.appName)**"), nil)]
                    : [(L10n.t("在列表里打开「**\(e.appName)**」的开关", "Turn on **\(e.appName)** in the list"), Capability.systemLevel.contains(c) ? L10n.t("列表里没有的，点下面的 + 选它", "Not listed? Click + below and choose it") : L10n.t("列表里没有的，打开它，用到时系统会问你", "Not listed? Open the app and macOS asks when it needs this"))])),
                rows: [GuideRow(id: c.rawValue, name: e.appName, note: c.title, path: e.path)])
        }
        return GuideTask(stages: stages, check: Set(e.caps).isSubset(of: Capability.systemLevel) ? permissionDone(model) {
            Set((model.permissions.apps[e.path]?.held ?? []).map(\.rawValue))
        } : nil, done: L10n.t("打开了", "Turned on"))
    }

    // 常新自己的几样
    private static func mine(_ pane: String, _ url: String, _ steps: [(String, String?)], note: String? = nil, ok: @escaping @MainActor () async -> Bool, then: @escaping @MainActor () -> Void) -> GuideTask {
        let name = GrantGuide.appName
        return GuideTask(stages: [GuideStage(id: "self", title: on(name), pane: pane, url: prefs(url), steps: list(steps), rows: [GuideRow(id: "self", name: name, note: note, path: GrantHelper.appPath)])],
                         check: { await ok() ? ["self"] : [] }, done: L10n.t("打开了", "Turned on"), finished: then)
    }
    static func helper(then: @escaping @MainActor () -> Void = {}) -> GuideTask {
        mine(StartupNames.pane, "com.apple.LoginItems-Settings.extension", [(L10n.t("在「**\(StartupNames.background)**」那一段找到它", "Find it under **\(StartupNames.background)**"), nil), (switchOn, nil)],
             note: L10n.t("免密更新", "Password-free updates"), ok: { await Task.detached { PasswordFree.isOn }.value }, then: then)
    }
    static func loginItem(then: @escaping @MainActor () -> Void) -> GuideTask {
        mine(StartupNames.pane, "com.apple.LoginItems-Settings.extension", [(L10n.t("在「**\(StartupNames.background)**」那一段找到它", "Find it under **\(StartupNames.background)**"), nil), (switchOn, nil)],
             note: L10n.t("登录时打开常新", "Open Freshen at login"), ok: { await LoginState.shared.look() }, then: then)
    }
    static func notifications(then: @escaping @MainActor () -> Void) -> GuideTask {
        mine(L10n.t("通知", "Notifications"), "com.apple.Notifications-Settings.extension?id=" + (Bundle.main.bundleIdentifier ?? "dev.local.freshen"), [(L10n.t("打开最上面的开关", "Turn on the switch at the top"), nil)],
             ok: { await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized }, then: then)
    }

    // macOS 自己的
    static func fix(_ i: SystemHealth.Issue, model: Model) -> GuideTask? {
        guard let s = i.settings else { return nil }
        let steps: [(String, String?)], pane: String, look: Bool
        switch i {
        case .macUpdate(let v):
            pane = SystemWords.update; look = false
            steps = [(L10n.t("点「\(v)」旁边的更新按钮", "Click the update button next to \(v)"), L10n.t("中间会重启，先存好手上的文件", "This Mac restarts, so save your work first"))]
        case .securityUpdatesOff:
            pane = SystemWords.update; look = true
            steps = [(L10n.t("点「**\(SystemWords.autoUpdate)**」右边的 **ⓘ**", "Click **ⓘ** next to **\(SystemWords.autoUpdate)**"), nil), (L10n.t("打开「**\(SystemWords.security)**」", "Turn on **\(SystemWords.security)**"), nil)]
        case .diskNotEncrypted:
            pane = SystemWords.fileVault; look = true
            steps = [(L10n.t("打开「**\(SystemWords.fileVault)**」的开关，输入密码", "Turn on **\(SystemWords.fileVault)** and enter your password"), nil), (L10n.t("把恢复密钥记在别处", "Keep the recovery key somewhere else"), L10n.t("忘了密码时，要靠它才能打开这块磁盘", "It’s the only way in if you forget your password"))]
        case .gatekeeperOff:
            pane = SystemWords.privacy; look = true
            steps = [(L10n.t("往下滑到「安全性」", "Scroll down to Security"), nil), (L10n.t("在「允许以下来源的应用程序」里选「**\(SystemWords.knownDevelopers)**」", "Under “Allow applications from”, choose **\(SystemWords.knownDevelopers)**"), nil)]
        case .noBackup:
            pane = L10n.t("时间机器", "Time Machine"); look = true
            steps = [(L10n.t("接上一块移动硬盘", "Connect an external drive"), L10n.t("里面的东西可能会被抹掉，用空的那块", "It may be erased, so use an empty one")), (L10n.t("点「添加备份磁盘」，选它", "Click Add Backup Disk and choose it"), nil)]
        case .backupOld:
            pane = L10n.t("时间机器", "Time Machine"); look = true
            steps = [(L10n.t("接上平时备份用的那块硬盘", "Connect the drive you back up to"), L10n.t("接上以后，系统过一会儿会自己开始备份", "macOS starts backing up on its own shortly after"))]
        case .battery:
            pane = L10n.t("电池", "Battery"); look = false
            steps = [(L10n.t("点「电池健康」右边的 **ⓘ**", "Click **ⓘ** next to Battery Health"), L10n.t("里面写着现在的容量，和要不要检修", "It shows the current capacity and whether it needs service"))]
        case .sipOff, .diskFailing, .restart: return nil
        }
        let key = i.key
        let what: String = switch i { case .securityUpdatesOff: SystemWords.security; case .diskNotEncrypted: SystemWords.fileVault; case .gatekeeperOff: SystemWords.knownDevelopers; default: L10n.t("备份", "Backup") }
        let rows: [GuideRow] = look ? [GuideRow(id: key, name: what)] : []
        let check: @MainActor () async -> Set<String> = {
            await model.loadIssues()
            try? await Task.sleep(for: .seconds(2))
            return model.issues.contains { $0.key == key } ? Set<String>() : Set([key])
        }
        return GuideTask(stages: [GuideStage(id: key, title: i.title, pane: pane, url: prefs(s), steps: list(steps), rows: rows)],
                         check: look ? check : nil, finished: { Task { await model.loadIssues() } })
    }

    // 网络
    static func network(_ r: NetCheck.Result, then: @escaping @MainActor () -> Void) -> GuideTask? {
        switch r {
        case .deadProxy(let p):
            let pane = L10n.t("代理", "Proxies")
            return GuideTask(stages: [GuideStage(id: "proxy", title: L10n.t("关掉没在运行的代理", "Turn off the proxy that isn’t running"), pane: pane, url: prefs("com.apple.Network-Settings.extension?Proxies"), steps: list([
                (L10n.t("关掉开着的那几个代理开关", "Turn off every proxy that’s switched on"), L10n.t("网页代理、安全网页代理、SOCKS 代理都看一眼", "Check web, secure web and SOCKS")), (L10n.t("点右下角的「好」", "Click OK at the bottom right"), nil)]), rows: [GuideRow(id: "proxy", name: p)])],
                check: { ProxyState.on ? [] : ["proxy"] }, done: L10n.t("都关掉了", "All turned off"), doneNote: L10n.t("常新再查一次网络", "Freshen checks the network again"), finished: then)
        case .noNames:
            return GuideTask(stages: [GuideStage(id: "dns", title: L10n.t("换一个 DNS", "Switch to another DNS server"), pane: "DNS", url: prefs("com.apple.Network-Settings.extension?DNS"), steps: list([
                (L10n.t("点「DNS 服务器」下面的 **+**，填 **223.5.5.5**", "Click **+** under DNS Servers and enter **1.1.1.1**"), L10n.t("在国外就填 1.1.1.1", "Or 8.8.8.8 if that one doesn’t help")), (L10n.t("点右下角的「好」", "Click OK at the bottom right"), nil)]))], finished: then)
        case .noLink, .noAddress:
            return GuideTask(stages: [GuideStage(id: "wifi", title: "Wi‑Fi", pane: "Wi‑Fi", url: prefs("com.apple.wifi-settings-extension"), steps: list(r == .noLink
                ? [(L10n.t("打开 Wi‑Fi，选一个网络", "Turn on Wi‑Fi and pick a network"), nil)]
                : [(L10n.t("把 Wi‑Fi 的开关关掉，再打开", "Turn Wi‑Fi off, then on again"), L10n.t("还不行就重启路由器", "If that fails, restart the router"))]))], finished: then)
        default: return nil
        }
    }
}

/// 系统现在有没有开着代理
enum ProxyState {
    static var on: Bool {
        guard let d = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return false }
        return ["HTTPEnable", "HTTPSEnable", "SOCKSEnable"].contains { (d[$0] as? Int) == 1 }
    }
}
