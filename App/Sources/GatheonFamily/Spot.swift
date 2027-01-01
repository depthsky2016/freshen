import Foundation
import Combine
// 事件类型单独成一个不联网的小模块；按目录整份拷源码时它直接并进本模块。
#if canImport(GatheonFamilyEvent)
@_exported import GatheonFamilyEvent
#endif

// 活动位：主界面、领取成功页、结果页上的一小块，只在有亮点可说时出现，能关掉。
// 规则来源 _research/2026-12-29-App首页活动位.md。样子在 SpotView.swift，宿主也可以只用这里的模型、自己画。

/// 亮点是哪一种，决定标签上的字
public enum FamilySpotTag: String, Codable, Sendable, CaseIterable {
    case new, update, half, free
    public func label(_ ui: String) -> String {
        let zh = familyLanguageClass(ui) == "zh"
        switch self {
        case .new: return zh ? "上新" : "New"
        case .update: return zh ? "新版本" : "Big update"
        case .half: return zh ? "半价" : "Half price"
        case .free: return zh ? "免费领" : "Free now"
        }
    }
    /// 跟钱有关的才报还剩几天，也才在自家 App 里提醒没买的人
    public var isDeal: Bool { self == .half || self == .free }
}

/// 登记表 `spots` 里的一条。同一条在别家是推荐，在自家是优惠。
public struct FamilySpotCampaign: Codable, Equatable, Sendable {
    public enum Audience: String, Codable, Sendable { case all, own, others }
    public var target: String
    public var tag: FamilySpotTag
    public var from: String
    public var until: String
    /// 一句亮点：在别家 App 里说给没用过的人听
    public var line: [String: String]
    /// 在自家 App 里说给没买的人听；没写就用 `line`
    public var ownLine: [String: String]?
    /// 出在哪边：不写是两边都出
    public var show: Audience?
    /// 这一条最多出几天；不写就用表里总的那个数
    public var maxDays: Int?
    /// 只在哪几处出（`home`、`claimed`、`result`）；不写是都出
    public var places: [String]?
    /// 出给谁：`member` 只给买了的，`nonmember` 只给没买的；不写是都出
    public var to: Membership?
    /// 点了去哪；不写就按产品去商店页或官网。按语言分，只认 https
    public var url: [String: String]?
    /// 标签上的字；不写就用 `tag` 自带的那几个。以后要新的标签（比如「送会员」）只改表
    public var badge: [String: String]?
    public enum Membership: String, Codable, Sendable { case all, member, nonmember }
    enum CodingKeys: String, CodingKey { case target, tag, from, until, line, ownLine = "own_line", show, maxDays = "max_days", places, to, url, badge }
    public init(target: String, tag: FamilySpotTag, from: String, until: String, line: [String: String], ownLine: [String: String]? = nil, show: Audience? = nil, maxDays: Int? = nil,
                places: [String]? = nil, to: Membership? = nil, url: [String: String]? = nil, badge: [String: String]? = nil) {
        self.target = target; self.tag = tag; self.from = from; self.until = until; self.line = line; self.ownLine = ownLine; self.show = show; self.maxDays = maxDays
        self.places = places; self.to = to; self.url = url; self.badge = badge
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        target = try c.decode(String.self, forKey: .target)
        from = try c.decode(String.self, forKey: .from)
        until = try c.decode(String.self, forKey: .until)
        line = try c.decode([String: String].self, forKey: .line)
        ownLine = (try? c.decodeIfPresent([String: String].self, forKey: .ownLine)) ?? nil
        badge = (try? c.decodeIfPresent([String: String].self, forKey: .badge)) ?? nil
        // 这个包不认识的标签：表里自己带了标签上的字就照出（当成不报天数的那一类），没带就丢掉这一条
        if let t = try? c.decode(FamilySpotTag.self, forKey: .tag) { tag = t }
        else if badge?.isEmpty == false { tag = .new }
        else { throw DecodingError.dataCorruptedError(forKey: .tag, in: c, debugDescription: "unknown tag") }
        // 出给谁、出在哪写坏了就丢掉这一条：宁可不出，也不出给不该看的人
        show = try c.decodeIfPresent(Audience.self, forKey: .show)
        to = try c.decodeIfPresent(Membership.self, forKey: .to)
        places = try c.decodeIfPresent([String].self, forKey: .places)
        maxDays = (try? c.decodeIfPresent(Int.self, forKey: .maxDays)) ?? nil
        url = (try? c.decodeIfPresent([String: String].self, forKey: .url)) ?? nil
    }
    func fits(place: FamilySpotPlace, isMember: Bool) -> Bool {
        if let p = places, !p.contains(place.rawValue) { return false }
        switch to { case .member: return isMember; case .nonmember: return !isMember; default: return true }
    }
    /// 改 `until` 不变，延期不会让关掉过的人再看到一次
    public var id: String { "\(target)-\(tag.rawValue)-\(from.replacingOccurrences(of: "-", with: ""))" }
}

