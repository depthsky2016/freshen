import SwiftUI
import AppKit
import UpkeepCore

// 主窗口第十一轮（2026-12-04 22:0x，作者 选 G4「悬浮标签」）：
// 起因：「这个侧边栏能放到上面吗？放在旁边还是太奇怪了，不够显眼……这个看起来非常不协调」。
// 去掉侧栏，四个入口做成浮在内容上方的一条胶囊（参照 macOS 26 / iPadOS 18 悬浮标签栏），数字只挂在「有新版本」。
// 需要确认、没装上、退出后更新都并进「有新版本」一页；已忽略放进设置的「更新规则」；整个窗口只用常新绿。

// 标签三个：严选、我的 App、更新（⌘1–⌘3），打开先进严选（12-04 23:2x 作者「加了严选，用户就应该把它当做一个分发通道」，第十四轮方向 A）。
// 记录是安全网，不占标签：最近 3 天的在「更新」页底部，全部的在右上角时钟按钮和 ⌘Y（12-04 23:1x 作者「记录就应该藏起来」）。
// 12-08 加第四个标签「卸载」（作者「关于 App 卸载的模块功能也更明显一些」）：原来卸载只在「我的 App」右键和浮窗里，想删东西的人找不到。
enum HomePage: Hashable, CaseIterable { case mac, discover, home, updates, permissions, startup, uninstall, history }
// 第二十五轮（12-24 作者「把 Mac 常新这个概念做掉」）：打开先看「这台 Mac」，排在最前；原来先进严选。
// 第二十六轮（12-24 作者「上面有六个 type，稍微有点多了」）：标签收成三个。更新、启动、权限、卸载都是这台 Mac 的事，
// 从「这台 Mac」下面固定的四行点进去，左上角返回；这几页开着时「这台 Mac」仍是选中的。
let tabPages: [HomePage] = [.mac, .discover, .home]
extension HomePage { var tab: HomePage { tabPages.contains(self) ? self : .mac } }

struct HomeView: View {
    @EnvironmentObject var model: Model
    @State var page: HomePage
    @State var selected: String?
    /// 从哪一页打开的记录，返回时回到那里；其余几页都回「这台 Mac」
    @State private var beforeHistory = HomePage.mac
    @State private var query = ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_QUERY"] ?? ""   // 出图自检可预填搜索词
    /// 大版本确认、换签名确认共用一个弹框：同一个视图挂两个 .alert 时只有后挂的那个会弹（12-04 作者「这几个更新点不动」）
    @State private var asking: Asking?
    enum Asking: Identifiable {
        case major(Update), override(Update)
        var id: String { switch self { case .major(let u): return "m" + u.result.id; case .override(let u): return "o" + u.result.id } }
    }
    @Environment(\.openSettings) private var openSettings

    init(page: HomePage = .mac, selected: String? = nil) {
        _page = State(initialValue: page)
        _selected = State(initialValue: selected)
    }

