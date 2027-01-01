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
        "innerhours": ("https://dl.innerhours.app/appcast.xml", "iMCjwPz28MXaTzIqqrxmpB4GtVmA/xHsRPm3dW9mbHY="),
    ]
    /// 在售、还没进家族登记表的。登记表里有了同名的就用登记表那份
    static let extra: [String: FamilyProduct] = [
        "innerhours": FamilyProduct(platform: .mac, paid: true, name: ["zh": "Inner Hours", "en": "Inner Hours"],
            tagline: ["zh": "时间花在哪个 App 上自动记下来，每天看得见", "en": "See where your time goes, tracked automatically"],
            site: ["zh": "https://innerhours.app/zh-hans/", "en": "https://innerhours.app/"], bundleIds: ["com.gatheon.worklab"]),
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
    var icon: NSImage? { MemImage.load(FamilyCard.resourceDir.appendingPathComponent("family-icons/\(id).png")) }
    /// iPhone 图标统一成一个样子：有的是满版方块，有的是带留白和阴影的 Mac 式图标。先裁到不透明的部分，显示时再切成 iPhone 的圆角
    var phoneIcon: NSImage? { icon.map(IconTrim.trim) }
    var installedURL: URL? {
        if Env.snapshotFresh { return nil }   // 出图：假装都没装
        return product.bundleIds.lazy.compactMap { InstalledLookup.shared.url(bundleID: $0) }.first
    }
    var link: URL? {
        let u = FamilyLink.url(host: FamilyCard.host, hostPlatform: .mac, target: product, uiLanguage: L10n.isChinese ? "zh-Hans" : "en")
        guard product.platform == .ios, let u else { return u }
        // 不带地区的商店链接在电脑浏览器里会落到「Today」首页（12-31 实测），带上才到这一款
        return StoreLink.inRegion(u, L10n.lang == .zhHans ? "CN" : Locale.current.region?.identifier)
    }
}

enum DiscoverCatalog {
    /// 登记表随包，运行中不会变：读一次留着（原来每建一次严选页都读盘解码一次）
    static let cached = load()
    /// 登记表里在售的产品，按登记顺序（JSON 对象无序，用固定顺序表兜底）
    static func load() -> [DiscoverItem] {
        guard let data = try? Data(contentsOf: FamilyCard.resourceDir.appendingPathComponent("family-v1.json")),
              var reg = try? JSONDecoder().decode(FamilyRegistry.self, from: data) else { return [] }
        reg.products.merge(DiscoverSources.extra) { listed, _ in listed }
        let order = ["zapthen", "voiceinput", "shotbox", "filewise", "innerhours", "twinsub",
                     "ahmo", "farsheep", "mindphant", "quietpage", "screenstack", "focusflow", "daylumen", "screennote", "snapcal", "potpal", "geozine", "voiceinput-ios", "shuque", "weatherpane", "signet", "longgame"]
        let keys = reg.products.keys.sorted { (order.firstIndex(of: $0) ?? 999, $0) < (order.firstIndex(of: $1) ?? 999, $1) }
        return keys.compactMap { k in
            guard let p = reg.products[k], p.onSale, k != FamilyCard.host else { return nil }
            if let langs = p.languages, !langs.contains(L10n.isChinese ? "zh" : "en") { return nil }
            // 商店没在他那儿上架的不给看，扫了也打不开；简体中文界面按中国区算
            if p.platform == .ios, p.regionsExclude.contains(Locale.current.region?.identifier ?? "") || (L10n.lang == .zhHans && p.regionsExclude.contains("CN")) { return nil }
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
    /// 软件库（1500 款）：随包一份，线上有签名的新版就用新版
    @Published private(set) var library: LibraryCatalog? { didSet {
        libByID = Dictionary((library?.apps ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }); similarCache = [:]
        // 按分类分好、按安装量排好，严选页每次重画直接取（原来每次都把 1500 款过滤排序一遍，12 个分类各一次）
        libByGroup = Dictionary(grouping: library?.apps ?? [], by: \.group).mapValues { $0.sorted { $0.installs > $1.installs } }
    } }
    private(set) var libByGroup: [String: [LibraryApp]] = [:]
    private(set) var libByID: [String: LibraryApp] = [:]
    private var similarCache: [String: [ShelfApp]] = [:]
    /// 线上补来的图标到了，让界面重画
    @Published private(set) var iconTick = 0
    /// 图标一张张到货时合并成每 0.5 秒刷一次（第一次打开要下几百张，原来每到一张整页重画一次）
    private var iconBumpPending = false
    private func bumpIcons() {
        guard !iconBumpPending else { return }
        iconBumpPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.iconBumpPending = false
            self?.iconTick += 1
        }
    }

    private let fm = FileManager.default
    private var fetchingIcons: Set<String> = []
    private var libIcons: [String: (NSImage, Bool)] = [:]
    var cacheDir: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen/picks", isDirectory: true)
    }
    static var bundledDir: URL {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("Picks"), FileManager.default.fileExists(atPath: r.path) { return r }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Picks")
    }
    static var offline: Bool { Env.snapshot }

