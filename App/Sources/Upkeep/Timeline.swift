import SwiftUI
import AppKit
import UpkeepCore

// 「更新」页。12-04 起按发布时间排（作者「新版本按时间线是一个好的交互思路」）；12-07 改成一键加例外，见下方 TimelineView。
// 按发布日期从新到旧排，像读各个 App 发来的消息：图标、名字、哪天发布、版本，下面是开发者写的更新说明。
// 点图标或「更新」就开始装（12-04 作者「点击 App 的时候就更新了」）。参照 App Store「更新」页。

/// 更新说明的缓存：appcast / App Store 自带的直接用；只有链接的，第一次显示时去取
@MainActor
final class NotesStore: ObservableObject {
    static let shared = NotesStore()
    @Published private(set) var fetched: [String: String] = [:]
    private var tried = Set<String>()

    func key(_ u: Update) -> String { u.result.id + "@" + u.info.version }
    func text(_ u: Update) -> String? { u.info.notes ?? fetched[key(u)] }
    func load(_ u: Update) async {
        let k = key(u)
        guard u.info.notes == nil, fetched[k] == nil, !tried.contains(k), let url = u.info.releaseNotesURL else { return }
        tried.insert(k)
        if let t = await ReleaseNotes.fetch(url) { fetched[k] = t }
    }
}

// 第十七轮（12-07 作者 定 B「一键加例外」）：顶上一张卡写「N 个 App 可以直接更新」和「全部更新」，
// 不用一个个看；下面只列要你看一眼的（大版本、刚发布）和没装上的。等退出的在最上面，最近 3 天在最下面。
struct TimelineView: View {
    @EnvironmentObject var model: Model
    let query: String
    let go: (HomePage) -> Void
    let askAll: ([Update]) -> Void
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    @State private var confirm: Record?
    @State private var showReady = ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_EXPAND"] != nil   // 出图核对展开的样子用

    /// 这次打开以来装好的：不再列在这页，顶上一行带去「更新记录」（12-04 作者「更新后就不应该在有新版本那里了，转到更新记录里」）
    var justDone: Int { model.rowStates.values.filter { if case .done = $0 { return true }; return false }.count }