public enum FamilySpotPlace: String, Codable, Sendable, CaseIterable {
    /// 主界面、领取或购买成功页、结果页
    case home, claimed, result
}

public enum FamilySpotKind: String, Codable, Sendable { case own, gift, family }

/// 宿主自己知道、不在表里的优惠，例如新用户七天半价
public struct FamilyLocalOffer: Equatable, Sendable {
    public var id: String, tag: FamilySpotTag, title: String, line: String, daysLeft: Int?
    public init(id: String, tag: FamilySpotTag = .half, title: String, line: String, daysLeft: Int? = nil) {
        self.id = id; self.tag = tag; self.title = title; self.line = line; self.daysLeft = daysLeft
    }
}

/// 会员互送：文字由宿主给，只有还能送时才传
public struct FamilyGiftOffer: Equatable, Sendable {
    public var id: String, title: String, line: String
    public init(id: String = "gift", title: String, line: String) { self.id = id; self.title = title; self.line = line }
}


/// 活动位的规矩。写在登记表的 `spot_policy` 里，改顺序、次数、歇多久都只改表，不用发版（作者 12-31：
/// 「如何未来不通过换包实现，只需云端推送，不然每次都换包我们做中心的意义是什么呢」）。
/// 包里只留「怎么画、怎么判断装没装、怎么记数」，「先出谁、出给谁、出几次」都从表里读，表里没写的用这里的默认。
public struct FamilySpotPolicy: Equatable, Sendable {
    public enum Step: String, Codable, Sendable, CaseIterable {
        /// 这款自己在表里的活动
        case ownCampaign = "own_campaign"
        /// 别家的活动
        case familyCampaign = "family_campaign"
        /// 宿主自己知道的优惠（新用户半价），只给没买的人
        case localOffer = "local_offer"
        /// 会员互送，只给买了的人
        case gift
    }
    /// 主界面按这个顺序找，找到第一条就出；没列进来的那一类不出
    public var order: [Step] = [.ownCampaign, .familyCampaign, .localOffer, .gift]
    /// 同一条最多在几天里出现
    public var maxDays = 3
    /// 关掉推别家的那一条之后，隔几天才推新的；0 是不歇
    public var quietDays: Double = 7
    /// 推别家的那一条一天只在一处出
    public var onePlacePerDay = true
    /// 已经装了的不推
    public var skipInstalled = true
    /// 测试版（TestFlight 装的包）里不管装没装、关没关、出过几天、做没做成第一件事，有活动就出，用来验收。平时关着，要看的时候在表里打开
    public var previewInTestFlight = false
    public init() {}
    public static let `default` = FamilySpotPolicy()
}

