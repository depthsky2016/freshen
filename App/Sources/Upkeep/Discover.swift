import SwiftUI
import AppKit
import GatheonFamily
import UpkeepCore

// 「发现」页，12-04 22:4x 起叫「严选」（2026-12-04 18:1x，作者「为后续的分发 App 想一下思路，也可以加上我们的产品」）。
// 分发只放在这一页：首页和更新流程里不插推荐（第十轮刚把「分发中心」的感觉拿掉）。
// 第一步只放我们自己做的 App，数据来自家族登记表（随包一份，和 gatheon.com/family/v1.json 同源）。
// 「获取」直接在常新里装（12-04 作者「发现页的获取直接在常新里装」）：走和更新同一套检查，Team ID 必须是我们的。

/// 我们自己的 Mac 产品的更新源。登记表加上 appcast / team 字段之前先写在这里。
enum DiscoverSources {
    static let team = "295NB7L9NZ"
    static let table: [String: (feed: String, edKey: String)] = [
        "zapthen": ("https://dl.zapthen.com/appcast.xml", "mSDJaOziuidq0Hv6Js+25Wt55RGynbHrVm7fpRJ0tZQ="),
        "voiceinput": ("https://dl.voiceinput.app/appcast.xml", "WmDaydtvU3BNq/uwy99XVscvffty42CT+u52/hhYhkA="),
        "shotbox": ("https://dl-box.gatheon.com/appcast.xml", "WmDaydtvU3BNq/uwy99XVscvffty42CT+u52/hhYhkA="),
        "filewise": ("https://dl-filewise.gatheon.com/appcast-slim.xml", "WmDaydtvU3BNq/uwy99XVscvffty42CT+u52/hhYhkA="),
    ]
    static let developer = "Gatheon"
    static func source(_ item: DiscoverItem) -> NewAppSource? {
        guard let t = table[item.id], let feed = URL(string: t.feed) else { return nil }
        return NewAppSource(name: item.name, bundleIDs: item.product.bundleIds, feed: feed, teamID: team, edKey: t.edKey)
    }
}

struct DiscoverItem: Identifiable {
    let id: String
    let product: FamilyProduct
    var name: String { product.localizedName(L10n.isChinese ? "zh" : "en") }
    var tagline: String { product.localizedTagline(L10n.isChinese ? "zh" : "en") }
    var icon: NSImage? { NSImage(contentsOf: FamilyCard.resourceDir.appendingPathComponent("family-icons/\(id).png")) }
    /// iPhone 图标统一成一个样子：有的是满版方块，有的是带留白和阴影的 Mac 式图标。先裁到不透明的部分，显示时再切成 iPhone 的圆角
    var phoneIcon: NSImage? { icon.map(IconTrim.trim) }
    var installedURL: URL? {
        if ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_FRESH"] != nil { return nil }   // 出图：假装都没装
        return product.bundleIds.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }
    var link: URL? {
        FamilyLink.url(host: FamilyCard.host, hostPlatform: .mac, target: product, uiLanguage: L10n.isChinese ? "zh-Hans" : "en")
    }
}

enum DiscoverCatalog {
    /// 登记表里在售的产品，按登记顺序（JSON 对象无序，用固定顺序表兜底）
    static func load() -> [DiscoverItem] {
        guard let data = try? Data(contentsOf: FamilyCard.resourceDir.appendingPathComponent("family-v1.json")),
              let reg = try? JSONDecoder().decode(FamilyRegistry.self, from: data) else { return [] }
        let order = ["zapthen", "voiceinput", "shotbox", "filewise", "twinsub",
                     "voiceinput-ios", "screenstack", "screennote", "snapcal", "daylumen", "focusflow", "potpal", "signet", "geozine", "mindphant", "ahmo", "longgame"]
        let keys = reg.products.keys.sorted { (order.firstIndex(of: $0) ?? 999, $0) < (order.firstIndex(of: $1) ?? 999, $1) }
        return keys.compactMap { k in
            guard let p = reg.products[k], p.onSale, k != FamilyCard.host else { return nil }
            if let langs = p.languages, !langs.contains(L10n.isChinese ? "zh" : "en") { return nil }
            return DiscoverItem(id: k, product: p)
        }
    }
}

