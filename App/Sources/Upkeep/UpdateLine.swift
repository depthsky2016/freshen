import SwiftUI
import AppKit
import UpkeepCore

// 「更新」页第十七轮（12-07 作者 定 B「一键加例外」）用到的零件：怎么分堆、统一的一行、组头。
// 旧版乱在：三列卡片高度不一、同一句「大版本…」橙字每张卡重复、红橙绿三色字混排、没装上的和要确认的混在一起、
// 每张卡两三个字样不同的按钮、同名 App 把路径塞进名字里被截断。现在说明只在组头写一次，每行一个按钮加「⋯」。

/// 更新页要分的几堆：可以直接装 / 大版本 / 刚发布 / 卡在安全检查、要你决定 / 没装上（装好的、等退出的不在这里）
struct UpdateBuckets {
    var ready: [Update] = [], major: [Update] = [], fresh: [Update] = [], unsigned: [Update] = [], decide: [(Update, String)] = [], failed: [(Update, String)] = []
    var total: Int { ready.count + major.count + fresh.count + unsigned.count + decide.count + failed.count }
    var isEmpty: Bool { total == 0 }

    @MainActor init(_ m: Model, query: String) {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        for u in m.allUpdates where q.isEmpty || m.displayName(u.result.app).lowercased().contains(q) {
            switch m.rowStates[u.result.id] {
            case .waitingForQuit, .done: continue
            // 常新有意拦下的（安全检查）进「要你决定」，和遥测的 blocked 同口径；其余是真没装上
            case .failed(let msg): if m.stoppedBySafety(u) { decide.append((u, msg)) } else { failed.append((u, msg)) }
            default:
                switch u.verdict.kind {
                case .safe: ready.append(u)
                case .major: major.append(u)
                case .newRelease: fresh.append(u)
                case .unsigned: unsigned.append(u)
                }
            }
        }
        ready.sort { ($0.info.releaseDate ?? .distantPast) > ($1.info.releaseDate ?? .distantPast) }
        let byName: (Update, Update) -> Bool = { $0.result.app.title.localizedStandardCompare($1.result.app.title) == .orderedAscending }
        major.sort(by: byName); fresh.sort(by: byName); unsigned.sort(by: byName)
    }
}

/// 一行要做的事：图标或按钮点下去
@MainActor
enum UpdateAction {
    static func run(_ u: Update, _ model: Model, ask: (Update) -> Void, allow: (Update) -> Void) {
        switch model.tileState(u.result) {
        case .update: guard !model.installingAll else { return }; model.ui(.install_selected); Task { await model.install(u) }
        case .confirm: if u.verdict.needsPerson { ask(u) } else { Task { await model.install(u) } }
        case .failed:
            if model.override(u) != nil { allow(u) }
            else if model.failKind(u) == .blocked { if u.info.fallbackPage != nil { model.openSite([(u.result, u.info)]) } else { model.ignore(u, .version) } }
            else { model.ui(.retry); Task { await model.install(u) } }
        default: break
        }
    }
}

extension Model {
    /// 同名的有好几个时，给出它在哪个文件夹（单独一小段灰字，不塞进名字里）
    func location(_ app: InstalledApp) -> String? {
        guard hasNamesake(app) else { return nil }
        return app.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

/// 统一的一行：图标、名字、版本和日期，右边一个按钮加「⋯」；没装上的原因写在下面一行
struct UpdateLine: View {
    @EnvironmentObject var model: Model
    @ObservedObject var notes = NotesStore.shared
    let u: Update
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    var reason: String? = nil
    var iconSize: CGFloat = 34
    @State private var open = false
    var state: TileState { model.tileState(u.result) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                AppIcon(path: u.result.app.path, size: iconSize).overlay { ring }
                    .onTapGesture { UpdateAction.run(u, model, ask: ask, allow: allow) }
                    .help(tappable ? L10n.t("点一下更新到 \(u.info.version)", "Click to update to \(u.info.version)") : "")
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(u.result.app.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        if let l = model.location(u.result.app) {
                            Text(l).font(UP.tiny).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(Verdict.versions(u.result.app, u.info)).monospacedDigit()
                        if let d = u.info.releaseDate { Text("·"); Text(Fmt.day(d)) }
                        if let h = hint { Text("·"); Text(h) }
                        if notes.text(u) != nil || u.info.releaseNotesURL != nil {
                            Text("·")
                            Button(open ? L10n.t("收起说明", "Hide Notes") : L10n.t("更新说明", "Release Notes")) {
                                if notes.text(u) != nil { open.toggle() }
                                else if let n = u.info.releaseNotesURL { model.ui(.open_release_notes); NSWorkspace.shared.open(n) }
                            }
                            .buttonStyle(UPLink())
                        }
                    }
                    .font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                trailing
            }
            if let r = reason {
                Text(r).font(UP.small).foregroundStyle(model.stoppedBySafety(u) ? UP.warning : UP.danger).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, iconSize + 12).padding(.top, 5)
            }
            if open, let t = notes.text(u) {
                Text(t).font(.system(size: 12.5)).foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.leading, iconSize + 12).padding(.top, 6)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu { UpdateMenu(u: u) }
        .task { await notes.load(u) }
    }

    var tappable: Bool {
        switch state { case .update: return !model.installingAll; case .confirm, .failed: return true; default: return false }
    }

    /// 只在要紧时加一小段：常新自己装好会重开；正在运行的要等退出才换上
    var hint: String? {
        guard case .update = state else { return nil }
        if u.result.app.bundleID == Bundle.main.bundleIdentifier { return L10n.t("装好后自动重开", "Reopens after update") }
        return Installer.isRunning(u.result.app.bundleID) ? L10n.t("正在运行", "Running") : nil
    }

    @ViewBuilder var trailing: some View {
        HStack(spacing: 4) {
            switch state {
            case .working(_, let s, let f):
                Text(stageText(s)).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                ProgressView(value: s == .downloading ? f : nil).frame(width: 72).controlSize(.small)
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(UP.accent)
            case .failed(_, let m):
                let kind = model.failKind(u)
                PillButton(title: kind == .retry ? L10n.t("再试一次", "Try Again")
                                : kind == .blocked ? (u.info.fallbackPage != nil ? L10n.t("从官网装…", "Install from Its Site…") : L10n.t("跳过这一版", "Skip This Version")) : L10n.t("仍然更新…", "Update Anyway…")) {
                    UpdateAction.run(u, model, ask: ask, allow: allow)
                }
                MoreMenu {
                    if kind != .retry { Button(L10n.t("再试一次", "Try Again")) { model.ui(.retry); Task { await model.install(u) } } }
                    if kind != .blocked { DeveloperPageItem(u: u) }
                    Button(L10n.t("交给 AI 看看", "Ask AI")) { AIHelpRequest(result: u.result, info: u.info, error: m).send(to: AIHelper.preferred, model: model) }
                    Divider()
                    UpdateMenu(u: u)
                }
            case .confirm:
                PillButton(title: u.verdict.needsPerson ? L10n.t("更新…", "Update…") : L10n.t("更新", "Update")) { UpdateAction.run(u, model, ask: ask, allow: allow) }
                MoreMenu { UpdateMenu(u: u) }
            default:
                PillButton(title: L10n.t("更新", "Update")) { UpdateAction.run(u, model, ask: ask, allow: allow) }.disabled(model.installingAll)
                MoreMenu { UpdateMenu(u: u) }
            }
        }
    }

    @ViewBuilder var ring: some View {
        if case .working(_, let s, let f) = state {
            ZStack {
                Circle().fill(.black.opacity(0.5)).frame(width: 26, height: 26)
                Circle().trim(from: 0, to: s == .downloading ? max(0.05, f) : 0.9)
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)).frame(width: 19, height: 19)
            }
        }
    }
}