/// 表里的写法：每一项都可以不写；`hosts` 里给某一款单独改
public struct FamilySpotPolicyFile: Codable, Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable {
        public var order: [String]?
        public var maxDays: Int?
        public var quietDays: Double?
        public var onePlacePerDay: Bool?
        public var skipInstalled: Bool?
        public var previewInTestFlight: Bool?
        /// 多少分钟取一次表（只认 `spot_policy` 顶层写的，取表的人用）
        public var refreshMinutes: Double?
        enum CodingKeys: String, CodingKey { case order, maxDays = "max_days", quietDays = "quiet_days", onePlacePerDay = "one_place_per_day", skipInstalled = "skip_installed", previewInTestFlight = "preview_testflight", refreshMinutes = "refresh_minutes" }
        public init(order: [String]? = nil, maxDays: Int? = nil, quietDays: Double? = nil, onePlacePerDay: Bool? = nil, skipInstalled: Bool? = nil, previewInTestFlight: Bool? = nil, refreshMinutes: Double? = nil) {
            self.order = order; self.maxDays = maxDays; self.quietDays = quietDays; self.onePlacePerDay = onePlacePerDay; self.skipInstalled = skipInstalled; self.previewInTestFlight = previewInTestFlight; self.refreshMinutes = refreshMinutes
        }
        public init(from d: Decoder) throws {
            // 一项写坏了只丢这一项，别的照用
            let c = try d.container(keyedBy: CodingKeys.self)
            order = (try? c.decodeIfPresent([String].self, forKey: .order)) ?? nil
            maxDays = (try? c.decodeIfPresent(Int.self, forKey: .maxDays)) ?? nil
            quietDays = (try? c.decodeIfPresent(Double.self, forKey: .quietDays)) ?? nil
            onePlacePerDay = (try? c.decodeIfPresent(Bool.self, forKey: .onePlacePerDay)) ?? nil
            skipInstalled = (try? c.decodeIfPresent(Bool.self, forKey: .skipInstalled)) ?? nil
            previewInTestFlight = (try? c.decodeIfPresent(Bool.self, forKey: .previewInTestFlight)) ?? nil
            refreshMinutes = (try? c.decodeIfPresent(Double.self, forKey: .refreshMinutes)) ?? nil
        }
        func apply(to p: inout FamilySpotPolicy) {
            // 不认识的名字跳过（以后的包才认识的类别，老包不受影响）；一个都不认识就当没写，免得整块不出
            if let o = order?.compactMap(FamilySpotPolicy.Step.init(rawValue:)), !o.isEmpty { p.order = o }
            if let v = maxDays, v >= 1 { p.maxDays = v }
            if let v = quietDays, v >= 0 { p.quietDays = v }
            if let v = onePlacePerDay { p.onePlacePerDay = v }
            if let v = skipInstalled { p.skipInstalled = v }
            if let v = previewInTestFlight { p.previewInTestFlight = v }
        }
    }
    public var all: Part
    public var hosts: [String: Part]
    public init(all: Part = Part(), hosts: [String: Part] = [:]) { self.all = all; self.hosts = hosts }
    enum CodingKeys: String, CodingKey { case hosts }
    public init(from d: Decoder) throws {
        all = (try? Part(from: d)) ?? Part()
        hosts = ((try? d.container(keyedBy: CodingKeys.self).decodeIfPresent([String: Part].self, forKey: .hosts)) ?? nil) ?? [:]
    }
    public func encode(to e: Encoder) throws {
        try all.encode(to: e)
        var c = e.container(keyedBy: CodingKeys.self)
        if !hosts.isEmpty { try c.encode(hosts, forKey: .hosts) }
    }
    public func resolved(for host: String) -> FamilySpotPolicy {
        var p = FamilySpotPolicy.default
        all.apply(to: &p); hosts[host]?.apply(to: &p)
        return p
    }
}

/// 界面要画的一条
public struct FamilySpotItem: Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: FamilySpotKind
    public let target: String
    public let title: String
    public let line: String
    /// 标签上的字；领取成功页、结果页没有活动时的普通推荐没有标签
    public let tag: FamilySpotTag?
    public let badge: String?
    /// 「还剩 3 天」「最后一天」；只有半价和免费领、且不到一周时才有
    public let countdown: String?
    public let link: URL?
}