    init() {
        let bundled = PickCatalog.load(Self.bundledDir.appendingPathComponent("picks.json"))
        catalog = Self.newer(bundled, cachedCatalog())
        let bundledLib = LibraryCatalog.load(Self.bundledDir.appendingPathComponent("library.json"))
        let cachedLib = Self.offline ? nil : Self.signedFile(cacheDir, "library.json").flatMap { LibraryCatalog.verified($0.0, signature: $0.1) }
        library = (cachedLib?.version ?? 0) > (bundledLib?.version ?? 0) ? cachedLib : bundledLib
        libByID = Dictionary((library?.apps ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        libByGroup = Dictionary(grouping: library?.apps ?? [], by: \.group).mapValues { $0.sorted { $0.installs > $1.installs } }
    }

    /// 严选、我们的 App 也拿去和软件库比：用它们的一句话简介
    func probe(_ a: ShelfApp) -> LibraryApp? {
        switch a {
        case .lib(let l): return l
        case .pick(let p):
            if let l = libByID[p.id] { return l }
            return LibraryApp(id: p.id, name: p.name, nameEn: p.nameEn ?? p.name, desc: p.tagline, descEn: p.taglineEn,
                              group: p.group, homepage: p.homepage, price: p.price, pick: true)
        case .ours(let i, let o):
            return LibraryApp(id: a.id, name: i.product.localizedName("zh"), nameEn: i.product.localizedName("en"),
                              desc: i.product.localizedTagline("zh"), descEn: i.product.localizedTagline("en"),
                              group: o.group, homepage: "", price: i.product.paid ? "paid" : "free")
        }
    }

    /// 同类 App（介绍页底部）：同一分类里说明最接近的六个；严选和软件库一起比
    func similar(to a: ShelfApp, limit: Int = 6) -> [ShelfApp] {
        if let hit = similarCache[a.id] { return hit }
        guard let target = probe(a) else { return [] }
        var pool = library?.apps ?? []
        for p in catalog?.picks ?? [] where libByID[p.id] == nil { if let x = probe(.pick(p)) { pool.append(x) } }
        let out = LibraryCatalog.similar(to: target, in: pool, limit: limit).map(shelf)
        similarCache[a.id] = out
        return out
    }

    /// 本机缓存的一份目录和它的签名
    static func signedFile(_ dir: URL, _ name: String) -> (Data, Data)? {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent(name)),
              let sig = try? Data(contentsOf: dir.appendingPathComponent(name + ".sig")),
              let raw = Data(base64Encoded: String(decoding: sig, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return (d, raw)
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
                if c.version > (catalog?.version ?? 0) { catalog = c; HangWatch.log.notice("mark catalog_refreshed") }
            } catch {}
            do {
                let (d, r1) = try await URLSession.shared.data(from: Self.remote.appendingPathComponent("library.json"))
                let (sig, r2) = try await URLSession.shared.data(from: Self.remote.appendingPathComponent("library.json.sig"))
                guard (r1 as? HTTPURLResponse)?.statusCode == 200, (r2 as? HTTPURLResponse)?.statusCode == 200,
                      let raw = Data(base64Encoded: String(decoding: sig, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
                      let c = LibraryCatalog.verified(d, signature: raw) else { return }
                try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                try? d.write(to: cacheDir.appendingPathComponent("library.json"), options: .atomic)
                try? sig.write(to: cacheDir.appendingPathComponent("library.json.sig"), options: .atomic)
                if c.version > (library?.version ?? 0) { library = c; HangWatch.log.notice("mark library_refreshed") }
            } catch {}
        }
    }

    /// 软件库的图标：只放在线上（128 px），用到时取，本机缓存；目录里标了没图的不取，画首字母
    /// (图, 是不是满版方块)；读过的留在内存里，长列表滚动时不反复读盘
    func icon(_ a: LibraryApp) -> (NSImage, Bool)? {
        _ = iconTick
        guard a.icon else { return nil }
        if let hit = libIcons[a.id] { return hit }
        let cached = cacheDir.appendingPathComponent("lib-icons/\(a.id).png")
        if let img = NSImage(contentsOf: cached) {
            let v = (img, IconTrim.fullBleed(img))
            libIcons[a.id] = v
            return v
        }
        guard !Self.offline, !fetchingIcons.contains("lib." + a.id) else { return nil }
        fetchingIcons.insert("lib." + a.id)
        Task {
            if let (d, r) = try? await URLSession.shared.data(from: Self.remote.appendingPathComponent("lib-icons/\(a.id).png")),
               (r as? HTTPURLResponse)?.statusCode == 200, NSImage(data: d) != nil {
                try? fm.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: cached, options: .atomic)
                bumpIcons()
            }
        }
        return nil
    }

    /// 软件库里的一条变成严选页里的一项：也在严选里的，用严选那一条（介绍更全、开发者写死）
    func shelf(_ a: LibraryApp) -> ShelfApp {
        if a.pick, let p = catalog?.picks.first(where: { $0.id == a.id }) { return .pick(p) }
        return .lib(a)
    }

    static func installed(_ a: LibraryApp) -> URL? {
        if Env.snapshotFresh { return nil }
        if let id = a.bundleID, let u = InstalledLookup.shared.url(bundleID: id) { return u }
        let guess = URL(fileURLWithPath: "/Applications/\(a.nameEn).app")
        return InstalledLookup.shared.exists(guess.path) ? guess : nil
    }

    /// 图标：本机缓存 → 随包 → 线上补一张
    func icon(_ p: Pick) -> NSImage? {
        _ = iconTick
        let cached = cacheDir.appendingPathComponent("icons/\(p.id).png")
        if let img = MemImage.load(cached) { return img }
        if let img = MemImage.load(Self.bundledDir.appendingPathComponent("icons/\(p.id).png")) { return img }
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
                bumpIcons()
            }
        }
    }

