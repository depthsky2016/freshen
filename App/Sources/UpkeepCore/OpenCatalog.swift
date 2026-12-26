import Foundation
import Security

/// 开放目录：公开渠道（App Store、Sparkle、Electron、Homebrew）查不到的 App，按 Bundle ID 登记它的官网、最新版本和能机读的更新地址。
/// 数据是一个公开的 JSON（官网 /sources.json，源文件在公开仓库里，谁都能补）。常新启动后拉一次，存在本地。
/// 12-24 作者「所有 app 我们都能找到它的来源，或者它的起点」「去搜索引擎搜一下他们的官网地址，类似这些方案是肯定能找得到的」
public final class OpenCatalog: @unchecked Sendable {
    public struct Feed: Codable, Sendable, Hashable {
        public var type: String      // sparkle / electron / github
        public var url: String       // appcast 地址 / 放 latest-mac.yml 的目录 / owner/repo
    }
    public struct Entry: Codable, Sendable, Hashable {
        public var id: [String]              // Bundle ID（可以有几个：正式版、测试版）
        public var name: String
        public var home: String?             // 官网
        public var download: String?         // 下载页
        public var latest: String?           // 最新版本号（官网上看得到的）
        public var date: String?             // 发布日期 YYYY-MM-DD
        public var checked: String?          // 我们核对这个版本号的日期 YYYY-MM-DD
        public var feed: Feed?
        public var selfUpdates: Bool?        // App 自己会更新
        public var ended: Bool?              // 开发者已停止维护

        public var homepage: URL? { (home ?? download).flatMap(URL.init(string:)) }
        public var downloadPage: URL? { (download ?? home).flatMap(URL.init(string:)) }
    }
    /// 一条写坏了只丢这一条，不连累整份目录
    struct Lossy: Decodable { var value: Entry?; init(from d: Decoder) throws { value = try? Entry(from: d) } }
    struct File: Decodable { var version: Int; var updated: String?; var apps: [Lossy] }
    /// 打包模板自带的标识，没改它的 App 都一样：还要名字对得上才认
    static let templateIDs: Set<String> = ["org.simulatedgreg.electron-vue", "org.erb.electronreact", "com.electron.app", "com.github.electron", "com.tauri.dev", "com.example.app", "org.erb.ai"]
    static func norm(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }

    public private(set) var byID: [String: Entry] = [:]
    public var count: Int { byID.count }

    public init() {}
    public init(entries: [Entry]) { for e in entries { for i in e.id { byID[i.lowercased()] = e } } }

    public static let source = URL(string: "https://freshen.gatheon.com/sources.json")!
    public static var cacheURL: URL { HomebrewCatalog.cacheURL.deletingLastPathComponent().appendingPathComponent("sources.json") }
    /// 版本号核对超过这么久的不再当成「最新版本」用，只留官网
    public static let versionFreshFor: TimeInterval = 21 * 86400

    public func ingest(_ data: Data) {
        guard let f = try? JSONDecoder().decode(File.self, from: data), f.version == 1 else { return }
        var m: [String: Entry] = [:]
        for e in f.apps.compactMap(\.value) { for i in e.id { m[i.lowercased()] = e } }
        byID = m
    }

    public func entry(for app: InstalledApp) -> Entry? {
        let id = app.bundleID.lowercased()
        guard let e = byID[id] else { return nil }
        if Self.templateIDs.contains(id) || id.hasPrefix("com.example.") {
            let n = Self.norm(e.name)
            guard !n.isEmpty, [app.name, app.title].map(Self.norm).contains(n) else { return nil }
        }
        return e
    }

    private static let refreshLock = NSLock()
    nonisolated(unsafe) private static var refreshing = false

    /// 和 Homebrew 目录同一个办法：12 小时内用手上的；过期不到 3 天的先用着、后台下新的；再旧的等它下完，下不到就用旧的。
    public static func load(maxAge: TimeInterval = 12 * 3600, allowStale: Bool = false) async -> OpenCatalog {
        let cat = OpenCatalog()
        // 改目录时本机先验：UPKEEP_SOURCES_FILE 指到一份本地的 sources.json，就只用它
        if let f = ProcessInfo.processInfo.environment["UPKEEP_SOURCES_FILE"], let d = try? Data(contentsOf: URL(fileURLWithPath: f)) {
            cat.ingest(d); return cat
        }
        let cache = cacheURL
        let age = (try? FileManager.default.attributesOfItem(atPath: cache.path)[.modificationDate] as? Date).map { Date().timeIntervalSince($0) } ?? .infinity
        var data: Data? = nil
        if age > maxAge {
            if allowStale, age < 3 * 86400, let old = try? Data(contentsOf: cache) {
                data = old
                let go: Bool = refreshLock.withLock { if refreshing { return false }; refreshing = true; return true }
                if go {
                    Task.detached(priority: .utility) {
                        if let d = try? await HTTP.get(source, timeout: 20), OpenCatalog.valid(d) { try? d.write(to: cache, options: .atomic) }
                        refreshLock.withLock { refreshing = false }
                    }
                }
            } else if let d = try? await HTTP.get(source, timeout: 12), valid(d) {
                data = d
                try? d.write(to: cache, options: .atomic)
            }
        }
        if data == nil { data = try? Data(contentsOf: cache) }
        if let d = data { cat.ingest(d) }
        return cat
    }

