import Foundation

/// 开放目录里还没有的 App，常新自己从 App 身上找它的官网（12-24 作者「这个问题不只是我电脑里出现的问题，
/// 你要考虑如果其他用户遇到了这个问题，他们怎么解决」）。
/// 线索都在 App 包里：Info.plist 里写着的网址，和 Bundle ID 反过来的域名（com.maokebing.mfiles → maokebing.com）。
/// 候选网址要真的打得开、标题里要有这个 App 的名字、页面要像个 Mac 软件的官网才认；认不出来就不给，界面上留「搜它的官网」。
/// 只访问这个 App 开发者自己的域名，不经过我们的服务器。结果存本机 30 天（找不到的 7 天后再试；没连上的不记）。
public final class SiteFinder: @unchecked Sendable {
    public static let shared = SiteFinder(file: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("dev.local.freshen").appendingPathComponent("found-sites.json"))

    struct Found: Codable { var home: String?; var at: Date }
    private let file: URL?
    private let lock = NSLock()
    private var cache: [String: Found] = [:]
    private var loaded = false
    /// 同一个网址一轮里只取一次（同一家开发者的几个 App 共用）
    private var inflight: [URL: Task<String?, Never>] = [:]

    /// 自己的会话：整个请求最多 8 秒，不计入更新源的健康统计
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 6; c.timeoutIntervalForResource = 8
        c.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: c)
    }()
    /// 取网页：没连上返回 nil；连上了但不能用（出错状态、跳到了别的域名）返回空串。测试里换成假的
    public var fetch: @Sendable (URL) async -> String? = { url in
        var req = URLRequest(url: url)
        req.setValue("text/html", forHTTPHeaderField: "Accept")
        guard let (d, resp) = try? await SiteFinder.session.data(for: req) else { return nil }
        guard let h = resp as? HTTPURLResponse, (200..<300).contains(h.statusCode),
              let from = url.host, let to = h.url?.host, SiteFinder.root(from) == SiteFinder.root(to) else { return "" }
        return String(decoding: d.prefix(600_000), as: UTF8.self)
    }

    public init(file: URL?) { self.file = file }

    /// 不是厂商自己的域名：代码托管、打包模板、占位符
    static let generic: Set<String> = ["github", "gitlab", "electron", "example", "apple", "yourcompany", "company", "mycompany", "tauri",
                                       "erb", "app", "test", "demo", "google", "microsoft", "developer", "simulatedgreg", "flutter", "qt", "java", "python"]
    /// 内网和保留的后缀，不去连
    static let reserved: Set<String> = ["local", "localhost", "lan", "internal", "intranet", "test", "example", "invalid", "home", "corp", "private", "localdomain"]
    /// 这些后缀下面一段才是主人：国家二级域名，和按子域名分给用户的托管站
    static let wide: Set<String> = ["com.cn", "net.cn", "org.cn", "co.uk", "co.jp", "com.au", "com.tw", "com.hk", "com.br", "co.kr", "com.sg", "co.nz",
                                    "com.mx", "co.in", "com.tr", "github.io", "gitee.io", "gitlab.io", "pages.dev", "vercel.app", "netlify.app", "web.app"]
    static func norm(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
    /// 主域名（a.b.example.com → example.com，someone.github.io 保留三段）
    static func root(_ host: String) -> String {
        let parts = host.lowercased().split(separator: ".")
        guard parts.count >= 2 else { return host.lowercased() }
        return parts.suffix(wide.contains(parts.suffix(2).joined(separator: ".")) ? 3 : 2).joined(separator: ".")
    }
    static func usableHost(_ h: String) -> Bool {
        let parts = h.split(separator: ".")
        guard parts.count >= 2, !h.contains(":"), let last = parts.last else { return false }
        return !last.allSatisfy(\.isNumber) && !reserved.contains(String(last)) && last.count >= 2
    }

    /// 候选网址，最像的在前。纯函数，单测直接测。
    public static func candidates(bundleID: String, plistURLs: [String]) -> [URL] {
        var out: [URL] = []
        func add(_ s: String) {
            if let u = URL(string: s), u.scheme == "https", let h = u.host, usableHost(h), !wide.contains(h), !out.contains(u) { out.append(u) }
        }
        for s in plistURLs {
            guard let u = URL(string: s), let h = u.host?.lowercased(), u.scheme == "https" || u.scheme == "http", usableHost(h) else { continue }
            // 更新地址常挂在对象存储和 GitHub 上，不是官网
            if ["amazonaws.com", "aliyuncs.com", "myqcloud.com", "githubusercontent.com", "apple.com", "cloudfront.net", "r2.dev", "blob.core.windows.net"].contains(where: { h.hasSuffix($0) }) { continue }
            if h == "github.com" {
                let p = u.path.split(separator: "/")
                if p.count >= 2 { add("https://github.com/\(p[0])/\(p[1])") }
                continue
            }
            // 去掉 update. / api. / download. 这类前缀，取主域名
            add("https://" + root(h) + "/")
        }
        let p = bundleID.lowercased().split(separator: ".").map(String.init)
        if p.count >= 3, ["com", "io"].contains(p[0]), p[1] == "github" {
            add("https://github.com/\(p[2])")
        } else if p.count >= 2, (2...8).contains(p[0].count), p[0].allSatisfy(\.isLetter), !reserved.contains(p[0]), !generic.contains(p[1]), p[1].count >= 2,
                  p[1].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) {
            add("https://\(p[1]).\(p[0])/")
            add("https://www.\(p[1]).\(p[0])/")
        }
        return out
    }

    static func strip(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"(?is)<(script|style|noscript)\b.*?</\1>"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?s)<[^>]+>"#, with: " ", options: .regularExpression)
        return s.lowercased()
    }
    /// 标题、一级标题和页面自述（og:title / og:site_name / description）
    static func headline(_ html: String) -> String {
        var out = ""
        for pat in [#"(?is)<title[^>]*>(.*?)</title>"#, #"(?is)<h1[^>]*>(.*?)</h1>"#,
                    #"(?is)<meta[^>]+(?:property|name)=["'](?:og:title|og:site_name|description|og:description|application-name)["'][^>]*>"#] {
            guard let re = try? NSRegularExpression(pattern: pat) else { continue }
            for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)).prefix(6) {
                if let r = Range(m.range, in: html) { out += " " + html[r] }
            }
        }
        return out
    }
    static func isCJK(_ s: String) -> Bool { s.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) } }

    /// 页面是不是这个 App 的官网：标题或页面自述里有它的名字（去掉空格和符号后比；英文名少于 4 个字符、中日韩名少于 2 个字的不认），
    /// 正文还得像个 Mac 软件的页面。host 的主体和名字一样时（helio.com 对 Helio），名字这一条等于没验，正文必须明说 Mac。
    public static func mentions(_ html: String, names: [String], host: String? = nil) -> Bool {
        let cut = String(html.prefix(400_000))
        let head = norm(headline(cut))
        let ok = names.map(norm).filter { $0.count >= (isCJK($0) ? 2 : 4) }
        guard ok.contains(where: { head.contains($0) }) else { return false }
        let body = strip(cut)
        let mac = body.range(of: #"(?<![a-z])mac(os)?(?![a-z])|os x|\.dmg|apple silicon"#, options: .regularExpression) != nil
        let label = host.map { norm(String(root($0).split(separator: ".").first ?? "")) } ?? ""
        if ok.allSatisfy({ $0 == label }) { return mac }
        return mac || body.range(of: #"(?<![a-z])downloads?(?![a-z])|下载|下載|ダウンロード|다운로드|app store"#, options: .regularExpression) != nil
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let f = file, let d = try? Data(contentsOf: f), let m = try? JSONDecoder().decode([String: Found].self, from: d) else { return }
        cache = m
    }
    private func save() {
        guard let f = file, let d = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: f, options: .atomic)
    }
    private func page(_ u: URL) async -> String? {
        let t: Task<String?, Never> = lock.withLock {
            if let t = inflight[u] { return t }
            let f = fetch
            let t = Task { await f(u) }
            inflight[u] = t
            return t
        }
        return await t.value
    }
    /// 一轮检查结束时清掉本轮取过的网页
    public func endRun() { lock.withLock { inflight.removeAll() } }

    public func find(_ app: InstalledApp) async -> URL? {
        let key = app.bundleID.lowercased()
        let hit: Found? = lock.withLock { load(); return cache[key] }
        let old = hit?.home.flatMap(URL.init(string:))
        if let h = hit, Date().timeIntervalSince(h.at) < (h.home == nil ? 7 : 30) * 86400 { return old }
        let plist = NSDictionary(contentsOf: app.url.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
        var urls: [String] = []
        for v in plist.values { if let s = v as? String, s.hasPrefix("http"), s.count < 300 { urls.append(s) } }
        let cands = Array(Self.candidates(bundleID: app.bundleID, plistURLs: urls.sorted()).prefix(4))
        // 几个候选一起取，按顺序认第一个对得上的
        let pages = await withTaskGroup(of: (Int, String?).self) { g -> [String?] in
            for (i, u) in cands.enumerated() { g.addTask { (i, await self.page(u)) } }
            var out = [String?](repeating: nil, count: cands.count)
            for await (i, p) in g { out[i] = p }
            return out
        }
        var found: URL? = nil
        for (u, html) in zip(cands, pages) {
            if let html, Self.mentions(html, names: [app.name, app.title], host: u.host) { found = u; break }
        }
        // 有候选却一个都没连上（断网、代理没开）：不记成「没有官网」，原来找到过的照旧用
        if found == nil, !cands.isEmpty, pages.allSatisfy({ $0 == nil }) { return old }
        lock.withLock { cache[key] = Found(home: found?.absoluteString, at: Date()); save() }
        return found
    }
}