    static func installed(_ p: Pick) -> URL? {
        if Env.snapshotFresh { return nil }
        return InstalledLookup.shared.url(bundleID: p.bundleID)
    }
}

/// 严选里的一项：目录里核过的 App，或者我们自己做的 Mac App（12-04 23:4x 作者「我的产品不用单独呈现，打包到不同的模块好了」）
extension ShelfApp {
    /// 2026-12-07：我们自己的 App 在「获取」之外的出口（打开官网、右键打开官网）也记 family_click，带目标产品。
    /// slot 区分出口：discover（获取，原有）/ detail-site / discover-site / search-site / search（搜索结果里的 iPhone App）
    func trackFamilyClick(_ slot: String) {
        if case .ours(let item, _) = self { Telemetry.shared.track(.familyClick(target: item.id, slot: slot, primary: false)) }
    }
}

enum ShelfApp: Identifiable, Hashable {
    case pick(Pick)
    case ours(DiscoverItem, PickOurs)
    /// 软件库里的（没进严选的）：不认定开发者，装时核签名、公证和文件校验值
    case lib(LibraryApp)
    var id: String {
        switch self { case .pick(let p): return p.id; case .ours(let i, _): return "ours." + i.id; case .lib(let a): return "lib." + a.id }
    }
    var name: String {
        switch self { case .pick(let p): return p.displayName; case .ours(let i, _): return i.name; case .lib(let a): return a.displayName }
    }
    var tagline: String {
        switch self { case .pick(let p): return p.displayTagline; case .ours(let i, _): return i.tagline; case .lib(let a): return a.displayDesc }
    }
    /// 软件库的没有写死开发者，空着
    var developer: String {
        switch self { case .pick(let p): return p.developer; case .ours: return DiscoverSources.developer; case .lib: return "" }
    }
    var team: String {
        switch self { case .pick(let p): return p.team; case .ours: return DiscoverSources.team; case .lib: return "" }
    }
    var priceLabel: String {
        switch self {
        case .pick(let p): return p.priceLabel
        case .ours(let i, _): return i.product.paid ? L10n.t("付费", "Paid") : L10n.t("免费", "Free")
        case .lib(let a): return a.priceLabel
        }
    }
    var groupID: String {
        switch self { case .pick(let p): return p.group; case .ours(_, let o): return o.group; case .lib(let a): return a.group }
    }
    var about: String {
        switch self {
        case .pick(let p): return p.displayAbout
        case .ours(let i, let o): return o.displayAbout ?? i.tagline
        case .lib(let a): return a.displayDesc
        }
    }
    var uses: [String] {
        switch self { case .pick(let p): return p.displayUses; case .ours(_, let o): return o.displayUses; case .lib: return [] }
    }
    var notes: [String] {
        switch self { case .pick(let p): return p.displayNotes; case .ours(_, let o): return o.displayNotes; case .lib: return [] }
    }
    var homepage: URL? {
        switch self { case .pick(let p): return URL(string: p.homepage); case .ours(let i, _): return i.link; case .lib(let a): return URL(string: a.homepage) }
    }
    var isLibrary: Bool { if case .lib = self { return true }; return false }
    /// 核实过的开源仓库（严选的也查软件库里同一条的核实结果）
    @MainActor var openSource: (url: URL, license: String)? {
        let entry: LibraryApp?
        switch self {
        case .lib(let a): entry = a
        case .pick(let p): entry = PickLibrary.shared.libByID[p.id]
        case .ours: entry = nil
        }
        guard let e = entry, e.isOpenSource, let u = e.repoURL else { return nil }
        return (u, e.license ?? "")
    }
    var isFree: Bool {
        switch self {
        case .pick(let p): return p.price == "free"
        case .ours(let i, _): return !i.product.paid
        case .lib(let a): return a.price == "free"
        }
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
        switch a {
        case .pick(let p): return PickLibrary.installed(p)
        case .ours(let i, _): return i.installedURL
        case .lib(let l): return PickLibrary.installed(l)
        }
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
        case .lib(let l):
            model.ui(.open_library_get)
            run(a, model: model) { cb in
                let c = await model.catalog()
                return try await model.installer.installLibrary(l, catalog: c, progress: cb)
            }
        }
    }

    /// 一次装好一组：一个接一个装，前一个装完、失败或交给安装器再装下一个；每个最多等 15 分钟
    func getAll(_ list: [ShelfApp], model: Model) {
        model.ui(.get_group)
        Task {
            for a in list where installed(a) == nil {
                get(a, model: model)
                let deadline = Date().addingTimeInterval(900)
                while case .working = of(a), Date() < deadline { try? await Task.sleep(for: .milliseconds(500)) }
            }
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
// 第十六轮方向 A「橱窗」（12-05 作者「主界面有点太过于简单，像 AI 了」→「用 A 橱窗」，推导见 product-thinking 第十六轮）：
// 顶上一张整宽大横幅，底色取自图标自己的颜色，大图标斜放，下一张从右边露出一截，8 秒换一张；
// 下面每组是一排横向翻页的卡片，第 4 张露出一截，组标题右边能翻页，也能一次装好这组里还没装的。
// 我们自己做的 Mac App 单列一排（12-26 作者「严选里要加上我自己的产品推荐」；原来散在各组里，装过的又排在最后，看不见），分类页里照样有；iPhone App 紧跟着一排（12-31 作者「怎么没有我自己的 iOS 产品的那个界面呢」；原来只在设置最底下，他自己都找不到）。每一项点开是介绍页（AppDetailView）。「我的 App」和「更新」两页不插推荐。
struct DiscoverView: View {
    private var model: Model { Model.current! }   // 只发动作，不订阅（见 Model.current）
    @ObservedObject private var lib = PickLibrary.shared
    @State private var items = DiscoverCatalog.cached
    @State private var reported = false
    @State private var featuredIDs: [String]? = nil
    @State private var detail: ShelfApp?
    @State private var groupAsk: [ShelfApp]?
    /// 搜索词来自窗口右上角的搜索框（12-05 作者 截图：页里再放一个搜索框，两个框并排让人不知道用哪个）
    var query: String = ""
    @State private var searchReported = false
    @State private var category: PickGroup?

    var body: some View {
        Group {
            if let g = category, lib.catalog != nil, query.trimmingCharacters(in: .whitespaces).isEmpty {
                CategoryPage(group: g, contents: contents(g), back: { category = nil }, open: open)
                    .id(g.id)
            } else {
                main
            }
        }
        .sheet(item: $detail) { AppDetailView(app: $0, groupTitle: groupTitle($0)).environmentObject(model) }
        .onChange(of: query) { _, q in
            // 一次搜索记一次：从空到有字时记，清空后再搜再记
            if q.trimmingCharacters(in: .whitespaces).isEmpty { searchReported = false }
            else if !searchReported { searchReported = true; Telemetry.shared.track(.libraryOpen(group: "search")) }
        }
        .alert(L10n.t("装好这 \(groupAsk?.count ?? 0) 个 App？", "Install these \(groupAsk?.count ?? 0) apps?"),
               isPresented: Binding(get: { groupAsk != nil }, set: { if !$0 { groupAsk = nil } }), presenting: groupAsk) { list in
            Button(L10n.t("全部获取", "Get All")) { AppJobs.shared.getAll(list, model: model) }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: { list in
            Text(list.map(\.name).joined(separator: L10n.t("、", ", ")) + "\n\n"
                 + L10n.t("一个接一个装，都只从开发者那里下载，装前核对签名；这台 Mac 上已经有的不会覆盖。",
                          "One at a time, each from its developer and verified before install. Nothing already on this Mac is replaced."))
        }
        .onAppear {
            if let gid = ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_CATEGORY"], category == nil {   // 出图自检：分类页
                category = lib.catalog?.groups.first { $0.id == gid }
            }
            lib.refresh()
            if featuredIDs == nil, let c = lib.catalog { featuredIDs = Self.pickFeatured(c) }
            guard !reported else { return }
            reported = true
            for i in items where i.product.platform != .ios { Telemetry.shared.track(.familyImpression(target: i.id, slot: "discover", primary: false)) }
        }
    }

    func openCategory(_ g: PickGroup) {
        Telemetry.shared.track(.libraryOpen(group: g.id))
        category = g
    }

    func contents(_ g: PickGroup) -> CategoryContents {
        guard let c = lib.catalog else { return CategoryContents(groupID: g.id, picks: []) }
        return CategoryContents(groupID: g.id, picks: entries(in: g, c))
    }

    var main: some View {
        PageFrame(title: L10n.t("严选", "Picks"), subtitle: lib.catalog.map(stamp)) {
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                LibrarySearchResults(query: query, groupTitle: groupTitle(id:), open: open, ours: oursEntries(),
                                     phones: items.filter { $0.product.platform == .ios })
            } else if let c = lib.catalog {
                let feats = featured(c)
                if !feats.isEmpty { HeroCarousel(items: feats) { open($0) }.padding(.top, 4) }
                let mine = oursEntries()
                if !mine.isEmpty { Shelf(title: L10n.t("我们做的 App", "Made by Us"), apps: mine, bulk: false, open: open) { groupAsk = $0 } }
                PhoneShelf(items: items.filter { $0.product.platform == .ios })
                CategoryGrid(groups: c.groups.map { ($0, contents($0)) }.filter { !$0.1.all.isEmpty }, open: openCategory)
                // 最近加入：只放装的人最多的 12 款（12-05 一次加了 100 多款，全放进来这一排就没法看）；各分类里照样列全
                let recent = c.picks.filter { $0.isRecent() }
                    .sorted { (lib.libByID[$0.id]?.installs ?? 0) > (lib.libByID[$1.id]?.installs ?? 0) }
                    .prefix(12).map(ShelfApp.pick)
                if !recent.isEmpty { Shelf(title: L10n.t("最近加入", "Recently Added"), apps: recent, open: open) { groupAsk = $0 } }
                // 分组往下滚到了才建
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(c.groups) { g in
                        let list = entries(in: g, c, mine: false)
                        if !list.isEmpty {
                            Shelf(title: g.displayTitle, apps: list, total: list.count + libraryMore(g, c), more: { openCategory(g) },
                                  open: open) { groupAsk = $0 }
                        }
                    }
                }
            }
        }
    }

    func open(_ a: ShelfApp) { model.ui(.open_pick_detail); detail = a }

    /// 一组里：目录的 App 和我们的 App 放在一起；没装的在前，装过的在后；我们的从第二位起隔三个放一个，不压在第一个
    func entries(in g: PickGroup, _ c: PickCatalog, mine: Bool = true) -> [ShelfApp] {
        let picks = c.picks(in: g).map(ShelfApp.pick)
        let ours: [ShelfApp] = !mine ? [] : (c.ours ?? []).filter { $0.group == g.id }.compactMap { o in
            items.first { $0.id == o.id && $0.product.platform != .ios }.map { ShelfApp.ours($0, o) }
        }
        let jobs = AppJobs.shared
        var missing = picks.filter { jobs.installed($0) == nil }
        // 隔开放：第 2、6、10… 位，不连成一串（12-05 自查：连在一起像自卖自夸）
        for (k, o) in ours.filter({ jobs.installed($0) == nil }).enumerated() { missing.insert(o, at: min(1 + k * 4, missing.count)) }
        let have = (picks + ours).filter { jobs.installed($0) != nil }
        return missing + have
    }

    /// 我们自己的 Mac App（搜索时和严选一起找）
    func oursEntries() -> [ShelfApp] {
        (lib.catalog?.ours ?? []).compactMap { o in items.first { $0.id == o.id && $0.product.platform != .ios }.map { ShelfApp.ours($0, o) } }
    }

    func groupTitle(_ a: ShelfApp) -> String { groupTitle(id: a.groupID) }
    func groupTitle(id: String) -> String {
        lib.catalog?.groups.first { $0.id == id }?.displayTitle ?? ""
    }

    /// 这个分类在软件库里、不在严选里的有几款
    func libraryMore(_ g: PickGroup, _ c: PickCatalog) -> Int {
        let picks = Set(c.picks.map(\.id))
        return (lib.libByGroup[g.id] ?? []).filter { !picks.contains($0.id) }.count
    }

    /// 标题下一行：「43 个核对过的 App · 12月5日更新」
    func stamp(_ c: PickCatalog) -> String {
        let n = c.picks.count + (c.ours ?? []).filter { o in items.contains { $0.id == o.id } }.count
        guard let d = c.updatedDate else { return L10n.t("\(n) 个核对过的 App", "\(n) checked apps") }
        let f = DateFormatter(); f.locale = L10n.locale
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return L10n.t("\(n) 个核对过的 App · \(f.string(from: d))更新", "\(n) checked apps · Updated \(f.string(from: d))")
    }

    /// 横幅只放本机还没装的，最多五个；打开严选时定下来，装好了也不立刻换掉
    func featured(_ c: PickCatalog) -> [(Pick, PickFeature)] {
        let ids = featuredIDs ?? Self.pickFeatured(c)
        return ids.compactMap { id in
            guard let p = c.picks.first(where: { $0.id == id }) else { return nil }
            if let f = c.featured?.first(where: { $0.id == id }) { return (p, f) }
            // 推荐池用完时补的：用一句话简介当理由
            let g = c.groups.first { $0.id == p.group }
            return (p, PickFeature(id: p.id, kicker: g?.title ?? "", kickerEn: g?.titleEn ?? "", why: p.tagline, whyEn: p.taglineEn, tint: ""))
        }
    }

    /// 先取推荐池里本机没装的；不够五个，用严选里其余没装的按目录顺序补上（老用户大多装过推荐池里的，12-04 自测）
    static func pickFeatured(_ c: PickCatalog) -> [String] {
        let missing = Set(c.picks.filter { PickLibrary.installed($0) == nil }.map(\.id))
        let curated = (c.featured ?? []).map(\.id).filter(missing.contains)
        let rest = c.picks.map(\.id).filter { missing.contains($0) && !curated.contains($0) }
        return Array((curated + rest).prefix(5))
    }
}

