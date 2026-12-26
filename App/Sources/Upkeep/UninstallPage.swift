import SwiftUI
import AppKit
import UpkeepCore

// 卸载页（12-08 作者「关于 App 卸载的模块功能也更明显一些」）：
// 原来卸载只藏在「我的 App」的右键、简介浮窗和页头「批量卸载」里，想删东西的人找不到。
// 想卸载的人心里问的是「哪些我早就不用了、删了能腾出多少地方」，所以这页直接回答这两件事：
// 很久没打开的排在前面、按占用从大到小，每行写清多大、多久没打开；勾几个一起卸，底部写一共能腾出多少。
// 卸载流程（确认框、先进备份、3 天可撤销）和「我的 App」里的完全一样。

struct UninstallPage: View {
    @EnvironmentObject var model: Model
    let query: String
    @State private var picked = Set<String>()
    @State private var order: Order = .suggested

    enum Order: Hashable { case suggested, size, lastUsed, name }

    /// 能卸的：系统自带和常新自己不算
    var candidates: [CheckResult] {
        model.libraryApps.filter { Installer.canUninstall($0.app) }
    }
    func shown(_ candidates: [CheckResult]) -> [CheckResult] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? candidates : candidates.filter { $0.app.matches(query) || model.displayName($0.app).lowercased().contains(q) }
    }

    func fp(_ r: CheckResult) -> AppFootprint? { model.footprints[r.app.path] }
    func bytes(_ r: CheckResult) -> Int64 { fp(r)?.bytes ?? 0 }
    func idle(_ r: CheckResult) -> Bool { (fp(r)?.idleDays() ?? 0) >= AppFootprint.idleThreshold }

    struct Group: Identifiable { let id: String; let title: String?; let items: [CheckResult] }

    /// shown 已经按名字排好（libraryApps 的顺序）。大小还没算出来时都是 0，稳定排序下就是按名字，不用再比名字
    func groups(_ shown: [CheckResult]) -> [Group] {
        let size = Dictionary(shown.map { ($0.id, bytes($0)) }, uniquingKeysWith: { a, _ in a })
        let rank = Dictionary(shown.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let bySize: (CheckResult, CheckResult) -> Bool = { a, b in
            let x = size[a.id] ?? 0, y = size[b.id] ?? 0
            return x == y ? (rank[a.id] ?? 0) < (rank[b.id] ?? 0) : x > y
        }
        switch order {
        case .suggested:
            let old = shown.filter(idle).sorted(by: bySize)
            let rest = shown.filter { !idle($0) }.sorted(by: bySize)
            return [Group(id: "idle", title: L10n.t("3 个月以上没打开", "Not Opened in 3+ Months"), items: old),
                    Group(id: "rest", title: old.isEmpty ? nil : L10n.t("最近用过的", "Used Recently"), items: rest)]
        case .size: return [Group(id: "all", title: nil, items: shown.sorted(by: bySize))]
        case .lastUsed:
            return [Group(id: "all", title: nil, items: shown.sorted {
                switch (fp($0)?.lastUsed, fp($1)?.lastUsed) {
                case let (a?, b?): return a < b
                case (nil, _?): return false
                case (_?, nil): return true
                default: return bytes($0) > bytes($1)
                }
            })]
        case .name: return [Group(id: "all", title: nil, items: shown)]
        }
    }

    func summary(_ all: [CheckResult]) -> String {
        let total = all.reduce(Int64(0)) { $0 + bytes($1) }
        let old = all.filter(idle)
        let oldBytes = old.reduce(Int64(0)) { $0 + bytes($1) }
        if model.footprints.isEmpty { return L10n.t("\(all.count) 个 App 能卸载，正在算各占多大…", "\(all.count) apps can be uninstalled. Measuring sizes…") }
        if old.isEmpty { return L10n.t("\(all.count) 个 App 能卸载，一共占 \(Fmt.bytes(total))。", "\(all.count) apps can be uninstalled, taking \(Fmt.bytes(total)).") }
        return L10n.t("\(all.count) 个 App 能卸载，一共占 \(Fmt.bytes(total))；其中 \(old.count) 个 3 个月以上没打开，占 \(Fmt.bytes(oldBytes))。",
                      "\(all.count) apps can be uninstalled, taking \(Fmt.bytes(total)). \(old.count) of them haven’t been opened in 3+ months (\(Fmt.bytes(oldBytes))).")
    }

    var body: some View {
        // 一次重画各算一遍（原来候选清单在一次重画里要排 5 遍）
        let candidates = self.candidates
        let shown = shown(candidates)
        let groups = groups(shown)
        // 几百行只建看得见的那一屏（原来一进这页就把每一行都建出来）
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L10n.t("卸载 App", "Uninstall")).font(UP.pageTitle)
                    Spacer(minLength: 16)
                    Picker("", selection: $order) {
                        Text(L10n.t("建议先看", "Suggested")).tag(Order.suggested)
                        Text(L10n.t("占用大小", "Size")).tag(Order.size)
                        Text(L10n.t("上次打开", "Last Opened")).tag(Order.lastUsed)
                        Text(L10n.t("名字", "Name")).tag(Order.name)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Text(summary(candidates)).font(UP.small).foregroundStyle(.secondary).padding(.top, 4)
                Text(L10n.t("App 连同它的设置、缓存一起移走，先放进常新的备份，3 天内能在右上角的「记录」里撤销。文稿和你自己的文件不动。",
                            "Apps go with their settings and caches into Freshen’s backup first; undo in History within 3 days. Your documents are not touched."))
                    .font(UP.small).foregroundStyle(.secondary).padding(.top, 2)

                if shown.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").font(.system(size: 20)).foregroundStyle(.secondary)
                        Text(query.isEmpty ? L10n.t("没有能卸载的 App", "No apps to uninstall") : L10n.t("这台 Mac 上没有「\(query)」", "Nothing on this Mac matches “\(query)”")).font(UP.body)
                    }
                    .padding(.top, 30)
                }
                ForEach(groups) { g in
                    if !g.items.isEmpty {
                        if let t = g.title {
                            HStack(alignment: .firstTextBaseline) {
                                Text(t).font(.system(size: 15, weight: .semibold))
                                Text(L10n.t("\(g.items.count) 个 · \(Fmt.bytes(g.items.reduce(Int64(0)) { $0 + bytes($1) }))", "\(g.items.count) · \(Fmt.bytes(g.items.reduce(Int64(0)) { $0 + bytes($1) }))"))
                                    .font(UP.small).foregroundStyle(.secondary).monospacedDigit()
                                Spacer()
                                let ids = Set(g.items.map(\.id))
                                Button(ids.isSubset(of: picked) ? L10n.t("这组不选", "Deselect Group") : L10n.t("这组全选", "Select Group")) {
                                    if ids.isSubset(of: picked) { picked.subtract(ids) } else { picked.formUnion(ids) }
                                }
                                .buttonStyle(UPLink()).font(UP.small)
                            }
                            .padding(.top, 26).padding(.bottom, 4)
                        } else {
                            Color.clear.frame(height: 14)
                        }
                        ForEach(Array(g.items.enumerated()), id: \.element.id) { i, r in row(r, first: i == 0) }
                    }
                }
            }
            .padding(.horizontal, 36).padding(.top, 26).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar(candidates) }
        .sheet(item: $model.uninstallBatch) { b in
            BatchUninstallSheet(batch: b, onDone: { gone in picked.subtract(gone) }).environmentObject(model)
        }
        .task { model.measureFootprints() }
        .onChange(of: model.results.count) { _, _ in
            let alive = Set(model.results.map(\.id)); picked.formIntersection(alive)
            model.measureFootprints()
        }
    }

    func row(_ r: CheckResult, first: Bool) -> some View {
        let on = picked.contains(r.id)
        return VStack(spacing: 0) {
            if !first { Divider().overlay(UP.hairline).padding(.leading, 82) }
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(on ? UP.danger : Color.secondary.opacity(0.6))
                    .frame(width: 22)
                AppIcon(path: r.app.path, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.displayName(r.app)).font(UP.rowTitle).lineLimit(1)
                    Text(detail(r)).font(UP.small).foregroundStyle(idle(r) ? UP.warning : .secondary).lineLimit(1).monospacedDigit()
                }
                Spacer(minLength: 16)
                Button(L10n.t("卸载…", "Uninstall…")) { model.askUninstall(r) }
                    .buttonStyle(PillStyle())
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture { if on { picked.remove(r.id) } else { picked.insert(r.id) } }
            .contextMenu {
                Button(L10n.t("在访达中显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([r.app.url]) }
                Button(L10n.t("卸载…", "Uninstall…")) { model.askUninstall(r) }
            }
        }
    }

    func detail(_ r: CheckResult) -> String {
        guard let f = fp(r) else { return L10n.t("正在算大小…", "Measuring…") }
        return Fmt.bytes(f.bytes) + " · " + Self.lastUsedText(f.idleDays())
    }

    static func lastUsedText(_ days: Int?) -> String {
        guard let d = days else { return L10n.t("没有打开记录", "No record of opening") }
        switch d {
        case 0: return L10n.t("今天打开过", "Opened today")
        case 1: return L10n.t("昨天打开过", "Opened yesterday")
        case 2..<30: return L10n.t("\(d) 天前打开过", "Opened \(d) days ago")
        // 1 个月、1 年各自单独一句：德语、西语、法语的单复数不一样，套同一个模板会写出「1 Monaten」
        case 30..<60: return L10n.t("1 个月没打开", "Not opened in 1 mo")
        case 60..<365: return L10n.t("\(d / 30) 个月没打开", "Not opened in \(d / 30) mo")
        case 365..<730: return L10n.t("1 年多没打开", "Not opened in over 1 yr")
        default: return L10n.t("\(d / 365) 年多没打开", "Not opened in over \(d / 365) yr")
        }
    }

    /// 窄栏里整句放不下时的短写，只留时长（只给 30 天以上没打开的用）
    static func idleShortText(_ d: Int) -> String {
        switch d {
        case ..<60: return L10n.t("1 个月", "1 mo")
        case 60..<365: return L10n.t("\(d / 30) 个月", "\(d / 30) mo")
        case 365..<730: return L10n.t("1 年多", "over 1 yr")
        default: return L10n.t("\(d / 365) 年多", "over \(d / 365) yr")
        }
    }

    func bar(_ candidates: [CheckResult]) -> some View {
        let sel = candidates.filter { picked.contains($0.id) }
        let selBytes = sel.reduce(Int64(0)) { $0 + bytes($1) }
        return HStack(spacing: 14) {
            if let u = model.uninstalling {
                ProgressView(value: Double(u.done), total: Double(max(u.total, 1))).frame(width: 140)
                Text(L10n.t("正在卸载 \(u.done) / \(u.total)", "Uninstalling \(u.done) / \(u.total)")).font(UP.small).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
            } else {
                Text(sel.isEmpty ? L10n.t("点一行勾选，可以一次卸好几个", "Click rows to select several")
                                 : L10n.t("已选 \(sel.count) 个，能腾出 \(Fmt.bytes(selBytes)) 以上", "\(sel.count) selected, frees \(Fmt.bytes(selBytes))+"))
                    .font(UP.small).foregroundStyle(sel.isEmpty ? .secondary : .primary).monospacedDigit()
                if !sel.isEmpty {
                    Button(L10n.t("全不选", "Deselect All")) { picked = [] }.buttonStyle(UPLink()).font(UP.small)
                }
                Spacer()
                Button(sel.isEmpty ? L10n.t("卸载…", "Uninstall…") : L10n.t("卸载 \(sel.count) 个…", "Uninstall \(sel.count)…")) {
                    model.askUninstall(sel)
                }
                .buttonStyle(.borderedProminent).tint(UP.danger)
                .disabled(sel.isEmpty)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
