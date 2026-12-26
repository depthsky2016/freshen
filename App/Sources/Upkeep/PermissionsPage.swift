import SwiftUI
import AppKit
import UpkeepCore

// 权限页（第十九轮，12-22 作者「帮助用户管理好他软件的同时，也帮他管理好软件的权限，让用户在这里可以非常轻松的就完成这些功能的梳理」）。
// 系统设置按权限分三十来类、换不成按 App 看、删掉的 App 还留在列表里。这页反过来按 App 排：
// 12-22 作者 在三稿里选定：总览做首屏，点进去的整张表用对照表。
// 首屏只说要定的事：几个 App 超过 1 个月没打开、权限还开着，一个按钮收回；下面四栏写每项权限开给了谁。
// 整张表一行一个 App、四项权限四列（PermissionsOverview.swift）。行、分组、底栏沿用卸载页，不另起一套样子。
// 边界（docs/research/2026-12-22-权限可行边界-本机实测.md）：这四项要常新有完全磁盘访问才读得到；
// 麦克风、摄像头 macOS 27 起查不到开给了谁，只能看 App 声明会不会用，所以不混进「全部」，单独两个筛选；
// 打开权限只能在系统设置里做，这里给直达。

struct PermissionsPage: View {
    @EnvironmentObject var model: Model
    let query: String
    @State var picked = Set<String>()
    /// 总览里取消勾选的。总览上那几个 App 默认全勾着，勾着的就是按钮要收回的（12-22 作者：勾了 3 个按钮还写 7 个，「用户会有疑惑」）
    @State var skipped = Set<String>()
    /// nil 是全部（只算查得到状态的那几项）；选了某一项就只看这一项
    @State var filter: Capability? = Env.snapshotPermFilter.flatMap(Capability.init(rawValue:))
    /// false 停在总览，true 进到整张表
    @State var table = Env.snapshotPermTable
    /// 总览里很久没打开的超过 8 个时，先列 8 个，点开再列全
    @State var allIdle = false

    struct Row: Identifiable {
        let path: String
        let name: String
        let p: AppPermissions
        var id: String { path }
    }

    struct Group: Identifiable { let id: String; let title: String?; let items: [Row] }

    var readable: Set<Capability> { model.permissions.readable }
    var ready: Bool { model.permissionAccess == .ready }
    /// 查不到状态、只能看声明的那两项（麦克风、摄像头；旧系统上读得到时为空）
    var blind: [Capability] { Capability.ordered.filter { !readable.contains($0) && !Capability.systemLevel.contains($0) } }

    // MARK: 数据

    /// 有权限（或声明会用）的 App，加上这次刚收回过的（收回后留在原地写「已收回」，不让它凭空消失）
    var all: [Row] {
        let listed = Dictionary(model.results.map { ($0.app.path, $0.app) }, uniquingKeysWith: { a, _ in a })
        return Set(model.permissions.apps.keys).union(model.revoked.keys).map { path in
            Row(path: path, name: listed[path].map(model.displayName) ?? Self.fileName(path), p: model.permissions.apps[path] ?? AppPermissions())
        }
    }

    static func fileName(_ path: String) -> String {
        let n = FileManager.default.displayName(atPath: path)
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }

    func done(_ row: Row) -> Set<Capability> {
        let d = model.revoked[row.id] ?? []
        return filter.map { d.intersection([$0]) } ?? d
    }

    /// 这一行在这个筛选下该不该出现
    func member(_ row: Row, _ f: Capability?) -> Bool {
        let back = model.revoked[row.id] ?? []
        guard let f else { return !row.p.held.isEmpty || !back.intersection(readable).isEmpty }
        return readable.contains(f) ? row.p.held.contains(f) || back.contains(f) : row.p.declared.contains(f)
    }

    /// 这一行点「收回」会收回哪几项：看全部时是开着的那几项，筛了某一项时只收这一项
    func todo(_ row: Row) -> Set<Capability> {
        guard let f = filter else { return row.p.held }
        if readable.contains(f) { return row.p.held.contains(f) ? [f] : [] }
        return (model.revoked[row.id] ?? []).contains(f) ? [] : [f]
    }