/// 获取 / 打开 / 进度，大卡、行、介绍页共用
struct GetButton: View {
    let app: ShelfApp
    var prominent = false
    var onDark = false
    private var model: Model { Model.current! }   // 只发动作，不订阅（见 Model.current）
    @ObservedObject private var jobs = AppJobs.shared
    var body: some View {
        switch jobs.of(app) {
        case .working(let label, let f):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: f).frame(width: 84).tint(onDark ? .white : nil)
                Text(label).font(UP.small).foregroundStyle(onDark ? AnyShapeStyle(Color.white.opacity(0.75)) : AnyShapeStyle(.secondary))
            }
        default:
            if let u = jobs.installed(app) {
                PillButton(title: L10n.t("打开", "Open"), prominent: prominent, onDark: onDark) { NSWorkspace.shared.open(u) }
            } else {
                PillButton(title: app.viaStore ? "App Store" : L10n.t("获取", "Get"), prominent: prominent, onDark: onDark) { jobs.get(app, model: model) }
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
            else if case .lib(let a) = app {
                if let (img, full) = lib.icon(a) {
                    if full {
                        // 官网的 apple-touch-icon 是满版方块：缩一圈、切圆角，和 Mac 图标的留白对齐
                        let inner = size * 0.82
                        Image(nsImage: img).resizable().interpolation(.high).frame(width: inner, height: inner)
                            .clipShape(RoundedRectangle(cornerRadius: inner * 0.2237, style: .continuous))
                            .frame(width: size, height: size)
                    } else {
                        Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
                    }
                } else { LetterIcon(name: a.displayName, key: a.id, size: size) }
            }
            else { RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).fill(Color.primary.opacity(0.06)).frame(width: size, height: size) }
        }
    }
}