    static func valid(_ d: Data) -> Bool { (try? JSONDecoder().decode(File.self, from: d))?.version == 1 }

    /// 目录里这条的版本号还能不能信：有版本号，核对日期在 21 天内
    public static func usableVersion(_ e: Entry, now: Date = Date()) -> String? {
        guard let v = e.latest, !Version.components(v).isEmpty, let c = e.checked, let d = day(c) else { return nil }
        return now.timeIntervalSince(d) <= versionFreshFor ? v : nil
    }

    public static func day(_ s: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(s.prefix(10)))
    }
}

/// GitHub Releases：只取最新一版的版本号（/releases/latest 会跳到 /releases/tag/<tag>），不走有次数限制的 API。
public enum GitHubSource {
    public static func version(fromTag tag: String) -> String? {
        var t = tag.removingPercentEncoding ?? tag
        // 常见的 tag 写法：v1.2.3、release-1.2.3、app@1.2.3、1.2.3-mac
        if let r = t.range(of: "[0-9]+(\\.[0-9]+)+([-.][0-9A-Za-z.]+)?", options: .regularExpression) { t = String(t[r]) }
        else if let r = t.range(of: "[0-9]+", options: .regularExpression) { t = String(t[r]) }
        else { return nil }
        return Version.components(t).isEmpty ? nil : t
    }

    public static func releasesPage(_ repo: String) -> URL? { URL(string: "https://github.com/\(repo)/releases") }

    /// 这一版的安装包：发布页上给 Mac 的 dmg / zip。分不清该装哪一个（国内版、国际版各一份）就不替用户挑
    public struct Asset: Sendable, Equatable { public var url: URL, sha256: String? }
    public static func package(_ release: URL) async -> Asset? {
        guard release.path.contains("/releases/tag/"),
              let u = URL(string: release.absoluteString.replacingOccurrences(of: "/releases/tag/", with: "/releases/expanded_assets/")),
              let d = try? await twice({ try await HTTP.get(u, timeout: 15) }) else { return nil }
        let html = String(decoding: d, as: UTF8.self)
        return pick(assets(html)).map { Asset(url: $0, sha256: digest(html, $0)) }
    }