    var body: some View {
        detail
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) {
                // 标题栏和标签栏是一条实底（和页面同色，不滚时看不出来），向上铺到窗口顶，
                // 内容滚上去时被它挡住，下沿一小段渐隐。原来两者都透明，列表会和标题、搜索框、标签叠在一起（12-08 作者 截图）。
                // 开场时先收起来，落定了再出现
                FloatingTabs(page: Binding(get: { page }, set: { if $0 == .mac { model.macPart = nil }; page = $0 })).padding(.top, 10).padding(.bottom, 6)
                    .opacity(model.showIntro ? 0 : 1).allowsHitTesting(!model.showIntro)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        if page.tab != page || page == .mac && model.macPart != nil {
                            Button { back() } label: {
                                HStack(spacing: 4) { Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)); Text(L10n.t("返回", "Back")).font(.system(size: 13)) }
                                    .padding(.vertical, 6).padding(.trailing, 8).contentShape(Rectangle())
                            }
                            .buttonStyle(UPLink()).keyboardShortcut("[", modifiers: .command).padding(.leading, 36).padding(.top, 4)
                        }
                    }
                    .background(UP.panel.ignoresSafeArea(edges: .top))
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [UP.panel, UP.panel.opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 12).offset(y: 12).allowsHitTesting(false)
                    }
            }
            .background(UP.panel)
            .tint(UP.accent)
            .frame(minWidth: 960, minHeight: 560)
            .toolbarBackground(.hidden, for: .windowToolbar)   // 标题栏和内容同一个底，标签浮在上面
            .searchable(text: $query, placement: .toolbar, prompt: Text(page == .discover ? L10n.t("搜索严选和软件库", "Search Picks and Library") : L10n.t("搜索 App", "Search Apps")))
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { if page == .history { back() } else { page = .history } } label: {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(page == .history ? UP.accent : Color.primary)
                    }
                    .help(L10n.t("记录（⌘Y）", "History (⌘Y)"))
                    .accessibilityLabel(L10n.t("记录", "History"))
                    Button { Task { await model.check() } } label: {
                        if model.checking { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                    }
                    .help(L10n.t("重新检查（⌘R）", "Check Again (⌘R)"))
                    .disabled(model.checking || model.installingAll)
                    // 设置从侧栏底部搬到右上角（12-04 作者「设置页面太不明显了」：放在工具栏最右，和系统 App 一样）
                    Button { model.settingsTab = .general; openSettings(); model.ui(.open_settings) } label: { Image(systemName: "gearshape") }
                        .help(L10n.t("设置（⌘,）", "Settings (⌘,)"))
                }
            }
            .onAppear {
                model.openCheck()
                model.wantIcons()
                if let p = model.goToPage ?? AppDelegate.takePendingPage() { model.macPart = nil; page = p; model.goToPage = nil }
                // 刚在权限页点过「去允许」、被系统退出重开的：直接回到权限页
                else if PermissionsPage.resumeGrant() { page = .permissions }
            }
            .onChange(of: model.goToPage) { _, p in if let p { model.macPart = nil; page = p; model.goToPage = nil } }
            // 这一页没有可搜的，打字就到「我的 App」里搜
            .onChange(of: query) { _, q in if page == .mac, !q.isEmpty { page = .home } }
            .onChange(of: page) { old, p in
                if p == .history { beforeHistory = old }
                if p != .mac { model.showIntro = false }
                // 搜索词不带进「这台 Mac」和它下面几页，不然整页像是空的
                if p.tab == .mac { query = "" }
                // 看过焕新的结果、去了别的标签，下次回来是平时的样子；点进下面几页看原因再返回，结果还在
                else { model.closeFresh(); if p != .history { model.macPart = nil } }
                switch p {
                case .mac: model.ui(.tab_mac)
                case .history: model.ui(.tab_history)
                case .home: model.ui(.open_all_apps)
                case .discover: model.ui(.tab_picks)
                case .updates: model.ui(.tab_updates)
                case .uninstall: model.ui(.tab_uninstall)
                case .permissions: model.ui(.tab_permissions)
                case .startup: model.ui(.tab_startup)
                }
            }
            .background {
                // ⌘1–⌘3 切换三个标签，⌘Y 打开记录（和 Safari 的历史记录同一个键）
                ForEach(Array(tabPages.enumerated()), id: \.offset) { i, p in
                    Button("") { if p == .mac { model.macPart = nil }; page = p }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command).hidden()
                }
                Button("") { page = .history }.keyboardShortcut("y", modifiers: .command).hidden()
            }
            .overlay(alignment: .bottom) {
                // 第一次查完问一次要不要开机照看（有提示条时让提示条先说）
                // 头一回打开：先让他焕新一次，尝到好处再问
                if model.notice == nil, !(model.firstVisit && [.looking, .ready, .working].contains(model.macPhase)) { VStack(spacing: 0) { LoginPrompt(); AutoPrompt() } }
            }
            .overlay(alignment: .bottom) {
                if let n = model.notice {
                    HStack(spacing: 10) {
                        Text(n).font(UP.small)
                        if model.noticeToUpdates {
                            Button(L10n.t("去看看", "Show")) { model.notice = nil; page = .updates }.controlSize(.small)
                        }
                        Button(L10n.t("好", "OK")) { model.notice = nil }.controlSize(.small)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
                    .padding(.bottom, 16)
                }
            }
            // 开场就在「这台 Mac」里放；这次是被带去别的页的，下次打开再放
            .onAppear { 
                guard IntroData.isFirst, page == .mac else { return }
                model.firstVisit = true
                if IntroData.still { IntroData.markSeen() } else { model.replaying = false; model.showIntro = true }
            }
            .onDisappear { model.firstVisit = false }
            .sheet(item: $model.uninstallPlan) { UninstallSheet(plan: $0).environmentObject(model) }
            .modifier(RevokeConfirm())
            .modifier(StartupConfirm())
            .task(id: model.results.isEmpty) { model.recheckStartup() }
            .alert(item: $asking) { a in
                switch a {
                case .major(let u): return Alert(title: Text(L10n.t("更新 \(u.result.app.title) 到 \(u.info.version)？", "Update \(u.result.app.title) to \(u.info.version)?")),
                             message: Text(u.verdict.fact + L10n.t("\n旧版本和数据保留 3 天，可以还原。", "\nThe old version and data are kept for 3 days.")),
                             primaryButton: .default(Text(L10n.t("更新", "Update"))) { model.ui(.confirm_major); Task { await model.install(u) } },
                             secondaryButton: .cancel(Text(L10n.t("取消", "Cancel"))))
                case .override(let u): return overrideAlert(u)
                }
            }
    }

    /// 「仍然更新…」：按卡住的原因说清楚装了会怎样，确认才装（12-08 作者「有一些可以让用户选择自己继续装上」）
    func overrideAlert(_ u: Update) -> Alert {
        let name = u.result.app.title
        let keep = L10n.t("旧版本保留 3 天，可以还原。", "The old version is kept 3 days and can be restored.")
        let title = Text(L10n.t("仍然更新 \(name)？", "Update \(name) anyway?"))
        let cancel = Alert.Button.cancel(Text(L10n.t("取消", "Cancel")))
        switch model.override(u) {
        case .unnotarized:
            return Alert(title: title,
                         message: Text(L10n.t("Apple 那边查不到这一版的公证记录。公证是 Apple 替你扫一遍有没有恶意软件，有的开发者会漏做或晚几天补上。这一版的开发者签名和你现在用的是同一个，下载的文件也核对过。\n", "Apple has no notarization record for this version. Notarization is Apple’s malware scan; some developers skip it or add it days later. It is signed by the same developer as your current version, and the download was checked.\n") + keep),
                         primaryButton: .destructive(Text(L10n.t("仍然更新", "Update Anyway"))) { model.ui(.allow_unnotarized); Task { await model.install(u, allowUnnotarized: true) } },
                         secondaryButton: cancel)
        case .unchecked:
            return Alert(title: title,
                         message: Text(L10n.t("常新没能连上 Apple 核对这一版有没有公证，多半是网络或代理的问题，可以等网络好了在「⋯」里点「再试一次」。这一版的开发者签名和你现在用的是同一个，下载的文件也核对过。\n", "Freshen couldn’t reach Apple to check notarization, usually a network or proxy problem; you can Try Again later from “⋯”. It is signed by the same developer as your current version, and the download was checked.\n") + keep),
                         primaryButton: .destructive(Text(L10n.t("仍然更新", "Update Anyway"))) { model.ui(.allow_unnotarized); Task { await model.install(u, allowUnnotarized: true) } },
                         secondaryButton: cancel)
        default:
            return Alert(title: title,
                         message: Text(failReason(u) + L10n.t("\n开发者换了签名账号时会这样，安装包被人替换时也会这样。新版本仍要通过 Apple 公证才会安装；", "\nThis happens when a developer changes accounts, or when a package was replaced. The new version must still pass Apple notarization; ") + keep),
                         primaryButton: .destructive(Text(L10n.t("仍然更新", "Update Anyway"))) { model.ui(.allow_team_change); Task { await model.install(u, allowTeamChange: true) } },
                         secondaryButton: cancel)
        }
    }

    func failReason(_ u: Update) -> String {
        if case .failed(let m) = model.rowStates[u.result.id] { return m }
        return ""
    }

    /// 完整清单 → 点开的那一类 → 「这台 Mac」，一次退一层
    func back() {
        if page == .mac { withAnimation(.snappy(duration: 0.25)) { model.macPart = nil } } else { page = page == .history ? beforeHistory : .mac }
    }

    @ViewBuilder var detail: some View {
        switch page {
        case .mac: MacPage(go: { page = $0 }, ask: { asking = .major($0) }, allow: { asking = .override($0) })
        case .home: library
        case .updates: TimelineView(query: query, go: { page = $0 }, ask: { asking = .major($0) }, allow: { asking = .override($0) })
        case .history: HistoryPage()
        case .discover: DiscoverView(query: query)
        case .uninstall: UninstallPage(query: query)
        case .permissions: PermissionsPage(query: query)
        case .startup: StartupPage(query: query)
        }
    }

    /// 图标墙占满整个宽度；某个 App 的详情点开才出现（浮窗），不再常驻右栏（12-04 作者「这个侧边栏感觉很奇怪」）
    var library: some View {
        LibraryView(scope: .all, selection: $selected, query: query, ask: { asking = .major($0) }, allow: { asking = .override($0) },
                    findElsewhere: { page = .discover })
    }
}

