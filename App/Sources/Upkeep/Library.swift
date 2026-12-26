import SwiftUI
import AppKit
import UpkeepCore

// 主窗口第十轮（2026-12-04 17:4x，作者「好很多，但是有点太像一个分发中心了」）：
// 第九轮的横幅 + 一排排带「更新」按钮的卡片，主语是「待发出去的更新」，像仓库。
// 这一轮主语换成「这台 Mac 上的 App」：参照访达「应用程序」图标视图 + 预览栏、照片图库。
// 所有 App 摆成一个库，有新版本只是图标上的一个角标；点有新版本的图标就开始更新（12-04 作者「点击 App 的时候就更新了，不要再到旁边去交互一次」），右侧检查器跟着讲它的进度和详情。

// MARK: - 一个 App 在库里的状态

enum TileState {
    case update(Update)          // 有新版本，可以直接装
    case confirm(Update)         // 大版本 / 刚发布，要用户点头
    case working(Update, Installer.Stage, Double)
    case done(Update)
    case failed(Update, String)
    case waiting(CheckResult)    // 已下载，App 退出后换上
    case appStore(CheckResult, UpdateInfo)
    case site(CheckResult, UpdateInfo)   // 有新版本，要到官网下载
    case current(CheckResult)    // 已是最新
    case other(CheckResult)      // 版本不由常新查的：Setapp、自己会更新的、只知道官网或开发者的、你设置了不更新的

    var result: CheckResult {
        switch self {
        case .update(let u), .confirm(let u), .working(let u, _, _), .done(let u), .failed(let u, _): return u.result
        case .waiting(let r), .appStore(let r, _), .site(let r, _), .current(let r), .other(let r): return r
        }
    }
    var update: Update? {
        switch self {
        case .update(let u), .confirm(let u), .working(let u, _, _), .done(let u), .failed(let u, _): return u
        default: return nil
        }
    }
}

extension Model {
    func tileState(_ r: CheckResult) -> TileState {
        switch r.status {
        case .updateAvailable(let i):
            let u: Update = (r, i, Verdict.of(r.app, i))
            switch rowStates[r.id] {
            case .working(let s, let f): return .working(u, s, f)
            case .done: return .done(u)
            case .failed(let m): return .failed(u, m)
            case .waitingForQuit: return .waiting(r)
            default: return u.verdict.kind == .safe ? .update(u) : .confirm(u)
            }
        case .managedByAppStore(let i?): return .appStore(r, i)
        case .manual(let i): return .site(r, i)
        case .upToDate, .managedByAppStore(nil): return .current(r)
        default: return .other(r)
        }
    }

    /// 这个 App 最近一次由常新换上的记录
    func lastUpdate(_ bundleID: String) -> Record? {
        records.filter { $0.bundleID == bundleID && $0.kind == .update && $0.outcome == .installed }.max { $0.date < $1.date }
    }
}

// MARK: - 库

