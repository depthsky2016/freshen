import Foundation
import Network
import Security
import SystemConfiguration

// 第五十轮（2027-01-01 作者「IP 地址的纯净度查询，对于主流 AI 服务的可访问度之类的」）。
// 三样都要连外面，所以都是用户点了才查；数据来源、授权和判定口径见 docs/product-thinking.md 第五十轮。

// MARK: - 这个 IP 干不干净

/// proxycheck.io 对一个 IP 的记录。只是一家的说法，界面上要写明
public struct IPRecord: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case home, mobile, business, hosting }
    public enum Mark: String, Codable, Sendable { case vpn, proxy, tor, hacked, scraper, attacks }
    public enum Grade: String, Codable, Sendable { case clean, unknown, known, bad }
    public var ip: String, provider: String?, country: String?, kind: Kind?, marks: [Mark] = [], risk: Int?
    public init(ip: String, provider: String? = nil, country: String? = nil, kind: Kind? = nil, marks: [Mark] = [], risk: Int? = nil) {
        self.ip = ip; self.provider = provider; self.country = country; self.kind = kind; self.marks = marks; self.risk = risk
    }

    /// 有作恶记录或风险分高的算容易被拦；认得出是机房、VPN、代理的，有的网站会多验证一步；什么都没有才说干净
    public var grade: Grade {
        if marks.contains(where: { [.tor, .hacked, .scraper, .attacks].contains($0) }) || (risk ?? 0) >= 67 { return .bad }
        if marks.contains(.vpn) || marks.contains(.proxy) || kind == .hosting || (risk ?? 0) >= 34 { return .known }
        return kind == nil || risk == nil ? .unknown : .clean
    }

    public enum Failure: Error, Equatable, Sendable { case notIP, inside, limit, badKey, offline }

    /// 能查的公网地址；内网、本机地址查了也没有意义
    public static func usable(_ s: String) -> Result<String, Failure> {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let v = IPv4Address(t), t.split(separator: ".").count == 4 {
            let b = [UInt8](v.rawValue)
            let inside = b[0] == 10 || b[0] == 127 || b[0] == 0 || b[0] >= 224 || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254) || (b[0] == 100 && (64...127).contains(b[1]))
            return inside ? .failure(.inside) : .success(t)
        }
        if !t.contains("%"), t.contains(":"), let v = IPv6Address(t) {
            let b = [UInt8](v.rawValue)
            // 公网的 v6 都在 2000::/3
            return b[0] & 0xE0 == 0x20 ? .success(t) : .failure(.inside)
        }
        return .failure(.notIP)
    }

    public static func parse(_ d: Data, ip: String) -> Result<IPRecord, Failure> {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return .failure(.offline) }
        guard let r = (o[ip] ?? o.first { IPv4Address($0.key) != nil || IPv6Address($0.key) != nil }?.value) as? [String: Any] else {
            let m = (o["message"] as? String ?? "").lowercased()
            if m.contains("no valid ip") { return .failure(.inside) }
            return .failure(m.contains("key") && !m.contains("limit") && !m.contains("exceed") && !m.contains("exhaust") ? .badKey : o["status"] as? String == "denied" || m.contains("limit") || m.contains("exceed") || m.contains("exhaust") ? .limit : .offline)
        }
        let n = r["network"] as? [String: Any], x = r["detections"] as? [String: Any], l = r["location"] as? [String: Any]
        var out = IPRecord(ip: ip, provider: (n?["provider"] as? String) ?? (n?["organisation"] as? String), country: l?["country_code"] as? String, risk: (x?["risk"] as? NSNumber)?.intValue)
        switch (n?["type"] as? String)?.lowercased() { case "residential": out.kind = .home; case "wireless": out.kind = .mobile; case "business": out.kind = .business; case "hosting": out.kind = .hosting; default: break }
        if x?["hosting"] as? Bool == true { out.kind = .hosting }
        for (k, m) in [("vpn", Mark.vpn), ("proxy", .proxy), ("tor", .tor), ("compromised", .hacked), ("scraper", .scraper)] where x?[k] as? Bool == true { out.marks.append(m) }
        if let a = r["attack_history"] as? [String: Any], !a.isEmpty { out.marks.append(.attacks) }
        return .success(out)
    }

    /// 从这台 Mac 直接问，不经过常新的服务器（对方的条款也这么要求）。tag=0：不让它按标签记下这次查询
    public static func look(_ s: String) async -> Result<IPRecord, Failure> {
        let ip: String
        switch usable(s) { case .success(let v): ip = v; case .failure(let e): return .failure(e) }
        var c = URLComponents(string: "https://proxycheck.io/v3/")!
        c.path += ip; c.queryItems = [.init(name: "tag", value: "0")]
        let key = Secret.get(.proxycheck)
        if let key { c.queryItems?.append(.init(name: "key", value: key)) }
        guard let u = c.url, let (d, _) = try? await Reach.session.data(for: Reach.request(u)) else { return .failure(.offline) }
        return parse(d, ip: ip)
    }
}