/// 分组标题：名字、个数，说明只在组头写一次
struct UpdateGroupHeader<T: View>: View {
    let title: String
    var count: Int? = nil
    var note: String? = nil
    @ViewBuilder var trailing: T
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 17, weight: .semibold))
                if let c = count { Text("\(c)").font(.system(size: 17)).foregroundStyle(.secondary).monospacedDigit() }
                Spacer(minLength: 12)
                trailing
            }
            if let n = note { Text(n).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.bottom, 10)
    }
}
extension UpdateGroupHeader where T == EmptyView {
    init(title: String, count: Int? = nil, note: String? = nil) {
        self.init(title: title, count: count, note: note) { EmptyView() }
    }
}

enum UpdateCopy {
    static var majorNote: String { L10n.t("版本号第一位变了，可能要新的许可证。旧版本留 14 天，不合适能退回。", "The first version number changed; it may need a new license. The old version is kept for 14 days in case you want it back.") }
    static var freshNote: String { L10n.t("发布不到 3 天。想现在装就点更新，不急的话满 3 天后会出现在上面。", "Released less than 3 days ago. Update now, or it moves up after 3 days.") }
    static var unsignedNote: String { L10n.t("开发者没给它们签名，核对不了是谁做的。新版本只从它们自己程序里写着的地址取，旧版本留着能退回。", "Their developers don’t sign them, so Freshen can’t check who made them. New versions come only from addresses written in the apps themselves, and old versions are kept.") }
    static var failedNote: String { L10n.t("旧版本都原样留着，原因写在每一行下面。", "The old versions are untouched; the reason is under each one.") }
    static var decideNote: String { L10n.t("这几个卡在了安全检查上，常新没换，旧版本都还在，原因写在每一行下面。能确认的点「仍然更新…」照样装，旧版本留着可以还原；安装包本身有问题的，从官网重新取一份。",
                                           "These stopped at a safety check, so Freshen left the old versions in place; the reason is under each one. Where you can, click Update Anyway… (the old version is kept); if the package itself is bad, get a fresh copy from its site.") }
    static var readyNote: String { L10n.t("修复版和小版本。签名和公证核对过才换上，旧版本留 3 天可以还原。", "Minor and patch updates. Signature and notarization are checked first; old versions are kept 3 days.") }
}

/// 两列的一块面板，行间细线（「要你看一眼」「App Store 的更新」共用）
struct TwoColumnPanel<Item, Row: View>: View {
    let items: [Item]
    let id: KeyPath<Item, String>
    @ViewBuilder let row: (Item) -> Row
    static var cols: [GridItem] { [GridItem(.flexible(), spacing: 20, alignment: .top), GridItem(.flexible(), spacing: 20, alignment: .top)] }
    var body: some View {
        Panel {
            LazyVGrid(columns: Self.cols, alignment: .leading, spacing: 0) {
                ForEach(items.indices.map { (key: items[$0][keyPath: id], i: $0) }, id: \.key) { k in
                    let i = k.i
                    row(items[i])
                        .overlay(alignment: .top) { if i >= 2 { Divider().overlay(UP.hairline).padding(.horizontal, 14) } }
                }
            }
        }
    }
}

/// 一列的一块面板（「没装上」用：原因要整行写得下）
struct LinePanel: View {
    let rows: [Update]
    var reasons: [String: String] = [:]
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    var body: some View {
        Panel {
            ForEach(Array(rows.enumerated()), id: \.element.result.id) { i, u in
                if i > 0 { RowDivider(inset: 60) }
                UpdateLine(u: u, ask: ask, allow: allow, reason: reasons[u.result.id])
            }
        }
    }
}