    func shown(_ rows: [Row]) -> [Row] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return rows.filter { member($0, filter) && (q.isEmpty || $0.name.lowercased().contains(q)) }
    }

    func running(_ row: Row) -> Bool { model.runningApps.contains(row.path) }
    func idleDays(_ row: Row) -> Int? { model.idleDays(row.path) }
    func idle(_ row: Row) -> Bool { model.isIdle(row.path) }
    /// 总览（没筛选、没搜索、没点进整张表）
    var onOverview: Bool { ready && !table && filter == nil && query.isEmpty }

    func byName(_ a: Row, _ b: Row) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }

    func groups(_ rows: [Row]) -> [Group] {
        // 很久没打开的：越久越靠前。其余：能做的事越多越靠前。
        let old = rows.filter(idle).sorted { a, b in
            let (x, y) = (idleDays(a) ?? 0, idleDays(b) ?? 0)
            return x == y ? byName(a, b) : x > y
        }
        let rest = rows.filter { !idle($0) }.sorted { a, b in a.p.held.count == b.p.held.count ? byName(a, b) : a.p.held.count > b.p.held.count }
        return [Group(id: "idle", title: L10n.t("1 个月以上没打开", "Not Opened in Over a Month"), items: old),
                Group(id: "rest", title: old.isEmpty ? nil : L10n.t("其他", "Others"), items: rest)]
    }

    func summary(_ rows: [Row]) -> String {
        if model.permissionAccess == .unknown { return L10n.t("正在读这台 Mac 上的权限…", "Reading permissions on this Mac…") }
        guard ready else { return "" }
        let holding = rows.filter { !$0.p.held.isEmpty }
        let old = holding.filter(idle).count
        if holding.isEmpty { return L10n.t("没有 App 能看屏幕、控制电脑、读所有文件或记录键盘。", "No app can see the screen, control this Mac, read all files or record keystrokes.") }
        if old == 0 {
            return L10n.t("\(holding.count) 个 App 能看屏幕、控制电脑、读所有文件或记录键盘。",
                          "\(holding.count) apps can see the screen, control this Mac, read all files or record keystrokes.")
        }
        return L10n.t("\(holding.count) 个 App 能看屏幕、控制电脑、读所有文件或记录键盘，其中 \(old) 个 1 个月以上没打开。",
                      "\(holding.count) apps can see the screen, control this Mac, read all files or record keystrokes. \(old) of them haven’t been opened in over a month.")
    }

    // MARK: 页面

    var body: some View {
        let rows = all
        // 还没授权、也没点进麦克风或摄像头：整页只做一件事，讲清楚要开什么
        let gate = !ready && model.permissionAccess != .unknown && filter == nil
        return GeometryReader { geo in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {   // 整张表一行一个 App，只建看得见的
                    Text(L10n.t("隐私权限", "Permissions")).font(UP.pageTitle)
                    if gate {
                        hero.frame(maxWidth: .infinity).frame(minHeight: max(0, geo.size.height - 190), alignment: .center)
                    } else if onOverview {
                        overview(rows)
                    } else {
                        content(rows, width: geo.size.width)
                    }
                }
                .padding(.horizontal, 36).padding(.top, 26).padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // 总览只有一个主按钮，勾着几个它就收回几个，不再另压一条底栏
        .safeAreaInset(edge: .bottom, spacing: 0) { if !gate, !onOverview { bar(rows) } }
        .task {
            model.loadPermissions()
            if let n = Env.snapshotPermSkip { skipped = Set(groups(rows.filter { !$0.p.held.isEmpty })[0].items.suffix(n).map(\.id)) }
            if let n = Env.snapshotPermPick { picked = Set(groups(shown(rows)).flatMap(\.items).filter { !todo($0).isEmpty }.prefix(n).map(\.id)) }
        }
        .onChange(of: model.results.count) { _, _ in model.loadPermissions() }
        // 去系统设置开关完切回来，重新读一遍
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.loadPermissions() }
    }

    /// 整张表：查得到状态的四项用对照表；麦克风、摄像头查不到状态，只有「声明会用」一种，用一行一句话。
    @ViewBuilder func content(_ rows: [Row], width: CGFloat) -> some View {
        let list = shown(rows)
        let s = summary(rows)
        if !s.isEmpty { Text(s).font(UP.small).foregroundStyle(.secondary).padding(.top, 4) }
        if !ready && model.permissionAccess != .unknown { banner.padding(.top, 16) }
        filterBar(rows, matrix: filter.map(readable.contains) ?? true).padding(.top, 18)
        if let f = filter, !readable.contains(f) { blindNote(f).padding(.top, 14) }
        if list.isEmpty && model.permissionAccess != .unknown {
            HStack(spacing: 10) {
                Image(systemName: query.isEmpty ? "checkmark.circle" : "magnifyingglass").font(.system(size: 20)).foregroundStyle(.secondary)
                Text(emptyText).font(UP.body)
            }
            .padding(.top, 30)
        }
        if ready, filter.map(readable.contains) ?? true {
            if !list.isEmpty { matrix(list, all: rows, width: width) }
        } else {
            ForEach(groups(list)) { g in
                if !g.items.isEmpty {
                    groupHeader(g)
                    ForEach(Array(g.items.enumerated()), id: \.element.id) { i, row in line(row, first: i == 0) }
                }
            }
        }
        if query.isEmpty, filter.map(readable.contains) ?? true { leftovers }
    }

    @ViewBuilder func groupHeader(_ g: Group) -> some View {
        if let t = g.title {
            HStack(alignment: .firstTextBaseline) {
                Text(t).font(.system(size: 15, weight: .semibold))
                Text(L10n.t("\(g.items.count) 个", "\(g.items.count)")).font(UP.small).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                groupToggle(g)
            }
            .padding(.top, 26).padding(.bottom, 4)
        } else {
            Color.clear.frame(height: 14)
        }
    }

    @ViewBuilder func groupToggle(_ g: Group) -> some View {
        let ids = Set(g.items.filter { !todo($0).isEmpty }.map(\.id))
        if !ids.isEmpty {
            Button(ids.isSubset(of: picked) ? L10n.t("这组不选", "Deselect Group") : L10n.t("这组全选", "Select Group")) {
                if ids.isSubset(of: picked) { picked.subtract(ids) } else { picked.formUnion(ids) }
            }
            .buttonStyle(UPLink()).font(UP.small)
        }
    }

    var emptyText: String {
        if !query.isEmpty { return L10n.t("这台 Mac 上没有「\(query)」", "Nothing on this Mac matches “\(query)”") }
        if let f = filter { return L10n.t("没有 App 能\(f.title)", "No app can: \(f.title)") }
        return L10n.t("没有要看的", "Nothing to review")
    }

    // MARK: 还没授权常新

    /// 第一次来：整页讲清楚看得到什么、要开什么、怎么开。起头是这台 Mac 上此刻开着的几个 App 的图标。
    var hero: some View {
        let missing = model.permissionAccess == .unavailable
        let listed = model.libraryApps.map(\.app.path)
        let faces = Array((listed.filter(model.runningApps.contains) + listed).prefix(9))
        return VStack(spacing: 0) {
            HStack(spacing: -7) {
                ForEach(Array(faces.enumerated()), id: \.element) { i, path in
                    AppIcon(path: path, size: 46).zIndex(Double(faces.count - i))
                }
            }
            Text(missing ? L10n.t("这台 Mac 的系统权限清单读不到", "The permission list on this Mac can’t be read")
                         : L10n.t("哪些 App 能看屏幕、控制电脑、读所有文件、记录键盘？", "Which apps can see the screen, control this Mac, read all files or record keystrokes?"))
                .font(.system(size: 22, weight: .semibold)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 720).padding(.top, 26)
            Text(missing ? L10n.t("可能是系统版本太新，常新还不认识它的格式。麦克风和摄像头仍然可以看。", "This macOS version may be too new for Freshen to recognize the format. Microphone and camera are still available.")
                         : L10n.t("这四项记在系统的权限清单里。在系统设置的「\(Capability.allFiles.systemName)」里把常新打开一次，这里就能按 App 列出来，不用的可以直接收回。清单只在这台 Mac 上读，不上传。",
                                  "These four are recorded in macOS’s permission list. Turn Freshen on once under \(Capability.allFiles.systemName) in System Settings and they are listed here app by app, ready to take back. The list is read on this Mac only and never uploaded."))
                .font(UP.body).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520).padding(.top, 10)
            if !missing {
                // 27.3 起要点的步骤多，按钮放前面（最窄的窗口里也看得到），步骤跟在后面；老系统还是示意在前
                let review = GrantGuide.flow == .review
                if !review { grantCard.padding(.top, 26) }
                if model.granting {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(review ? L10n.t("正在等系统设置里的这几步做完", "Waiting for these steps in System Settings")
                                    : L10n.t("正在等系统设置里的开关打开", "Waiting for the switch in System Settings")).font(.system(size: 14, weight: .semibold))
                    }
                    .padding(.top, 24)
                    Text(review ? L10n.t("这几步也显示在系统设置旁边的小窗里。做完以后常新会重新打开，回到这一页。",
                                         "The same steps are in the small window next to System Settings. When they are done, Freshen reopens on this page.")
                                : L10n.t("系统设置旁边有个小窗，把里面的「常新」拖进列表，再打开它的开关。系统提示时，点「退出并重新打开」，常新会回到这一页。",
                                         "A small window sits next to System Settings. Drag Freshen from it into the list, then turn its switch on. When macOS asks, click Quit & Reopen and Freshen comes back to this page."))
                        .font(UP.small).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 440).padding(.top, 8)
                    Button(L10n.t("再打开一次系统设置", "Open System Settings Again")) { model.startGrant() }
                        .buttonStyle(UPLink()).font(UP.small).padding(.top, 12)
                } else {
                    if !review {
                        Text(L10n.t("点「去允许」，系统设置会打开这张列表，旁边会出现一个小窗：把里面的「常新」拖进列表，再打开开关。",
                                    "Click Open Settings. System Settings opens this list with a small window beside it: drag Freshen from that window into the list, then turn it on."))
                            .font(UP.small).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 440).padding(.top, 12)
                    }
                    Button(L10n.t("去允许", "Open Settings")) {
                        model.ui(.permission_grant_access)
                        model.startGrant()
                    }
                    .buttonStyle(PillStyle(prominent: true)).padding(.top, 22)
                }
                if review { stepsCard.padding(.top, 22) }
                HStack(spacing: 6) {
                    Text(L10n.t("已经打开了，这里还是这一页？", "Already turned it on and still seeing this?")).foregroundStyle(.secondary)
                    Button(L10n.t("重新打开常新", "Reopen Freshen")) {
                        model.ui(.permission_relaunch)
                        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.grantKey)
                        GrantHelper.shared.stop()
                        model.relaunchSelf(notify: false)
                    }
                    .buttonStyle(UPLink())
                }
                .font(UP.small).padding(.top, 14)
            }
            if let first = blind.first, !model.granting {
                Button(missing ? L10n.t("看哪些 App 声明会用麦克风或摄像头", "See which apps declare microphone or camera use")
                               : L10n.t("先不允许，只看哪些 App 声明会用麦克风或摄像头", "Not now. Just show which apps declare microphone or camera use")) { filter = first }
                    .buttonStyle(UPLink()).font(UP.small).padding(.top, 16)
            }
        }
    }

    /// 点「去允许」的时刻。系统会让常新退出重开；10 分钟内再打开就直接回到权限页，不用再找一遍。
    static let grantKey = "permissionsGrantStarted"
    static func resumeGrant() -> Bool {
        let t = UserDefaults.standard.double(forKey: grantKey)
        guard t > 0 else { return false }
        UserDefaults.standard.removeObject(forKey: grantKey)
        return Date().timeIntervalSince1970 - t < 600
    }

    /// 要打开的就是这一行：系统设置那张列表里的「常新」和它右边的开关。照着系统设置的样子画，只是不能点。
    /// 27.3 起：系统真实要点的那几步，和系统设置旁边的小窗是同一份
    var stepsCard: some View {
        let steps = GrantGuide.steps
        return VStack(alignment: .leading, spacing: 12) {
            Text(model.granting ? L10n.t("在系统设置里做这 \(steps.count) 步", "\(steps.count) steps in System Settings")
                                : L10n.t("点「去允许」后，在系统设置里做这 \(steps.count) 步，只用做一次", "After you click Open Settings, do these \(steps.count) steps in System Settings. Only needed once"))
                .font(UP.tiny).foregroundStyle(.secondary)
            GrantStepsView(steps: steps)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: 440, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }

    /// 27.3 以前：系统设置里就是一行一个开关
    var grantCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L10n.t("系统设置里的「\(Capability.allFiles.systemName)」", "In System Settings: \(Capability.allFiles.systemName)"))
                .font(UP.tiny).foregroundStyle(.secondary).padding(.leading, 4)
            HStack(spacing: 10) {
                AppIcon(path: GrantHelper.appPath, size: 26)
                Text(L10n.t("常新", "Freshen")).font(.system(size: 13))
                Spacer()
                Capsule().fill(Color.accentColor).frame(width: 38, height: 22)
                    .overlay(alignment: .trailing) { Circle().fill(.white).frame(width: 18, height: 18).padding(2).shadow(color: .black.opacity(0.18), radius: 1, y: 0.5) }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
        }
        .frame(width: 400)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.t("示意：在系统设置里把常新的开关打开", "Illustration: turn Freshen on in System Settings"))
    }

    /// 没授权但点进了麦克风或摄像头：顶上留一条，随时能回去开
    var banner: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock").font(.system(size: 13)).foregroundStyle(.secondary)
            Text(L10n.t("看屏幕、控制电脑、读所有文件、记录键盘这四项，要先在系统设置的「\(Capability.allFiles.systemName)」里把常新打开才列得出来。",
                        "To list who can see the screen, control this Mac, read all files or record keystrokes, turn Freshen on under \(Capability.allFiles.systemName) in System Settings first."))
                .font(UP.small).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Button(L10n.t("怎么开", "How")) { filter = nil; picked = [] }.buttonStyle(UPLink()).font(UP.small)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    /// 麦克风、摄像头查不到状态：说明这张列表是什么
    func blindNote(_ f: Capability) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(L10n.t("\(f.systemName)现在开给了谁，系统不让别的 App 查。下面是声明会用\(f.systemName)的 App；收回以后，它下次要用时系统会重新问你。",
                        "macOS doesn’t let other apps see who currently has \(f.systemName) access. Below are the apps that declare they use it. After you take it back, macOS asks again the next time the app needs it."))
                .font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Button(L10n.t("在系统设置里看", "Show in System Settings")) {
                model.ui(.permission_open_settings)
                NSWorkspace.shared.open(f.settingsURL)
            }
            .buttonStyle(UPLink()).font(UP.small)
        }
    }

    // MARK: 按能做的事筛

    /// 四项权限的筛选在对照表的列头上（点列名只看那一列），这里只留「全部」和查不到状态的两项
    func filterBar(_ rows: [Row], matrix: Bool) -> some View {
        HStack(spacing: 6) {
            if ready {
                Button { model.ui(.permission_overview); table = false; filter = nil; picked = [] } label: {
                    Label(L10n.t("总览", "Overview"), systemImage: "chevron.left").font(.system(size: 12)).padding(.horizontal, 6).frame(height: 24).contentShape(Rectangle())
                }
                .buttonStyle(UPLink())
                chip(nil, L10n.t("全部", "All"), count: rows.filter { member($0, nil) }.count)
                if !blind.isEmpty { Divider().frame(height: 16).padding(.horizontal, 6) }
            }
            // 查不到状态的不写数：写了会被读成「这么多 App 开着」
            ForEach(blind, id: \.self) { c in chip(c, c.title, count: nil) }
            Spacer()
            if ready, matrix {
                Text(L10n.t("点列名只看那一项，点一个圆点只收回那一项", "Click a column to filter. Click a dot to take back just that one."))
                    .font(UP.tiny).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func chip(_ c: Capability?, _ title: String, count: Int?) -> some View {
        let on = filter == c
        return Button {
            filter = c; picked = []; table = true
            if c != nil { model.ui(.permission_filter) }
        } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 12, weight: on ? .semibold : .regular))
                if let n = count { Text("\(n)").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 11).frame(height: 24)
            .background(Capsule().fill(on ? Color.primary.opacity(0.11) : Color.primary.opacity(0.045)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(c.map { L10n.t("系统设置里叫「\($0.systemName)」", "Called “\($0.systemName)” in System Settings") } ?? "")
    }

    // MARK: 一行

    /// hero：总览上那几行。默认勾着，点一下取消；行里不再放「收回…」，只有底下一个按钮，勾着几个它收回几个。
    func line(_ row: Row, first: Bool, hero: Bool = false) -> some View {
        let take = todo(row)
        let selectable = !take.isEmpty
        let on = selectable && (hero ? !skipped.contains(row.id) : picked.contains(row.id))
        return VStack(spacing: 0) {
            if !first { Divider().overlay(UP.hairline).padding(.leading, 82) }
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(on ? UP.accent : Color.secondary.opacity(selectable ? 0.6 : 0.2))
                    .frame(width: 22)
                AppIcon(path: row.path, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(UP.rowTitle).lineLimit(1)
                    if !row.p.held.isEmpty || !done(row).isEmpty { can(row).font(UP.small).lineLimit(1) }
                }
                Spacer(minLength: 16)
                if running(row) {
                    Text(L10n.t("正在运行", "Running")).font(UP.small).foregroundStyle(.secondary)
                } else {
                    Text(UninstallPage.lastUsedText(idleDays(row))).font(UP.small).foregroundStyle(idle(row) ? UP.warning : .secondary).monospacedDigit()
                }
                if take.isEmpty {
                    Text(L10n.t("已收回", "Taken Back")).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).frame(minWidth: 64)
                } else if !hero {
                    Button(L10n.t("收回…", "Take Back…")) { model.revokeAsk = RevokeAsk(items: [(row.id, row.name, take)]) }.buttonStyle(PillStyle())
                }
                MoreMenu { menu(row) }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture {
                guard selectable else { return }
                if hero {
                    if on { skipped.insert(row.id) } else { skipped.remove(row.id) }
                } else {
                    if on { picked.remove(row.id) } else { picked.insert(row.id) }
                }
            }
        }
    }

    @ViewBuilder func menu(_ row: Row) -> some View {
        if onOverview, !todo(row).isEmpty {
            Button(L10n.t("只收回这一个…", "Take Back Only This One…")) { model.revokeAsk = RevokeAsk(items: [(row.id, row.name, todo(row))]) }
        }
        if filter == nil, row.p.held.count > 1 {
            ForEach(row.p.heldOrdered, id: \.self) { c in
                Button(L10n.t("只收回「\(c.title)」…", "Take Back Only “\(c.title)”…")) { model.revokeAsk = RevokeAsk(items: [(row.id, row.name, [c])]) }
            }
            Divider()
        }
        ForEach(Capability.ordered.filter { row.p.held.contains($0) || row.p.declared.contains($0) }, id: \.self) { c in
            Button(L10n.t("在系统设置里看「\(c.systemName)」", "Show “\(c.systemName)” in System Settings")) {
                model.ui(.permission_open_settings)
                if row.p.held.contains(c) { SystemGuide.shared.start(.revoke([.init(id: row.path, name: row.name, path: row.path, caps: [c])], model: model)) } else { NSWorkspace.shared.open(c.settingsURL) }
            }
        }
        Divider()
        Button(L10n.t("在访达中显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)]) }
    }

    /// 第二行：它现在能做的事；这次刚收回的跟在后面。麦克风、摄像头那两页整页都是「声明会用」，顶上说过一遍，行里不重复。
    func can(_ row: Row) -> Text {
        let held = row.p.heldOrdered.map(\.title).joined(separator: " · ")
        let back = Capability.ordered.filter(done(row).contains).map(\.title).joined(separator: L10n.t("、", ", "))
        var parts: [Text] = []
        if !held.isEmpty { parts.append(Text(held).foregroundStyle(Color.primary.opacity(0.78))) }
        if !back.isEmpty { parts.append(Text(L10n.t("已收回：\(back)", "Taken back: \(back)")).foregroundStyle(.secondary)) }
        return parts.enumerated().reduce(Text("")) { t, p in p.offset == 0 ? p.element : t + Text("　") + p.element }
    }

    // MARK: 命令行工具、已经不在的

    @ViewBuilder var leftovers: some View {
        let tools = model.permissions.tools.filter { t in filter.map(t.value.contains) ?? true }
        if !tools.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.t("命令行工具", "Command-Line Tools")).font(.system(size: 15, weight: .semibold))
                Text(L10n.t("\(tools.count) 个", "\(tools.count)")).font(UP.small).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
            }
            .padding(.top, 26).padding(.bottom, 4)
            ForEach(Array(tools.keys.sorted().enumerated()), id: \.element) { i, path in toolLine(path, tools[path] ?? [], first: i == 0) }
        }
        let gone = model.permissions.gone.filter { g in filter.map(g.value.contains) ?? true }
        if !gone.isEmpty {
            let names = Array(Set(gone.keys.map(Self.prettyName))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.t("已经不在这台 Mac 上", "No Longer on This Mac")).font(.system(size: 15, weight: .semibold))
                Text(L10n.t("\(names.count) 个", "\(names.count)")).font(UP.small).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button(L10n.t("带我去清", "Show Me How")) {
                    model.ui(.permission_open_settings)
                    SystemGuide.shared.start(.clearGone(filter.map { [$0] } ?? Capability.ordered, model: model))
                }
                .buttonStyle(UPLink()).font(UP.small)
            }
            .padding(.top, 26).padding(.bottom, 6)
            Text(L10n.t("这些 App 或工具已经删了，系统设置里还列着它们。清掉要你自己动手，常新带你过去。", "These apps or tools are gone, but System Settings still lists them. Only you can clear them, and Freshen shows you where."))
                .font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(names.joined(separator: L10n.t("、", ", ")))
                .font(UP.small).foregroundStyle(Color.primary.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                .help(gone.keys.sorted().joined(separator: "\n")).padding(.top, 6)
        }
    }

    /// 已删的 App 只剩一个标识（com.stablyai.orca.computer-use）：取产品那一段当名字，完整标识放在悬停里
    static func prettyName(_ id: String) -> String {
        let parts = id.split(separator: ".").map(String.init)
        let tld: Set<String> = ["com", "io", "ai", "im", "now", "net", "org", "co", "app", "dev", "info", "me", "cn", "us", "de", "jp", "tv", "cc"]
        guard parts.count >= 2, !id.contains("/"), !id.contains(" "), tld.contains(parts[0].lowercased()) else { return id }
        let generic: Set<String> = ["app", "desktop", "mac", "macos", "ios", "helper", "client", "prod"]
        let clean: (String) -> String = { $0.split(separator: "-").first.map(String.init) ?? $0 }
        let pick = parts.dropFirst(2).map(clean).first { !generic.contains($0.lowercased()) } ?? clean(parts[1])
        return pick.prefix(1).uppercased() + pick.dropFirst()
    }

    func toolLine(_ path: String, _ caps: Set<Capability>, first: Bool) -> some View {
        VStack(spacing: 0) {
            if !first { Divider().overlay(UP.hairline).padding(.leading, 82) }
            HStack(spacing: 12) {
                Color.clear.frame(width: 22, height: 1)
                Image(systemName: "terminal").font(.system(size: 20)).foregroundStyle(.secondary).frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text((path as NSString).lastPathComponent).font(UP.rowTitle).lineLimit(1)
                    (Text(Capability.ordered.filter(caps.contains).map(\.title).joined(separator: " · ")).foregroundStyle(Color.primary.opacity(0.78))
                     + Text("　" + path).foregroundStyle(.secondary))
                        .font(UP.small).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 16)
                Button(L10n.t("带我去关", "Show Me How")) {
                    model.ui(.permission_open_settings)
                    SystemGuide.shared.start(.revoke([.init(id: path, name: (path as NSString).lastPathComponent, path: nil, caps: caps)], model: model))
                }
                .buttonStyle(UPLink()).font(UP.small)
            }
            .padding(.vertical, 8)
        }
    }

    // MARK: 底栏

    func bar(_ rows: [Row]) -> some View {
        let sel = rows.filter { picked.contains($0.id) && member($0, filter) && !todo($0).isEmpty }
        return HStack(spacing: 14) {
            Text(sel.isEmpty ? L10n.t("点一行勾选，可以一次收回好几个", "Click rows to select several") : L10n.t("已选 \(sel.count) 个", "\(sel.count) selected"))
                .font(UP.small).foregroundStyle(sel.isEmpty ? .secondary : .primary).monospacedDigit()
            if !sel.isEmpty {
                Button(L10n.t("全不选", "Deselect All")) { picked = [] }.buttonStyle(UPLink()).font(UP.small)
            }
            Spacer()
            Button(sel.isEmpty ? L10n.t("收回…", "Take Back…") : L10n.t("收回 \(sel.count) 个…", "Take Back \(sel.count)…")) {
                model.revokeAsk = RevokeAsk(items: sel.map { ($0.id, $0.name, todo($0)) })
            }
            .buttonStyle(.borderedProminent).tint(UP.accent)
            .disabled(sel.isEmpty)
        }
        .controlSize(.large)
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

// MARK: - 收回前的确认（权限页、App 简介共用，挂在主窗口上）

struct RevokeAsk: Identifiable {
    let id = UUID()
    let items: [(path: String, name: String, caps: Set<Capability>)]
}

struct RevokeConfirm: ViewModifier {
    @EnvironmentObject var model: Model

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding(get: { model.revokeAsk != nil }, set: { if !$0 { model.revokeAsk = nil } }), presenting: model.revokeAsk) { a in
            Button(L10n.t("收回", "Take Back")) { Task { await model.revoke(effective(a).items) } }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: { a in Text(message(a)) }
    }

    typealias Item = (path: String, name: String, caps: Set<Capability>)

    /// 一次收回好几个时，不把常新自己的「读所有文件」算进去：收回了它，这份清单就读不到，其余几个收没收掉也没法回读核对。
    /// 单独收回常新自己的那一项照做（用户明确点的），确认框里说清后果。
    func effective(_ a: RevokeAsk) -> (items: [Item], keptOwn: Bool) {
        let me = Bundle.main.bundlePath
        guard a.items.count > 1, a.items.contains(where: { $0.path == me && $0.caps.contains(.allFiles) }) else { return (a.items, false) }
        let items = a.items.compactMap { i -> Item? in
            guard i.path == me else { return i }
            let rest = i.caps.subtracting([.allFiles])
            return rest.isEmpty ? nil : (i.path, i.name, rest)
        }
        return (items, true)
    }

    var title: String {
        guard let asked = model.revokeAsk else { return "" }
        let a = RevokeAsk(items: effective(asked).items)
        if a.items.count == 1, let one = a.items.first {
            return one.caps.count == 1
                ? L10n.t("收回「\(one.name)」的「\(one.caps.first!.title)」？", "Take back “\(one.caps.first!.title)” from “\(one.name)”?")
                : L10n.t("收回「\(one.name)」的这 \(one.caps.count) 项权限？", "Take back these \(one.caps.count) permissions from “\(one.name)”?")
        }
        return L10n.t("收回这 \(a.items.count) 个 App 的权限？", "Take back permissions from these \(a.items.count) apps?")
    }

    func message(_ asked: RevokeAsk) -> String {
        let (items, keptOwn) = effective(asked)
        let a = RevokeAsk(items: items)
        let caps = a.items.reduce(into: Set<Capability>()) { $0.formUnion($1.caps) }
        let list = Capability.ordered.filter(caps.contains).map(\.title).joined(separator: L10n.t("、", ", "))
        // 一次收回好几个时把名字写出来：总览里可能只列了前几个，不能让人收回没看见的
        let names = a.items.count > 1 ? a.items.map(\.name).joined(separator: L10n.t("、", ", ")) + L10n.t("。", ".") : ""
        let first = a.items.count == 1
            ? L10n.t("收回后它不能再\(list)。", "After this it can no longer: \(list).")
            : L10n.t("收回后它们不能再\(list)。", "After this they can no longer: \(list).")
        // 读所有文件这一项系统从不弹框问，只能到系统设置里重新打开；其余几项 App 再要用时系统会问
        let again: String
        if caps == [.allFiles] {
            again = L10n.t("要重新给它，到系统设置的「\(Capability.allFiles.systemName)」里打开。", "To give it back, turn it on under \(Capability.allFiles.systemName) in System Settings.")
        } else {
            again = L10n.t("下次要用时，系统会重新问你。", "macOS will ask you again the next time it’s needed.")
                + (caps.contains(.allFiles) ? L10n.t("「\(Capability.allFiles.title)」这一项系统不会问，要到系统设置里重新打开。", " macOS doesn’t ask for “\(Capability.allFiles.title)”. Turn that one back on in System Settings.") : "")
        }
        let me = Bundle.main.bundlePath
        let own = keptOwn ? L10n.t("常新自己的「\(Capability.allFiles.title)」不在其中，它靠这一项读这份清单。", "Freshen’s own “\(Capability.allFiles.title)” is left out, because Freshen needs it to read this list.")
            : (a.items.contains { $0.path == me && $0.caps.contains(.allFiles) }
                ? L10n.t("收回后常新读不到这份清单，这一页会回到要你允许的那一步。", "After this Freshen can no longer read this list, and this page goes back to asking for access.") : "")
        let note = caps.isSubset(of: model.permissions.readable) ? "" : L10n.t("麦克风和摄像头现在开没开，系统不让查；没开过的，收回也没有影响。", "macOS doesn’t reveal whether microphone or camera access is on. Taking back one that was never on changes nothing.")
        return [names, first, again, own, note].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
