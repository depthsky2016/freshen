import SwiftUI
import AppKit
import UpkeepCore

// 启动页（第二十二轮立项；第二十四轮重做，12-24 作者「这里没有畅快感」「让用户感觉经常像买了一台新电脑」）。
// 原来一行一个 App，十四行里十三行写着「去系统设置关」：每关一个跳出去一次，关完也没有任何变化可看。
// 现在一屏两个框：左边「关掉」，右边「留下」，点图标换边，一个按钮一次关完；做完报开机从几个变成几个，
// 还开着的当场退出、报腾出多少内存。挑过一次以后，只有新混进来的才再提出来，所以一直是清爽的。
// 逐个的开关收在下面，一行一个开关，不再跳出去。

struct StartupPage: View {
    @EnvironmentObject var model: Model
    let query: String
    /// 收着的几栏，展开了哪几栏
    @State private var opened: Set<String> = Env.snapshotStartupOpen ? ["closed", "timed", "scripts"] : []

    func match(_ w: StartupOwner) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty || model.startupName(w).lowercased().contains(q) || w.title.lowercased().contains(q)
    }
    func off(_ w: StartupOwner) -> Bool { model.startupOff(w) }

    var body: some View {
        // 第一次摆全部；挑过以后只摆新来的和又自己开的，留下的那些不再拿出来问
        let picks = model.startupOffer
        // 有建议关的，或者用户正在挑：出两个框
        let picking = query.isEmpty && model.startupResult == nil && picks.contains { model.startupSuggested($0) }
        let rest = model.startup.owners.filter { match($0) && $0.kind != .script && $0.kind != .gone }
        // 正在挑的那几个不在下面再列一遍
        let asking = picking ? Set(picks.map(\.id)) : []
        let login = rest.filter { $0.startsAtLogin && !asking.contains($0.id) }, timed = rest.filter { !$0.startsAtLogin && $0.scheduled && !model.startupHeldOff($0) }
        let closed = rest.filter { w in model.startupHeldOff(w) || !w.startsAtLogin && !w.scheduled && w.items.contains { !$0.isOn && $0.when != .onDemand } }
        let gone = model.startup.owners.filter { match($0) && $0.kind == .gone && !asking.contains($0.id) }
        let scripts = model.startup.owners.filter { match($0) && $0.kind == .script }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(L10n.t("开机启动", "Startup")).font(UP.pageTitle)
                if !model.startupLoaded {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L10n.t("正在看开机时会启动什么…", "Checking what starts with this Mac…")).font(UP.body).foregroundStyle(.secondary) }
                        .padding(.top, 24)
                } else {
                    if picking { picker(picks) } else if query.isEmpty { fresh }
                    section(picking ? L10n.t("你留下的", "Kept") : L10n.t("跟着开机启动", "Starts with This Mac"), login)
                    folded("closed", L10n.t("开机不启动", "Doesn’t Start by Itself"), closed)
                    folded("timed", L10n.t("不随开机启动，定时在后台运行", "Runs on a Schedule"), timed,
                           note: L10n.t("多半是检查更新的小程序，跑几秒就退出。", "Mostly small update checkers that run for a few seconds and quit."))
                    folded("gone", L10n.t("删掉的 App 留下的", "Left Behind by Deleted Apps"), gone,
                           note: L10n.t("App 已经不在，启动文件还留着。关着的不会再运行，占不了什么地方。", "The apps are gone but their startup files remain. The ones that are off never run and take almost no space."))
                    folded("scripts", L10n.t("脚本和命令行工具", "Scripts and Command-Line Tools"), scripts,
                           note: L10n.t("你自己或开发工具装的，不属于某个 App。", "Installed by you or a developer tool, not part of any app."))
                    if !query.isEmpty, rest.isEmpty, gone.isEmpty, scripts.isEmpty { empty }
                    if query.isEmpty { footer }
                }
            }
            .padding(.horizontal, 36).padding(.top, 26).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { if !Env.snapshot { model.loadStartup() } }
        .onChange(of: model.results.count) { _, _ in model.loadStartup() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.loadStartup() }
        // 看过结果、离开这一页，下次进来就是平时的样子
        .onDisappear { if !Env.snapshot, !model.freshBusy, model.freshRun == nil, model.startupResult?.quitting != true { model.startupResult = nil } }
    }

    // MARK: 两个框

    @ViewBuilder func picker(_ picks: [StartupOwner]) -> some View {
        let out = picks.filter(off).sorted { (model.startupIdleDays($0) ?? -1) > (model.startupIdleDays($1) ?? -1) }
        let keep = picks.filter { !off($0) }
        let n = picks.filter { $0.kind != .gone }.count - model.startupGone.count
        let more = model.startupKnown != nil
        Text(more ? L10n.t("还有 \(model.startupNewCount) 个 App 跟着开机启动", "\(model.startupNewCount) more apps start with this Mac")
                  : L10n.t("开机时，\(max(0, n)) 个 App 跟着一起启动", "\(max(0, n)) apps start with this Mac"))
            .font(.system(size: 26, weight: .semibold)).monospacedDigit().contentTransition(.numericText()).padding(.top, 20).fixedSize(horizontal: false, vertical: true)
        Text(more ? L10n.t("上次挑完以后新加进来的，或者关过又自己打开的。想留的点一下，换到右边。", "They were added since you last chose, or came back after you turned them off. Click any you want to keep.")
                  : L10n.t("新买的 Mac 一个都没有。点图标可以换到另一边，挑好了一次关掉；要用时照常打开，随时开得回来。",
                           "A new Mac has none. Click an icon to move it to the other side, then turn them all off at once. The apps still open as usual, and you can turn any of them back on."))
            .font(UP.body).foregroundStyle(.secondary).padding(.top, 5).fixedSize(horizontal: false, vertical: true)
        HStack(alignment: .top, spacing: 14) {
            tray(L10n.t("关掉", "Turn Off"), out.filter { !model.startupGone.contains($0.id) }, strong: true)
            tray(L10n.t("留下", "Keep"), keep, strong: false)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 18)
        HStack(spacing: 16) {
            Button {
                Task { await model.cleanStartup(out, seen: picks); model.startupChosen = [:] }
            } label: {
                Text(model.startupBusy ? L10n.t("正在关…", "Turning Off…") : out.isEmpty ? L10n.t("就这些，都留下", "Keep All of These") : L10n.t("关掉这 \(out.count) 个", "Turn Off These \(out.count)"))
            }
            .buttonStyle(PillStyle(prominent: true)).disabled(model.startupBusy)
            if !PasswordFree.isOn, out.contains(where: { model.startupTodo($0).contains(where: \.system) }) {
                Text(L10n.t("其中有系统级的，要输一次管理员密码", "Some run at the system level and need your administrator password once")).font(UP.small).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 18)
    }

    func tray(_ title: String, _ l: [StartupOwner], strong: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text("\(l.count)").font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88, maximum: 120), spacing: 6, alignment: .top)], alignment: .leading, spacing: 14) {
                ForEach(l, id: \.id) { w in
                    StartupTile(name: model.startupName(w), note: note(w), warn: w.kind == .gone || model.isStartupIdle(w) || model.isStartupBack(w), path: w.path ?? "", kind: w.kind) {
                        withAnimation(.snappy(duration: 0.25)) { model.startupChosen[w.id] = !off(w) }
                    }
                    .disabled(model.startupBusy)
                    .help(detail(w).text)
                    .contextMenu { menu(w) }
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16).frame(maxWidth: .infinity, minHeight: 150, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(strong ? AnyShapeStyle(UP.accentSoft) : AnyShapeStyle(Color.primary.opacity(0.045))))
    }

    /// 图标底下那一小行：为什么放在这边
    func note(_ w: StartupOwner) -> String { Self.note(w, model) }
    @MainActor static func note(_ w: StartupOwner, _ model: Model) -> String {
        if w.kind == .gone { return L10n.t("App 已经不在", "App is gone") }
        if model.isStartupBack(w) { return L10n.t("关过又自己开了", "Came back") }
        if model.isStartupIdle(w), let d = model.startupIdleDays(w) { return UninstallPage.lastUsedText(d) }
        switch w.caution {
        case .security: return L10n.t("安全", "Security")
        case .network: return L10n.t("网络", "Network")
        case .remote: return L10n.t("远程控制", "Remote")
        case .input: return L10n.t("键鼠和输入法", "Input")
        case .sync: return L10n.t("同步", "Sync")
        case .systemExtension: return L10n.t("系统扩展", "Extension")
        case nil: return usage(w, model)
        }
    }

    // MARK: 清爽的样子

    @ViewBuilder var fresh: some View {
        let r = model.startupResult, n = model.atLoginCount
        HStack(alignment: .center, spacing: 20) {
            CheckSeal()
            VStack(alignment: .leading, spacing: 5) {
                Text(n == 0 ? L10n.t("开机干干净净，和新的一样", "Starts clean, like a new Mac") : r != nil ? L10n.t("开机只剩 \(n) 个 App 跟着启动", "Only \(n) apps start with this Mac now") : L10n.t("开机有 \(n) 个 App 跟着启动", "\(n) apps start with this Mac"))
                    .font(.system(size: 26, weight: .semibold)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                Text(freshNote(r)).font(UP.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 22)
        if let r {
            HStack(spacing: 16) {
                if r.quitting {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("正在请它们退出…", "Asking them to quit…")).font(UP.body).foregroundStyle(.secondary)
                } else if r.freed == nil, r.open > 0 {
                    Button(L10n.t("现在就退出还开着的 \(r.open) 个", "Quit the \(r.open) Still Open")) { Task { await model.quitStartup() } }.buttonStyle(PillStyle(prominent: true)).fixedSize()
                    Text(L10n.t("它们现在占着 \(Self.memory(r.openBytes)) 内存", "They’re using \(Self.memory(r.openBytes)) of memory now")).font(UP.small).foregroundStyle(.secondary)
                }
                Button(L10n.t("全部开回", "Turn Them All Back On")) { Task { await model.undoCleanStartup() } }.buttonStyle(UPLink()).font(UP.small).disabled(model.startupBusy || model.freshBusy || r.quitting)
            }
            .frame(minHeight: 32).padding(.top, 16)
        }
    }

    func freshNote(_ r: StartupResult?) -> String {
        guard let r else {
            return model.startupKnown != nil ? L10n.t("都是你留下的。以后再有 App 自己加进来，会在这里提出来。", "These are the ones you kept. If another app adds itself, it shows up here.")
                                             : L10n.t("都是关掉会影响使用的。不想要的，在下面关掉就行。", "Turning these off affects how they work. Switch off any you don’t want below.")
        }
        if let f = r.freed {
            let a = f > 0 ? L10n.t("已经退出，腾出 \(Self.memory(f)) 内存。", "They quit and freed \(Self.memory(f)) of memory.") : ""
            return a + (r.stuck > 0 ? L10n.t("\(r.stuck) 个没有退出，可能有没保存的内容。", " \(r.stuck) didn’t quit, maybe because of unsaved work.") : "")
        }
        return L10n.t("原来有 \(r.before) 个，刚关掉 \(r.owners.count) 个。下次开机就是这样。", "It was \(r.before); you just turned off \(r.owners.count). It takes effect the next time you log in.")
    }
    static func memory(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .memory) }

    // MARK: 分组和行

    @ViewBuilder func section(_ title: String, _ items: [StartupOwner]) -> some View {
        if !items.isEmpty {
            header(title, items.count)
            ForEach(Array(items.enumerated()), id: \.element.id) { i, w in row(w, first: i == 0) }
        }
    }

    /// 平时用不着看的几栏：只占一行，点开才列
    @ViewBuilder func folded(_ key: String, _ title: String, _ items: [StartupOwner], note: String? = nil) -> some View {
        if !items.isEmpty {
            let open = opened.contains(key) || !query.isEmpty
            HStack(spacing: 12) {
                header(title, items.count, pad: false)
                Button(open ? L10n.t("收起", "Hide") : L10n.t("列出来", "Show")) {
                    if key == "scripts" { model.ui(.startup_show_scripts) }
                    if opened.contains(key) { opened.remove(key) } else { opened.insert(key) }
                }
                .buttonStyle(UPLink()).font(UP.small).disabled(!query.isEmpty)
            }
            .padding(.top, key == "closed" ? 30 : 14)
            if open {
                if let note { Text(note).font(UP.small).foregroundStyle(.secondary).padding(.vertical, 2).fixedSize(horizontal: false, vertical: true) }
                ForEach(Array(items.enumerated()), id: \.element.id) { i, w in row(w, first: i == 0) }
            }
        }
    }

    func header(_ title: String, _ n: Int, pad: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(L10n.t("\(n) 个", "\(n)")).font(UP.small).foregroundStyle(.secondary).monospacedDigit()
            Spacer()
        }
        .padding(.top, pad ? 30 : 0).padding(.bottom, pad ? 4 : 0)
    }

    func row(_ w: StartupOwner, first: Bool) -> some View {
        let d = detail(w)
        return VStack(spacing: 0) {
            if !first { Divider().overlay(UP.hairline).padding(.leading, 48) }
            HStack(spacing: 12) {
                StartupIcon(path: w.path ?? "", size: 36, kind: w.kind)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.startupName(w)).font(UP.rowTitle).lineLimit(1)
                    Text(d.text).font(UP.small).foregroundStyle(d.warn ? UP.warning : .secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                Text(usage(w)).font(UP.small).foregroundStyle(model.isStartupIdle(w) ? UP.warning : .secondary).monospacedDigit().lineLimit(1).fixedSize()
                action(w)
                MoreMenu { menu(w) }
            }
            .padding(.vertical, 8)
        }
    }

    func action(_ w: StartupOwner) -> some View { StartupSwitch(w: w) }

    @ViewBuilder func menu(_ w: StartupOwner) -> some View {
        if model.startupHeldOff(w), w.scheduled, !model.startupTodo(w).isEmpty {
            Button(L10n.t("定时运行也关掉", "Turn Off Scheduled Runs Too")) { Task { await model.turnOffStartup([w]) } }
        }
        Button(L10n.t("打开系统设置的「\(StartupNames.pane)」", "Open \(StartupNames.pane) in System Settings")) { model.openLoginSettings() }
        if let p = w.path { Button(L10n.t("在访达中显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } }
        let files = w.items.compactMap(\.plist)
        if !files.isEmpty { Button(L10n.t("显示启动文件", "Show Startup Files")) { NSWorkspace.shared.activateFileViewerSelecting(files.map { URL(fileURLWithPath: $0) }) } }
    }

    func usage(_ w: StartupOwner) -> String { Self.usage(w, model) }
    @MainActor static func usage(_ w: StartupOwner, _ model: Model) -> String {
        if w.kind == .gone { return L10n.t("App 已经不在", "App is gone") }
        if let p = w.path, model.runningApps.contains(p) { return L10n.t("正在运行", "Running") }
        if w.running, model.isStartupIdle(w), let d = model.startupIdleDays(w) { return UninstallPage.lastUsedText(d) + " · " + L10n.t("后台正在运行", "Running in Background") }
        if w.running { return L10n.t("后台正在运行", "Running in Background") }
        guard w.kind == .app, let d = model.startupIdleDays(w) else { return "" }
        return UninstallPage.lastUsedText(d)
    }

    /// 第二行：先说要紧的（又自己打开了、关了会怎样），没有就说它是怎么起来的
    func detail(_ w: StartupOwner) -> (text: String, warn: Bool) {
        if w.kind == .script { return (((w.items[0].script ?? w.items[0].program ?? "") as NSString).abbreviatingWithTildeInPath, false) }
        if w.items.contains(where: { $0.isOn && model.startupBack.contains($0.label) }) {
            return (L10n.t("你关过，它又自己打开了。多半是 App 更新或打开时重新登记的，可以到它自己的设置里关。", "You turned this off and it came back, usually because the app registered itself again. Look for a switch in the app’s own settings."), true)
        }
        if model.startupHeldOff(w) { return (w.scheduled ? L10n.t("开机不启动，隔一段时间运行一次", "Doesn’t start by itself, runs from time to time") : L10n.t("开机不启动", "Doesn’t start by itself"), false) }
        if w.isOn, let c = w.caution { return (Self.effect(c), false) }
        if w.kind == .gone {
            if !w.isOn { return (L10n.t("开机不启动", "Doesn’t start by itself"), false) }
            return !w.items.contains { $0.isOn && $0.movable() } ? (L10n.t("启动文件在系统文件夹里，要管理员才能删。可以在「⋯」里找到它。", "Its startup file is in a system folder and needs an administrator to remove. Find it under “⋯”."), false)
                                      : (L10n.t("启动文件还留着，每次开机系统都会去找它。", "Its startup file is still there, and macOS looks for the app every time."), false)
        }
        if model.isSelf(w), w.startsAtLogin { return (L10n.t("关掉后，要打开常新才会查新版本", "If turned off, Freshen only checks for updates while it’s open"), false) }
        if w.startsAtLogin { return (w.items.contains { $0.isOn && $0.kind == .login } ? L10n.t("开机时打开", "Opens when you log in") : L10n.t("开机后在后台运行", "Runs in the background after you log in"), false) }
        if w.scheduled { return (L10n.t("隔一段时间运行一次", "Runs from time to time"), false) }
        return (w.items.contains { $0.state == .offInSystem } ? L10n.t("在系统设置里关着", "Turned off in System Settings") : L10n.t("开机不启动", "Doesn’t start by itself"), false)
    }

    static func effect(_ c: StartupCaution) -> String {
        switch c {
        case .security: return L10n.t("安全类。关掉后，打开它之前不会保护或自动填充", "Security. If turned off, it won’t protect or fill in anything until you open it")
        case .network: return L10n.t("网络类。关掉后，开机不会自动连接", "Network. If turned off, it won’t connect by itself")
        case .remote: return L10n.t("远程控制类。关掉后，重启这台 Mac 就不能从别处连进来", "Remote control. If turned off, you can’t reach this Mac after it restarts")
        case .input: return L10n.t("键盘、鼠标或输入法。关掉后，你的按键和手感设置不会生效", "Keyboard, mouse or input. If turned off, your custom settings won’t apply")
        case .sync: return L10n.t("同步类。关掉后，打开它之前文件不会同步", "Sync. If turned off, files won’t sync until you open it")
        case .systemExtension: return L10n.t("带着系统扩展。关掉后，它的一部分功能可能用不了", "Comes with a system extension. If turned off, some of its features may stop working")
        }
    }

    /// App 简介里的一行
    static func shortStatus(_ w: StartupOwner) -> String? {
        if w.startsAtLogin { return L10n.t("每次开机都会启动", "Starts every time") }
        if w.scheduled { return L10n.t("定时在后台运行", "Runs on a schedule") }
        return w.items.contains { $0.when != .onDemand } ? L10n.t("开机不启动", "Doesn’t start by itself") : nil
    }

    // MARK: 页脚

    var empty: some View {
        HStack(spacing: 10) {
            Image(systemName: query.isEmpty ? "checkmark.circle" : "magnifyingglass").font(.system(size: 20)).foregroundStyle(.secondary)
            Text(query.isEmpty ? L10n.t("没有要看的", "Nothing to review") : L10n.t("没有叫「\(query)」的启动项", "No startup items match “\(query)”")).font(UP.body)
        }
        .padding(.top, 30)
    }

    /// 没有完全磁盘访问时说清楚少看了什么；这页其余内容不受影响
    @ViewBuilder var footer: some View {
        if !model.startup.loginListRead {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                let denied = model.startup.loginListDenied
                Text(denied ? L10n.t("系统设置「\(StartupNames.openAtLogin)」名单里的 App 没有列在这里：要先允许常新读取，才看得到那张名单。", "Apps in the \(StartupNames.openAtLogin) list in System Settings are not shown here. Freshen needs your permission to read that list.")
                            : L10n.t("系统设置「\(StartupNames.openAtLogin)」名单里的 App 没有列在这里：这一版系统的名单，常新还读不懂。", "Apps in the \(StartupNames.openAtLogin) list in System Settings are not shown here. Freshen can’t read this version of the list yet."))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if denied { Button(L10n.t("去允许", "Open Settings")) { model.ui(.startup_grant); model.goToPage = .permissions }.buttonStyle(UPLink()) }
                Button(L10n.t("在系统设置里看", "Show in System Settings")) { model.openLoginSettings() }.buttonStyle(UPLink())
            }
            .font(UP.small).padding(.top, 34)
        }
    }
}

/// 框里的一个：图标、名字、一小行原因；点一下换边
struct StartupTile: View {
    let name: String, note: String
    let warn: Bool
    let path: String
    let kind: StartupOwner.Kind
    let tap: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: tap) {
            VStack(spacing: 5) {
                StartupIcon(path: path, size: 48, kind: kind)
                Text(name).font(UP.small).lineLimit(2).multilineTextAlignment(.center)
                Text(note.isEmpty ? " " : note).font(UP.tiny).foregroundStyle(warn ? UP.warning : .secondary).lineLimit(2).multilineTextAlignment(.center)
            }
            .padding(.vertical, 8).padding(.horizontal, 4).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(hover ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

/// 启动项的图标：有 App 的画 App 图标，脚本画终端，已经不在的画空框
struct StartupIcon: View {
    let path: String
    var size: CGFloat = 36
    var kind: StartupOwner.Kind = .app
    var body: some View {
        if !path.isEmpty, kind == .app || kind == .program {
            AppIcon(path: path, size: size)
        } else {
            Image(systemName: kind == .script ? "terminal" : kind == .program ? "gearshape.2" : "questionmark.app.dashed")
                .font(.system(size: size * 0.55)).foregroundStyle(.secondary).frame(width: size, height: size)
        }
    }
}

// MARK: - 关之前的确认（启动页、App 简介共用，挂在主窗口上）

struct StartupConfirm: ViewModifier {
    @EnvironmentObject var model: Model
    func body(content: Content) -> some View {
        content.alert(model.startupAsk.map(title) ?? "", isPresented: Binding(get: { model.startupAsk != nil }, set: { if !$0 { model.startupAsk = nil } }), presenting: model.startupAsk) { a in
            Button(L10n.t("关掉", "Turn Off")) { Task { await model.turnOffStartup(a.owners) } }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: { a in Text(message(a)) }
    }

    func title(_ a: StartupAsk) -> String {
        guard a.owners.count == 1, let w = a.owners.first else { return L10n.t("关掉这 \(a.owners.count) 个 App 的开机启动？", "Stop these \(a.owners.count) apps from starting by themselves?") }
        return w.startsAtLogin ? L10n.t("关掉「\(model.startupName(w))」的开机启动？", "Stop “\(model.startupName(w))” from starting by itself?")
                               : L10n.t("不让「\(model.startupName(w))」在后台定时运行？", "Stop “\(model.startupName(w))” from running on a schedule?")
    }

    func message(_ a: StartupAsk) -> String {
        var out: [String] = []
        if a.owners.count > 1 { out.append(a.owners.map(model.startupName).joined(separator: L10n.t("、", ", ")) + L10n.t("。", ".")) }
        if a.owners.count == 1, let c = a.owners[0].caution { out.append(StartupPage.effect(c) + L10n.t("。", ".")) }
        let alive = a.owners.filter { $0.kind != .gone }
        if !alive.isEmpty {
            out.append(L10n.t("现在开着的不受影响，下次开机起生效。", "Anything open now keeps running. This takes effect the next time you log in."))
            out.append(alive.allSatisfy { $0.kind == .script || $0.kind == .program }
                ? L10n.t("文件留在原处，不会删；想恢复，在「开机启动」页打开它的开关。", "The files stay where they are. To undo, switch it back on in Startup.")
                : L10n.t("App 本身不会删，要用时照常打开；想恢复，在「开机启动」页打开它的开关。", "The app stays where it is and opens as usual. To undo, switch it back on in Startup."))
        }
        let gone = a.owners.filter { $0.kind == .gone }.flatMap(model.startupTodo)
        if gone.contains(where: { !$0.movable() }) { out.append(L10n.t("装在系统文件夹里的启动文件不删，只是停用。", "Startup files in system folders are turned off, not removed.")) }
        if gone.contains(where: { $0.movable() }) { out.append(L10n.t("已经删掉的 App，它的启动文件会移进常新的备份，可以从记录里放回。", "For deleted apps, the startup file moves into Freshen’s backup and can be put back from History.")) }
        return out.joined(separator: "\n")
    }
}

// MARK: - 记录里的一行

func startupSummary(_ e: StartupEntry) -> String {
    switch e.action {
    case .off: return L10n.t("关掉了开机启动", "Turned off at startup")
    case .on: return L10n.t("开回了开机启动", "Turned back on at startup")
    case .clean: return L10n.t("移走了留下的启动文件", "Moved its leftover startup file away")
    }
}

struct StartupUndoLink: View {
    @EnvironmentObject var model: Model
    let e: StartupEntry
    var body: some View {
        if e.undone {
            Text(L10n.t("已还原", "Restored")).font(UP.tiny).foregroundStyle(.tertiary)
        } else if e.action != .on {
            Button(e.action == .clean ? L10n.t("放回", "Put Back") : L10n.t("开回", "Turn On")) { Task { await model.undoStartup(e) } }.buttonStyle(UPLink()).font(UP.small)
        }
    }
}

struct StartupRow: View {
    let e: StartupEntry
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                StartupIcon(path: e.path, size: 40, kind: e.path.isEmpty ? .gone : .app)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.appName).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(startupSummary(e)).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                    Text(logWhen(e.date)).font(UP.tiny).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer(minLength: 12)
                StartupUndoLink(e: e)
            }
            .padding(.vertical, 10)
            Divider().overlay(UP.hairline).padding(.leading, 54)
        }
    }
}

/// 一行一个开关，拨一下就生效。只有在系统设置里关掉的，常新开不回来，带过去
struct StartupSwitch: View {
    @EnvironmentObject var model: Model
    let w: StartupOwner
    @ViewBuilder var body: some View {
        let todo = model.startupTodo(w), on = !model.startupHeldOff(w) && (w.startsAtLogin || w.scheduled || (w.kind == .gone && w.isOn))
        if on ? !todo.isEmpty : !w.reopenable.isEmpty {
            Toggle("", isOn: Binding(get: { on }, set: { want in
                Task { if want { await model.turnOnStartup([w]) } else { model.rememberStartup([w.id]); await model.turnOffStartup([w]) } }
            }))
            .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(UP.accent).disabled(model.startupBusy || model.freshBusy)
            .accessibilityLabel(model.startupName(w))
        } else if w.kind != .gone {
            Button(on ? L10n.t("去系统设置关", "System Settings") : L10n.t("去系统设置开", "System Settings")) { model.openLoginSettings() }.buttonStyle(UPLink()).font(UP.small)
        }
    }
}