    var body: some View {
        let b = UpdateBuckets(model, query: query)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if let r = model.lastRun { ResultCard(run: r).padding(.top, 18) }
                if justDone > 0 {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(UP.accent)
                        Text(L10n.t("刚更新了 \(justDone) 个 App", "\(justDone) apps just updated")).font(UP.small)
                        Button(L10n.t("在更新记录里看", "See Update History")) { go(.history) }.buttonStyle(UPLink()).font(UP.small)
                    }
                    .padding(.top, 16)
                }
                if model.results.isEmpty {
                    Text(L10n.t("正在检查这台 Mac 上的 App…", "Checking the apps on this Mac…")).font(UP.body).padding(.top, 24)
                } else if b.isEmpty && waiting.isEmpty && model.appStoreUpdates.isEmpty && model.siteUpdates.isEmpty {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 26)).foregroundStyle(UP.accent)
                        Text(L10n.t("App 都是最新版本", "All apps are up to date")).font(UP.body)
                    }.padding(.top, 30)
                } else {
                    if !waiting.isEmpty { waitingBlock.padding(.top, 26) }
                    if !b.ready.isEmpty { hero(b).padding(.top, 22) }
                    if showReady && b.ready.count > 3 {
                        LazyVGrid(columns: TwoColumnPanel<Update, EmptyView>.cols, alignment: .leading, spacing: 0) {
                            ForEach(b.ready, id: \.result.id) { u in
                                UpdateLine(u: u, ask: ask, allow: allow).overlay(alignment: .bottom) { Divider().overlay(UP.hairline) }
                            }
                        }
                        .padding(.top, 10)
                    }
                    if b.major.count + b.fresh.count + b.unsigned.count > 0 { decideBlock(b).padding(.top, 34) }
                    if !b.decide.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            UpdateGroupHeader(title: L10n.t("要你决定", "Needs Your OK"), count: b.decide.count, note: UpdateCopy.decideNote)
                            LinePanel(rows: b.decide.map(\.0), reasons: Dictionary(b.decide.map { ($0.0.result.id, $0.1) }, uniquingKeysWith: { a, _ in a }),
                                      ask: ask, allow: allow)
                        }
                        .padding(.top, 34)
                    }
                    if !b.failed.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            UpdateGroupHeader(title: L10n.t("没装上", "Couldn’t Update"), count: b.failed.count, note: UpdateCopy.failedNote)
                            LinePanel(rows: b.failed.map(\.0), reasons: Dictionary(b.failed.map { ($0.0.result.id, $0.1) }, uniquingKeysWith: { a, _ in a }),
                                      ask: ask, allow: allow)
                        }
                        .padding(.top, 34)
                    }
                    AppStoreBlock(query: query).padding(.top, 34)
                    SiteBlock(query: query).padding(.top, 34)
                }
                if !recent.isEmpty || !recentRevokes.isEmpty || !recentStartup.isEmpty { recentBlock.padding(.top, 34) }
            }
            .padding(.horizontal, 36).padding(.top, 26).padding(.bottom, 36)
            .frame(maxWidth: 1100).frame(maxWidth: .infinity)
        }
        .alert(item: $confirm) { restoreAlert($0, model) }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("更新", "Updates")).font(UP.pageTitle)
            Text(subtitle).font(UP.small).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 和标签上的数字同一个口径
    var subtitle: String {
        let n = model.pendingCount
        let when = Fmt.checked(model.lastChecked, checking: model.checking)
        // 隔了几天回来：先说这几天攒了多少
        if n > 0, Visit.returning, let d = Visit.awayDays {
            return [L10n.t("离上次打开 \(d) 天，攒了 \(n) 个更新", "\(d) days since you last opened Freshen: \(n) updates waiting"), when].compactMap { $0 }.joined(separator: " · ")
        }
        return [n > 0 ? L10n.t("\(n) 个 App 有新版本", "\(n) apps have updates") : nil, when].compactMap { $0 }.joined(separator: " · ")
    }

    /// 顶上那张卡：能直接装的一共几个、一排图标、全部更新；3 个以内直接把那几行放进卡里
    func hero(_ b: UpdateBuckets) -> some View {
        let few = b.ready.count <= 3
        let shown = Array(b.ready.prefix(16))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("\(b.ready.count) 个 App 可以直接更新", "\(b.ready.count) apps are ready to update"))
                        .font(.system(size: 22, weight: .semibold))
                    Text(UpdateCopy.readyNote).font(UP.small).foregroundStyle(.secondary)
                    if !few {
                        HStack(spacing: -7) {
                            ForEach(shown, id: \.result.id) { u in
                                AppIcon(path: u.result.app.path, size: 34).shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
                            }
                            if b.ready.count > shown.count {
                                Text("+\(b.ready.count - shown.count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                                    .padding(.leading, 14).monospacedDigit().fixedSize()
                            }
                        }
                        .padding(.top, 4)
                        .onTapGesture { showReady.toggle() }
                    }
                }
                Spacer(minLength: 16)
                VStack(alignment: .trailing, spacing: 10) {
                    if b.ready.count > 1 || model.batch != nil { UpdateAllControl() }
                    if !few {
                        Button(showReady ? L10n.t("收起清单", "Hide List") : L10n.t("看看是哪些", "Show Them")) { showReady.toggle() }
                            .buttonStyle(UPLink()).font(UP.small)
                    }
                }
            }
            if few {
                VStack(spacing: 0) {
                    ForEach(Array(b.ready.enumerated()), id: \.element.result.id) { i, u in
                        if i > 0 { Divider().overlay(UP.hairline).padding(.leading, 60) }
                        UpdateLine(u: u, ask: ask, allow: allow)
                    }
                }
                .background(UP.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 16)
            }
        }
        .padding(24)
        .background(UP.accentSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 要你看一眼：大版本、刚发布，各一小块两列
    func decideBlock(_ b: UpdateBuckets) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            UpdateGroupHeader(title: L10n.t("你点了才装", "Only When You Say So"), count: b.major.count + b.fresh.count + b.unsigned.count,
                              note: L10n.t("这些不会自动装。想要就一次装完，不合适的能退回。", "These never install on their own. Update them all in one go, and go back on any you don’t like."))
            if !b.major.isEmpty { subgroup(L10n.t("大版本", "Major versions"), UpdateCopy.majorNote, b.major) }
            if !b.fresh.isEmpty { subgroup(L10n.t("刚发布", "Just released"), UpdateCopy.freshNote, b.fresh) }
            if !b.unsigned.isEmpty { subgroup(L10n.t("没有开发者签名", "No developer signature"), UpdateCopy.unsignedNote, b.unsigned) }
        }
    }

    func subgroup(_ title: String, _ note: String, _ rows: [Update]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(UP.section)
                Text(note).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                if rows.count > 1 {
                    PillButton(title: L10n.t("更新这 \(rows.count) 个", "Update These \(rows.count)")) { if rows[0].verdict.kind == .major { askAll(rows) } else { Task { await model.installPicked(rows) } } }
                        .disabled(model.installingAll)
                }
            }
            TwoColumnPanel(items: rows, id: \.result.id) { UpdateLine(u: $0, ask: ask, allow: allow) }
        }
    }

    var waiting: [CheckResult] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.waitingForQuit.filter { q.isEmpty || model.displayName($0.app).lowercased().contains(q) }
    }

    /// 已经下载好、等 App 退出的：放最上面，一键全部退出
    var waitingBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            UpdateGroupHeader(title: L10n.t("等你退出", "Waiting for You to Quit"), count: waiting.count,
                              note: L10n.t("新版本已下载并核对，退出后换上", "Downloaded and checked; replaced after you quit")) {
                if waiting.count > 1 {
                    PillButton(title: L10n.t("全部退出并更新", "Quit All & Update")) { model.ui(.quit_and_install); model.quitPendingAndInstall() }
                }
            }
            Panel {
                ForEach(Array(waiting.enumerated()), id: \.element.id) { i, r in
                    if i > 0 { RowDivider(inset: 60) }
                    HStack(spacing: 12) {
                        AppIcon(path: r.app.path, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(r.app.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                                if let l = model.location(r.app) { Text(l).font(UP.tiny).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle) }
                            }
                            Text(L10n.t("正在运行", "Running")).font(UP.small).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        PillButton(title: L10n.t("退出并更新", "Quit & Update")) { model.ui(.quit_and_install); model.quitAndInstall(r) }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
            }
        }
    }

    /// 最近 3 天装过、卸过的（第十四轮：记录不占标签，最近的放在这里，这一页就不会空着）
    var recent: [Record] {
        let since = Date().addingTimeInterval(-3 * 86400)
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.records
            .filter { $0.date >= since && $0.outcome == .installed && $0.kind != .rollback && (q.isEmpty || $0.appName.lowercased().contains(q)) }
            .sorted { $0.date > $1.date }
            .prefix(12).map { $0 }
    }

    /// 最近 3 天收回过的权限：和装过、卸过的排在一起。收回没有还原，给一条去系统设置重新打开的路
    var recentRevokes: [RevokeEntry] {
        let since = Date().addingTimeInterval(-3 * 86400)
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.revokes.filter { $0.date >= since && (q.isEmpty || $0.appName.lowercased().contains(q)) }.prefix(8).map { $0 }
    }

    var recentStartup: [StartupEntry] {
        let since = Date().addingTimeInterval(-3 * 86400)
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.startupLog.filter { $0.date >= since && (q.isEmpty || $0.appName.lowercased().contains(q)) }.prefix(8).map { $0 }
    }

    /// 装过、卸过的和收回过的按时间排成一列，新的在前
    var recentItems: [LogItem] {
        (recent.map(LogItem.record) + recentRevokes.map(LogItem.revoke) + recentStartup.map(LogItem.startup)).sorted { $0.date > $1.date }
    }

    var recentBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            UpdateGroupHeader(title: L10n.t("最近 3 天", "Last 3 Days"),
                              note: L10n.t("装过、卸过的都在这里，3 天内可以还原", "Anything from the last 3 days can be restored")) {
                Button(L10n.t("全部记录", "All History")) { go(.history) }.buttonStyle(UPLink()).font(UP.small)
            }
            LazyVGrid(columns: TwoColumnPanel<Update, EmptyView>.cols, alignment: .leading, spacing: 0) {
                ForEach(recentItems) { item in
                    switch item {
                    case .record(let r): RecentRow(r: r) { confirm = $0 }
                    case .revoke(let e): RevokeRow(e: e)
                    case .startup(let e): StartupRow(e: e)
                    }
                }
            }
        }
    }
}

