import SwiftUI
import AppKit
import UpkeepCore

// 记录页回答时刻 6「出了问题」：昨天更新完 X 就不对了 → 找到那一条 → 看清来历 → 还原。
// 按天分组、可搜索；点一条在原地展开来历；还原前说清会发生什么。

struct HistoryPage: View {
    @EnvironmentObject var model: Model
    @State private var query = ""
    // 出图用 UPKEEP_SNAPSHOT_FILTER=restorable 预设筛选（官网图不放失败记录）
    @State private var filter: Filter = ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_FILTER"].flatMap(Filter.init(rawValue:)) ?? .all
    @State private var confirm: Record?
    @State private var searched = false

    enum Filter: String, CaseIterable, Identifiable {
        case all, restorable, failed, ai
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return L10n.t("全部", "All")
            case .restorable: return L10n.t("可还原", "Restorable")
            case .failed: return L10n.t("没装上", "Not Installed")
            case .ai: return L10n.t("AI 做的", "By AI")
            }
        }
    }

    var rows: [Record] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.records.filter { r in
            switch filter {
            case .all: break
            case .restorable: if !r.canRollBack { return false }
            case .failed: if r.outcome != .failed { return false }
            case .ai: if !r.initiator.isAI { return false }
            }
            return q.isEmpty || r.appName.lowercased().contains(q) || r.bundleID.lowercased().contains(q)
                || r.toVersion.lowercased().contains(q) || r.initiator.name.lowercased().contains(q)
        }
    }

    /// 收回过的权限：只在「全部」里列（它没有还原、没有失败、也不是 AI 做的）
    var taken: [RevokeEntry] {
        guard filter == .all else { return [] }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.revokes.filter { q.isEmpty || $0.appName.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
    }

    var started: [StartupEntry] {
        guard filter == .all else { return [] }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.startupLog.filter { q.isEmpty || $0.appName.lowercased().contains(q) }
    }

    /// 每天一组，组里安装记录和收回记录按时间混排，新的在前
    var days: [(Date, [LogItem])] {
        let cal = Calendar.current
        let all = rows.prefix(500).map(LogItem.record) + taken.prefix(500).map(LogItem.revoke) + started.prefix(500).map(LogItem.startup)
        let g = Dictionary(grouping: all) { cal.startOfDay(for: $0.date) }
        return g.keys.sorted(by: >).map { ($0, (g[$0] ?? []).sorted { $0.date > $1.date }) }
    }

    var restorable: Int { model.records.filter(\.canRollBack).count }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {   // 一天一组，只建看得见的那几天
                header
                if model.records.isEmpty && model.revokes.isEmpty && model.startupLog.isEmpty {
                    empty(L10n.t("还没有记录。之后每次更新和还原都记在这里：谁做的、从哪下载、核对结果；更新后 3 天内可以还原。", "Nothing yet. Every update and rollback is recorded here: who did it, where it came from, what was checked. Updates can be restored for 3 days."))
                } else if rows.isEmpty && taken.isEmpty && started.isEmpty {
                    empty(L10n.t("没有符合的记录。", "No matching records."))
                }
                ForEach(days, id: \.0) { day, list in
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: dayTitle(day), count: list.count)
                        Panel {
                            ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                                if i > 0 { RowDivider(inset: 50) }
                                switch item {
                                case .record(let r):
                                    HistoryRow(r: r, expanded: model.expandedRecord == r.id, askRestore: { confirm = r })
                                case .revoke(let e):
                                    HStack(spacing: 12) {
                                        AppIcon(path: e.path, size: 26)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(e.appName).font(UP.body).lineLimit(1)
                                            Text(revokeSummary(e) + " · " + revokeWhen(e)).font(UP.tiny).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer(minLength: 12)
                                        RevokeSettingsLink(e: e)
                                    }
                                    .padding(.horizontal, 12).frame(height: 50)
                                case .startup(let e):
                                    HStack(spacing: 12) {
                                        StartupIcon(path: e.path, size: 26)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(e.appName).font(UP.body).lineLimit(1)
                                            Text(startupSummary(e) + " · " + logWhen(e.date)).font(UP.tiny).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer(minLength: 12)
                                        StartupUndoLink(e: e)
                                    }
                                    .padding(.horizontal, 12).frame(height: 50)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 36).padding(.top, 26).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .alert(item: $confirm) { restoreAlert($0, model) }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("记录", "History")).font(UP.pageTitle)
                Text(subtitle).font(UP.small).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L10n.t("搜 App 名称或版本", "Search app or version"), text: $query)
                        .textFieldStyle(.plain)
                        .onChange(of: query) { _, q in
                            if !q.isEmpty && !searched { searched = true; model.ui(.search_history) }
                        }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain)
                    }
                }
                .font(UP.body)
                .padding(.horizontal, 10).frame(height: 28)
                .background(UP.panel, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(UP.hairline))
                .frame(maxWidth: 280)
                Picker("", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
            }
        }
    }

    var subtitle: String {
        if model.records.isEmpty { return L10n.t("更新和还原都会记在这里。", "Updates and rollbacks appear here.") }
        if restorable == 0 { return L10n.t("现在没有可还原的更新或卸载。", "Nothing to restore right now.") }
        return L10n.t("有 \(restorable) 次更新或卸载可以撤回。哪个不对劲，点开它看来历，或直接还原。", "\(restorable) updates or uninstalls can be undone.")
    }

    func empty(_ s: String) -> some View {
        Text(s).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(UP.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    func dayTitle(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return L10n.t("今天", "Today") }
        if cal.isDateInYesterday(d) { return L10n.t("昨天", "Yesterday") }
        let f = DateFormatter(); f.dateFormat = L10n.t("M 月 d 日 EEEE", "EEEE, MMM d")
        f.locale = L10n.locale
        return f.string(from: d)
    }
}