struct LibraryView: View {
    enum Scope { case all, updates, confirm }
    @EnvironmentObject var model: Model
    let scope: Scope
    @Binding var selection: String?
    let query: String
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    var showHeader = true
    /// 本机没搜到时，带着这个词去严选和软件库找（12-05：全窗口只留右上角一个搜索框，按页面搜不同的东西）
    var findElsewhere: (() -> Void)? = nil
    /// 展开着的那几栏（「由 Setapp 更新」这类默认收着）
    @State private var shown: Set<String> = Set((ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_OPEN"] ?? "").split(separator: ",").map(String.init))   // 出图核对：先展开哪几栏
    /// 多选（12-05 作者「卸载能不能支持多选」）：点「选择」或按住 ⌘ 点图标进入，参照照片 App 的选择模式
    @State private var selecting = ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_PICKING"] != nil
    @State private var picked: Set<String> = []

    var body: some View {
        let sections = self.sections   // 一次重画只分一遍组
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if showHeader { header }
                if let r = model.lastRun { ResultCard(run: r).padding(.top, 18) }
                if model.results.isEmpty {
                    scanning.padding(.top, 24)
                } else {
                    ForEach(sections, id: \.id) { s in
                        if !s.items.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(s.title).font(.system(size: 15, weight: .semibold))
                                Text("\(s.items.count)").font(.system(size: 13)).foregroundStyle(.secondary)
                                if s.foldable {
                                    Button(shown.contains(s.id) ? L10n.t("收起", "Hide") : L10n.t("显示", "Show")) {
                                        if shown.contains(s.id) { shown.remove(s.id) } else { shown.insert(s.id); model.ui(.open_group) }
                                    }
                                        .buttonStyle(UPLink()).font(UP.small).padding(.leading, 6)
                                }
                            }
                            .padding(.top, 26).padding(.bottom, 12).padding(.leading, 6)
                            if let h = s.hint { Text(h).font(UP.small).foregroundStyle(.secondary).padding(.leading, 6).padding(.top, -6).padding(.bottom, 12) }
                            if s.id == "look" { AskSourceRow(items: s.items).padding(.leading, 6).padding(.top, -4).padding(.bottom, 12) }
                            if !s.foldable || shown.contains(s.id) || !query.isEmpty {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108, maximum: 132), spacing: 6, alignment: .top)], alignment: .leading, spacing: 14) {
                                ForEach(s.items) { r in
                                    AppTile(state: model.tileState(r), selected: selection == r.id, info: { selection = r.id },
                                            picking: selecting && Installer.canUninstall(r.app) ? picked.contains(r.id) : nil,
                                            pickedCount: picked.contains(r.id) ? picked.count : 0,
                                            uninstallPicked: { askPicked() },
                                            inPickMode: selecting && !Installer.canUninstall(r.app),
                                            startPick: scope == .all && !selecting && Installer.canUninstall(r.app) ? { startPicking(r) } : nil)
                                        .onTapGesture { tap(r) }
                                        .popover(isPresented: Binding(get: { selection == r.id }, set: { if !$0 && selection == r.id { selection = nil } }), arrowEdge: .trailing) {
                                            AppInspector(selection: r.id, ask: ask, allow: allow, inPopover: true, dismiss: { selection = nil })
                                        }
                                }
                            }
                            }
                        }
                    }
                    if sections.allSatisfy({ $0.items.isEmpty }) { empty.padding(.top, 30) }
                }
            }
            .padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture { selection = nil }
        .safeAreaInset(edge: .bottom, spacing: 0) { if selecting { pickBar } }
        .sheet(item: $model.uninstallBatch) { b in
            BatchUninstallSheet(batch: b, onDone: { gone in picked.subtract(gone); if picked.isEmpty { selecting = false } })
                .environmentObject(model)
        }
        .onAppear { snapshotPick() }
        .onChange(of: model.results.count) { _, _ in snapshotPick() }
    }

    /// 选择模式时贴在底部的一条：已选几个、全选、完成、卸载
    var pickBar: some View {
        let pickable = model.libraryApps.filter { matches($0) && Installer.canUninstall($0.app) }
        return HStack(spacing: 14) {
            if let u = model.uninstalling {
                ProgressView(value: Double(u.done), total: Double(max(u.total, 1))).frame(width: 140)
                Text(L10n.t("正在卸载 \(u.done) / \(u.total)", "Uninstalling \(u.done) / \(u.total)")).font(UP.small).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
            } else {
                Text(picked.isEmpty ? L10n.t("点图标勾选要卸载的 App", "Click apps to select them")
                                    : L10n.t("已选 \(picked.count) 个", "\(picked.count) selected"))
                    .font(UP.small).foregroundStyle(picked.isEmpty ? .secondary : .primary).monospacedDigit()
                if picked.count < pickable.count {
                    Button(L10n.t("全选", "Select All")) { picked = Set(pickable.map(\.id)) }.buttonStyle(UPLink()).font(UP.small)
                } else if !picked.isEmpty {
                    Button(L10n.t("全不选", "Deselect All")) { picked = [] }.buttonStyle(UPLink()).font(UP.small)
                }
                Spacer()
                Button(L10n.t("完成", "Done")) { selecting = false; picked = [] }.keyboardShortcut(.cancelAction)
                Button(L10n.t("卸载 \(picked.count) 个…", "Uninstall \(picked.count)…")) { askPicked() }
                    .buttonStyle(.borderedProminent).tint(UP.danger)
                    .disabled(picked.isEmpty)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    /// 出图核对用：选中前几个可卸载的
    func snapshotPick() {
        guard selecting, picked.isEmpty, ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_PICKING"] != nil else { return }
        picked = Set(sections.flatMap(\.items).filter { Installer.canUninstall($0.app) }.prefix(2).map(\.id))
    }

    func askPicked() {
        model.askUninstall(model.libraryApps.filter { picked.contains($0.id) })
    }

    /// 悬停时点图标右下角的空圈：进入勾选并勾上这一个（12-05 作者「怎么能批量删除 App……应该有一个打勾的选项」）
    func startPicking(_ r: CheckResult) {
        selecting = true; selection = nil; model.ui(.enter_select)
        picked = [r.id]
    }

    func togglePick(_ r: CheckResult) {
        guard Installer.canUninstall(r.app) else { return }
        if picked.contains(r.id) { picked.remove(r.id) } else { picked.insert(r.id) }
    }

    /// 点一下就做这个 App 的下一步：能装的直接装，大版本先问一句；没有下一步的弹出简介
    /// （12-04 作者「这个侧边栏感觉很奇怪」：常驻右栏去掉，详情改成点开才出现的浮窗）
    func tap(_ r: CheckResult) {
        // ⌘ 点图标：和访达一样加进选择
        if !selecting, scope == .all, NSEvent.modifierFlags.contains(.command) {
            selecting = true; model.ui(.enter_select); selection = nil
        }
        if selecting { togglePick(r); return }
        switch model.tileState(r) {
        case .update(let u):
            guard !model.installingAll else { return }
            model.ui(.install_selected); Task { await model.install(u) }
        case .confirm(let u):
            if u.verdict.needsPerson { ask(u) } else { Task { await model.install(u) } }
        case .failed(let u, _):
            UpdateAction.run(u, model, ask: ask, allow: allow)
        case .appStore(_, let i):
            model.ui(.open_app_store)
            model.openAppStore(i.storeURL)
        case .site(_, let i):
            if i.fallbackPage != nil || i.selfUpdates == true { model.handSite(r, i) } else { selection = r.id }
        default: selection = r.id
        }
    }

    var title: String {
        switch scope {
        case .all: return L10n.t("我的 App", "My Apps")
        case .updates: return L10n.t("有新版本", "Updates")
        case .confirm: return L10n.t("需要确认", "Needs Review")
        }
    }

    var subtitle: String {
        let when = Fmt.checked(model.lastChecked, checking: model.checking)
        let parts: [String?]
        switch scope {
        case .all: parts = [L10n.t("\(model.libraryApps.count) 个 App", "\(model.libraryApps.count) apps"),
                            model.safeUpdates.isEmpty ? nil : L10n.t("\(model.safeUpdates.count) 个有新版本", "\(model.safeUpdates.count) with updates"), when]
        case .updates: parts = [L10n.t("修复版和小版本，旧版本留 3 天可还原", "Minor and patch releases; old versions kept 3 days"), when]
        case .confirm: parts = [L10n.t("大版本和刚发布的版本，不自动安装", "Major versions and fresh releases are not installed automatically")]
        }
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(UP.pageTitle)
                if !model.results.isEmpty { Text(subtitle).font(UP.small).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 16)
            if scope == .all && !model.results.isEmpty && !selecting {
                Button { selecting = true; selection = nil; model.ui(.enter_select) } label: {
                    Label(L10n.t("批量卸载", "Uninstall Multiple"), systemImage: "checkmark.circle")
                }
                    .buttonStyle(PillStyle())
                    .help(L10n.t("勾选几个 App 一起卸载；也可以把鼠标移到图标上点右下角的圈，或按住 ⌘ 点图标", "Select apps to uninstall together; or hover an icon and click the circle, or ⌘-click icons"))
            }
            if scope != .confirm && !selecting { UpdateAllControl() }
        }
        .padding(.leading, 6)
    }

    struct Section { let id: String; let title: String; let items: [CheckResult]; var hint: String? = nil; var foldable = false }

    func matches(_ r: CheckResult) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty || r.app.matches(q) || model.displayName(r.app).lowercased().contains(q)
    }

    var sections: [Section] {
        var ups: [CheckResult] = [], ask: [CheckResult] = [], store: [CheckResult] = [], site: [CheckResult] = [], cur: [CheckResult] = []
        var setapp: [CheckResult] = [], own: [CheckResult] = [], look: [CheckResult] = [], local: [CheckResult] = [], off: [CheckResult] = []
        for r in model.libraryApps where matches(r) {
            switch model.tileState(r) {
            case .update, .working, .failed, .waiting: ups.append(r)
            case .done: cur.append(r)     // 装好的不留在「有新版本」（12-04 作者）
            case .appStore: store.append(r)
            case .site: site.append(r)
            case .confirm: ask.append(r)
            case .current: cur.append(r)
            case .other:
                // 每个 App 都归到它的来处，没有「管不到」这一栏（12-24 作者「严格意义上，这个应该不存在」）
                switch r.status {
                case .managedBySetapp: setapp.append(r)
                case .ignored: off.append(r)
                case .external where IgnoreStore.shared.rule(for: r.app.bundleID)?.kind == .app: off.append(r)
                case .external(let o):
                    switch o.kind {
                    case .selfUpdating, .browserApp: own.append(r)
                    case .localBuild: local.append(r)
                    case .site, .developer: look.append(r)
                    }
                default: look.append(r)
                }
            }
        }
        switch scope {
        case .all:
            return [Section(id: "ups", title: L10n.t("有新版本", "Updates"), items: ups),
                    Section(id: "ask", title: L10n.t("需要确认", "Needs Review"), items: ask),
                    Section(id: "store", title: L10n.t("在 App Store 更新", "Update in the App Store"), items: store),
                    Section(id: "site", title: L10n.t("手动更新", "Update by Hand"), items: site,
                            hint: L10n.t("常新拿不到它们的安装包。点开以后，打开它让它自己更新，或者从官网装。", "Freshen can’t get these installers. Open the app and let it update itself, or install from its site.")),
                    Section(id: "cur", title: L10n.t("已是最新", "Up to Date"), items: cur),
                    Section(id: "setapp", title: L10n.t("由 Setapp 更新", "Updated by Setapp"), items: setapp,
                            hint: L10n.t("这些是从 Setapp 装的，Setapp 会替你更新。", "Installed from Setapp, which keeps them updated."), foldable: true),
                    Section(id: "own", title: L10n.t("它们自己会更新", "They Update Themselves"), items: own,
                            hint: L10n.t("自带更新功能，或是浏览器装的网页 App。打开它们时会自己检查新版本。", "These have their own updater, or are web apps installed by a browser. They check for new versions when you open them."), foldable: true),
                    Section(id: "look", title: L10n.t("到官网看新版本", "Check the Developer’s Site"), items: look,
                            hint: L10n.t("开发者没有公开能自动核对的更新地址。点开能看到它是谁做的，并带你去官网。", "The developer doesn’t publish an update feed Freshen can verify. Open one to see who made it and go to its site."), foldable: true),
                    Section(id: "local", title: L10n.t("没有开发者签名的", "Not Signed by a Developer"), items: local,
                            hint: L10n.t("没有开发者的正式签名：自己构建的、从源码装的，或开源项目没签名的版本。常新核对不了它的安装包，所以不替它更新。", "Not signed for release: built by you, installed from source, or an unsigned open-source build. Freshen can’t verify its packages, so it doesn’t update it."), foldable: true),
                    Section(id: "off", title: L10n.t("你设置了不更新的", "Ignored by You"), items: off,
                            hint: L10n.t("可以在设置的「更新规则」里改回来。", "Change this in Settings › Rules."), foldable: true)]
        case .updates: return [Section(id: "ups", title: L10n.t("可以更新", "Ready"), items: ups),
                               Section(id: "store", title: L10n.t("在 App Store 更新", "Update in the App Store"), items: store),
                               Section(id: "site", title: L10n.t("手动更新", "Update by Hand"), items: site)]
        case .confirm: return [Section(id: "ask", title: L10n.t("等你决定", "Your Call"), items: ask)]
        }
    }

    var scanning: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("正在检查这台 Mac 上的 App…", "Checking the apps on this Mac…")).font(UP.body)
            ScanProgress()
        }
        .padding(.leading, 6)
    }

    var empty: some View {
        HStack(spacing: 12) {
            Image(systemName: query.isEmpty ? "checkmark.circle.fill" : "magnifyingglass").font(.system(size: 22)).foregroundStyle(query.isEmpty ? UP.accent : .secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text(query.isEmpty ? L10n.t("这里没有 App", "Nothing here") : L10n.t("这台 Mac 上没有「\(query)」", "Nothing on this Mac matches “\(query)”")).font(UP.body)
                if !query.isEmpty, let go = findElsewhere {
                    Button(L10n.t("去严选和软件库里找", "Search Picks and the Library"), action: go).buttonStyle(UPLink()).font(UP.small)
                }
            }
        }
        .padding(.leading, 6)
    }
}