/// 记录里的一行：一次安装 / 卸载 / 还原，或者一次收回权限。两种存在两个文件里（原因见 RevokeEntry），显示时按时间混排
enum LogItem: Identifiable {
    case record(Record), revoke(RevokeEntry), startup(StartupEntry)
    var id: UUID { switch self { case .record(let r): return r.id; case .revoke(let e): return e.id; case .startup(let e): return e.id } }
    var date: Date { switch self { case .record(let r): return r.date; case .revoke(let e): return e.date; case .startup(let e): return e.date } }
}

/// 「更新」页底部最近 3 天的一行：图标、名字、版本、哪天谁做的，右边「还原」或「撤销」
struct RecentRow: View {
    let r: Record
    let ask: (Record) -> Void
    var when: String {
        let cal = Calendar.current
        let day = cal.isDateInToday(r.date) ? L10n.t("今天", "Today") : cal.isDateInYesterday(r.date) ? L10n.t("昨天", "Yesterday") : Fmt.day(r.date)
        return "\(day) \(Fmt.time(r.date)) · \(who(r.initiator))"
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                AppIcon(path: iconPath(r), size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.appName).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(recordVersions(r)).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                    Text(when).font(UP.tiny).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer(minLength: 12)
                if r.canRollBack {
                    PillButton(title: r.kind == .uninstall ? L10n.t("撤销", "Undo") : L10n.t("还原", "Restore")) { ask(r) }
                } else if r.rolledBackAt != nil {
                    Text(L10n.t("已还原", "Restored")).font(UP.tiny).foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 10)
            Divider().overlay(UP.hairline).padding(.leading, 54)
        }
    }
}