/// 横幅底色：取图标里最多的那个颜色（按饱和度加权，灰黑白不算），做深、中、浅三档；图标没什么颜色时用石墨灰
enum IconTint {
    struct Palette { let dark: Color; let mid: Color; let light: Color }
    @MainActor private static var cache: [String: Palette] = [:]

    @MainActor static func palette(_ key: String, _ img: NSImage?) -> Palette {
        if let p = cache[key] { return p }
        let p = compute(img)
        if img != nil { cache[key] = p }
        return p
    }

    static let graphite = Palette(dark: Color(red: 0.10, green: 0.105, blue: 0.12),
                                  mid: Color(red: 0.22, green: 0.23, blue: 0.26),
                                  light: Color(red: 0.42, green: 0.43, blue: 0.47))

    static func compute(_ img: NSImage?) -> Palette {
        guard let img, let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return graphite }
        let n = 40
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return graphite }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        var weight = [Double](repeating: 0, count: 36), satSum = [Double](repeating: 0, count: 36)
        var opaque = 0.0
        for i in 0..<(n * n) {
            let a = Double(px[i * 4 + 3]) / 255
            guard a > 0.5 else { continue }
            opaque += 1
            let r = min(1, Double(px[i * 4]) / 255 / a), g = min(1, Double(px[i * 4 + 1]) / 255 / a), b = min(1, Double(px[i * 4 + 2]) / 255 / a)
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
            NSColor(deviceRed: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: nil)
            let w = Double(s) * Double(v)
            guard w > 0.15 else { continue }
            let k = min(35, Int(h * 36))
            weight[k] += w; satSum[k] += Double(s) * w
        }
        guard opaque > 0 else { return graphite }
        var best = 0, bestW = 0.0
        for k in 0..<36 {
            let w = weight[(k + 35) % 36] * 0.5 + weight[k] + weight[(k + 1) % 36] * 0.5
            if w > bestW { bestW = w; best = k }
        }
        guard bestW / opaque > 0.03 else { return graphite }   // Raycast 这种黑底细红边也取到红
        let hue = (Double(best) + 0.5) / 36
        let sat = min(0.88, max(0.5, satSum[best] / max(weight[best], 0.001)))
        return Palette(dark: Color(hue: hue, saturation: sat, brightness: 0.19),
                       mid: Color(hue: hue, saturation: sat * 0.95, brightness: 0.44),
                       light: Color(hue: hue, saturation: sat * 0.85, brightness: 0.74))   // 不做成粉彩
    }
}