/// 严选目录：随包一份打底，线上有签名的新版就用新版（12-04 23:4x 作者「严选的内容需要更新了」）。
/// 线上地址 freshen.gatheon.com/picks/v1.json，旁边放 v1.json.sig；打开严选时取，一天最多一次。请求里不带本机任何信息。
@MainActor
final class PickLibrary: ObservableObject {
    static let shared = PickLibrary()
    static let remote = URL(string: "https://freshen.gatheon.com/picks/")!
    @Published private(set) var catalog: PickCatalog?
    /// 线上补来的图标到了，让界面重画
    @Published private(set) var iconTick = 0

    private let fm = FileManager.default
    private var fetchingIcons: Set<String> = []
    var cacheDir: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen/picks", isDirectory: true)
    }
    static var bundledDir: URL {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("Picks"), FileManager.default.fileExists(atPath: r.path) { return r }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Picks")
    }
    static var offline: Bool { ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT"] != nil }

    init() {
        let bundled = PickCatalog.load(Self.bundledDir.appendingPathComponent("picks.json"))
        catalog = Self.newer(bundled, cachedCatalog())
    }

    private func cachedCatalog() -> PickCatalog? {
        guard !Self.offline,
              let d = try? Data(contentsOf: cacheDir.appendingPathComponent("v1.json")),
              let sig = try? Data(contentsOf: cacheDir.appendingPathComponent("v1.json.sig")),
              let raw = Data(base64Encoded: String(decoding: sig, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return PickCatalog.verified(d, signature: raw)
    }

    static func newer(_ a: PickCatalog?, _ b: PickCatalog?) -> PickCatalog? {
        guard let a else { return b }
        guard let b else { return a }
        return b.version > a.version ? b : a
    }

    /// 一天最多取一次；签名不对就当没取到
    func refresh() {
        guard !Self.offline else { return }
        let key = "upkeep.picks.lastFetch"
        if let last = UserDefaults.standard.object(forKey: key) as? Date, Date().timeIntervalSince(last) < 86400 { return }
        UserDefaults.standard.set(Date(), forKey: key)
        Task {
            do {
                let (d, r1) = try await URLSession.shared.data(from: Self.remote.appendingPathComponent("v1.json"))
                let (sig, r2) = try await URLSession.shared.data(from: Self.remote.appendingPathComponent("v1.json.sig"))
                guard (r1 as? HTTPURLResponse)?.statusCode == 200, (r2 as? HTTPURLResponse)?.statusCode == 200,
                      let raw = Data(base64Encoded: String(decoding: sig, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
                      let c = PickCatalog.verified(d, signature: raw) else { return }
                try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                try? d.write(to: cacheDir.appendingPathComponent("v1.json"), options: .atomic)
                try? sig.write(to: cacheDir.appendingPathComponent("v1.json.sig"), options: .atomic)
                if c.version > (catalog?.version ?? 0) { catalog = c }
            } catch {}
        }
    }

    /// 图标：本机缓存 → 随包 → 线上补一张
    func icon(_ p: Pick) -> NSImage? {
        _ = iconTick
        let cached = cacheDir.appendingPathComponent("icons/\(p.id).png")
        if let img = NSImage(contentsOf: cached) { return img }
        if let img = NSImage(contentsOf: Self.bundledDir.appendingPathComponent("icons/\(p.id).png")) { return img }
        fetchIcon(p.id, to: cached)
        return nil
    }

    private func fetchIcon(_ id: String, to url: URL) {
        guard !Self.offline, !fetchingIcons.contains(id) else { return }
        fetchingIcons.insert(id)
        Task {
            if let (d, r) = try? await URLSession.shared.data(from: Self.remote.appendingPathComponent("icons/\(id).png")),
               (r as? HTTPURLResponse)?.statusCode == 200, NSImage(data: d) != nil {
                try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: url, options: .atomic)
                iconTick += 1
            }
        }
    }

    static func installed(_ p: Pick) -> URL? {
        if ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_FRESH"] != nil { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: p.bundleID)
    }
}

/// 严选里的一项：目录里核过的 App，或者我们自己做的 Mac App（12-04 23:4x 作者「我的产品不用单独呈现，打包到不同的模块好了」）
enum ShelfApp: Identifiable, Hashable {
    case pick(Pick)
    case ours(DiscoverItem, PickOurs)
    var id: String {
        switch self { case .pick(let p): return p.id; case .ours(let i, _): return "ours." + i.id }
    }
    var name: String {
        switch self { case .pick(let p): return p.displayName; case .ours(let i, _): return i.name }
    }
    var tagline: String {
        switch self { case .pick(let p): return p.displayTagline; case .ours(let i, _): return i.tagline }
    }
    var developer: String {
        switch self { case .pick(let p): return p.developer; case .ours: return DiscoverSources.developer }
    }
    var team: String {
        switch self { case .pick(let p): return p.team; case .ours: return DiscoverSources.team }
    }
    var priceLabel: String {
        switch self {
        case .pick(let p): return p.priceLabel
        case .ours(let i, _): return i.product.paid ? L10n.t("付费", "Paid") : L10n.t("免费", "Free")
        }
    }
    var groupID: String {
        switch self { case .pick(let p): return p.group; case .ours(_, let o): return o.group }
    }
    var about: String {
        switch self { case .pick(let p): return p.displayAbout; case .ours(let i, let o): return o.displayAbout ?? i.tagline }
    }
    var uses: [String] {
        switch self { case .pick(let p): return p.displayUses; case .ours(_, let o): return o.displayUses }
    }
    var notes: [String] {
        switch self { case .pick(let p): return p.displayNotes; case .ours(_, let o): return o.displayNotes }
    }
    var homepage: URL? {
        switch self { case .pick(let p): return URL(string: p.homepage); case .ours(let i, _): return i.link }
    }
    /// 从 Mac App Store 装（我们的双语幕）
    var viaStore: Bool {
        if case .ours(let i, _) = self { return i.product.platform == .mas }
        return false
    }
    static func == (a: ShelfApp, b: ShelfApp) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// 装 App 的进度：大卡、行和介绍页是同一个 App 时，看到的是同一个进度
@MainActor
final class AppJobs: ObservableObject {
    static let shared = AppJobs()
    enum Phase: Equatable { case idle, working(String, Double), done(URL), installer, failed(String) }
    @Published private var phases: [String: Phase] = [:]
    func of(_ a: ShelfApp) -> Phase { phases[a.id] ?? .idle }
    func installed(_ a: ShelfApp) -> URL? {
        if case .done(let u) = of(a) { return u }
        switch a { case .pick(let p): return PickLibrary.installed(p); case .ours(let i, _): return i.installedURL }
    }

    func get(_ a: ShelfApp, model: Model) {
        switch a {
        case .pick(let pick):
            model.ui(.open_pick)
            run(a, model: model) { cb in
                let c = await model.catalog()
                return try await model.installer.installPick(pick, catalog: c, progress: cb)
            }
        case .ours(let item, _):
            Telemetry.shared.track(.familyClick(target: item.id, slot: "discover", primary: false))
            if item.product.platform == .mas, let id = item.product.storeId, let url = URL(string: "macappstore://apps.apple.com/app/id\(id)") {
                NSWorkspace.shared.open(url); return
            }
            guard let src = DiscoverSources.source(item) else { if let l = item.link { NSWorkspace.shared.open(l) }; return }
            run(a, model: model) { cb in try await model.installer.installNew(src, progress: cb) }
        }
    }

    private func run(_ a: ShelfApp, model: Model, _ work: @escaping (@escaping @Sendable (Installer.Progress) -> Void) async throws -> URL) {
        phases[a.id] = .working(L10n.t("下载", "Downloading"), 0)
        let id = a.id
        Task {
            do {
                let url = try await work { p in
                    Task { @MainActor in
                        let label: String
                        switch p.stage {
                        case .downloading: label = L10n.t("下载", "Downloading")
                        case .verifying: label = L10n.t("核对签名", "Verifying")
                        default: label = L10n.t("安装", "Installing")
                        }
                        if case .working = self.phases[id] ?? .idle { self.phases[id] = .working(label, p.stage == .downloading ? p.fraction : 1) }
                    }
                }
                phases[id] = .done(url)
                model.reloadRecords()
                await model.check()
            } catch Installer.InstallError.handedToInstaller {
                phases[id] = .installer
            } catch {
                phases[id] = .failed("\(error)")
            }
        }
    }
}

// 「严选」页（原「发现」，2026-12-04 作者「就叫软件严选」「照做」）。
// 顶上三张大卡，然后「最近加入」，再按用途分组；我们自己做的 Mac App 分进各组，不单列；iPhone App 挪到设置（12-04 23:4x 作者）。
// 每一项点开是介绍页（AppDetailView）。「我的 App」和「更新」两页不插推荐。
struct DiscoverView: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var lib = PickLibrary.shared
    @State private var items = DiscoverCatalog.load()
    @State private var reported = false
    @State private var featuredIDs: [String]? = nil
    @State private var detail: ShelfApp?

    var body: some View {
        PageFrame(title: L10n.t("严选", "Picks"),
                  subtitle: L10n.t("我们挑过、核对过的 App，只从开发者官网下载，装前核对签名。", "Apps we picked and checked, downloaded from the developer and verified before install.")
                    + (lib.catalog.map { (L10n.isChinese ? "" : " ") + stamp($0) } ?? "")) {
            if let c = lib.catalog {
                let feats = featured(c)
                if !feats.isEmpty {
                    header(L10n.t("值得装", "Worth Installing")).padding(.top, -8)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top), count: 3), alignment: .leading, spacing: 18) {
                        ForEach(feats, id: \.0.id) { p, f in FeatureCard(pick: p, feature: f) { detail = .pick(p) } }
                    }
                    .padding(.top, 8)
                }
                let recent = c.picks.filter { $0.isRecent() }.map(ShelfApp.pick)
                if !recent.isEmpty { section(L10n.t("最近加入", "Recently Added"), recent) }
                ForEach(c.groups) { g in section(g.displayTitle, entries(in: g, c)) }
            }
        }
        .sheet(item: $detail) { AppDetailView(app: $0, groupTitle: groupTitle($0)).environmentObject(model) }
        .onAppear {
            lib.refresh()
            if featuredIDs == nil, let c = lib.catalog { featuredIDs = Self.pickFeatured(c) }
            guard !reported else { return }
            reported = true
            for i in items where i.product.platform != .ios { Telemetry.shared.track(.familyImpression(target: i.id, slot: "discover", primary: false)) }
        }
    }

    @ViewBuilder
    func section(_ title: String, _ list: [ShelfApp]) -> some View {
        if !list.isEmpty {
            header(title)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 28, alignment: .top)], alignment: .leading, spacing: 0) {
                ForEach(list) { a in ShelfRow(app: a) { open(a) } }
            }
        }
    }

    func open(_ a: ShelfApp) { model.ui(.open_pick_detail); detail = a }

    /// 一组里：目录的 App 和我们的 App 放在一起；没装的在前，装过的在后；我们的从第二位起隔三个放一个，不压在第一个
    func entries(in g: PickGroup, _ c: PickCatalog) -> [ShelfApp] {
        let picks = c.picks(in: g).filter { !$0.isRecent() }.map(ShelfApp.pick)
        let ours: [ShelfApp] = (c.ours ?? []).filter { $0.group == g.id }.compactMap { o in
            items.first { $0.id == o.id && $0.product.platform != .ios }.map { ShelfApp.ours($0, o) }
        }
        let jobs = AppJobs.shared
        var missing = picks.filter { jobs.installed($0) == nil }
        // 隔开放：第 2、6、10… 位，三列网格里落在不同列，不连成一串（12-05 自查：连在一起像自卖自夸）
        for (k, o) in ours.filter({ jobs.installed($0) == nil }).enumerated() { missing.insert(o, at: min(1 + k * 4, missing.count)) }
        let have = (picks + ours).filter { jobs.installed($0) != nil }
        return missing + have
    }

    func groupTitle(_ a: ShelfApp) -> String {
        lib.catalog?.groups.first { $0.id == a.groupID }?.displayTitle ?? ""
    }

    func stamp(_ c: PickCatalog) -> String {
        let n = c.picks.count + (c.ours ?? []).filter { o in items.contains { $0.id == o.id } }.count
        guard let d = c.updatedDate else { return L10n.t("共 \(n) 个。", "\(n) apps.") }
        let f = DateFormatter(); f.locale = Locale(identifier: L10n.isChinese ? "zh_CN" : "en_US")
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return L10n.t("目录 \(f.string(from: d))更新，共 \(n) 个。", "Updated \(f.string(from: d)), \(n) apps.")
    }

    /// 大卡只放本机还没装的，最多三个；打开严选时定下来，装好了也不立刻换掉
    func featured(_ c: PickCatalog) -> [(Pick, PickFeature)] {
        let ids = featuredIDs ?? Self.pickFeatured(c)
        let tints = ["#E6ECF6", "#ECE7F5", "#E5EEF0", "#F3E7E4", "#EEEAE2", "#F1ECE2"]
        return ids.enumerated().compactMap { i, id in
            guard let p = c.picks.first(where: { $0.id == id }) else { return nil }
            if let f = c.featured?.first(where: { $0.id == id }) { return (p, f) }
            // 推荐池用完时补的：用它所在的分组当小标题、一句话简介当理由
            let g = c.groups.first { $0.id == p.group }
            return (p, PickFeature(id: p.id, kicker: g?.title ?? "", kickerEn: g?.titleEn ?? "", why: p.tagline, whyEn: p.taglineEn, tint: tints[i % tints.count]))
        }
    }

    /// 先取推荐池里本机没装的；不够三个，用严选里其余没装的按目录顺序补上（老用户大多装过推荐池里的，12-04 自测）
    static func pickFeatured(_ c: PickCatalog) -> [String] {
        let missing = Set(c.picks.filter { PickLibrary.installed($0) == nil }.map(\.id))
        let curated = (c.featured ?? []).map(\.id).filter(missing.contains)
        let rest = c.picks.map(\.id).filter { missing.contains($0) && !curated.contains($0) }
        return Array((curated + rest).prefix(3))
    }

    func header(_ t: String) -> some View {
        Text(t).font(.system(size: 15, weight: .semibold)).padding(.top, 26).padding(.bottom, 4)
    }
}

