import SwiftUI
import AppKit
import UpkeepCore

// 权限页的两屏（12-22 作者 选定）：总览是首屏，对照表是点进去的整张表。

extension PermissionsPage {
    var matrixCaps: [Capability] { Capability.ordered.filter(readable.contains) }

    // MARK: 总览：首屏只说要定的那几个，下面四栏名录，点进去才是整张表

    @ViewBuilder func overview(_ rows: [Row]) -> some View {
        let holding = rows.filter { !$0.p.held.isEmpty }
        // 这次刚收回的留在原地写「已收回」，不让它凭空消失
        let back = rows.filter { $0.p.held.isEmpty && !(model.revoked[$0.id] ?? []).intersection(readable).isEmpty && idle($0) }
        let old = groups(holding)[0].items
        let listed = old + back.sorted(by: byName)
        Text(overviewTitle(holding: holding.count, old: old.count, back: back.count))
            .font(.system(size: 22, weight: .semibold)).padding(.top, 20).fixedSize(horizontal: false, vertical: true)
        Text(old.isEmpty && back.isEmpty ? L10n.t("没有 1 个月以上没打开的。", "None of them has gone unopened for over a month.")
                                         : L10n.t("这台 Mac 上一共 \(holding.count) 个 App 能看屏幕、控制电脑、读所有文件或记录键盘。", "\(holding.count) apps on this Mac can see the screen, control this Mac, read all files or record keystrokes."))
            .font(UP.body).foregroundStyle(.secondary).padding(.top, 5)
        if !listed.isEmpty {
            let shown = allIdle ? listed : Array(listed.prefix(8))
            // 列出来、还开着权限的；其中勾着的就是按钮要收回的（没列出来的不算在内，点「列出全部」才进来）
            let open = shown.filter { !$0.p.held.isEmpty }
            let ticked = open.filter { !skipped.contains($0.id) }
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, row in line(row, first: i == 0, hero: true) }
            }
            .padding(.top, 12)
            HStack(spacing: 18) {
                if !open.isEmpty {
                    Button(ticked.isEmpty ? L10n.t("收回…", "Take Back…") : L10n.t("收回勾选的 \(ticked.count) 个…", "Take Back the \(ticked.count) Selected…")) {
                        model.revokeAsk = RevokeAsk(items: ticked.map { ($0.id, $0.name, $0.p.held) })
                    }
                    .buttonStyle(PillStyle(prominent: true)).disabled(ticked.isEmpty)
                    if ticked.count == open.count {
                        Text(L10n.t("不想收回的，点一下取消勾选", "Click any you want to keep to untick it")).font(UP.small).foregroundStyle(.secondary)
                    } else {
                        Button(L10n.t("全选", "Select All")) { skipped.subtract(open.map(\.id)) }.buttonStyle(UPLink()).font(UP.small)
                    }
                }
                if listed.count > shown.count {
                    Button(L10n.t("列出全部 \(listed.count) 个", "Show All \(listed.count)")) { allIdle = true }.buttonStyle(UPLink()).font(UP.small)
                }
            }
            .padding(.top, 14)
        }
        HStack(alignment: .top, spacing: 28) {
            ForEach(matrixCaps, id: \.self) { c in column(c, holding.filter { $0.p.held.contains(c) }) }
        }
        .padding(.top, 40)
        overviewFooter.padding(.top, 34)
    }

    func overviewTitle(holding: Int, old: Int, back: Int) -> String {
        if old > 0 { return L10n.t("\(old) 个 App 超过 1 个月没打开，权限还开着", "\(old) apps haven’t been opened in over a month and still have access") }
        if back > 0 { return L10n.t("超过 1 个月没打开的 \(back) 个 App，权限已经收回", "Permissions taken back from \(back) apps not opened in over a month") }
        if holding == 0 { return L10n.t("没有 App 能看屏幕、控制电脑、读所有文件或记录键盘", "No app can see the screen, control this Mac, read all files or record keystrokes") }
        return L10n.t("\(holding) 个 App 能看屏幕、控制电脑、读所有文件或记录键盘", "\(holding) apps can see the screen, control this Mac, read all files or record keystrokes")
    }

    func column(_ c: Capability, _ holders: [Row]) -> some View {
        // 很久没打开的排前面，其余按名字
        let sorted = holders.sorted { a, b in idle(a) == idle(b) ? byName(a, b) : idle(a) }
        let more = holders.count - min(holders.count, 7)
        return VStack(alignment: .leading, spacing: 0) {
            Divider().overlay(Color.primary.opacity(0.55)).padding(.bottom, 12)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(c.title).font(.system(size: 15, weight: .semibold))
                Text("\(holders.count)").font(.system(size: 15)).monospacedDigit().foregroundStyle(.secondary)
            }
            .help(L10n.t("系统设置里叫「\(c.systemName)」", "Called “\(c.systemName)” in System Settings"))
            VStack(alignment: .leading, spacing: 8) {
                ForEach(sorted.prefix(7)) { row in
                    HStack(spacing: 8) {
                        AppIcon(path: row.path, size: 20)
                        if idle(row), let d = idleDays(row) {
                            // 名字先放全：整句「几个月没打开」放不下就只留时长，还放不下才截名字（法语、德语的整句比中文长一倍）
                            ViewThatFits(in: .horizontal) {
                                idleName(row.name, UninstallPage.lastUsedText(d))
                                idleName(row.name, UninstallPage.idleShortText(d))
                                idleName(row.name, UninstallPage.idleShortText(d), cut: true)
                            }
                        } else {
                            Text(row.name).font(.system(size: 13)).lineLimit(1)
                        }
                    }
                }
            }
            .padding(.top, 12)
            if !holders.isEmpty {
                Button(more > 0 ? L10n.t("还有 \(more) 个", "\(more) more") : L10n.t("逐个看", "Review")) {
                    model.ui(.permission_table); filter = c; table = true; picked = []
                }
                .buttonStyle(UPLink()).font(UP.small).padding(.top, 12)
            } else {
                Text(L10n.t("没有", "None")).font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func idleName(_ name: String, _ note: String, cut: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.system(size: 13)).lineLimit(1)
            Text(note).font(UP.tiny).foregroundStyle(UP.warning).lineLimit(1).layoutPriority(cut ? 1 : 0)
        }
    }

    var overviewFooter: some View {
        let tools = model.permissions.tools.count, gone = Set(model.permissions.gone.keys.map(Self.prettyName)).count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button(L10n.t("看整张表", "See the Full List")) { model.ui(.permission_table); table = true; picked = [] }.buttonStyle(UPLink())
                if tools + gone > 0 {
                    Text([tools > 0 ? L10n.t("\(tools) 个命令行工具也有权限", "\(tools) command-line tools have access too") : "",
                          gone > 0 ? L10n.t("\(gone) 个已经删掉的 App 还列在系统设置里", "\(gone) deleted apps are still listed in System Settings") : ""]
                        .filter { !$0.isEmpty }.joined(separator: L10n.t("，", "; ")) + L10n.t("。", "."))
                        .foregroundStyle(.secondary)
                }
            }
            if !blind.isEmpty {
                HStack(spacing: 12) {
                    Text(L10n.t("麦克风和摄像头开给了谁，系统不让别的 App 查。", "macOS doesn’t let other apps see who has microphone or camera access.")).foregroundStyle(.secondary)
                    ForEach(blind, id: \.self) { c in
                        Button(L10n.t("看声明会用\(c.systemName)的 App", "Apps that declare \(c.systemName) use")) { model.ui(.permission_filter); filter = c; table = true; picked = [] }.buttonStyle(UPLink())
                    }
                }
            }
        }
        .font(UP.small)
    }

    // MARK: 对照表：一行一个 App，四列是四项权限，有就是一个点；竖着扫一列就知道谁能看屏幕

    /// 名字一栏、圆点一栏、「上次打开」一栏各多宽。窗口最窄 960 时名字 180、圆点一栏 100 上下；宽了名字到 250、圆点 112 就不再长。
    struct Columns { let name: CGFloat; let dot: CGFloat; let used: CGFloat }
    func columns(_ width: CGFloat, _ rows: [Row]) -> Columns {
        // 「上次打开」按这台 Mac 上最长的那一句量宽：中文、英文 118 够用，德语、西语的「几个月没打开」要 180 上下，定死会截断
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let texts = [L10n.t("上次打开", "Last Opened"), L10n.t("正在运行", "Running")] + rows.map { UninstallPage.lastUsedText(idleDays($0)) }
        let widest = Set(texts).map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0
        let used = min(230, max(118, widest + 2))
        // 一行里固定的：两边留白 72、勾选圈 22、图标 28、上次打开、菜单 24，九个 12 的间隔
        let free = width - 72 - 22 - 28 - used - 24 - 108
        let n = CGFloat(max(1, matrixCaps.count))
        let dot = min(112, max(64, (free - 180) / n))
        return Columns(name: min(250, max(120, free - dot * n)), dot: dot, used: used)
    }

    @ViewBuilder func matrix(_ list: [Row], all: [Row], width: CGFloat) -> some View {
        let col = columns(width, all)
        matrixHeader(all, col).padding(.top, 20)
        ForEach(groups(list)) { g in
            if !g.items.isEmpty {
                if g.title != nil { groupHeader(g) } else { Divider().overlay(UP.hairline).padding(.top, 8) }
                ForEach(Array(g.items.enumerated()), id: \.element.id) { i, row in matrixLine(row, col, first: i == 0) }
            }
        }
    }

    /// 列头就是筛选：点一下只看那一项开着的 App，再点一下回到全部。数字是整台 Mac 的，不随筛选变。
    func matrixHeader(_ all: [Row], _ col: Columns) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Circle().fill(Color.primary.opacity(0.72)).frame(width: 8, height: 8)
                Text(L10n.t("开着", "On")).padding(.trailing, 8)
                Circle().strokeBorder(Color.secondary.opacity(0.55), lineWidth: 1.1).frame(width: 8, height: 8)
                Text(L10n.t("关着", "Off"))
            }
            .font(UP.tiny).foregroundStyle(.secondary).lineLimit(1)
            .frame(width: col.name + 74, alignment: .leading)
            ForEach(matrixCaps, id: \.self) { c in
                let on = filter == c
                Button {
                    filter = on ? nil : c; picked = []
                    if !on { model.ui(.permission_filter) }
                } label: {
                    VStack(spacing: 1) {
                        Text(c.title).font(.system(size: 12, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                        Text("\(all.filter { $0.p.held.contains(c) }.count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 5).frame(width: col.dot - 8)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(on ? 0.1 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).frame(width: col.dot)
                .help(on ? L10n.t("再点一下，回到全部", "Click again to show all")
                         : L10n.t("只看能\(c.title)的 App。系统设置里叫「\(c.systemName)」", "Show only apps that can: \(c.title). Called “\(c.systemName)” in System Settings"))
            }
            Spacer(minLength: 12)
            Text(L10n.t("上次打开", "Last Opened")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: col.used, alignment: .trailing)
            Color.clear.frame(width: 24, height: 1)
        }
    }

    func matrixLine(_ row: Row, _ col: Columns, first: Bool) -> some View {
        let on = picked.contains(row.id)
        let selectable = !todo(row).isEmpty
        return VStack(spacing: 0) {
            if !first { Divider().overlay(UP.hairline).padding(.leading, 74) }
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(on ? UP.accent : Color.secondary.opacity(selectable ? 0.6 : 0.2))
                    .frame(width: 22)
                AppIcon(path: row.path, size: 28)
                Text(row.name).font(UP.rowTitle).lineLimit(1).frame(width: col.name, alignment: .leading)
                ForEach(matrixCaps, id: \.self) { c in dot(row, c, col) }
                Spacer(minLength: 12)
                SwiftUI.Group {
                    if running(row) {
                        Text(L10n.t("正在运行", "Running")).foregroundStyle(.secondary)
                    } else {
                        Text(UninstallPage.lastUsedText(idleDays(row))).foregroundStyle(idle(row) ? UP.warning : .secondary).monospacedDigit()
                    }
                }
                .font(UP.small).lineLimit(1).frame(width: col.used, alignment: .trailing)
                MoreMenu { menu(row) }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture {
                guard selectable else { return }
                if on { picked.remove(row.id) } else { picked.insert(row.id) }
            }
        }
    }

    /// 一个格子：开着是实心点（很久没打开的那几行用提醒色），登记过但关着是空心圈，这次刚收回的画一个回转箭头
    func dot(_ row: Row, _ c: Capability, _ col: Columns) -> some View {
        let held = row.p.held.contains(c)
        let back = (model.revoked[row.id] ?? []).contains(c)
        // 只看某一列时，别的列画淡一点：这时勾选收回的只有那一项
        let dim = filter != nil && filter != c
        return ZStack {
            if held {
                Circle().fill(idle(row) ? UP.warning : Color.primary.opacity(0.72)).frame(width: 11, height: 11).opacity(dim ? 0.35 : 1)
            } else if back {
                Image(systemName: "arrow.uturn.backward").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            } else if row.p.off.contains(c) {
                Circle().strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1.2).frame(width: 11, height: 11).opacity(dim ? 0.5 : 1)
            } else {
                Circle().fill(Color.primary.opacity(0.09)).frame(width: 3, height: 3)
            }
        }
        .frame(width: col.dot, height: 30).contentShape(Rectangle())
        .onTapGesture { if held { model.revokeAsk = RevokeAsk(items: [(row.id, row.name, [c])]) } }
        .help(held ? L10n.t("\(row.name) 能\(c.title)。点一下只收回这一项。", "\(row.name) can: \(c.title). Click to take back just this one.")
                   : back ? L10n.t("这次刚收回", "Just taken back")
                   : row.p.off.contains(c) ? L10n.t("登记过，现在关着", "Listed, currently off") : "")
    }
}