/// 全部更新 / 批量进度
struct UpdateAllControl: View {
    @EnvironmentObject var model: Model
    var body: some View {
        if let b = model.batch {
            HStack(spacing: 10) {
                ProgressView(value: Double(b.done), total: Double(max(b.total, 1))).frame(width: 140)
                Text("\(b.done) / \(b.total)").font(UP.small).monospacedDigit().foregroundStyle(.secondary)
                Button(model.stopRequested ? L10n.t("正在停止", "Stopping") : L10n.t("停止", "Stop")) { model.stopRequested = true; model.ui(.stop) }
                    .disabled(model.stopRequested)
            }
        } else if !model.safeUpdates.isEmpty {
            Button(L10n.t("全部更新", "Update All")) { model.ui(.install_selected); Task { await model.installSafe() } }
                .buttonStyle(PillStyle(prominent: true))
                .keyboardShortcut(.return, modifiers: .command)
        }
    }
}

// MARK: - 一个图标（参照访达图标视图：大图标 + 名字；状态只是角标和一行小字）

struct AppTile: View {
    @EnvironmentObject var model: Model
    let state: TileState
    let selected: Bool
    var info: () -> Void = {}
    /// 选择模式：nil 不在选择（或这个不能卸载），true / false 是否选中
    var picking: Bool? = nil
    /// 选中的个数（右键菜单写「卸载所选的 N 个」用）
    var pickedCount = 0
    var uninstallPicked: () -> Void = {}
    /// 在选择模式里但这个不能卸载（系统自带、常新自己）：整块变淡
    var inPickMode = false
    /// 不在勾选时：悬停露出右下角的空圈，点了进入勾选并勾上这一个（nil = 这个不能卸载或不在「我的 App」全部）
    var startPick: (() -> Void)? = nil
    @State private var hovering = ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_HOVER"] != nil   // 出图核对悬停样子用
    var r: CheckResult { state.result }

