import SwiftUI
import AppKit
import UpkeepCore

// 软件库的界面（2026-12-05 作者「目标是 1500 款软件库，严选 200 款」）：
// 严选页顶上一个搜索框，同时搜严选和软件库；分类页见 CategoryPage.swift。软件库的条目点开是同一个介绍页（AppDetailView），写明它没有逐个核对、装前查什么。
// 设计：docs/research/2026-12-05-软件库与严选扩容.md

/// 没有图标时：首字母，底色按名字固定取一个（同一个 App 每次一样）
struct LetterIcon: View {
    let name: String
    let key: String
    let size: CGFloat
    var body: some View {
        let hue = Double(key.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % 360) / 360
        let shape = RoundedRectangle(cornerRadius: size * 0.82 * 0.2237, style: .continuous)
        Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
            .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size * 0.82, height: size * 0.82)
            .background(shape.fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.42, brightness: 0.74),
                                                            Color(hue: hue, saturation: 0.55, brightness: 0.52)],
                                                   startPoint: .top, endPoint: .bottom)))
            .frame(width: size, height: size)
    }
}

/// 列表里的一行：图标、名字（严选的带一个核过的标记）、一句说明、分类和价格、获取
struct LibraryRow: View {
    let app: ShelfApp
    var groupTitle: String? = nil
    let open: () -> Void
    @ObservedObject private var jobs = AppJobs.shared
    @State private var hover = false

    var body: some View {
        HStack(spacing: 14) {
            ShelfIcon(app: app, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(app.tagline).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 8) {
                    AppMarks(app: app)
                    if let g = groupTitle, !g.isEmpty { Text(g).font(UP.tiny).foregroundStyle(.tertiary).lineLimit(1) }
                }
            }
            Spacer(minLength: 12)
            if let msg = jobMessage(jobs.of(app)) {
                Text(msg.1 ? L10n.t("没装上，点开看原因", "Not installed; open for details") : L10n.t("在安装器里装完", "Finish in Installer"))
                    .font(UP.small).foregroundStyle(msg.1 ? UP.attention : Color.secondary).lineLimit(1)
            } else {
                GetButton(app: app)
            }
        }
        .padding(.vertical, 9).padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(hover ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hover = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button(L10n.t("查看介绍", "View Details"), action: open)
            if let u = app.homepage { Button(L10n.t("打开官网", "Open Website")) { NSWorkspace.shared.open(u) } }
        }
    }
}

/// 搜索框（严选页标题右边）
struct LibrarySearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
            TextField(L10n.t("搜索严选和软件库", "Search Picks and Library"), text: $text)
                .textFieldStyle(.plain).font(.system(size: 13))
                .focused($focused)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain).help(L10n.t("清除", "Clear"))
            }
        }
        .padding(.horizontal, 9).frame(width: 250, height: 28)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(focused ? UP.accent.opacity(0.6) : .clear, lineWidth: 1))
    }
}

/// 搜索结果：严选在前，软件库在后
struct LibrarySearchResults: View {
    let query: String
    let groupTitle: (String) -> String
    let open: (ShelfApp) -> Void
    @ObservedObject private var lib = PickLibrary.shared
    static let cap = 100

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let picks = pickHits(q)
        let pickIDs = Set(picks.map(\.id))
        let more = (lib.library?.search(q) ?? []).filter { !pickIDs.contains($0.id) }.map { lib.shelf($0) }.filter { !pickIDs.contains($0.id) }
        VStack(alignment: .leading, spacing: 0) {
            if picks.isEmpty && more.isEmpty {
                Text(L10n.t("严选和软件库里都没有「\(q)」。", "Nothing in Picks or the Library matches “\(q)”."))
                    .font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 24)
            }
            if !picks.isEmpty {
                header(L10n.t("严选", "Picks"), picks.count)
                ForEach(picks) { a in LibraryRow(app: a, groupTitle: groupTitle(a.groupID)) { open(a) } }
            }
            if !more.isEmpty {
                header(L10n.t("软件库", "Library"), more.count)
                ForEach(more.prefix(Self.cap)) { a in LibraryRow(app: a, groupTitle: groupTitle(a.groupID)) { open(a) } }
                if more.count > Self.cap {
                    Text(L10n.t("只列出前 \(Self.cap) 款，换个更具体的词能找得更准。", "Showing the first \(Self.cap). Try a more specific word."))
                        .font(UP.small).foregroundStyle(.secondary).padding(.top, 12).padding(.leading, 10)
                }
            }
        }
    }

    func header(_ title: String, _ n: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 17, weight: .bold))
            Text(L10n.t("\(n) 款", "\(n) apps")).font(UP.small).foregroundStyle(.secondary)
        }
        .padding(.top, 22).padding(.bottom, 6)
    }

    /// 严选里的：名字、简介都搜
    func pickHits(_ q: String) -> [ShelfApp] {
        guard let c = lib.catalog, !q.isEmpty else { return [] }
        return c.picks.compactMap { p -> (Pick, Int)? in
            let probe = LibraryApp(id: p.id, name: p.name, nameEn: p.nameEn ?? p.name, desc: p.tagline, descEn: p.taglineEn,
                                   group: p.group, homepage: p.homepage, price: p.price)
            let s = probe.score(q)
            return s > 0 ? (p, s) : nil
        }
        .sorted { $0.1 > $1.1 }
        .map { .pick($0.0) }
    }
}

/// App 的几个标识：严选（核对过开发者）、开源（核实过仓库和许可证）、价格。只用颜色和小图标区分，不套底色（12-05 作者「开源免费等标识要强调」）
struct AppMarks: View {
    let app: ShelfApp
    var showPick = true
    var large = false
    var showPrice = true
    static let openColor = Color(nsColor: .systemIndigo)
    var body: some View {
        HStack(spacing: large ? 12 : 8) {
            if showPick && !app.isLibrary {
                mark("checkmark.seal.fill", L10n.t("严选", "Picks"), UP.accent)
                    .help(L10n.t("严选：开发者核对过", "Picks: developer verified"))
            }
            if let o = app.openSource {
                mark("chevron.left.forwardslash.chevron.right", L10n.t("开源", "Open source"), Self.openColor)
                    .help(o.license.isEmpty ? o.url.absoluteString : "\(o.license) · \(o.url.absoluteString)")
            }
            if !showPrice {} else if case .lib(let l) = app, l.price == "unknown" {} else {
            Text(app.priceLabel)
                .font(large ? UP.small : UP.tiny)
                .fontWeight(app.isFree ? .semibold : .regular)
                .foregroundStyle(app.isFree ? AnyShapeStyle(.primary.opacity(0.75)) : AnyShapeStyle(.secondary))
                .lineLimit(1).fixedSize()
            }
        }
    }
    func mark(_ icon: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: large ? 11 : 9.5, weight: .semibold))
            Text(text).font(large ? UP.small : UP.tiny).fontWeight(.semibold)
        }
        .foregroundStyle(color).lineLimit(1).fixedSize()
    }
}

/// 名称和图标的说明：只用来指认是哪个 App，开发者要求就撤（12-05 版权复核）
struct MarksNotice: View {
    var body: some View {
        Text(L10n.t("App 的名称和图标归各自开发者所有，常新只用它们指认是哪个 App。开发者希望撤下，请写信到 freshen@gatheon.com。",
                    "App names and icons belong to their developers; Freshen shows them only to identify each app. Developers can ask for removal at freshen@gatheon.com."))
            .font(UP.tiny).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
    }
}
