import Foundation

/// 登记表 v1（`https://gatheon.com/family/v1.json`）。字段与站点 `data/family/registry.json` 一一对应。
public struct FamilyRegistry: Codable, Equatable, Sendable {
    public var version: Int
    public var updated: String
    public var products: [String: FamilyProduct]
    public var hosts: [String: FamilyHost]
    public var campaigns: [FamilyCampaign]
    /// 作者的联系方式；老表没有这一段，解不出也按没有处理
    public var contact: FamilyContact?
    /// 活动位要放的亮点（上新、新版本、半价、免费领）；老表没有这一段，坏掉的一条只丢这一条
    public var spots: [FamilySpotCampaign]
    /// 活动位的规矩（先出谁、出几天、关掉后歇多久）；老表没有这一段，就用代码里的默认
    public var spotPolicy: FamilySpotPolicyFile?

    public init(version: Int = 1, updated: String = "", products: [String: FamilyProduct], hosts: [String: FamilyHost], campaigns: [FamilyCampaign] = [], contact: FamilyContact? = nil, spots: [FamilySpotCampaign] = [], spotPolicy: FamilySpotPolicyFile? = nil) {
        self.version = version; self.updated = updated; self.products = products; self.hosts = hosts; self.campaigns = campaigns; self.contact = contact; self.spots = spots; self.spotPolicy = spotPolicy
    }

    enum CodingKeys: String, CodingKey { case version, updated, products, hosts, campaigns, contact, spots, spotPolicy = "spot_policy" }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        updated = try c.decode(String.self, forKey: .updated)
        products = try c.decode([String: FamilyProduct].self, forKey: .products)
        hosts = try c.decode([String: FamilyHost].self, forKey: .hosts)
        campaigns = try c.decode([FamilyCampaign].self, forKey: .campaigns)
        contact = (try? c.decodeIfPresent(FamilyContact.self, forKey: .contact)) ?? nil
        spots = ((try? c.decodeIfPresent([Lossy<FamilySpotCampaign>].self, forKey: .spots)) ?? nil)?.compactMap(\.value) ?? []
        spotPolicy = (try? c.decodeIfPresent(FamilySpotPolicyFile.self, forKey: .spotPolicy)) ?? nil
    }

    public static func decode(_ data: Data) throws -> FamilyRegistry {
        try JSONDecoder().decode(FamilyRegistry.self, from: data)
    }
}

/// 数组里一条解不出只丢这一条
private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from d: Decoder) throws { value = try? T(from: d) }
}

public enum FamilyPlatform: String, Codable, Sendable { case ios, mac, mas }

public struct FamilyProduct: Codable, Equatable, Sendable {
    public var platform: FamilyPlatform
    public var onSale: Bool
    public var paid: Bool
    public var name: [String: String]
    public var tagline: [String: String]
    public var icon: String
    public var storeId: String?
    public var site: [String: String]
    public var bundleIds: [String]
    public var urlScheme: String?
    /// nil = 所有界面语言；["en"] = 仅非中文界面（只有英文的产品）
    public var languages: [String]?
    public var regionsExclude: [String]

    enum CodingKeys: String, CodingKey {
        case platform, paid, name, tagline, icon, site, languages
        case onSale = "on_sale", storeId = "store_id", bundleIds = "bundle_ids", urlScheme = "url_scheme", regionsExclude = "regions_exclude"
    }

    public init(platform: FamilyPlatform, onSale: Bool = true, paid: Bool = false, name: [String: String], tagline: [String: String],
                icon: String = "", storeId: String? = nil, site: [String: String] = [:], bundleIds: [String] = [],
                urlScheme: String? = nil, languages: [String]? = nil, regionsExclude: [String] = []) {
        self.platform = platform; self.onSale = onSale; self.paid = paid; self.name = name; self.tagline = tagline
        self.icon = icon; self.storeId = storeId; self.site = site; self.bundleIds = bundleIds
        self.urlScheme = urlScheme; self.languages = languages; self.regionsExclude = regionsExclude
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        platform = try c.decode(FamilyPlatform.self, forKey: .platform)
        onSale = try c.decodeIfPresent(Bool.self, forKey: .onSale) ?? true
        paid = try c.decodeIfPresent(Bool.self, forKey: .paid) ?? false
        name = try c.decodeIfPresent([String: String].self, forKey: .name) ?? [:]
        tagline = try c.decodeIfPresent([String: String].self, forKey: .tagline) ?? [:]
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? ""
        storeId = try c.decodeIfPresent(String.self, forKey: .storeId)
        site = try c.decodeIfPresent([String: String].self, forKey: .site) ?? [:]
        bundleIds = try c.decodeIfPresent([String].self, forKey: .bundleIds) ?? []
        urlScheme = try c.decodeIfPresent(String.self, forKey: .urlScheme)
        languages = try c.decodeIfPresent([String].self, forKey: .languages)
        regionsExclude = try c.decodeIfPresent([String].self, forKey: .regionsExclude) ?? []
    }
}

public struct FamilyCandidate: Codable, Equatable, Sendable {
    public var key: String
    public var weight: Int
    /// 主卡专用句（可选，zh / en）：这一对「宿主 → 目标」在主卡那一行用它；没有就用目标产品的列表句 tagline。老客户端忽略。
    public var pitch: [String: String]?
    public init(key: String, weight: Int, pitch: [String: String]? = nil) { self.key = key; self.weight = weight; self.pitch = pitch }
}

public struct FamilyHost: Codable, Equatable, Sendable {
    public var platform: FamilyPlatform
    public var position: String          // "top" | "bottom"
    public var enabled: Bool
    public var candidates: [FamilyCandidate]
    public init(platform: FamilyPlatform, position: String = "top", enabled: Bool = true, candidates: [FamilyCandidate]) {
        self.platform = platform; self.position = position; self.enabled = enabled; self.candidates = candidates
    }
}

/// 活动：某款新上架时，在 `from`～`until`（含，格式 yyyy-MM-dd）内在所有宿主里置顶
public struct FamilyCampaign: Codable, Equatable, Sendable {
    public var target: String
    public var from: String?
    public var until: String
    public init(target: String, from: String? = nil, until: String) { self.target = target; self.from = from; self.until = until }
}

/// 界面语言只分两类：简繁中文 → "zh"，其余 → "en"（登记表只有这两套文案）
public func familyLanguageClass(_ ui: String) -> String { ui.lowercased().hasPrefix("zh") ? "zh" : "en" }

/// 简体中文界面（zh、zh-Hans、zh-CN、zh-SG）；繁体（zh-Hant、zh-TW、zh-HK、zh-MO）不算
public func familyIsSimplifiedChinese(_ ui: String) -> Bool {
    let l = ui.lowercased()
    guard l.hasPrefix("zh") else { return false }
    return !(l.contains("hant") || l.contains("-tw") || l.contains("-hk") || l.contains("-mo"))
}

extension FamilyProduct {
    public func localizedName(_ ui: String) -> String { name[familyLanguageClass(ui)] ?? name["en"] ?? "" }
    public func localizedTagline(_ ui: String) -> String { tagline[familyLanguageClass(ui)] ?? tagline["en"] ?? "" }
}