/// 记录的一行：点开在原地展开来历。
struct HistoryRow: View {
    @EnvironmentObject var model: Model
    let r: Record
    let expanded: Bool
    let askRestore: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                AppIcon(path: iconPath(r), size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(r.appName).font(UP.body).lineLimit(1)
                        Text(versions).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(meta).font(UP.tiny).foregroundStyle(r.outcome == .failed ? UP.attention : Color.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                if r.canRollBack {
                    Button(r.kind == .uninstall ? L10n.t("撤销", "Undo") : L10n.t("还原", "Restore")) { askRestore() }
                        .controlSize(.small)
                        .opacity(hover || expanded ? 1 : 0.0001)
                } else if r.rolledBackAt != nil {
                    Text(L10n.t("已还原", "Restored")).font(UP.tiny).foregroundStyle(.tertiary)
                }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .padding(.horizontal, 12).frame(height: 50)
            .background(hover && !expanded ? Color.primary.opacity(0.04) : .clear)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.15)) { model.expandedRecord = expanded ? nil : r.id }
                if !expanded { model.ui(.open_detail) }
            }
            .onHover { hover = $0 }
            .contextMenu {
                if r.canRollBack { Button(restoreLabel(r)) { askRestore() } }
                if FileManager.default.fileExists(atPath: r.path) { Button(L10n.t("在访达中显示", "Show in Finder")) { model.reveal(r.path) } }
            }
            if expanded { RecordDetail(r: r, askRestore: askRestore).padding(.leading, 50).padding(.trailing, 14).padding(.bottom, 14) }
        }
    }

    var versions: String { recordVersions(r) }
    var meta: String { recordMeta(r) }
}

/// 还原 / 撤销卸载的确认框（「记录」页和「更新」页底部共用）
@MainActor
func restoreAlert(_ r: Record, _ model: Model) -> Alert {
    if r.leftover == true {
        return Alert(title: Text(L10n.t("把 \(r.appName) 留下的文件放回去？", "Put back the files left by \(r.appName)?")),
              primaryButton: .default(Text(L10n.t("放回", "Put Back"))) { Task { await model.rollback(r) } },
              secondaryButton: .cancel(Text(L10n.t("取消", "Cancel"))))
    }
    if r.kind == .uninstall {
        return Alert(title: Text(L10n.t("撤销卸载 \(r.appName)？", "Undo uninstalling \(r.appName)?")),
              message: Text(L10n.t("App 和它的设置、缓存放回原处，和卸载前一样。", "The app and its settings go back where they were.")),
              primaryButton: .default(Text(L10n.t("撤销卸载", "Undo Uninstall"))) { Task { await model.rollback(r) } },
              secondaryButton: .cancel(Text(L10n.t("取消", "Cancel"))))
    }
    return Alert(title: Text(L10n.t("把 \(r.appName) 还原到 \(r.fromVersion)？", "Restore \(r.appName) to \(r.fromVersion)?")),
          message: Text(restoreFacts(r)),
          primaryButton: .default(Text(L10n.t("还原到 \(r.fromVersion)", "Restore \(r.fromVersion)"))) { Task { await model.rollback(r) } },
          secondaryButton: .cancel(Text(L10n.t("取消", "Cancel"))))
}