public struct FamilySpotState: Codable, Equatable, Sendable {
    public var closed: Set<String> = []
    public var clicked: Set<String> = []
    /// 哪几天看到过（本机日期 yyyyMMdd），只留最近几天
    public var days: [String: [Int]] = [:]
    /// 推别家的那一条，今天出在哪一处
    public var familyDay: Int?
    public var familyPlace: FamilySpotPlace?
    public var familyClosedAt: Date?
    public init() {}
}

public protocol FamilySpotStore: AnyObject {
    func load() -> FamilySpotState
    func save(_ s: FamilySpotState)
}
public final class MemoryFamilySpotStore: FamilySpotStore {
    private var s = FamilySpotState()
    public init() {}
    public func load() -> FamilySpotState { s }
    public func save(_ v: FamilySpotState) { s = v }
}
/// 提审检查靠包里的这个键认出「真的带了活动位」（_playbook/scripts/asc/family-spot-gate.mjs），改名要两边一起改
public let familySpotMarker = "gatheon.family.spot.state.v1"
public final class DefaultsFamilySpotStore: FamilySpotStore {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func load() -> FamilySpotState { defaults.data(forKey: familySpotMarker).flatMap { try? JSONDecoder().decode(FamilySpotState.self, from: $0) } ?? FamilySpotState() }
    public func save(_ s: FamilySpotState) { if let d = try? JSONEncoder().encode(s) { defaults.set(d, forKey: familySpotMarker) } }
}

/// 出现前宿主要告诉活动位的事
public struct FamilySpotConditions {
    /// 新用户做成第一件事了没有；没做成时主界面不出
    public var ready: Bool
    /// 已经买了（含老版买断、家庭共享）
    public var isMember: Bool
    public var localOffer: FamilyLocalOffer?
    public var gift: FamilyGiftOffer?
    /// 用户收起了宿主的推荐区：别家的只推半价和免费领，同一个活动只在一天里出（作者 12-29）
    public var familyDealsOnce: Bool
    public init(ready: Bool, isMember: Bool, localOffer: FamilyLocalOffer? = nil, gift: FamilyGiftOffer? = nil, familyDealsOnce: Bool = false) {
        self.ready = ready; self.isMember = isMember; self.localOffer = localOffer; self.gift = gift; self.familyDealsOnce = familyDealsOnce
    }
}

public enum FamilySpotPicker {
    /// 表里没写时的默认，见 `FamilySpotPolicy`
    public static let maxDays = FamilySpotPolicy.default.maxDays
    public static let quiet: TimeInterval = FamilySpotPolicy.default.quietDays * 86_400

