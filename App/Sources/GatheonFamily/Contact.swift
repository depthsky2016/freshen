import Foundation

/// 登记表顶层 `contact`：作者的联系方式（11-30 起只有 `wechat`）。
/// 解码刻意宽松：缺 `contact`、缺任何子键、子键类型不对，都只会让对应字段取默认值，绝不让整张登记表解析失败。
public struct FamilyContact: Codable, Equatable, Sendable {
    public var wechat: FamilyWeChat?
    public init(wechat: FamilyWeChat? = nil) { self.wechat = wechat }

    enum CodingKeys: String, CodingKey { case wechat }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        wechat = (try? c.decodeIfPresent(FamilyWeChat.self, forKey: .wechat)) ?? nil
    }
}

/// 点击行为：`direct` = 复制微信号并尝试打开微信；`page` = 用系统浏览器打开中转页。
public enum FamilyWeChatMode: String, Codable, Equatable, Sendable { case direct, page }

public struct FamilyWeChatModeConfig: Codable, Equatable, Sendable {
    public var `default`: FamilyWeChatMode
    /// 产品键 → 走 `page` 的设备百分比（0…100）
    public var split: [String: Int]
    public init(default: FamilyWeChatMode = .direct, split: [String: Int] = [:]) { self.default = `default`; self.split = split }

    enum CodingKeys: String, CodingKey { case `default`, split }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let raw = (try? c.decodeIfPresent(String.self, forKey: .default)) ?? nil
        self.default = raw.flatMap(FamilyWeChatMode.init(rawValue:)) ?? .direct
        var s: [String: Int] = [:]
        if let m = (try? c.decodeIfPresent([String: LenientInt].self, forKey: .split)) ?? nil {
            for (k, v) in m { if let n = v.value { s[k] = min(max(n, 0), 100) } }
        }
        split = s
    }
}

/// 卡片文案（各含 zh / en，可缺）。缺省用内置默认。
public struct FamilyWeChatCard: Codable, Equatable, Sendable {
    public var title: [String: String]
    public var line: [String: String]
    public init(title: [String: String] = [:], line: [String: String] = [:]) { self.title = title; self.line = line }

    enum CodingKeys: String, CodingKey { case title, line }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        title = Self.text(c, .title); line = Self.text(c, .line)
    }
    /// 接受 `{"zh":"…"}` 或直接一个字符串（当作 zh）
    private static func text(_ c: KeyedDecodingContainer<CodingKeys>, _ k: CodingKeys) -> [String: String] {
        if let m = (try? c.decodeIfPresent([String: String].self, forKey: k)) ?? nil { return m.filter { !$0.value.isEmpty } }
        if let s = (try? c.decodeIfPresent(String.self, forKey: k)) ?? nil, !s.isEmpty { return ["zh": s] }
        return [:]
    }
}