/// 最近 3 天里的一次收回：图标、名字、收回了哪几项、哪天，右边去系统设置（要重新打开只能在那里开）
struct RevokeRow: View {
    @EnvironmentObject var model: Model
    let e: RevokeEntry
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                AppIcon(path: e.path, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.appName).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(revokeSummary(e)).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                    Text(revokeWhen(e)).font(UP.tiny).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer(minLength: 12)
                RevokeSettingsLink(e: e)
            }
            .padding(.vertical, 10)
            Divider().overlay(UP.hairline).padding(.leading, 54)
        }
    }
}

struct RevokeSettingsLink: View {
    @EnvironmentObject var model: Model
    let e: RevokeEntry
    var body: some View {
        if !e.caps.isEmpty {
            Button(L10n.t("重新允许", "Allow Again")) { model.ui(.permission_open_settings); SystemGuide.shared.start(.allow(e, model: model)) }
                .buttonStyle(UPLink()).font(UP.small)
                .help(L10n.t("要重新打开这项权限，在系统设置里把它的开关打开", "To turn this permission back on, switch it on in System Settings"))
        }
    }
}

func revokeSummary(_ e: RevokeEntry) -> String {
    L10n.t("收回了权限：\(e.caps.map(\.title).joined(separator: "、"))", "Took back: \(e.caps.map(\.title).joined(separator: ", "))")
}

func revokeWhen(_ e: RevokeEntry) -> String { logWhen(e.date) }

func logWhen(_ date: Date) -> String {
    let cal = Calendar.current
    let day = cal.isDateInToday(date) ? L10n.t("今天", "Today") : cal.isDateInYesterday(date) ? L10n.t("昨天", "Yesterday") : Fmt.day(date)
    return "\(day) \(Fmt.time(date)) · \(L10n.t("你", "You"))"
}