/// 用户自己填的密钥，放系统钥匙串
public enum Secret: String, Sendable {
    case proxycheck
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.local.freshen.keys", kSecAttrAccount as String: rawValue] }
    public static func get(_ s: Secret) -> String? {
        var q = s.query, out: CFTypeRef?
        q[kSecReturnData as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8).flatMap { $0.isEmpty ? nil : $0 }
    }
    @discardableResult public static func set(_ s: Secret, _ v: String) -> Bool {
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(s.query as CFDictionary)
        guard !t.isEmpty else { return true }
        return SecItemAdd(s.query.merging([kSecValueData as String: Data(t.utf8)]) { a, _ in a } as CFDictionary, nil) == errSecSuccess
    }
}

/// 和浏览器一样按系统的网络设置走（代理、VPN 都算上），不带 Cookie、不留缓存
enum Reach {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 9; c.timeoutIntervalForResource = 14; c.httpShouldSetCookies = false; c.urlCache = nil
        return URLSession(configuration: c)
    }()
    static func request(_ u: URL, method: String = "GET") -> URLRequest {
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 9)
        r.httpMethod = method; r.setValue("Freshen", forHTTPHeaderField: "User-Agent")
        return r
    }
}

// MARK: - 主流 AI 服务

public enum AIReach {
    public enum Service: String, Codable, CaseIterable, Sendable {
        case chatgpt, claude, gemini, copilot, grok, perplexity, deepseek, doubao, kimi, mistral
        public var site: String {
            switch self {
            case .chatgpt: return "https://chatgpt.com/"
            case .claude: return "https://claude.ai/"
            case .gemini: return "https://gemini.google.com/"
            case .copilot: return "https://copilot.microsoft.com/"
            case .grok: return "https://grok.com/"
            case .perplexity: return "https://www.perplexity.ai/"
            case .deepseek: return "https://chat.deepseek.com/"
            case .doubao: return "https://www.doubao.com/"
            case .kimi: return "https://www.kimi.com/"
            case .mistral: return "https://chat.mistral.ai/"
            }
        }
        /// 问哪个网址：有 trace 的能看出它眼里你在哪个国家；豆包、Kimi 的首页不理普通请求，问一个小文件
        var probe: String {
            switch self {
            case .chatgpt, .claude, .grok, .perplexity: return site + "cdn-cgi/trace"
            case .doubao: return site + "robots.txt"
            case .kimi: return site + "favicon.ico"
            default: return site
            }
        }
        var traced: Bool { probe.hasSuffix("trace") }
        /// 官方写明的可用地区；没有公开名单的是 nil，只说连不连得上
        var regions: Set<String>? { self == .chatgpt ? AIReach.openai : self == .claude ? AIReach.anthropic : nil }
        var status: String? {
            switch self {
            case .chatgpt: return "https://status.openai.com/api/v2/status.json"
            case .claude: return "https://status.claude.com/api/v2/status.json"
            case .perplexity: return "https://status.perplexity.com/api/v2/status.json"
            case .mistral: return "https://status.mistral.ai/api/v2/status.json"
            default: return nil
            }
        }
        public static func list(chinese: Bool) -> [Service] {
            [.chatgpt, .claude, .gemini, .copilot, .grok, .perplexity, .deepseek] + (chinese ? [.doubao, .kimi] : [.mistral])
        }
    }
    /// open：地区在官方名单里、也连得上；reached：连得上，官方没有公开名单或看不出地区；region：官方不支持这个地区；cut：连不上
    public enum State: String, Codable, Sendable { case open, reached, region, cut }
    /// 官方状态页说的
    public enum Trouble: String, Codable, Sendable { case some, down }
    public struct Found: Codable, Hashable, Sendable, Identifiable {
        public let service: Service; public var state: State, country: String?, ms: Int?, trouble: Trouble?
        public var id: String { service.rawValue }
        public init(_ s: Service, _ state: State, country: String? = nil, ms: Int? = nil, trouble: Trouble? = nil) { service = s; self.state = state; self.country = country; self.ms = ms; self.trouble = trouble }
    }
    public struct Facts: Sendable {
        public var code: Int?, country: String?, refused = false
        public init(code: Int? = nil, country: String? = nil, refused: Bool = false) { self.code = code; self.country = country; self.refused = refused }
    }
    /// 403 是它的人机验证页，算连上了；5xx 是没给出东西
    public static func judge(_ s: Service, _ f: Facts) -> State {
        if f.refused || f.code == 451 { return .region }
        guard let c = f.code, c < 500 else { return .cut }
        guard let r = s.regions, let l = f.country else { return .reached }
        return r.contains(l) ? .open : .region
    }
    /// 几家看到的不是同一个国家：代理按网站分流时常见
    public static func split(_ l: [Found]) -> Bool { Set(l.compactMap(\.country)).count > 1 }