    /// 纯函数：这一处现在该出哪一条。主界面按表里 `spot_policy.order` 的顺序找（默认：这款自己在表里的活动、别家的活动、宿主自己的优惠、会员互送）；
    /// 领取成功页和结果页先别家的活动、再平时的推荐。没有就是 nil，界面不留空。
    public static func item(place: FamilySpotPlace, registry: FamilyRegistry?, context: FamilyContext, installed: FamilyInstallChecker,
                            conditions c: FamilySpotConditions, state: FamilySpotState, cardState: FamilyState = FamilyState(), calendar: Calendar = .current, isTestFlight: Bool = false) -> FamilySpotItem? {
        var pol = registry?.spotPolicy?.resolved(for: context.host) ?? .default
        // 验收用：表里打开了、又是测试版，就把挡住的条件都放开
        let preview = pol.previewInTestFlight && isTestFlight
        if preview { pol.skipInstalled = false; pol.quietDays = 0; pol.onePlacePerDay = false }
        var c = c; if preview { c.ready = true }
        let state = preview ? FamilySpotState() : state
        let cardState = preview ? FamilyState() : cardState
        let installed: FamilyInstallChecker = pol.skipInstalled ? installed : NoneInstalled()
        let today = day(context.now, calendar)
        func open(_ id: String, max: Int? = nil) -> Bool {
            guard !state.closed.contains(id), !state.clicked.contains(id) else { return false }
            let d = state.days[id] ?? []
            return d.contains(today) || d.count < Swift.max(1, max ?? pol.maxDays)
        }
        let active = (registry?.spots ?? []).filter { FamilyDay.covers(from: $0.from, until: $0.until, now: context.now) }
        let ui = context.uiLanguage, cls = familyLanguageClass(ui)
        // 先找这门语言自己的（表里写了 ja 就给日语界面出日语），再按中文、英文两类找
        let code = ui.lowercased().split(separator: "-").first.map(String.init) ?? cls
        func text(_ t: [String: String]?) -> String? { t.flatMap { $0[ui.lowercased()] ?? $0[code] ?? $0[cls] ?? $0["en"] }.flatMap { $0.isEmpty ? nil : $0 } }
        func badge(_ s: FamilySpotCampaign) -> String { text(s.badge) ?? s.tag.label(ui) }
        let me = registry?.products[context.host]
        // Mac 宿主只推 Mac 上能用的：iPhone 应用在 Mac 商店页写着「未针对 macOS 验证」，Intel 的 Mac 装不了。iOS 宿主照旧
        func runsHere(_ p: FamilyProduct?) -> Bool { me?.platform == .ios || p?.platform != .ios }
        // 推别家的：一天只在一处；刚关掉过就歇几天
        let familyOpen: Bool = {
            if pol.onePlacePerDay, state.familyDay == today, let p = state.familyPlace, p != place { return false }
            if let t = state.familyClosedAt, context.now.timeIntervalSince(t) < pol.quietDays * 86_400 { return false }
            return registry != nil && me != nil && registry?.hosts[context.host]?.enabled != false
        }()

        func ownCampaign() -> FamilySpotItem? {
            guard !c.isMember, let s = active.first(where: { $0.target == context.host && $0.tag.isDeal && $0.show != .others && $0.fits(place: place, isMember: false) && open($0.id, max: $0.maxDays) }), let line = text(s.ownLine) ?? text(s.line) else { return nil }
            return FamilySpotItem(id: s.id, kind: .own, target: context.host, title: me?.localizedName(ui) ?? "", line: line, tag: s.tag,
                                  badge: badge(s), countdown: countdown(FamilyDay.left(until: s.until, now: context.now), ui), link: nil)
        }
        func familyCampaign() -> FamilySpotItem? {
            guard familyOpen, let registry, let me else { return nil }
            for s in active where s.show != .own && s.fits(place: place, isMember: c.isMember) && open(s.id, max: s.maxDays) && (runsHere(registry.products[s.target]) || text(s.url) != nil) {   // Mac 上推 iPhone 应用的活动：表里给了自己的落地页才出，不把人带去装不了的商店页
                if c.familyDealsOnce, !s.tag.isDeal || (state.days[s.id] ?? []).contains(where: { $0 != today }) { continue }
                guard let p = registry.products[s.target], !cardState.dismissed.contains(s.target), let line = text(s.line),
                      FamilyPicker.fits(s.target, p, hostPlatform: me.platform, context: context, installed: installed), context.iconReady(s.target),
                      let link = text(s.url).flatMap({ URL(string: $0) }).flatMap({ $0.scheme == "https" ? $0 : nil }) ?? FamilyLink.url(host: context.host, hostPlatform: me.platform, target: p, uiLanguage: ui, slot: place.rawValue) else { continue }
                return FamilySpotItem(id: s.id, kind: .family, target: s.target, title: p.localizedName(ui), line: line, tag: s.tag, badge: badge(s),
                                      countdown: s.tag.isDeal ? countdown(FamilyDay.left(until: s.until, now: context.now), ui) : nil, link: link)
            }
            return nil
        }
        func localOffer() -> FamilySpotItem? {
            guard !c.isMember, let o = c.localOffer, open(o.id) else { return nil }
            return FamilySpotItem(id: o.id, kind: .own, target: context.host, title: o.title, line: o.line, tag: o.tag, badge: o.tag.label(ui), countdown: countdown(o.daysLeft, ui), link: nil)
        }
        func gift() -> FamilySpotItem? {
            guard c.isMember, let g = c.gift, open(g.id) else { return nil }
            return FamilySpotItem(id: g.id, kind: .gift, target: context.host, title: g.title, line: g.line, tag: nil, badge: nil, countdown: nil, link: nil)
        }

        if place == .home {
            // 新用户做成第一件事之前主界面不出
            guard c.ready else { return nil }
            for step in pol.order {
                let i: FamilySpotItem?
                switch step {
                case .ownCampaign: i = ownCampaign()
                case .familyCampaign: i = familyCampaign()
                case .localOffer: i = localOffer()
                case .gift: i = gift()
                }
                if let i { return i }
            }
            return nil
        }

        if let i = familyCampaign() { return i }
        // 领取成功页和结果页没有活动时接一条平时的推荐
        guard familyOpen, let registry, let me, !c.familyDealsOnce, let e = FamilyPicker.pick(registry: registry, context: context, installed: installed, state: cardState)?.all.first(where: { open("\($0.key)-\(place.rawValue)") && runsHere(registry.products[$0.key]) }),
              let p = registry.products[e.key], let link = FamilyLink.url(host: context.host, hostPlatform: me.platform, target: p, uiLanguage: ui, slot: place.rawValue) else { return nil }
        let pitch = text(registry.hosts[context.host]?.candidates.first { $0.key == e.key }?.pitch)
        return FamilySpotItem(id: "\(e.key)-\(place.rawValue)", kind: .family, target: e.key, title: e.name, line: pitch ?? e.tagline, tag: nil, badge: nil, countdown: nil, link: link)
    }