// MARK: - 悬浮标签：一条毛玻璃胶囊，选中的是实心绿；数字只挂在「有新版本」

struct FloatingTabs: View {
    @EnvironmentObject var model: Model
    @Binding var page: HomePage
    @Namespace private var ns

    /// 这一页按一下就能弄好的：上面两个框里的数加起来
    var pending: Int { model.pendingCount + model.startupToOffer.count }

    // 12-05 00:0x 作者「设计感有点 AI 的感觉」：原来是浮在页面上的胶囊、绿色实心选中块、每个标签带图标和角标，
    // 像网页模板。改成 Mac 分段控件的样子：灰底槽、选中段是白色浅投影、只有字，数字跟在字后面用强调色。
    var body: some View {
        HStack(spacing: 0) {
            tab(.mac, L10n.t("这台 Mac", "This Mac"), count: pending)
            tab(.discover, L10n.t("严选", "Picks"))
            tab(.home, L10n.t("我的 App", "My Apps"))
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.065)))
        // 只有选中的那一块滑过去；页面内容直接换，不跟着做淡入淡出
        .animation(.snappy(duration: 0.2), value: page.tab)
    }

    func tab(_ p: HomePage, _ title: String, count: Int = 0) -> some View {
        let on = page.tab == p
        // 原来整句包在 withAnimation 里：新旧两页（各几百行）在 0.2 秒里同时存在、一起做过渡，建页面的重活正好压在动画帧上
        return Button { page = p } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 13, weight: on ? .semibold : .regular))
                if count > 0 {
                    Text("\(count)").font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(UP.accent)
                }
            }
            .foregroundStyle(on ? Color.primary : Color.primary.opacity(0.7))
            .padding(.horizontal, 15).frame(minWidth: 80).frame(height: 26)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(TabFill())
                        .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                        .matchedGeometryEffect(id: "sel", in: ns)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 分段控件选中段：浅色是白，深色是浅一档的灰