    var body: some View {
        VStack(spacing: 6) {
            AppIcon(path: r.app.path, size: 64)
                .opacity(dim ? 0.55 : 1)
                .brightness(hovering && hoverAction != nil ? -0.12 : 0)
                .overlay { ring }
                .overlay { if hovering, let a = hoverAction { hoverMask(a) } }
                .overlay(alignment: .topTrailing) { if picking == nil && !inPickMode { badge.offset(x: 5, y: -4) } }
                .overlay(alignment: .bottomTrailing) {
                    if let p = picking { check(p).offset(x: 6, y: 6) }
                    else if hovering, let s = startPick {
                        Button(action: s) { check(false) }.buttonStyle(.plain).offset(x: 6, y: 6)
                            .help(L10n.t("勾选，一次卸载多个", "Select to uninstall several at once"))
                    }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? Color.primary.opacity(0.09) : .clear))
            Text(model.displayName(r.app)).font(.system(size: 12, weight: .medium))
                .lineLimit(2).multilineTextAlignment(.center)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(selected ? UP.accent : .clear))
                .foregroundStyle(selected ? Color.white : Color.primary)
            Text(line).font(.system(size: 11)).foregroundStyle(lineColor).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L10n.t("简介", "Get Info")) { info() }
            Divider()
            if let u = state.update { UpdateMenu(u: u) } else {
                Button(L10n.t("在访达中显示", "Show in Finder")) { model.reveal(r.app.path) }
                Button(L10n.t("不再更新这个 App", "Never Update This App")) { model.ignoreApp(r) }
                ProxyMenuItem(bundleID: r.app.bundleID)
            }
            if Installer.canUninstall(r.app) {
                Divider()
                if pickedCount > 1 {
                    Button(L10n.t("卸载所选的 \(pickedCount) 个…", "Uninstall \(pickedCount) Selected…")) { uninstallPicked() }
                } else {
                    Button(L10n.t("卸载…", "Uninstall…")) { model.askUninstall(r) }
                }
            }
        }
        .opacity(inPickMode ? 0.35 : 1)
        .help(helpText)
    }

    var helpText: String {
        switch state {
        case .update(let u): return L10n.t("点一下更新到 \(u.info.version)", "Click to update to \(u.info.version)")
        case .confirm(let u): return L10n.t("点一下更新到 \(u.info.version)（会先问你一句）", "Click to update to \(u.info.version)")
        case .failed: return L10n.t("点一下再试一次", "Click to try again")
        case .appStore: return L10n.t("点一下打开 App Store 更新", "Click to update in the App Store")
        case .site(let r, let i): return model.handHint(r, i)
        default: return model.displayName(r.app)
        }
    }

    /// 只有你自己设了不更新的才压暗；归 Setapp、自己会更新的、要到官网看的都是正常的 App
    var dim: Bool { if case .other(let r) = state, case .ignored = r.status { return true }; return false }

    /// 选择圈：参照照片 App，右下角一个圆，选中是实心绿底白勾
    func check(_ on: Bool) -> some View {
        ZStack {
            Circle().fill(on ? AnyShapeStyle(UP.accent) : AnyShapeStyle(Color.white.opacity(0.9)))
            Circle().stroke(on ? Color.white : Color.black.opacity(0.25), lineWidth: 1.5)
            if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white) }
        }
        .frame(width: 22, height: 22)
        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
    }

    /// 悬停时告诉用户点下去会怎样（参照 App Store 图标上的下载圈）
    var hoverAction: String? {
        if picking != nil || inPickMode { return nil }
        switch state {
        case .update: return model.installingAll ? nil : "arrow.down"
        case .confirm, .failed: return "arrow.down"
        case .appStore, .site: return "arrow.up.right"
        default: return nil
        }
    }

    func hoverMask(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
            .frame(width: 34, height: 34).background(Circle().fill(UP.accent))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
    }

    var line: String {
        switch state {
        case .update(let u): return "→ " + u.info.version
        case .confirm(let u) where u.verdict.kind == .unsigned: return "→ " + u.info.version
        case .confirm(let u): return (u.verdict.kind == .major ? L10n.t("大版本 ", "Major ") : L10n.t("新发布 ", "New ")) + u.info.version
        case .working(_, let s, _): return stageText(s)
        case .done: return L10n.t("已换上新版", "Updated")
        case .failed: return L10n.t("没装上", "Not installed")
        case .waiting: return L10n.t("退出后换上", "After quit")
        case .appStore(_, let i), .site(_, let i): return "→ " + i.version
        case .current(let r), .other(let r): return r.app.version
        }
    }

    var lineColor: Color {
        switch state {
        case .update, .done: return UP.accent
        case .confirm, .failed: return UP.attention
        default: return .secondary
        }
    }

    @ViewBuilder var badge: some View {
        switch state {
        case .update: dot("arrow.down", UP.accent)
        case .appStore, .site: dot("arrow.down", Color.secondary)
        case .confirm: dot("exclamationmark", UP.attention)
        case .done: dot("checkmark", UP.accent)
        case .failed: dot("xmark", UP.danger)
        case .waiting: dot("clock", Color.secondary)
        default: EmptyView()
        }
    }

    func dot(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            .frame(width: 22, height: 22).background(Circle().fill(color))
            .overlay(Circle().stroke(UP.panel, lineWidth: 2))
    }

    /// 正在装：图标外一圈进度（参照 App Store 下载圈）
    @ViewBuilder var ring: some View {
        if case .working(_, let s, let f) = state {
            ZStack {
                Circle().fill(.black.opacity(0.5)).frame(width: 38, height: 38)
                Circle().stroke(.white.opacity(0.35), lineWidth: 3).frame(width: 30, height: 30)
                Circle().trim(from: 0, to: s == .downloading ? max(0.05, f) : 0.9)
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 30, height: 30)
            }
        }
    }
}