    static func day(_ d: Date, _ c: Calendar) -> Int {
        let x = c.dateComponents([.year, .month, .day], from: d)
        return (x.year ?? 0) * 10_000 + (x.month ?? 0) * 100 + (x.day ?? 0)
    }
    static func countdown(_ n: Int?, _ ui: String) -> String? {
        guard let n, n <= 7 else { return nil }
        let zh = familyLanguageClass(ui) == "zh"
        return n <= 1 ? (zh ? "最后一天" : "Last day") : (zh ? "还剩 \(n) 天" : "\(n) days left")
    }
}

/// 活动位的逻辑层。一个 App 建一个，各处共用，这样「一天只在一处」才算得准。
@MainActor
public final class FamilySpotModel: ObservableObject {
    public let host: String
    public let iconDirectory: URL
    private let loader: FamilyRegistryLoader
    private let store: FamilySpotStore
    private let cardStore: FamilyStateStore
    private let installed: FamilyInstallChecker
    private let uiLanguage: () -> String
    private let region: () -> String?
    private let remoteEnabled: Bool
    private let conditions: () -> FamilySpotConditions
    private let track: (FamilySpotEvent) -> Void
    private let openURL: (URL) -> Void
    private let openOwn: (FamilySpotItem) -> Void
    private let fetch: FamilyRegistryLoader.Fetch
    private let now: () -> Date

    /// - Parameters:
    ///   - cardStore: 和设置页推荐卡共用同一份，那边点过「不再显示」的这里也不出
    ///   - openOwn: 点了自家优惠或会员互送，由宿主打开付费页或互送页
    public init(host: String, loader: FamilyRegistryLoader, store: FamilySpotStore = DefaultsFamilySpotStore(), cardStore: FamilyStateStore, iconDirectory: URL,
                installed: FamilyInstallChecker, uiLanguage: @escaping () -> String, region: @escaping () -> String? = { nil }, remoteEnabled: Bool = true,
                conditions: @escaping () -> FamilySpotConditions, track: @escaping (FamilySpotEvent) -> Void,
                openURL: @escaping (URL) -> Void, openOwn: @escaping (FamilySpotItem) -> Void,
                fetch: @escaping FamilyRegistryLoader.Fetch = FamilyRegistryLoader.urlSessionFetch, now: @escaping () -> Date = { Date() }) {
        self.host = host; self.loader = loader; self.store = store; self.cardStore = cardStore; self.iconDirectory = iconDirectory; self.installed = installed
        self.uiLanguage = uiLanguage; self.region = region; self.remoteEnabled = remoteEnabled; self.conditions = conditions
        self.track = track; self.openURL = openURL; self.openOwn = openOwn; self.fetch = fetch; self.now = now
    }