func restoreFacts(_ r: Record) -> String {
    var l: [String] = []
    if Installer.isRunning(r.bundleID) { l.append(L10n.t("\(r.appName) 会先退出。", "\(r.appName) will quit first.")) }
    l.append(L10n.t("换回 \(r.fromVersion)，", "Version \(r.fromVersion) comes back, ")
             + (r.dataSnapshotBytes != nil
                ? L10n.t("设置和数据回到 \(Fmt.dateTime(r.date)) 更新前的样子；之后的改动会丢失。", "with settings and data as they were before the update on \(Fmt.dateTime(r.date)). Later changes are lost.")
                : L10n.t("设置和数据不动。", "settings and data are left as they are.")))
    l.append(L10n.t("\(r.toVersion) 记为跳过，不再列出；出了更新的版本会照常提醒。", "\(r.toVersion) is skipped; newer versions will still show."))
    return l.joined(separator: "\n")
}

func recordVersions(_ r: Record) -> String {
    switch r.kind {
    case .rollback where r.leftover == true: return L10n.t("留下的文件放回原处", "Leftover files put back")
    case .rollback where r.fromVersion == "—": return L10n.t("撤销卸载", "Uninstall undone")
    case .rollback: return L10n.t("还原 \(r.fromVersion) → \(r.toVersion)", "Restored \(r.fromVersion) → \(r.toVersion)")
    case .install: return L10n.t("新装 \(r.toVersion)", "Installed \(r.toVersion)")
    case .uninstall where r.leftover == true: return L10n.t("清掉它留下的文件", "Leftover files removed")
    case .uninstall: return L10n.t("卸载 \(r.toVersion)", "Uninstalled \(r.toVersion)")
    case .update: return "\(r.fromVersion) → \(r.toVersion)"
    }
}

func recordMeta(_ r: Record) -> String {
    var p = [Fmt.time(r.date), who(r.initiator)]
    switch r.outcome {
    case .installed:
        if r.kind == .uninstall { p.append(r.rolledBackAt == nil ? L10n.t("已移进备份", "Moved to backup") : L10n.t("已撤销", "Undone")) }
        else if r.kind != .rollback { p.append(L10n.t("已核对并安装", "Checked and installed")) }
    case .waitingForQuit: p.append(L10n.t("已核对，等你退出后换上", "Checked; replaced when you quit"))
    case .failed: p.append(L10n.t("没装上：", "Not installed: ") + (r.error ?? "—"))
    case .openedAppStore: p.append(L10n.t("交给 App Store", "Handed to App Store"))
    case .handedToInstaller: p.append(L10n.t("交给系统安装器", "Handed to Installer"))
    }
    return p.joined(separator: " · ")
}

func restoreLabel(_ r: Record) -> String {
    r.leftover == true ? L10n.t("放回…", "Put Back…") : r.kind == .uninstall ? L10n.t("撤销卸载…", "Undo Uninstall…") : L10n.t("还原到 \(r.fromVersion)…", "Restore \(r.fromVersion)…")
}

/// 卸载后原处没有 App 了：图标从备份里的那份取
func iconPath(_ r: Record) -> String {
    if r.kind == .uninstall, !FileManager.default.fileExists(atPath: r.path), let b = r.backupPath {
        let inBox = (b as NSString).appendingPathComponent((r.path as NSString).lastPathComponent)
        if FileManager.default.fileExists(atPath: inBox) { return inBox }
    }
    return r.path
}