// MARK: - 检查器（参照访达预览栏：选中一个看它的详情，什么都没选时讲这台 Mac）

struct AppInspector: View {
    @EnvironmentObject var model: Model
    let selection: String?
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    var inPopover = true   // 第十一轮起只在点开的浮窗里出现
    /// 关掉浮窗（卸载确认框弹出前先关）
    var dismiss: () -> Void = {}
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if let id = selection, let r = model.results.first(where: { $0.id == id }) {
            detail(model.tileState(r)).padding(22).frame(width: 300, alignment: .leading)
                // 以前在权限页授权过的：不用先去那一页，这里直接读
                .task { if !model.startupLoaded || !model.startupReported { model.loadStartup() } }
                .task { if model.permissionAccess == .unknown, UserDefaults.standard.bool(forKey: Model.permissionsReadyKey) { model.loadPermissions() } }
        }
    }

    // 选中一个
    @ViewBuilder func detail(_ s: TileState) -> some View {
        let r = s.result
        VStack(alignment: .leading, spacing: 0) {
            AppIcon(path: r.app.path, size: 84)
            Text(model.displayName(r.app)).font(.system(size: 19, weight: .bold)).padding(.top, 12).fixedSize(horizontal: false, vertical: true)
            if let c = AppCategory.of(r.app.path) { Text(c).font(UP.small).foregroundStyle(.secondary).padding(.top, 2) }
            facts(rows(s)).padding(.top, 18)
            if let n = note(s) {
                Text(n).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            }
            actions(s).padding(.top, 18)
            Divider().padding(.vertical, 16)
            VStack(alignment: .leading, spacing: 8) {
                if let u = s.update, let notes = u.info.releaseNotesURL {
                    Button(L10n.t("更新说明", "Release Notes")) { model.ui(.open_release_notes); NSWorkspace.shared.open(notes) }
                }
                Button(L10n.t("在访达中显示", "Show in Finder")) { model.reveal(r.app.path) }
                if let u = s.update {
                    Menu(L10n.t("暂不更新", "Not Now")) { IgnoreItems(u: u) }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(UP.accent).tint(UP.accent)
                }
                if let p = held(r) {
                    Button(L10n.t("收回权限…", "Take Back Permissions…")) {
                        dismiss()
                        model.revokeAsk = RevokeAsk(items: [(r.app.path, model.displayName(r.app), p.held)])
                    }
                }
                if let w = model.startup.owner(path: r.app.path) {
                    if !model.startupTodo(w).isEmpty {
                        Button(L10n.t("关掉开机启动…", "Turn Off at Startup…")) { dismiss(); model.startupAsk = StartupAsk(owners: [w]) }
                    } else if !w.reopenable.isEmpty {
                        Button(L10n.t("开回开机启动", "Turn On at Startup")) { dismiss(); Task { await model.turnOnStartup([w]) } }.disabled(model.startupBusy || model.freshBusy)
                    } else if w.startsAtLogin {
                        Button(L10n.t("在系统设置里关开机启动", "Turn Off Startup in System Settings")) { model.guideStartup([w], on: false) }
                    }
                }
                if Installer.canUninstall(r.app) {
                    Button(L10n.t("卸载…", "Uninstall…")) { dismiss(); model.askUninstall(r) }
                }
            }
            .buttonStyle(UPLink()).font(UP.small)
        }
    }

    /// 这个 App 开着的那几项权限（看屏幕、控制电脑、读所有文件、记录键盘）；用户没给常新授权时读不到，就不写
    func held(_ r: CheckResult) -> AppPermissions? {
        guard model.permissionAccess == .ready, let p = model.permissions.apps[r.app.path], !p.held.isEmpty else { return nil }
        return p
    }

    func rows(_ s: TileState) -> [(String, String)] {
        let r = s.result
        var out: [(String, String)] = [(L10n.t("本机版本", "Installed"), r.app.version)]
        if let u = s.update {
            out.append((L10n.t("新版本", "Available"), u.info.version))
            if let d = u.info.releaseDate { out.append((L10n.t("发布", "Released"), Fmt.day(d))) }
            out.append((L10n.t("类型", "Kind"), kind(u)))
        } else if case .appStore(_, let i) = s {
            out.append((L10n.t("新版本", "Available"), i.version))
        } else if case .site(_, let i) = s {
            out.append((L10n.t("新版本", "Available"), i.version))
            if let d = i.releaseDate { out.append((L10n.t("发布", "Released"), Fmt.day(d))) }
        }
        out.append((L10n.t("来源", "Source"), SourceText.label(r.status)))
        if case .external(let o) = r.status, let d = o.developer { out.append((L10n.t("开发者", "Developer"), d)) }
        if let rec = model.lastUpdate(r.app.bundleID) {
            out.append((L10n.t("上次更新", "Last update"), "\(Fmt.day(rec.date)) · \(rec.fromVersion) → \(rec.toVersion)"))
        }
        if let p = held(r) { out.append((L10n.t("权限", "Permissions"), p.heldOrdered.map(\.title).joined(separator: " · "))) }
        if let w = model.startup.owner(path: r.app.path), let t = StartupPage.shortStatus(w) { out.append((L10n.t("启动", "Startup"), t)) }
        return out
    }

    func kind(_ u: Update) -> String {
        switch u.verdict.kind {
        case .major: return L10n.t("大版本", "Major")
        case .unsigned: return L10n.t("没有签名", "Unsigned")
        case .newRelease: return L10n.t("刚发布", "Fresh release")
        case .safe:
            let a = Version.components(u.result.app.version), b = Version.components(u.info.version)
            return a.count > 1 && b.count > 1 && a[0] == b[0] && a[1] == b[1] ? L10n.t("修复版", "Patch") : L10n.t("小版本", "Minor")
        }
    }

    func note(_ s: TileState) -> String? {
        switch s {
        case .confirm(let u):
            if u.verdict.kind == .unsigned { return u.verdict.fact }
            if u.verdict.kind == .major { return L10n.t("大版本可能要新的许可证，用法也可能有变化，所以等你点头再装。", "A major version may need a new license, so it waits for you.") }
            return L10n.t("刚发布几天，发布满 3 天后会列入「有新版本」。", "Released recently; listed with updates after 3 days.")
        case .update(let u):
            if u.result.app.bundleID == Bundle.main.bundleIdentifier { return L10n.t("装好后常新会自己重新打开。", "Freshen reopens after updating.") }
            return Installer.isRunning(u.result.app.bundleID) ? L10n.t("正在运行，下载好后等你退出再换上。", "Running; replaced after you quit.") : nil
        case .failed(_, let m): return m
        case .waiting: return L10n.t("新版本已下载并核对，App 退出后换上。", "Downloaded and checked; replaced when the app quits.")
        case .appStore: return L10n.t("这个 App 由 App Store 更新。", "This app updates through the App Store.")
        case .site: return L10n.t("有新版本，但常新拿不到它的安装包。可以打开它让它自己更新，或者从官网装。", "There’s a new version, but Freshen can’t get its installer. Open the app and let it update itself, or install from its site.")
        case .other(let r): return SourceText.note(r.status)
        default: return nil
        }
    }

    @ViewBuilder func actions(_ s: TileState) -> some View {
        switch s {
        case .update(let u):
            PillButton(title: L10n.t("更新到 \(u.info.version)", "Update to \(u.info.version)"), prominent: true) {
                model.ui(.install_selected); Task { await model.install(u) }
            }.disabled(model.installingAll)
        case .confirm(let u):
            PillButton(title: L10n.t("更新到 \(u.info.version)…", "Update to \(u.info.version)…"), prominent: true) {
                if u.verdict.needsPerson { ask(u) } else { Task { await model.install(u) } }
            }
        case .working(_, let st, let f):
            VStack(alignment: .leading, spacing: 6) {
                Text(stageText(st)).font(UP.small).foregroundStyle(.secondary)
                ProgressView(value: st == .downloading ? f : nil).frame(width: 200)
            }
        case .done:
            Label(L10n.t("已换上新版本", "Updated"), systemImage: "checkmark.circle.fill").font(UP.strong).foregroundStyle(UP.accent)
        case .failed(let u, let m):
            HStack(spacing: 8) {
                switch model.failKind(u) {
                case .decide?:
                    PillButton(title: L10n.t("仍然更新…", "Update Anyway…")) { allow(u) }
                    Button(L10n.t("再试一次", "Try Again")) { model.ui(.retry); Task { await model.install(u) } }.buttonStyle(UPLink()).font(UP.small)
                case .blocked?:
                    PillButton(title: L10n.t("跳过这一版", "Skip This Version")) { model.ignore(u, .version) }
                    Button(L10n.t("再试一次", "Try Again")) { model.ui(.retry); Task { await model.install(u) } }.buttonStyle(UPLink()).font(UP.small)
                default:
                    PillButton(title: L10n.t("再试一次", "Try Again")) { model.ui(.retry); Task { await model.install(u) } }
                    if let page = u.info.fallbackPage {
                        Button(L10n.t("到开发者网站下载", "Get It from the Developer’s Site")) { model.ui(.open_download_page); NSWorkspace.shared.open(page) }
                            .buttonStyle(UPLink()).font(UP.small)
                    }
                }
                AskAIButton(request: AIHelpRequest(result: u.result, info: u.info, error: m))
            }
        case .waiting(let r):
            PillButton(title: L10n.t("退出并更新", "Quit & Update")) { model.ui(.quit_and_install); model.quitAndInstall(r) }
        case .appStore:
            PillButton(title: L10n.t("打开 App Store", "Open App Store")) {
                model.ui(.open_app_store)
                model.openAppStore(nil)
            }
        case .current(let r):
            if let rec = model.lastUpdate(r.app.bundleID), rec.canRollBack {
                PillButton(title: L10n.t("还原到 \(rec.fromVersion)", "Restore \(rec.fromVersion)")) { Task { await model.rollback(rec) } }
            } else {
                Label(L10n.t("已是最新版本", "Up to date"), systemImage: "checkmark.circle").font(UP.small).foregroundStyle(.secondary)
            }
        case .site(_, let i):
            Stacked {
                PillButton(title: model.handHint(s.result, i), prominent: true) { model.handSite(s.result, i) }
                if i.selfUpdates == true, i.fallbackPage != nil { PillButton(title: L10n.t("从官网装…", "Install from Its Site…")) { model.openSite([(s.result, i)]) } }
                Menu(L10n.t("暂不更新", "Not Now")) {
                    Button(L10n.t("跳过这一版", "Skip This Version")) { model.ignoreManual(s.result, i, .version) }
                    Button(L10n.t("不再更新这个 App", "Never Update This App")) { model.ignoreManual(s.result, i, .app) }
                }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(UP.accent).tint(UP.accent).font(UP.small)
            }
        case .other(let r):
            switch r.status {
            case .external(let o) where o.kind != .browserApp && o.kind != .localBuild:
                Stacked {
                    if let u = o.homepage {
                        PillButton(title: L10n.t("打开官网", "Open Its Site")) { model.ui(.open_site); NSWorkspace.shared.open(u) }
                    } else if let u = SourceText.searchURL(name: model.displayName(r.app), developer: o.developer) {
                        PillButton(title: L10n.t("搜它的官网", "Search for Its Site")) { model.ui(.search_site); NSWorkspace.shared.open(u) }
                    }
                    AskAIButton(request: AIHelpRequest(result: r, error: o.feedError), title: L10n.t("问 AI 怎么更新", "Ask AI How to Update"))
                }
            case .failed(let m): AskAIButton(request: AIHelpRequest(result: r, error: m), title: L10n.t("问 AI 怎么更新", "Ask AI How to Update"))
            case .unknown: AskAIButton(request: AIHelpRequest(result: r), title: L10n.t("问 AI 怎么更新", "Ask AI How to Update"))
            default: EmptyView()
            }
        }
    }

    func facts(_ rows: [(String, String)]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
            ForEach(rows, id: \.0) { k, v in
                GridRow {
                    Text(k).font(UP.small).foregroundStyle(.secondary)
                    Text(v).font(UP.small).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - App 类别（读 App 自己 Info.plist 的 LSApplicationCategoryType，和 App Store 的分类同源）

enum AppCategory {
    private static var cache: [String: String] = [:]
    private static let names: [String: (String, String)] = [
        "productivity": ("效率", "Productivity"), "developer-tools": ("开发工具", "Developer Tools"),
        "utilities": ("工具", "Utilities"), "social-networking": ("社交", "Social"),
        "graphics-design": ("图形与设计", "Graphics & Design"), "photography": ("摄影", "Photography"),
        "video": ("视频", "Video"), "music": ("音乐", "Music"), "entertainment": ("娱乐", "Entertainment"),
        "business": ("商务", "Business"), "education": ("教育", "Education"), "finance": ("财务", "Finance"),
        "lifestyle": ("生活", "Lifestyle"), "news": ("新闻", "News"), "reference": ("参考", "Reference"),
        "medical": ("医疗", "Medical"), "healthcare-fitness": ("健康健美", "Health & Fitness"),
        "travel": ("旅行", "Travel"), "weather": ("天气", "Weather"), "sports": ("体育", "Sports"),
        "books": ("图书", "Books"), "games": ("游戏", "Games")
    ]
    static func of(_ path: String) -> String? {
        if let c = cache[path] { return c.isEmpty ? nil : c }
        let raw = (NSDictionary(contentsOfFile: path + "/Contents/Info.plist")?["LSApplicationCategoryType"] as? String ?? "")
            .replacingOccurrences(of: "public.app-category.", with: "")
        let key = raw.hasSuffix("-games") ? "games" : raw
        let name = names[key].map { L10n.t($0.0, $0.1) } ?? ""
        cache[path] = name
        return name.isEmpty ? nil : name
    }
}


/// 「正在检查」下面那条进度：单独订阅 CheckTick，进度跳的时候只重画这一小块
struct ScanProgress: View {
    @ObservedObject private var tick = CheckTick.shared
    var body: some View {
        if tick.progress.total > 0 {
            ProgressView(value: Double(tick.progress.done), total: Double(tick.progress.total)).frame(maxWidth: 320)
            Text("\(tick.progress.done) / \(tick.progress.total)").font(UP.small).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}


// MARK: - 来源说明（每个 App 都说得出它归谁更新、从哪来）

/// 「到官网看新版本」这一栏里，开放目录还没有的那些：一个按钮请常新去补。发什么写在按钮旁边
struct AskSourceRow: View {
    @EnvironmentObject var model: Model
    let items: [CheckResult]
    var body: some View {
        let todo = items.filter { model.canAskSource($0) }
        let sent = items.contains { model.sourceAsked.contains($0.app.bundleID) }
        if !todo.isEmpty {
            HStack(spacing: 10) {
                PillButton(title: L10n.t("请常新补上这 \(todo.count) 个的来源", "Ask Freshen to Add These \(todo.count)")) { model.askSources(todo) }
                    .disabled(model.sourceSending)
                Text(model.sourceSendFailed
                     ? L10n.t("没发出去，连上网后再点一次。", "That didn’t go through. Try again once you’re online.")
                     : L10n.t("会把这些 App 的名字、标识、版本号和开发者名字发给我们，用来查官网和最新版本，查到后这里会自己更新。", "Sends these apps’ names, identifiers, versions and developer names to us so we can find their sites and latest versions. This list updates itself once we do."))
                    .font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else if sent {
            Label(L10n.t("已经收到，查到官网和最新版本后这里会自己更新，一般一两天。", "Got it. This list updates itself once we find their sites and latest versions, usually within a day or two."), systemImage: "checkmark.circle")
                .font(UP.small).foregroundStyle(.secondary)
        }
    }
}

/// 简介浮窗只有 256 点宽：两个按钮并排放得下就并排，放不下（德文、法文）就上下排
struct Stacked<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content() }
            VStack(alignment: .leading, spacing: 8) { content() }
        }
    }
}

enum SourceText {
    /// 一个词：简介里「来源」这一行、全部 App 表里的状态
    static func label(_ s: AppStatus) -> String {
        switch s {
        case .updateAvailable(let i), .ignored(let i), .manual(let i): return i.source.label
        case .upToDate(let src): return src.label
        case .managedByAppStore: return "App Store"
        case .managedBySetapp: return "Setapp"
        case .system: return L10n.t("系统自带", "Built in")
        case .failed: return L10n.t("App 自带的更新地址", "The app’s own update feed")
        case .unknown: return L10n.t("开发者官网", "Developer’s site")
        case .external(let o):
            switch o.kind {
            case .selfUpdating: return L10n.t("App 自己更新", "Updates itself")
            case .browserApp: return L10n.t("浏览器装的网页 App", "Web app from a browser")
            case .localBuild: return L10n.t("没有开发者签名", "Not signed by a developer")
            case .site, .developer: return L10n.t("开发者官网", "Developer’s site")
            }
        }
    }

    /// 简介里的一两句话
    static func note(_ s: AppStatus) -> String? {
        switch s {
        case .managedBySetapp: return L10n.t("这个 App 是从 Setapp 装的，由 Setapp 更新。", "Installed from Setapp, which updates it.")
        case .ignored: return L10n.t("你设置了不更新它，可以在设置的「更新规则」里改回来。", "You chose not to update it; change this in Settings › Rules.")
        case .failed(let m): return L10n.t("它自带的更新地址这次没连上：\(m)", "Its own update feed couldn’t be reached this time: \(m)")
        case .external(let o):
            var parts: [String] = []
            switch o.kind {
            case .selfUpdating: parts.append(L10n.t("这个 App 自带更新功能，打开它时会自己检查新版本。", "This app has its own updater and checks for new versions when you open it."))
            case .browserApp: parts.append(L10n.t("这是浏览器装的网页 App，内容跟着网页走，不用更新。", "A web app installed by a browser. It follows the website and needs no updates."))
            case .localBuild: parts.append(L10n.t("它没有开发者的正式签名：自己构建的、从源码装的，或开源项目没签名的版本。常新核对不了它的安装包，所以不替它更新。", "Not signed for release: built by you, installed from source, or an unsigned open-source build. Freshen can’t verify its packages, so it doesn’t update it."))
            case .site: parts.append(L10n.t("开发者没有公开能自动核对的更新地址，新版本在它的官网上。", "The developer doesn’t publish an update feed Freshen can verify. New versions are on its site."))
            case .developer: parts.append(L10n.t("开发者没有公开能自动核对的更新地址，新版本要到它的官网看。", "The developer doesn’t publish an update feed Freshen can verify. Check its site for new versions."))
            }
            if o.ended == true { parts.append(L10n.t("开发者已经不再更新它。", "The developer no longer updates it.")) }
            if let e = o.feedError { parts.append(L10n.t("它自带的更新地址这次没连上（\(e)）。", "Its own update feed couldn’t be reached this time (\(e)).")) }
            return parts.joined(separator: L10n.t("", " "))
        case .unknown: return L10n.t("开发者没有公开能自动核对的更新地址，新版本要到它的官网看。", "The developer doesn’t publish an update feed Freshen can verify. Check its site for new versions.")
        default: return nil
        }
    }

    /// 官网还没登记进开放目录的：带他去搜索引擎搜（12-24 作者「去搜索引擎搜一下他们的官网地址」）
    static func searchURL(name: String, developer: String?) -> URL? {
        var c = URLComponents(string: "https://www.bing.com/search")
        let q = [name, developer, L10n.t("Mac 官网 下载", "Mac official site download")].compactMap { $0 }.joined(separator: " ")
        c?.queryItems = [URLQueryItem(name: "q", value: q)]
        return c?.url
    }
}
