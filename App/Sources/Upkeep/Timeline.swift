import SwiftUI
import AppKit
import UpkeepCore

// 「有新版本」时间线（2026-12-04 18:2x，作者「新版本按时间线是一个好的交互思路，用那个」）：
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

// 第十一轮起「需要确认」「没装上」「退出后更新」都并进这一页：等退出的在最上面，要你决定的一组，其余按发布时间。
struct TimelineView: View {
    @EnvironmentObject var model: Model
    let query: String
    let go: (HomePage) -> Void
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    @State private var confirm: Record?

    /// 这次打开以来装好的：不再列在时间线里，顶上一行带去「更新记录」（12-04 作者「更新后就不应该在有新版本那里了，转到更新记录里」）
    var justDone: Int { model.rowStates.values.filter { if case .done = $0 { return true }; return false }.count }

    var body: some View {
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
                } else if groups.isEmpty && waiting.isEmpty {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 26)).foregroundStyle(UP.accent)
                        Text(L10n.t("App 都是最新版本", "All apps are up to date")).font(UP.body)
                    }.padding(.top, 30)
                } else {
                    if !waiting.isEmpty { waitingBlock }
                    ForEach(groups, id: \.title) { g in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(g.title).font(.system(size: 20, weight: .bold))
                            if let n = g.note { Text(n).font(UP.small).foregroundStyle(.secondary) }
                        }
                        .padding(.top, 30).padding(.bottom, 4)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 36, alignment: .top)], alignment: .leading, spacing: 0) {
                            ForEach(g.items, id: \.id) { TimelineRow(item: $0, ask: ask, allow: allow) }
                        }
                    }
                    if !model.appStoreUpdates.isEmpty { appStoreLine.padding(.top, 26) }
                }
                if !recent.isEmpty { recentBlock }
            }
            .padding(.horizontal, 36).padding(.top, 26).padding(.bottom, 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .alert(item: $confirm) { restoreAlert($0, model) }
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

    var recentBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.t("最近 3 天", "Last 3 Days")).font(.system(size: 20, weight: .bold))
                Text(L10n.t("装过、卸过的都在这里，3 天内可以还原", "Anything from the last 3 days can be restored")).font(UP.small).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.t("全部记录", "All History")) { go(.history) }.buttonStyle(UPLink()).font(UP.small)
            }
            .padding(.top, 34).padding(.bottom, 4)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 36, alignment: .top)], alignment: .leading, spacing: 0) {
                ForEach(recent) { r in RecentRow(r: r) { confirm = $0 } }
            }
        }
    }

    var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("更新", "Updates")).font(UP.pageTitle)
                Text(subtitle).font(UP.small).foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            UpdateAllControl()
        }
    }

    var subtitle: String {
        let when = model.lastChecked.map { L10n.t("上次检查 \(Fmt.time($0))", "Checked \(Fmt.time($0))") }
        return [L10n.t("点一下就装，旧版本留 3 天可还原；大版本先问你", "Click to update; old versions are kept 3 days. Major versions ask first"), when].compactMap { $0 }.joined(separator: " · ")
    }

    var waiting: [CheckResult] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.waitingForQuit.filter { q.isEmpty || model.displayName($0.app).lowercased().contains(q) }
    }

    /// 已经下载好、等 App 退出的：放最上面，一键全部退出
    var waitingBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.t("等你退出", "Waiting for You to Quit")).font(.system(size: 20, weight: .bold))
                Text(L10n.t("新版本已下载并核对", "Downloaded and checked")).font(UP.small).foregroundStyle(.secondary)
                Spacer()
                if waiting.count > 1 {
                    PillButton(title: L10n.t("全部退出并更新", "Quit All & Update")) { model.ui(.quit_and_install); model.quitPendingAndInstall() }
                }
            }
            .padding(.top, 30).padding(.bottom, 4)
            ForEach(Array(waiting.enumerated()), id: \.element.id) { i, r in
                AppLine(path: r.app.path, name: model.displayName(r.app), detail: L10n.t("正在运行，退出后换上", "Running; replaced after you quit"), first: i == 0) {
                    PillButton(title: L10n.t("退出并更新", "Quit & Update")) { model.ui(.quit_and_install); model.quitAndInstall(r) }
                }
            }
        }
    }

    struct Item: Identifiable { let id: String; let u: Update }
    struct Group { let title: String; var note: String? = nil; let items: [Item] }

    func matches(_ u: Update) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty || model.displayName(u.result.app).lowercased().contains(q)
    }

    var groups: [Group] {
        // 装好的转去「更新记录」，等退出的在上面单列；正在装、没装上的留在原位
        let src = model.allUpdates.filter { u in
            switch model.rowStates[u.result.id] { case .waitingForQuit, .done: return false; default: return true }
        }
        let decide = src.filter { $0.verdict.kind != .safe && matches($0) }
        let sorted = src.filter { $0.verdict.kind == .safe && matches($0) }.sorted { ($0.info.releaseDate ?? .distantPast) > ($1.info.releaseDate ?? .distantPast) }
        let cal = Calendar.current, now = Date()
        func bucket(_ d: Date?) -> Int {
            guard let d else { return 5 }
            if cal.isDateInToday(d) { return 0 }
            if cal.isDateInYesterday(d) { return 1 }
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day ?? 99
            if days < 7 { return 2 }
            if days < 31 { return 3 }
            return 4
        }
        let titles = [L10n.t("今天", "Today"), L10n.t("昨天", "Yesterday"), L10n.t("这一周", "This Week"),
                      L10n.t("这个月", "This Month"), L10n.t("更早", "Earlier"), L10n.t("没写发布日期", "No Release Date")]
        var out: [[Item]] = Array(repeating: [], count: titles.count)
        for u in sorted { out[bucket(u.info.releaseDate)].append(Item(id: u.result.id, u: u)) }
        let dated = titles.indices.compactMap { out[$0].isEmpty ? nil : Group(title: titles[$0], items: out[$0]) }
        guard !decide.isEmpty else { return dated }
        let first = Group(title: L10n.t("要你决定", "Your Call"), note: L10n.t("大版本和刚发布的，不自动装", "Major versions and fresh releases aren’t installed automatically"),
                          items: decide.map { Item(id: $0.result.id, u: $0) })
        return [first] + dated
    }

    var appStoreLine: some View {
        HStack(spacing: 10) {
            Text(L10n.t("App Store 里还有 \(model.appStoreUpdates.count) 个更新", "\(model.appStoreUpdates.count) more updates in the App Store"))
                .font(UP.small).foregroundStyle(.secondary)
            Button(L10n.t("打开 App Store", "Open App Store")) {
                model.ui(.open_app_store)
                if let u = URL(string: "macappstore://showUpdatesPage") { NSWorkspace.shared.open(u) }
            }.buttonStyle(UPLink()).font(UP.small)
        }
    }
}