    /// 发布页上每个文件都写着 GitHub 算好的 sha256
    static func digest(_ html: String, _ file: URL) -> String? {
        let name = "digest for " + (file.lastPathComponent)
        guard let re = try? NSRegularExpression(pattern: "sha256:([0-9a-f]{64})\"[^>]*aria-label=\"[^\"]*" + NSRegularExpression.escapedPattern(for: name) + "\""),
              let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)), let r = Range(m.range(at: 1), in: html) else { return nil }
        return String(html[r])
    }

    static func assets(_ html: String) -> [URL] {
        guard let re = try? NSRegularExpression(pattern: "href=\"(/[^\"]+/releases/download/[^\"]+)\"") else { return [] }
        var out: [URL] = []
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(m.range(at: 1), in: html), let u = URL(string: "https://github.com" + html[r].replacingOccurrences(of: "&amp;", with: "&")), !out.contains(u) else { continue }
            out.append(u)
        }
        return out
    }

    static func pick(_ files: [URL], arm: Bool = ElectronSource.isArm) -> URL? {
        let arms: Set<String> = ["arm64", "aarch64", "arm", "silicon", "applesilicon", "m1"], intels: Set<String> = ["x64", "x86", "64", "amd64", "intel"], both: Set<String> = ["universal", "universal2"]
        let macs: Set<String> = ["mac", "macos", "darwin", "osx", "apple"]
        let others: Set<String> = ["win", "win32", "win64", "windows", "linux", "android", "ios", "ubuntu", "debian", "freebsd", "source", "src", "dsym", "dsyms", "symbols", "portable", "appimage"]
        var best: [(score: Int, flavor: String, url: URL)] = []
        for u in files {
            let n = u.lastPathComponent.lowercased(), ext = (n as NSString).pathExtension
            guard ext == "dmg" || ext == "zip" || n.hasSuffix(".app.tar.gz") else { continue }
            let words = (n as NSString).deletingPathExtension.replacingOccurrences(of: "x86_64", with: "x64").replacingOccurrences(of: "arm[-_ ]64", with: "arm64", options: .regularExpression).split { !$0.isLetter && !$0.isNumber }.map(String.init)
            guard !words.contains(where: others.contains) else { continue }
            let mac = words.contains(where: macs.contains) || n.hasSuffix(".app.tar.gz")
            let a = words.contains(where: arms.contains), x = words.contains(where: intels.contains), uni = words.contains(where: both.contains)
            var s = ext == "dmg" ? 1 : 0
            if mac { s += 4 } else if ext == "zip" { s -= 4 }
            // 写明是另一种芯片的不要：Apple 芯片能转译着跑 Intel 版，但那会更慢
            if a && !x { guard arm else { continue }; s += 20 } else if x && !a { guard !arm else { continue }; s += 20 } else if uni { s += 15 } else { s += 10 }
            let flavor = words.filter { w in !arms.contains(w) && !intels.contains(w) && !both.contains(w) && !macs.contains(w) && !w.contains(where: \.isNumber) }.joined(separator: " ")
            best.append((s, flavor, u))
        }
        guard let top = best.map(\.score).max() else { return nil }
        let l = best.filter { $0.score == top }
        return Set(l.map(\.flavor)).count == 1 ? l[0].url : nil
    }

    /// GitHub 偶尔连不上（一轮要查几十个仓库），过一秒再试一次：不试的话这个 App 会从「能直接装」掉回「到官网」
    static func twice<T: Sendable>(_ f: @Sendable () async throws -> T) async throws -> T {
        do { return try await f() } catch is URLError {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            return try await f()
        }
    }

    public static func latest(repo: String) async throws -> (version: String, page: URL)? {
        guard repo.split(separator: "/").count == 2, let u = URL(string: "https://github.com/\(repo)/releases/latest") else { return nil }
        var req = URLRequest(url: u)
        req.httpMethod = "HEAD"
        req.timeoutInterval = FeedHealth.shared.timeout(for: u, normal: 15)
        let resp: URLResponse
        do { (_, resp) = try await twice { [req] in try await HTTP.session.data(for: req) } }
        catch let e as URLError { FeedHealth.shared.record(u, error: e); throw e }
        FeedHealth.shared.record(u, error: nil)
        guard let h = resp as? HTTPURLResponse, let final = h.url else { return nil }
        if !(200..<300).contains(h.statusCode) { throw HTTP.StatusError(code: h.statusCode, url: u) }
        let parts = final.pathComponents
        guard let i = parts.firstIndex(of: "tag"), i + 1 < parts.count, let v = version(fromTag: parts[(i + 1)...].joined(separator: "/")) else { return nil }
        return (v, final)
    }
}

/// 一个 App 的签名说了什么：开发者名字，以及是不是正式对外发布的签名。
public enum Signature {
    public struct Info: Sendable, Hashable {
        public var developer: String?   // 「Developer ID Application: 名字 (ID)」里的名字
        public var released: Bool       // Developer ID 或 App Store 签名；开发版签名、临时签名、没签名都不算
    }

    /// 从证书的通用名里取出名字和类别
    public static func parse(commonName cn: String) -> Info {
        let released = cn.hasPrefix("Developer ID Application") || cn.hasPrefix("Apple Mac OS Application Signing")
            || cn.hasPrefix("3rd Party Mac Developer Application") || cn.hasSuffix("Software Signing")
        var v = cn
        if let i = v.range(of: ": ") { v = String(v[i.upperBound...]) } else if released { v = "" }
        if let i = v.range(of: " (", options: .backwards), v.hasSuffix(")") { v = String(v[..<i.lowerBound]) }
        return Info(developer: v.isEmpty ? nil : v, released: released)
    }

    public static func read(_ app: URL) -> Info {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let c = code else { return Info(developer: nil, released: false) }
        var cf: CFDictionary?
        guard SecCodeCopySigningInformation(c, SecCSFlags(rawValue: kSecCSSigningInformation), &cf) == errSecSuccess,
              let d = cf as? [String: Any], let certs = d[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first else {
            return Info(developer: nil, released: false)   // 临时签名或没签名
        }
        var name: CFString?
        SecCertificateCopyCommonName(leaf, &name)
        return parse(commonName: (name as String?) ?? "")
    }
}