    public var language: String { uiLanguage() }
    public func iconFile(_ key: String) -> URL { iconDirectory.appendingPathComponent("\(key).png") }

    public func item(for place: FamilySpotPlace) -> FamilySpotItem? {
        let dir = iconDirectory
        let ctx = FamilyContext(host: host, uiLanguage: uiLanguage(), region: region(), now: now(),
                                iconReady: { FileManager.default.fileExists(atPath: dir.appendingPathComponent("\($0).png").path) })
        return FamilySpotPicker.item(place: place, registry: loader.current(), context: ctx, installed: installed, conditions: conditions(), state: store.load(), cardState: cardStore.load(), isTestFlight: FamilyRuntime.isTestFlight)
    }

    /// 真的露在屏幕上时调；同一条同一处一天只记一次
    public func noteSeen(_ i: FamilySpotItem, at place: FamilySpotPlace) {
        var s = store.load()
        let today = FamilySpotPicker.day(now(), .current)
        if i.kind == .family { s.familyDay = today; s.familyPlace = place }
        let first = !(s.days[i.id] ?? []).contains(today)
        if first { s.days[i.id, default: []].append(today) }
        store.save(s)
        if first { send(.impression, i, place) }
    }
    public func open(_ i: FamilySpotItem, at place: FamilySpotPlace) {
        var s = store.load(); s.clicked.insert(i.id); store.save(s)
        send(.click, i, place)
        if let u = i.link { openURL(u) } else { openOwn(i) }
        objectWillChange.send()
    }
    public func close(_ i: FamilySpotItem, at place: FamilySpotPlace) {
        var s = store.load(); s.closed.insert(i.id)
        if i.kind == .family { s.familyClosedAt = now() }
        store.save(s)
        send(.close, i, place)
        objectWillChange.send()
    }
    private func send(_ a: FamilySpotEvent.Action, _ i: FamilySpotItem, _ p: FamilySpotPlace) {
        track(FamilySpotEvent(action: a, host: host, target: i.target, slot: p.rawValue, kind: i.kind.rawValue, tag: i.tag?.rawValue ?? "none", campaign: i.id))
    }

    /// App 回到前台时调：表隔一小段取一次（间隔在表里可调），活动里那几款的图标没有就补
    public func refresh() async {
        if remoteEnabled {
            await loader.refreshIfNeeded()
            if let r = loader.current() {
                let keys = Set(r.spots.filter { FamilyDay.covers(from: $0.from, until: $0.until, now: now()) }.map(\.target) + (r.hosts[host]?.candidates.map(\.key) ?? [])).subtracting([host])
                try? FileManager.default.createDirectory(at: iconDirectory, withIntermediateDirectories: true)
                for k in keys.sorted() where !FileManager.default.fileExists(atPath: iconFile(k).path) {
                    guard let u = r.products[k].flatMap({ URL(string: $0.icon) }), u.scheme == "https", u.host == "gatheon.com",
                          let d = try? await fetch(u), FamilyCardModel.isPNG(d) else { continue }
                    try? d.write(to: iconFile(k), options: .atomic)
                }
            }
        }
        objectWillChange.send()
    }
}

public enum FamilyRuntime {
    /// TestFlight 装的包：收据文件名是 sandboxReceipt。商店装的和 Mac 直销包都不是
    public static let isTestFlight: Bool = Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
}