/// 顶上的大横幅：一张占满宽度，下一张从右边露出一截；8 秒换一张，鼠标在上面时不换；下面的小点可以点
private struct HeroCarousel: View {
    let items: [(Pick, PickFeature)]
    let open: (ShelfApp) -> Void
    private var model: Model { Model.current! }   // 只发动作，不订阅（见 Model.current）
    @State private var current: String?
    @State private var hovering = false

    static let peek: CGFloat = 64
    var ids: [String] { items.map(\.0.id) }

    func go(_ d: Int) {
        model.ui(.hero_page)
        withAnimation(.easeInOut(duration: 0.45)) { current = ids[(index + d + ids.count) % ids.count] }
    }

    func heroArrow(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.black.opacity(hovering ? 0.42 : 0.28)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
    var index: Int { current.flatMap { ids.firstIndex(of: $0) } ?? 0 }

    var body: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(items, id: \.0.id) { p, f in
                        HeroBanner(pick: p, feature: f) { open(.pick(p)) }
                            .containerRelativeFrame(.horizontal) { w, _ in items.count > 1 ? w - Self.peek : w }
                            .id(p.id)
                    }
                    // 最后一张也能靠左停，翻页键的位置不跟着变
                    if items.count > 1 { Color.clear.frame(width: Self.peek - 14, height: 1) }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current)
            .frame(height: 272)
            // 左右翻页键常亮（12-05 作者「应该有一个左右的翻页键，不然用户不知道怎么翻页」）；到头了绕回第一张
            .overlay {
                if items.count > 1 {
                    HStack {
                        heroArrow("chevron.left", L10n.t("上一个", "Previous")) { go(-1) }
                        Spacer()
                        heroArrow("chevron.right", L10n.t("下一个", "Next")) { go(1) }
                    }
                    .padding(.leading, 14).padding(.trailing, Self.peek + 14)
                }
            }
            if items.count > 1 {
                HStack(spacing: 7) {
                    ForEach(Array(ids.enumerated()), id: \.1) { i, id in
                        Circle().fill(Color.primary.opacity(i == index ? 0.6 : 0.16)).frame(width: 6, height: 6)
                            .padding(3).contentShape(Rectangle())
                            .onTapGesture { model.ui(.hero_page); withAnimation(.easeInOut(duration: 0.45)) { current = id } }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onHover { hovering = $0 }
        .task(id: current) {
            guard items.count > 1, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                  ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT"] == nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                if Task.isCancelled { return }
                if hovering { continue }
                withAnimation(.easeInOut(duration: 0.6)) { current = ids[(index + 1) % ids.count] }
                return
            }
        }
    }
}

private struct HeroBanner: View {
    let pick: Pick
    let feature: PickFeature
    let open: () -> Void
    @ObservedObject private var lib = PickLibrary.shared
    @ObservedObject private var jobs = AppJobs.shared