public struct FamilyWeChat: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var id: String
    public var qr: String
    public var name: String
    public var page: String
    public var mode: FamilyWeChatModeConfig
    /// 目前只在 Mac 端 / 网页用；`true`、字符串（非空）都算真
    public var searchHint: Bool
    public var card: FamilyWeChatCard?
    /// 远程关掉的位置：`claimed`（全家）或 `screenstack.claimed`（只关一款）。`settings` 不受它影响，要关用 `enabled`。
    public var off: [String]
    /// 各时刻那句话的远程覆盖：时刻名 → 简体中文。缺省用内置文案。
    public var moments: [String: String]

    enum CodingKeys: String, CodingKey { case enabled, id, qr, name, page, mode, card, off, moments, searchHint = "search_hint" }

    public init(enabled: Bool = false, id: String = "", qr: String = "", name: String = "", page: String = "",
                mode: FamilyWeChatModeConfig = .init(), searchHint: Bool = false, card: FamilyWeChatCard? = nil,
                off: [String] = [], moments: [String: String] = [:]) {
        self.enabled = enabled; self.id = id; self.qr = qr; self.name = name; self.page = page
        self.mode = mode; self.searchHint = searchHint; self.card = card; self.off = off; self.moments = moments
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        enabled = ((try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? nil) ?? false
        id = ((try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil) ?? ""
        qr = ((try? c.decodeIfPresent(String.self, forKey: .qr)) ?? nil) ?? ""
        name = ((try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil) ?? ""
        page = ((try? c.decodeIfPresent(String.self, forKey: .page)) ?? nil) ?? ""
        mode = ((try? c.decodeIfPresent(FamilyWeChatModeConfig.self, forKey: .mode)) ?? nil) ?? .init()
        if let b = (try? c.decodeIfPresent(Bool.self, forKey: .searchHint)) ?? nil { searchHint = b }
        else if let s = (try? c.decodeIfPresent(String.self, forKey: .searchHint)) ?? nil { searchHint = !s.isEmpty }
        else { searchHint = false }
        card = (try? c.decodeIfPresent(FamilyWeChatCard.self, forKey: .card)) ?? nil
        off = ((try? c.decodeIfPresent([String].self, forKey: .off)) ?? nil) ?? []
        moments = ((try? c.decodeIfPresent([String: String].self, forKey: .moments)) ?? nil) ?? [:]
    }
}

/// 数字解不出（比如写成了字符串）时只丢这一项，不连累整个 split。
private struct LenientInt: Decodable {
    let value: Int?
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let i = try? c.decode(Int.self) { value = i }
        else if let f = try? c.decode(Double.self) { value = Int(f) }
        else { value = nil }
    }
}

// MARK: - 纯函数：显示条件、分桶、文案、链接

/// 内置默认文案（登记表 `card` 缺省时用）。卡片上不写任何奖励。
public enum FamilyWeChatDefaults {
    public static func title(_ ui: String) -> String { "作者的微信" }   // 简繁同形
    public static func line(_ ui: String) -> String { isTraditional(ui) ? "做這款 App 的人，有事直接找我" : "做这款 App 的人，有事直接找我" }

    static func isTraditional(_ ui: String) -> Bool { ui.lowercased().hasPrefix("zh") && !familyIsSimplifiedChinese(ui) }
}

extension FamilyWeChat {
    /// 是否显示这一行：开关开、微信号非空、界面是简体或繁体中文。
    public func isVisible(uiLanguage: String) -> Bool {
        enabled && !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && familyLanguageClass(uiLanguage) == "zh"
    }

    public func cardTitle(_ ui: String) -> String {
        if let t = card?.title["zh"], !t.isEmpty { return t }
        return FamilyWeChatDefaults.title(ui)
    }
    public func cardLine(_ ui: String) -> String {
        if let t = card?.line["zh"], !t.isEmpty { return t }
        return FamilyWeChatDefaults.line(ui)
    }

    /// 该设备在该产品的点击模式。`split[产品键]` 有值：分桶 `< N` 走 page，其余 direct；否则 `mode.default`。
    /// `page` 地址缺失或不是 https 时一律退回 direct（保证点了总有结果）。
    public func resolvedMode(productKey: String, deviceId: String) -> FamilyWeChatMode {
        var m = mode.default
        if let n = mode.split[productKey] {
            m = familyWeChatBucket(deviceId: deviceId, productKey: productKey) < n ? .page : .direct
        }
        if m == .page, pageURL(productKey: productKey, position: "top") == nil { return .direct }
        return m
    }

    /// 中转页地址，带 `?p=<产品键>&s=<位置>`（保留原有查询参数）。
    public func pageURL(productKey: String, position: String) -> URL? {
        guard var comps = URLComponents(string: page.trimmingCharacters(in: .whitespacesAndNewlines)),
              comps.scheme?.lowercased() == "https", let host = comps.host, !host.isEmpty else { return nil }
        var items = (comps.queryItems ?? []).filter { $0.name != "p" && $0.name != "s" }
        items.append(URLQueryItem(name: "p", value: productKey))
        items.append(URLQueryItem(name: "s", value: position))
        comps.queryItems = items
        return comps.url
    }
}

/// 稳定分桶 0…99：FNV-1a 64 位（不用 `hashValue`，它每次启动都变）。盐里带产品键和固定后缀，
/// 同一设备在同一产品每次结果相同，也不会和别的用途的分桶撞在一起。
public func familyWeChatBucket(deviceId: String, productKey: String) -> Int {
    var h: UInt64 = 0xcbf29ce484222325
    for b in "\(deviceId)|\(productKey)|wx".utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
    // 再混一次，让低位也分散
    h ^= h >> 33; h = h &* 0xff51afd7ed558ccd; h ^= h >> 33
    return Int(h % 100)
}

extension FamilyWeChat {
    /// 一次都没取到表时的兜底（刚装好、还没点「允许使用无线数据」）。只要取到过表，就完全以表为准，包括关掉和换号。
    public static let builtIn = FamilyWeChat(enabled: true, id: "sidegiants", qr: "https://gatheon.com/family/wechat-qr.png",
                                             name: "独立开发者作者", page: "https://sidegiants.com/wx")
    /// 宿主取联系方式一律走这里。`registry == nil` 才用兜底；表里没有 `contact` 视为关掉。
    public static func resolve(_ registry: FamilyRegistry?) -> FamilyWeChat? {
        guard let r = registry else { return builtIn }
        return r.contact?.wechat
    }
}

// MARK: - 时刻（设计 _research/2026-12-10-加微信转化设计.md 第二节：一个时刻给一个理由；App 内不写任何奖励）

/// 入口出现的那一刻。`rawValue` 同时是埋点里的位置名和登记表 `off` / `moments` 的键。
public enum FamilyWeChatMoment: String, CaseIterable, Sendable {
    case settings, claimed, failed, feedback, delighted

    /// 主动出现的（用户没去找它）才受「关掉后 30 天不再出现」约束；反馈页和设置页是用户自己走进去的。
    public var isProactive: Bool { self == .claimed || self == .failed || self == .delighted }

    func line(_ ui: String) -> String {
        let hant = FamilyWeChatDefaults.isTraditional(ui)
        switch self {
        case .settings: return FamilyWeChatDefaults.line(ui)
        case .claimed: return hant ? "領好了。下一款限免，我會先發在朋友圈。" : "领好了。下一款限免，我会先发在朋友圈。"
        case .failed: return hant ? "沒弄好？把截圖發我微信，我來修。" : "没弄好？把截图发我微信，我来修。"
        case .feedback: return hant ? "微信直接說，當天回。" : "微信直接说，当天回。"
        case .delighted: return hant ? "想要什麼功能，直接跟我說。" : "想要什么功能，直接跟我说。"
        }
    }
}

extension FamilyWeChat {
    public func momentLine(_ m: FamilyWeChatMoment, uiLanguage ui: String) -> String {
        // 远程覆盖只有简体；繁体界面仍用内置繁体，不混排
        if familyIsSimplifiedChinese(ui), let t = moments[m.rawValue], !t.isEmpty { return t }
        return m == .settings ? cardLine(ui) : m.line(ui)
    }

    /// 这一刻该不该出现入口。`dismissedAt` = 用户上次关掉主动入口的时间（各时刻共用一个）。
    public func shouldShow(_ m: FamilyWeChatMoment, productKey: String, uiLanguage: String, dismissedAt: Date?, now: Date = Date()) -> Bool {
        guard isVisible(uiLanguage: uiLanguage) else { return false }
        if m != .settings, off.contains(m.rawValue) || off.contains("\(productKey).\(m.rawValue)") { return false }
        guard m.isProactive, let d = dismissedAt else { return true }
        return now.timeIntervalSince(d) >= 30 * 86400
    }
}