    static func trouble(_ d: Data) -> Trouble? {
        let s = ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["status"] as? [String: Any])?["indicator"] as? String
        return s == "major" || s == "critical" ? .down : s == "minor" ? .some : nil
    }

    public static func look(_ s: Service) async -> Found {
        async let bad: Trouble? = { guard let u = s.status.flatMap(URL.init(string:)), let (d, _) = try? await Reach.session.data(for: Reach.request(u)) else { return nil }; return trouble(d) }()
        async let refused = refuses(s)
        var f = Facts(), ms: Int?
        let t = Date()
        if let (d, r) = try? await Reach.session.data(for: Reach.request(URL(string: s.probe)!)) {
            ms = Int(Date().timeIntervalSince(t) * 1000)
            f.code = (r as? HTTPURLResponse)?.statusCode
            if s.traced { f.country = NetInfo.trace(String(decoding: d, as: UTF8.self))?.country }
        }
        f.refused = await refused
        let state = judge(s, f)
        return Found(s, state, country: f.country, ms: state == .cut ? nil : ms, trouble: await bad)
    }
    /// 官方自己的说法，比对名单更准
    static func refuses(_ s: Service) async -> Bool {
        switch s {
        case .chatgpt:
            guard let (d, _) = try? await Reach.session.data(for: Reach.request(URL(string: "https://api.openai.com/compliance/cookie_requirements")!)) else { return false }
            return String(decoding: d, as: UTF8.self).contains("unsupported_country")
        case .claude:
            guard let (_, r) = try? await Reach.session.data(for: Reach.request(URL(string: s.site)!)) else { return false }
            return r.url?.absoluteString.contains("app-unavailable-in-region") == true
        default: return false
        }
    }

    /// 上次查的：只记结论，不记 IP
    public struct Last: Codable, Sendable { public var found: [Found], at: Date; public init(found: [Found], at: Date) { self.found = found; self.at = at } }
    public static var last: Last? {
        get { UserDefaults.standard.data(forKey: "aiReachLast").flatMap { try? JSONDecoder().decode(Last.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "aiReachLast") }
    }

    private static func set(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    /// help.openai.com/en/articles/7947663，2026-12 读
    static let openai = set("AL DZ AF AX AD AO AG AR AM AW AU AT AZ BS BH BD BB BE BZ BM BJ BT BO BA BW BR BN BG BF BI CV KH CM CA KY CF TD CL CO KM CG CD CR CI HR CY CZ DK DJ DM DO EC EG SV GQ ER EE SZ ET FO FJ FI FR GF PF TF GA GM GE DE GH GR GD GL GT GP GN GW GY HT VA HN HU IS IN ID IQ IE IL IT JM JP JO KZ KE KI KW KG LA LV LB LS LR LY LI LT LU MG MW MY MV ML MT MH MQ MR MU YT MX FM MD MC MN ME MA MZ MM NA NR NP NL NC NZ NI NE NG MK NO OM PK PW PS PA PG PY PE PH PL PT QA RE RO RW BL SH KN LC MF PM VC WS SM ST SA SN RS SC SL SG SK SI SB SO ZA KR SS ES LK SR SE CH SD SJ TW TJ TZ TH TL TG TO TT TN TR TM TV UG UA AE GB US UY UZ VU VN WF YE ZM ZW GI")
    /// anthropic.com/supported-countries，2026-11-12 起的那份；领地随所属国，一并写上
    static let anthropic = set("AL DZ AD AO AG AR AM AU AT AZ BS BH BD BB BE BZ BJ BT BO BA BW BR BN BG BF BI CV KH CM CA CF TD CL CO KM CG CD CR CI HR CY CZ DK DJ DM DO EC EG SV GQ ER EE SZ ET FJ FI FR GA GM GE DE GH GR GD GT GN GW GY HT HN HU IS IN ID IQ IE IL IT JM JP JO KZ KE KI KW KG LA LV LB LS LR LY LI LT LU MG MW MY MV ML MT MH MR MU MX FM MD MC MN ME MA MZ NA NR NP NL NZ NI NE NG MK NO OM PK PW PS PA PG PY PE PH PL PT QA RO RW KN LC VC WS SM ST SA SN RS SC SL SG SK SI SO SB ZA KR SS ES LK SD SR SE CH TW TJ TZ TH TL TG TO TT TN TR TM TV UG UA AE GB US UY UZ VU VA VN ZM ZW AX AW BM KY FO GF PF GP GL MQ YT NC RE BL MF PM WF SJ GI PR GU VI AS MP IM JE GG CW SX BQ")
}

// MARK: - 某个网站打不开，是它的事还是我的事

public enum SiteCheck {
    public enum Result: Hashable, Sendable {
        case fine(ms: Int), missing, refused(Int), broken(Int), noName, badCert, silent, mine, notSite
        /// 问题在它那边
        public var theirs: Bool { switch self { case .refused, .broken, .badCert, .missing: return true; default: return false } }
    }
    /// 粘进来的多半是整条网址，也可能只有域名；只留域名和路径，去掉问号后面的
    public static func url(_ s: String) -> URL? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" "), t.count < 2000 else { return nil }
        if let r = t.range(of: "://") { guard ["http", "https"].contains(t[..<r.lowerBound].lowercased()) else { return nil }; t = String(t[r.upperBound...]) }
        guard var c = URLComponents(string: "https://" + t), let h = c.host, h.contains("."), !h.hasPrefix("."), !h.hasSuffix(".") else { return nil }
        c.query = nil; c.fragment = nil; c.user = nil; c.password = nil
        return c.url
    }
    public struct Facts: Sendable {
        public var code: Int?, ms = 0, error: URLError.Code?, online = true
        public init(code: Int? = nil, ms: Int = 0, error: URLError.Code? = nil, online: Bool = true) { self.code = code; self.ms = ms; self.error = error; self.online = online }
    }
    public static func judge(_ f: Facts) -> Result {
        if let c = f.code {
            switch c {
            case 404, 410: return .missing
            case 401, 403, 429, 451: return .refused(c)
            case 500...: return .broken(c)
            default: return .fine(ms: f.ms)
            }
        }
        // 别的网站也打不开，就是这边的事
        if !f.online { return .mine }
        switch f.error {
        case .cannotFindHost, .dnsLookupFailed: return .noName
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot: return .badCert
        // 握手断开不算证书问题：开着代理时，不存在的网址也是断在这一步（2027-01-01 实测）
        default: return .silent
        }
    }
    public static func run(_ s: String) async -> Result {
        guard let u = url(s) else { return .notSite }
        async let web = NetCheck.page()
        var f = Facts(); let t = Date()
        do {
            var (_, r) = try await Reach.session.bytes(for: Reach.request(u))
            // 有的网站不理不像浏览器的请求：换成浏览器的样子再问一次，免得冤枉它
            if let c = (r as? HTTPURLResponse)?.statusCode, c == 403 || c == 405 || c >= 500 {
                var q = Reach.request(u); q.setValue(DownloadHints.browserUA, forHTTPHeaderField: "User-Agent")
                if let (_, again) = try? await Reach.session.bytes(for: q) { r = again }
            }
            f.code = (r as? HTTPURLResponse)?.statusCode; f.ms = Int(Date().timeIntervalSince(t) * 1000)
        } catch { f.error = (error as? URLError)?.code }
        f.online = f.code != nil ? true : await web != nil
        return judge(f)
    }
}