    var app: ShelfApp { .pick(pick) }
    var body: some View {
        let pal = IconTint.palette(pick.id, lib.icon(pick))
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack(alignment: .topLeading) {
            // 大图标中心离右边 190、比正中低 8。原来用 GeometryReader 量宽度再摆，每次重画都逼整页重新排版（12-11 卡顿体检里占 13%）；
            // 改成叠在底色上的固定尺寸层，不参与排版
            LinearGradient(colors: [pal.dark, pal.mid, pal.light], startPoint: .bottomLeading, endPoint: .topTrailing)
                .overlay(alignment: .trailing) {
                    ZStack {
                        RadialGradient(colors: [pal.light.opacity(0.75), .clear], center: .center, startRadius: 0, endRadius: 210)
                        ShelfIcon(app: app, size: 196)
                            .rotationEffect(.degrees(-6))
                            .shadow(color: .black.opacity(0.32), radius: 22, x: 0, y: 14)
                    }
                    .frame(width: 420, height: 420)
                    .offset(x: 20, y: 8)
                    .allowsHitTesting(false)
                }
            LinearGradient(stops: [.init(color: .black.opacity(0.42), location: 0), .init(color: .black.opacity(0), location: 0.6)],
                           startPoint: .leading, endPoint: .trailing)
            VStack(alignment: .leading, spacing: 0) {
                Text(pick.displayName).font(.system(size: 32, weight: .bold)).lineLimit(1)
                Text(feature.displayWhy).font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.86))
                    .lineSpacing(3).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 400, alignment: .leading).padding(.top, 10)
                Spacer(minLength: 16)
                HStack(spacing: 14) {
                    if case .failed = jobs.of(app) {
                        Text(L10n.t("没装上，点开看原因", "Not installed; open for details")).font(UP.small).foregroundStyle(.white)
                    } else {
                        GetButton(app: app, onDark: true)
                    }
                    Text("\(pick.developer) · \(pick.priceLabel)").font(UP.small).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(.leading, 66).padding(.trailing, 36).padding(.top, 38).padding(.bottom, 34)   // 左边留给翻页键
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
        .contentShape(shape)
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button(L10n.t("查看介绍", "View Details"), action: open)
            if let u = URL(string: pick.homepage) { Button(L10n.t("打开官网", "Open Website")) { NSWorkspace.shared.open(u) } }
        }
    }
}