struct TimelineRow: View {
    @EnvironmentObject var model: Model
    @ObservedObject var notes = NotesStore.shared
    let item: TimelineView.Item
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    @State private var expanded = false
    @State private var hovering = false
    var u: Update { item.u }
    var state: TileState { model.tileState(u.result) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                AppIcon(path: u.result.app.path, size: 52)
                    .brightness(hovering && tappable ? -0.1 : 0)
                    .overlay { progressRing }
                    .onHover { hovering = $0 }
                    .onTapGesture { act() }
                    .help(tappable ? L10n.t("点一下更新到 \(u.info.version)", "Click to update to \(u.info.version)") : "")
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.displayName(u.result.app)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(meta).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 10)
                trailing
            }
            if let t = notes.text(u) {
                Text(t).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.82))
                    .lineLimit(expanded ? nil : 3).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                if !expanded && (t.count > 120 || t.filter({ $0 == "\n" }).count > 2) {
                    Button(L10n.t("更多", "More")) { expanded = true }.buttonStyle(UPLink()).font(UP.small).padding(.top, 2)
                }
            } else if let n = u.info.releaseNotesURL {
                Button(L10n.t("看更新说明", "Release Notes")) { model.ui(.open_release_notes); NSWorkspace.shared.open(n) }
                    .buttonStyle(UPLink()).font(UP.small).padding(.top, 8)
            }
            if let n = note {
                Text(n).font(UP.small).foregroundStyle(noteColor).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
        }
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) { Divider().overlay(UP.hairline) }
        .contextMenu { UpdateMenu(u: u) }
        .task { await notes.load(u) }
    }

    var meta: String {
        var p: [String] = []
        if let d = u.info.releaseDate { p.append(Fmt.day(d)) }
        p.append(Verdict.versions(u.result.app, u.info))
        return p.joined(separator: " · ")
    }

    var tappable: Bool {
        switch state { case .update: return !model.installingAll; case .confirm, .failed: return true; default: return false }
    }

    func act() {
        switch state {
        case .update: guard !model.installingAll else { return }; model.ui(.install_selected); Task { await model.install(u) }
        case .confirm: if u.verdict.kind == .major { ask(u) } else { Task { await model.install(u) } }
        case .failed: if model.isTeamChange(u) { allow(u) } else { Task { await model.install(u) } }
        default: break
        }
    }

    @ViewBuilder var trailing: some View {
        switch state {
        case .working(_, let s, let f):
            VStack(alignment: .trailing, spacing: 4) {
                Text(stageText(s)).font(UP.small).foregroundStyle(.secondary)
                ProgressView(value: s == .downloading ? f : nil).frame(width: 90).controlSize(.small)
            }
        case .done:
            Label(L10n.t("已更新", "Updated"), systemImage: "checkmark.circle.fill").font(UP.small).foregroundStyle(UP.accent)
        case .failed(_, let m):
            HStack(spacing: 6) {
                PillButton(title: model.isTeamChange(u) ? L10n.t("仍然更新…", "Update Anyway…") : L10n.t("再试一次", "Try Again")) { act() }
                AskAIButton(request: AIHelpRequest(result: u.result, info: u.info, error: m))
            }
        case .confirm:
            HStack(spacing: 6) {
                PillButton(title: u.verdict.kind == .major ? L10n.t("更新…", "Update…") : L10n.t("更新", "Update")) { act() }
                Menu(L10n.t("暂不", "Not Now")) { IgnoreItems(u: u) }.menuStyle(.borderlessButton).fixedSize().font(UP.small)
            }
        default:
            HStack(spacing: 4) {
                PillButton(title: L10n.t("更新", "Update")) { act() }.disabled(model.installingAll)
                MoreMenu { UpdateMenu(u: u) }
            }
        }
    }

    var note: String? {
        switch state {
        case .confirm:
            if u.verdict.kind == .major { return L10n.t("大版本，可能需要新的许可证，用法也可能有变化。", "Major version; may need a new license.") }
            return L10n.t("发布不到 3 天，想现在装就点更新。", "Released under 3 days ago; update now if you like.")
        case .failed(_, let m): return m
        case .update:
            if u.result.app.bundleID == Bundle.main.bundleIdentifier { return L10n.t("装好后常新会自己重新打开。", "Freshen reopens after updating.") }
            return Installer.isRunning(u.result.app.bundleID) ? L10n.t("正在运行，下载好后等你退出再换上。", "Running; replaced after you quit.") : nil
        default: return nil
        }
    }
    var noteColor: Color { if case .failed = state { return UP.danger }; if case .confirm = state { return UP.attention }; return .secondary }

    @ViewBuilder var progressRing: some View {
        if case .working(_, let s, let f) = state {
            ZStack {
                Circle().fill(.black.opacity(0.5)).frame(width: 32, height: 32)
                Circle().trim(from: 0, to: s == .downloading ? max(0.05, f) : 0.9)
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 24, height: 24)
            }
        }
    }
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