/// 获取 / 打开 / 进度，大卡、行、介绍页共用
struct GetButton: View {
    let app: ShelfApp
    var prominent = false
    @EnvironmentObject var model: Model
    @ObservedObject private var jobs = AppJobs.shared
    var body: some View {
        switch jobs.of(app) {
        case .working(let label, let f):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: f).frame(width: 84)
                Text(label).font(UP.small).foregroundStyle(.secondary)
            }
        default:
            if let u = jobs.installed(app) {
                PillButton(title: L10n.t("打开", "Open"), prominent: prominent) { NSWorkspace.shared.open(u) }
            } else {
                PillButton(title: app.viaStore ? "App Store" : L10n.t("获取", "Get"), prominent: prominent) { jobs.get(app, model: model) }
            }
        }
    }
}

/// 出错和交给安装器的说明：(文字, 是不是失败)
@MainActor
func jobMessage(_ phase: AppJobs.Phase) -> (String, Bool)? {
    switch phase {
    case .failed(let m): return (L10n.t("没装上：\(m)", "Not installed: \(m)"), true)
    case .installer: return (L10n.t("已核对开发者。安装器已经打开，在里面点继续装完。", "Developer checked. Finish in the Installer."), false)
    default: return nil
    }
}

struct ShelfIcon: View {
    let app: ShelfApp
    let size: CGFloat
    @ObservedObject private var lib = PickLibrary.shared
    @ObservedObject private var jobs = AppJobs.shared
    var body: some View {
        Group {
            if let u = jobs.installed(app) { AppIcon(path: u.path, size: size) }
            else if case .pick(let p) = app, let img = lib.icon(p) { Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size) }
            else if case .ours(let i, _) = app, let img = i.icon { Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size) }
            else { RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).fill(Color.primary.opacity(0.06)).frame(width: size, height: size) }
        }
    }
}

