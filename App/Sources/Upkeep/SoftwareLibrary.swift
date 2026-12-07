import SwiftUI
import AppKit
import UpkeepCore
import GatheonFamily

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
            if let u = app.homepage { Button(L10n.t("打开官网", "Open Website")) { app.trackFamilyClick("search-site"); NSWorkspace.shared.open(u) } }
        }
    }
}

/// 搜索结果：严选在前，软件库在后
struct LibrarySearchResults: View {
    let query: String
    let groupTitle: (String) -> String
    let open: (ShelfApp) -> Void
    /// 我们自己的 Mac App 和 iPhone App：中英文名字、一句话介绍都搜（12-05 作者 搜「shotbox」「截图管家」搜不到）
    var ours: [ShelfApp] = []
    var phones: [DiscoverItem] = []
    @ObservedObject private var lib = PickLibrary.shared
    static let cap = 100

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let picks = oursHits(q) + pickHits(q)
        let phoneHits = phones.filter { Self.score($0.id, $0.product, q) > 0 }
        let pickIDs = Set(picks.map(\.id))
        let more = (lib.library?.search(q) ?? []).filter { !pickIDs.contains($0.id) }.map { lib.shelf($0) }.filter { !pickIDs.contains($0.id) }
        VStack(alignment: .leading, spacing: 0) {
            if picks.isEmpty && more.isEmpty && phoneHits.isEmpty {
                Text(L10n.t("严选和软件库里都没有「\(q)」。", "Nothing in Picks or the Library matches “\(q)”."))
                    .font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 24)
            }
            if !picks.isEmpty {
                header(L10n.t("严选", "Picks"), picks.count)
                ForEach(picks) { a in LibraryRow(app: a, groupTitle: groupTitle(a.groupID)) { open(a) } }
            }
            if !phoneHits.isEmpty {
                header(L10n.t("我们做的 iPhone App", "Our iPhone apps"), phoneHits.count)
                ForEach(phoneHits) { i in PhoneRow(item: i) }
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

    /// 我们的 App：中文名、英文名、两种语言的介绍都搜，不管界面是哪种语言
    static func score(_ id: String, _ p: FamilyProduct, _ q: String) -> Int {
        guard !q.isEmpty else { return 0 }
        let probe = LibraryApp(id: id, name: p.localizedName("zh"), nameEn: p.localizedName("en"),
                               desc: p.localizedTagline("zh"), descEn: p.localizedTagline("en"), group: "", homepage: "", price: "")
        return probe.score(q)
    }
    func oursHits(_ q: String) -> [ShelfApp] {
        ours.compactMap { a -> (ShelfApp, Int)? in
            guard case .ours(let i, _) = a else { return nil }
            let s = Self.score(i.id, i.product, q)
            return s > 0 ? (a, s) : nil
        }
        .sorted { $0.1 > $1.1 }.map(\.0)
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

/// 搜索结果里我们的 iPhone App：图标、名字、一句话，点了去 App Store
struct PhoneRow: View {
    let item: DiscoverItem
    @State private var hover = false
    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let img = item.phoneIcon {
                    Image(nsImage: img).resizable().interpolation(.high)
                        .clipShape(RoundedRectangle(cornerRadius: 40 * 0.2237, style: .continuous))
                        .frame(width: 40, height: 40)
                } else { LetterIcon(name: item.name, key: item.id, size: 40) }
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(item.tagline).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                Text(L10n.t("iPhone · App Store", "iPhone · App Store")).font(UP.tiny).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 12)
            if let u = item.link {
                Button(L10n.t("在 App Store 查看", "View in App Store")) { Self.click(item); NSWorkspace.shared.open(u) }.buttonStyle(PillStyle())
            }
        }
        .padding(.vertical, 9).padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(hover ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onTapGesture { if let u = item.link { Self.click(item); NSWorkspace.shared.open(u) } }
        .onHover { hover = $0 }
    }

    /// 2026-12-07：搜索结果里我们的 iPhone App 被点开（按钮或整行），记 family_click，带目标产品
    static func click(_ item: DiscoverItem) {
        Telemetry.shared.track(.familyClick(target: item.id, slot: "search", primary: false))
    }
}