/// 谁做的：用户读到的是「你 / 自动 / 命令行 / Claude Code」，不是内部的发起方枚举。
func who(_ i: Initiator) -> String {
    if i.isAI { return i.name }
    if i.via == "upk" { return L10n.t("命令行", "Command line") }
    if i.rule != nil { return L10n.t("自动", "Automatic") }
    return L10n.t("你", "You")
}

/// 一条记录的来历，展开在行下。
struct RecordDetail: View {
    @EnvironmentObject var model: Model
    let r: Record
    let askRestore: () -> Void

    func yesNo(_ b: Bool?, yes: String, no: String) -> String { b.map { $0 ? yes : no } ?? "—" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if r.outcome == .failed, let e = r.error {
                Text(e).font(UP.small).foregroundStyle(UP.attention).fixedSize(horizontal: false, vertical: true)
            }
            if let n = r.note, !n.isEmpty {
                Text(n).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                row(L10n.t("谁做的", "By"), who(r.initiator) + (r.initiator.isAI ? L10n.t("（通过 \(r.initiator.via ?? "MCP")）", " (via \(r.initiator.via ?? "MCP"))") : ""))
                if let rule = r.initiator.rule, !rule.isEmpty { row(L10n.t("依据", "Rule"), rule) }
                row(L10n.t("时间", "Time"), Fmt.dateTime(r.date))
                if r.kind != .rollback && r.kind != .uninstall && r.outcome != .openedAppStore {
                    row(L10n.t("下载自", "From"), r.downloadHost ?? "—")
                    row(L10n.t("开发者", "Developer"), [r.teamName, r.teamID.map { "（\($0)）" }].compactMap { $0 }.joined().ifEmpty("—"))
                    if r.kind == .update {
                        row(L10n.t("和旧版同一开发者", "Same developer"), yesNo(r.sameTeam, yes: L10n.t("是", "Yes"), no: L10n.t("否", "No")),
                            color: r.sameTeam == false ? UP.attention : .primary)
                    }
                    row(L10n.t("Apple 公证", "Notarized"), yesNo(r.notarized, yes: L10n.t("通过", "Passed"), no: L10n.t("未通过", "Failed")))
                    row(L10n.t("更新包签名", "Package"), r.packageCheck ?? "—")
                }
                if r.kind == .uninstall {
                    row(L10n.t("备份", "Backup"), uninstallBackup)
                } else if r.backupPath != nil {
                    row(L10n.t("旧版本", "Old version"), oldVersion)
                    row(L10n.t("数据备份", "Data backup"), r.dataSnapshotBytes.map(Fmt.bytes) ?? L10n.t("没有可备份的数据", "No data to back up"))
                }
            }
            HStack(spacing: 8) {
                if r.canRollBack { Button(restoreLabel(r)) { askRestore() } }
                if r.leftover == true, r.canRollBack, let b = r.backupPath { Button(L10n.t("打开备份", "Open Backup")) { model.reveal(b) } }
                if FileManager.default.fileExists(atPath: r.path) { Button(L10n.t("在访达中显示", "Show in Finder")) { model.reveal(r.path) } }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UP.window.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    var uninstallBackup: String {
        if r.rolledBackAt != nil { return L10n.t("已撤销，放回原处", "Undone") }
        if r.canRollBack { return L10n.t("App 和设置都在备份里，留到 \(r.keptUntil.map(Fmt.day) ?? "—")", "App and settings kept until \(r.keptUntil.map(Fmt.day) ?? "—")") }
        return L10n.t("过了保留期，已删除", "Removed after the keep period")
    }

    var oldVersion: String {
        if r.canRollBack { return L10n.t("\(r.fromVersion)，留到 \(r.keptUntil.map(Fmt.day) ?? "—")", "\(r.fromVersion), kept until \(r.keptUntil.map(Fmt.day) ?? "—")") }
        if r.rolledBackAt != nil { return L10n.t("已还原", "Restored") }
        return L10n.t("过了保留期，已删除", "Removed after the keep period")
    }

    func row(_ k: String, _ v: String, color: Color = .primary) -> some View {
        GridRow {
            Text(k).font(UP.small).foregroundStyle(.secondary).gridColumnAlignment(.leading)
            Text(v).font(UP.small).foregroundStyle(color).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