// MARK: - 现在用得上哪几个

/// 工具多了以后，按这台 Mac 现在的样子挑几个说一句；用过、关掉的不再出现
public enum ToolTip: String, CaseIterable, Sendable {
    case signal, exit, ai, drives, wrap, menubar
    public struct Facts: Sendable {
        public var weak = false, tunnel = false, drives = 0, open = 0, hour = 12, used = 0
        public init(weak: Bool = false, tunnel: Bool = false, drives: Int = 0, open: Int = 0, hour: Int = 12, used: Int = 0) {
            self.weak = weak; self.tunnel = tunnel; self.drives = drives; self.open = open; self.hour = hour; self.used = used
        }
    }
    public static func pick(_ f: Facts, gone: Set<String>, limit: Int = 2) -> [ToolTip] {
        var l: [ToolTip] = []
        if f.weak { l.append(.signal) }
        if f.tunnel { l += [.ai, .exit] }
        if f.drives > 0 { l.append(.drives) }
        if f.open >= 8, f.hour >= 17 || f.hour < 4 { l.append(.wrap) }
        // 在主窗口里用过两样了，才说菜单栏里也有
        if f.used >= 2 { l.append(.menubar) }
        return Array(l.filter { !gone.contains($0.rawValue) }.prefix(limit))
    }
}