/// 严选顶上的大卡：大图标、一句为什么值得装、获取（第十四轮方向 A，参照 Mac App Store「发现」、Setapp「探索」）；点卡片打开介绍页
private struct FeatureCard: View {
    let pick: Pick
    let feature: PickFeature
    let open: () -> Void
    @ObservedObject private var jobs = AppJobs.shared
    @State private var hover = false

    var app: ShelfApp { .pick(pick) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ShelfIcon(app: app, size: 64)
                Text(pick.displayName).font(.system(size: 19, weight: .bold)).lineLimit(1)
            }
            Text(feature.displayWhy).font(.system(size: 13.5)).foregroundStyle(.primary.opacity(0.8))
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                if case .failed = jobs.of(app) {
                    Text(L10n.t("没装上，点开看原因", "Not installed; open for details")).font(UP.small).foregroundStyle(UP.attention)
                } else {
                    GetButton(app: app)
                }
                Spacer(minLength: 8)
                Text("\(pick.developer) · \(pick.priceLabel)").font(UP.tiny).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .background(Color.primary.opacity(hover ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture(perform: open)
        .onHover { hover = $0 }
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button(L10n.t("查看介绍", "View Details"), action: open)
            if let u = URL(string: pick.homepage) { Button(L10n.t("打开官网", "Open Website")) { NSWorkspace.shared.open(u) } }
        }
    }
}