private struct TabFill: ShapeStyle {
    func resolve(in env: EnvironmentValues) -> Color { env.colorScheme == .dark ? Color.white.opacity(0.16) : Color.white }
}

/// 链接按钮统一用常新绿（系统 .link 样式固定是蓝色，和窗口里其他绿色打架）
struct UPLink: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(UP.accent)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
            .onHover { h in if h { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
    }
}

// MARK: - 页面外框：大标题 + 右上动作 + 一行灰字，下面是一行行内容

struct PageFrame<Action: View, C: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var action: Action
    @ViewBuilder var content: C
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(UP.pageTitle)
                    Spacer(minLength: 16)
                    action
                }
                if let s = subtitle {
                    Text(s).font(UP.small).foregroundStyle(.secondary).padding(.top, 4)
                }
                VStack(alignment: .leading, spacing: 0) { content }.padding(.top, 18)
            }
            .padding(.horizontal, 36).padding(.top, 26).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension PageFrame where Action == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> C) {
        self.init(title: title, subtitle: subtitle, action: { EmptyView() }, content: content)
    }
}

/// App Store 式的一行：大图标、名称、一行灰字，右侧胶囊按钮
struct AppLine<Trailing: View>: View {
    let path: String
    let name: String
    let detail: String
    var note: String? = nil
    var first = false
    @ViewBuilder var trailing: Trailing
    var body: some View {
        VStack(spacing: 0) {
            if !first { Divider().overlay(UP.hairline).padding(.leading, 60) }
            HStack(spacing: 14) {
                AppIcon(path: path, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(UP.rowTitle).lineLimit(1)
                    Text(detail).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                    if let n = note { Text(n).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 16)
                trailing
            }
            .padding(.vertical, 11)
        }
    }
}

/// App Store 式胶囊按钮：浅灰底 + 强调色字；prominent 是实心强调色底 + 白字（每页最多一个）
struct PillButton: View {
    let title: String
    var prominent = false
    /// 放在深色大横幅上：白底黑字
    var onDark = false
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(title) }.buttonStyle(PillStyle(prominent: prominent, onDark: onDark))
    }
}

struct PillStyle: ButtonStyle {
    var prominent = false
    var onDark = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: prominent || onDark ? 14 : 13, weight: .semibold))
            .foregroundStyle(onDark ? Color.black.opacity(0.85) : prominent ? Color.white : UP.accent)
            .padding(.horizontal, prominent || onDark ? 20 : 14).frame(minWidth: 64, minHeight: prominent || onDark ? 32 : 26)
            .background(Capsule().fill(onDark ? AnyShapeStyle(Color.white) : prominent ? AnyShapeStyle(UP.accent) : AnyShapeStyle(Color.primary.opacity(0.07))))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .contentShape(Capsule())
    }
}

struct MoreMenu<Items: View>: View {
    @ViewBuilder var items: Items
    var body: some View {
        Menu { items } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle()) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(.secondary)
    }
}