/// 一组：标题、翻页、一次装好这组；下面一排横向卡片，第 4 张（宽窗口第 5 张）露出一截
private struct Shelf: View {
    let title: String
    let apps: [ShelfApp]
    /// 这一类一共几款（含软件库）；给了 more 就在标题旁放「全部 N 款」，点进分类页
    var total: Int = 0
    var more: (() -> Void)? = nil
    /// 放不放「全部获取」
    var bulk = true
    let open: (ShelfApp) -> Void
    let getAll: ([ShelfApp]) -> Void
    @ObservedObject private var jobs = AppJobs.shared
    @State private var lead: String?

    /// 这组里还没装、能在常新里直接装的
    var missing: [ShelfApp] {
        apps.filter { a in
            guard jobs.installed(a) == nil, !a.viaStore else { return false }
            if case .working = jobs.of(a) { return false }
            return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                if let more {
                    Button(action: more) {
                        HStack(spacing: 5) {
                            Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(.primary)
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("看这一类的全部", "See everything in this category"))
                } else {
                    Text(title).font(.system(size: 17, weight: .bold))
                }
                Spacer(minLength: 12)
                if let more, total > 0 {
                    Button(L10n.t("全部 \(total) 款", "See All \(total)"), action: more).buttonStyle(UPLink()).font(UP.small)
                }
                let m = missing
                if bulk, m.count >= 2 {
                    Button(L10n.t("全部获取（\(m.count)）", "Get All (\(m.count))")) { getAll(m) }
                        .buttonStyle(UPLink()).font(UP.small)
                }
                ShelfArrows(ids: apps.map(\.id), lead: $lead)
            }
            .padding(.top, 32).padding(.bottom, 12)
            ShelfRow(items: apps, lead: $lead) { a in ShelfCard(app: a) { open(a) } }
        }
    }
}

/// 横着一排卡片，第 4 张露出一截
struct ShelfRow<T: Identifiable, C: View>: View where T.ID == String {
    let items: [T]
    @Binding var lead: String?
    @ViewBuilder let card: (T) -> C
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // 只建看得见的卡片（12-11 卡顿：主窗口第一次出来时要把 12 组几百张卡片全建好，最长卡过 3.9 秒）
            LazyHStack(spacing: 16) {
                ForEach(items) { a in
                    card(a)
                        .containerRelativeFrame(.horizontal) { w, _ in
                            let n: CGFloat = w > 1040 ? 4 : w > 760 ? 3 : 2   // 窄窗放三张，字长的语言会互相压住
                            return (w - (n - 1) * 16 - 40) / n
                        }
                        .id(a.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $lead)
    }
}

/// 一排的左右翻页键
struct ShelfArrows: View {
    let ids: [String]
    @Binding var lead: String?
    var index: Int { lead.flatMap { ids.firstIndex(of: $0) } ?? 0 }
    var body: some View {
        if ids.count > 3 {
            HStack(spacing: 6) {
                arrow("chevron.left", enabled: index > 0) { page(-1) }
                arrow("chevron.right", enabled: index < ids.count - 3) { page(1) }
            }
        }
    }

    func page(_ d: Int) {
        let to = max(0, min(ids.count - 1, index + d * 3))
        withAnimation(.easeInOut(duration: 0.4)) { lead = ids[to] }
    }

    func arrow(_ name: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary.opacity(enabled ? 0.75 : 0.25))
        .disabled(!enabled)
    }
}

/// 一排里的一张卡：图标、名字、两行介绍、获取和价格；点卡片打开介绍页
private struct ShelfCard: View {
    let app: ShelfApp
    let open: () -> Void
    @ObservedObject private var jobs = AppJobs.shared
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ShelfIcon(app: app, size: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(app.tagline).font(UP.small).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    if let msg = jobMessage(jobs.of(app)) {
                        Text(msg.1 ? L10n.t("没装上，点开看原因", "Not installed; open for details") : L10n.t("在安装器里装完", "Finish in Installer"))
                            .font(UP.small).foregroundStyle(msg.1 ? UP.attention : Color.secondary).lineLimit(1)
                    } else {
                        GetButton(app: app)
                    }
                    Spacer(minLength: 6)
                    AppMarks(app: app, showPick: false)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 128, maxHeight: 128, alignment: .topLeading)
        .background(Color.primary.opacity(hover ? 0.065 : 0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture(perform: open)
        .onHover { hover = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button(L10n.t("查看介绍", "View Details"), action: open)
            if let u = app.homepage { Button(L10n.t("打开官网", "Open Website")) { app.trackFamilyClick("discover-site"); NSWorkspace.shared.open(u) } }
        }
    }
}

enum IconTrim {
    /// 四个角都不透明：满版方块的图（不是 Mac 那种带留白的异形图标）
    static func fullBleed(_ img: NSImage) -> Bool {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let n = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        return [0, n - 1, n * (n - 1), n * n - 1].allSatisfy { px[$0 * 4 + 3] > 200 }
    }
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