/// 严选的一行：图标、名字、一句话、开发者和价格；「获取」在常新里装好，装过的显示「打开」；点行打开介绍页
private struct ShelfRow: View {
    let app: ShelfApp
    let open: () -> Void
    @ObservedObject private var jobs = AppJobs.shared
    @State private var hover = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                ShelfIcon(app: app, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(app.tagline).font(UP.small).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text("\(app.developer) · \(app.priceLabel)").font(UP.tiny).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer(minLength: 12)
                GetButton(app: app)
            }
            .padding(.vertical, 12).padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(hover ? 0.04 : 0)))
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .onHover { hover = $0 }
            .accessibilityAddTraits(.isButton)
            .contextMenu {
                Button(L10n.t("查看介绍", "View Details"), action: open)
                if let u = app.homepage { Button(L10n.t("打开官网", "Open Website")) { NSWorkspace.shared.open(u) } }
            }
            .padding(.horizontal, -8)
            if let msg = jobMessage(jobs.of(app)) {
                HStack(spacing: 6) {
                    Text(msg.0).font(UP.small).foregroundStyle(msg.1 ? UP.attention : Color.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if msg.1, let l = app.homepage {
                        Button(L10n.t("去官网下载", "Download from website")) { NSWorkspace.shared.open(l) }.buttonStyle(UPLink()).font(UP.small)
                    }
                }
                .padding(.leading, 66).padding(.bottom, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider().overlay(UP.hairline).padding(.leading, 66)
        }
    }
}

enum IconTrim {
    static func trim(_ img: NSImage) -> NSImage {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return img }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 200 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX > minX, maxY > minY, (minX > 0 || minY > 0 || maxX < w - 1 || maxY < h - 1) else { return img }
        // 位图是从上往下存的，CGImage.cropping 也按从上往下算
        let side = max(maxX - minX, maxY - minY) + 1
        let rect = CGRect(x: minX, y: minY, width: side, height: side).intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard let c = cg.cropping(to: rect) else { return img }
        return NSImage(cgImage: c, size: NSSize(width: rect.width, height: rect.height))
    }
}

/// iPhone App 的图标（设置里「我们做的 iPhone App」用）
struct ProductIcon: View {
    let item: DiscoverItem
    let size: CGFloat
    var phone = false
    var body: some View {
        if phone, let img = item.phoneIcon {
            let shape = RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
            Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        } else if let img = item.icon {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).fill(Color.primary.opacity(0.06)).frame(width: size, height: size)
        }
    }
}
