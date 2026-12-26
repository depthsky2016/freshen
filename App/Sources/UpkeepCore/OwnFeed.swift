import Foundation

/// App 自己写在程序里的更新地址（第四十轮，12-26 作者「它应该一般 app 本身都自带更新机制」）。
/// 很多 App 自带更新，只是地址不在 Info.plist 里，而是编译进了程序：Tauri 的 latest.json、写死的 appcast.xml、GitHub 发布页。
/// 常新把它读出来，自己去查、去取，用户不用打开那个 App，也不用跑官网。
/// 两个用处：
/// 1. 开放目录里没有的 App，照它自己的地址查新版本；
/// 2. 没有开发者签名的 App，新旧两份没法比是不是同一个人签的。安装包的来处要是它自己程序里写明的，才敢替用户取（和它自己更新时去的是同一个地方）。
public enum OwnFeed {
    public struct Clues: Codable, Sendable, Equatable {
        /// 更新清单（latest.json / appcast.xml）
        public var feeds: [String] = []
        /// 写着 /releases 的 GitHub 仓库，owner/repo
        public var repos: [String] = []
    }

    /// 程序代码所在的几个文件。太大的不读（多半是打进去的模型或素材）
    static func files(_ app: URL) -> [URL] {
        let c = app.appendingPathComponent("Contents")
        var out: [URL] = []
        // 不只看启动文件：有的启动文件是个脚本，真正的程序在旁边（Sniffnet）
        out += ((try? FileManager.default.contentsOfDirectory(at: c.appendingPathComponent("MacOS"), includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }.prefix(6)
        out.append(c.appendingPathComponent("Frameworks/App.framework/App"))   // Flutter
        out.append(c.appendingPathComponent("Resources/app.asar"))             // Electron
        out.append(c.appendingPathComponent("Resources/app-update.yml"))
        return out.filter { u in
            let n = (try? u.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return n > 0 && n <= 200_000_000
        }
    }

    static func each(_ app: URL, _ body: (UnsafeRawBufferPointer) -> Bool) {
        for f in files(app) {
            guard let d = try? Data(contentsOf: f, options: .mappedIfSafe) else { continue }
            if d.withUnsafeBytes(body) { return }
        }
    }

    /// 在一段内存里逐个找 needle，回调它后面的位置；回调返回 true 就停
    static func scan(_ b: UnsafeRawBufferPointer, _ needle: String, _ hit: (Int) -> Bool) {
        let n = Array(needle.utf8)
        guard let base = b.baseAddress, b.count >= n.count else { return }
        var at = 0
        while at < b.count, let p = memmem(base + at, b.count - at, n, n.count) {
            let end = base.distance(to: UnsafeRawPointer(p)) + n.count
            if hit(end) { return }
            at = end
        }
    }

    static func isURL(_ c: UInt8) -> Bool {
        switch c {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "/"): return true
        default: return false
        }
    }
    static func word(_ b: UnsafeRawBufferPointer, _ from: Int, max: Int = 200) -> String {
        var e = from
        while e < b.count, e - from < max, isURL(b[e]) { e += 1 }
        return String(decoding: b[from..<e], as: UTF8.self)
    }

    /// 从一段「https://」后面的字里认出更新地址。Go、Rust、Swift 的字符串首尾相连，后面可能粘着别的字，所以到认得的结尾就截断
    static func feed(_ s: String) -> String? {
        guard let r = s.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/[A-Za-z0-9._/-]*?(latest[a-z0-9-]*\.json|updates?\.json|appcast[A-Za-z0-9_-]*\.xml)"#, options: .regularExpression) else { return nil }
        let u = String(s[r]), low = u.lowercased()
        // 测试版渠道、第三方组件自己的不要
        guard low.range(of: #"(^|[/._-])(beta|alpha|test|testing|staging|dev|nightly|canary|insider|win|windows|linux)([/._-]|$)"#, options: .regularExpression) == nil else { return nil }
        return u
    }
    static func repo(_ s: String) -> String? {
        let p = s.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard p.count >= 3, !p[0].isEmpty, !p[1].isEmpty, p[2].hasPrefix("releases") else { return nil }
        return "\(p[0])/\(p[1])"
    }

    public static func read(_ app: URL) -> Clues {
        var feeds: [String] = [], repos: [String] = []
        each(app) { b in
            scan(b, "https://") { i in
                let s = word(b, i)
                if feeds.count < 8, let f = feed(s), !feeds.contains("https://" + f) { feeds.append("https://" + f) }
                for h in ["github.com/", "api.github.com/repos/"] where s.hasPrefix(h) {
                    if let r = repo(String(s.dropFirst(h.count))), !repos.contains(r) { repos.append(r) }
                }
                return false
            }
            return false
        }
        return Clues(feeds: feeds, repos: repos)
    }

    /// 这些仓库里像是它自己的：仓库名就是 App 的名字（Electron 的程序里会写着几十个依赖库的仓库）
    static func own(_ repos: [String], _ app: InstalledApp) -> [String] {
        let names = Set([app.name, app.title, app.bundleID.split(separator: ".").last.map(String.init) ?? ""].map(OpenCatalog.norm).filter { $0.count >= 3 })
        return repos.filter { r in r.split(separator: "/").last.map { names.contains(OpenCatalog.norm(String($0))) } ?? false }
    }

    /// 程序里有没有写着这个 GitHub 仓库（大小写不计）。只认写全了的，「someone/app-tools」不算「someone/app」
    static func mentions(_ app: URL, repo: String) -> Bool {
        let want = Array(repo.lowercased().utf8)
        var yes = false
        func lower(_ c: UInt8) -> UInt8 { c >= 65 && c <= 90 ? c + 32 : c }
        each(app) { b in
            for h in ["github.com/", "github.com/repos/", "raw.githubusercontent.com/"] {
                scan(b, h) { i in
                    guard i + want.count <= b.count else { return true }
                    for k in 0..<want.count where lower(b[i + k]) != want[k] { return false }
                    let e = i + want.count
                    let rest = word(b, e, max: 5)
                    if rest.isEmpty || rest.hasPrefix("/") || rest.hasPrefix(".git") || rest.hasPrefix("http") { yes = true }
                    return yes
                }
                if yes { return true }
            }
            return false
        }
        if !yes, let y = try? String(contentsOf: app.appendingPathComponent("Contents/Resources/app-update.yml"), encoding: .utf8) {
            let c = ElectronSource.flat(y)
            yes = c["provider"] == "github" && "\(c["owner"] ?? "")/\(c["repo"] ?? "")".lowercased() == repo.lowercased()
        }
        return yes
    }

    /// 程序里有没有写着这个网站
    static func mentions(_ app: URL, host: String) -> Bool {
        var yes = false
        each(app) { b in
            scan(b, "https://" + host.lowercased()) { i in
                // 后面接着别的字母的是另一个域名（example.com 和 example.com.cn）
                let rest = word(b, i, max: 1)
                if rest.isEmpty || rest == "/" { yes = true }
                return yes
            }
            return yes
        }
        return yes
    }

    // MARK: 记住读过的

    /// 读一遍程序要几十毫秒，同一个版本只读一次
    public final class Cache: @unchecked Sendable {
        public static let shared = Cache(file: HomebrewCatalog.cacheURL.deletingLastPathComponent().appendingPathComponent("own-feeds.json"))
        private let file: URL?
        private let lock = NSLock()
        private var map: [String: Clues]?
        public init(file: URL?) { self.file = file }

        public func clues(_ app: InstalledApp) -> Clues {
            let key = "\(app.path)|\(app.version)|\(app.build)"
            let hit: Clues? = lock.withLock {
                if map == nil { map = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Clues].self, from: $0) } ?? [:] }
                return map?[key]
            }
            if let hit { return hit }
            var c = OwnFeed.read(app.url)
            c.repos = OwnFeed.own(c.repos, app)
            lock.withLock {
                map = (map ?? [:]).filter { !$0.key.hasPrefix(app.path + "|") }
                map?[key] = c
                if let file, let d = try? JSONEncoder().encode(map) { try? d.write(to: file, options: .atomic) }
            }
            return c
        }
    }

    // MARK: 更新清单

    public struct Release: Sendable, Equatable { public var version: String, date: Date?, notes: String?, file: URL?, sha256: String? }

    /// latest.json：Tauri 的 platforms 按芯片分；别的写法就把里面的安装包地址都收上来，按文件名挑
    static func manifest(_ d: Data, arm: Bool = ElectronSource.isArm) -> Release? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let v0 = (j["version"] ?? j["tag"]) as? String,
              let v = GitHubSource.version(fromTag: v0) else { return nil }
        let date = ((j["pub_date"] ?? j["pubDate"] ?? j["date"]) as? String).flatMap { ISO8601DateFormatter.flexible($0) }
        var out = Release(version: v, date: date, notes: (j["notes"] as? String).flatMap { $0.isEmpty ? nil : $0 }, file: nil, sha256: nil)
        let keys = arm ? ["darwin-aarch64", "darwin-arm64", "macos-arm64", "darwin-universal", "macos-universal"] : ["darwin-x86_64", "darwin-amd64", "macos-x64", "darwin-universal", "macos-universal"]
        for box in [j["platforms"], j["assets"]] {
            guard let m = box as? [String: Any] else { continue }
            for k in keys {
                guard let p = m[k] as? [String: Any], let s = (p["url"] as? String) ?? (p["urls"] as? [String])?.first, let u = URL(string: s), u.scheme == "https" else { continue }
                out.file = u; out.sha256 = p["sha256"] as? String
                return out
            }
        }
        return out
    }
}

/// 开发者的下载页：把页面上给 Mac 的安装包找出来，用户不用自己去点。
/// 只负责「在哪」，是不是同一个开发者签的由 Installer.verify 把关。
public enum PageSource {
    /// 页面是脚本现拼的，安装包地址在另一个文件里
    static let data: [String: String] = ["com.tencent.qq": "https://cdn-go.cn/qq-web/im.qq.com_new/latest/rainbow/pcConfig.json"]

    static func links(_ html: String, base: URL) -> [URL] {
        let s = html.replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "&amp;", with: "&")
        guard let re = try? NSRegularExpression(pattern: #"(?:https?:)?[A-Za-z0-9%:/._~+@-]{1,400}\.(?:dmg|zip)(?![A-Za-z0-9])(?:\?[^"'\s<>()\\]{0,400})?"#) else { return [] }
        var out: [URL] = []
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s), let u = URL(string: String(s[r]), relativeTo: base)?.absoluteURL, u.scheme == "https", !out.contains(u) else { continue }
            out.append(u)
        }
        return out
    }

    static func version(_ u: URL) -> String? {
        let n = u.lastPathComponent
        return n.range(of: #"\d+(\.\d+)+"#, options: .regularExpression).map { String(n[$0]) }
    }

    /// 页面上版本最高的那一份。zip 要写明是 Mac 的（多半是 Windows 的便携版）
    static func pick(_ l: [URL], arm: Bool = ElectronSource.isArm) -> URL? {
        let l = l.filter { u in
            guard u.pathExtension.lowercased() == "zip" else { return true }
            return u.lastPathComponent.range(of: #"(?i)(mac|darwin|osx)"#, options: .regularExpression) != nil
        }
        let best = l.compactMap(version).map(Version.components).max { Version.compare($0, $1) == .orderedAscending }
        let top = best == nil ? l : l.filter { version($0).map { Version.components($0) == best! } ?? false }
        return GitHubSource.pick(top, arm: arm)
    }

    static func find(_ app: InstalledApp, page: URL) async -> URL? {
        let u = data[app.bundleID.lowercased()].flatMap(URL.init(string:)) ?? page
        guard u.scheme == "https", let d = try? await HTTP.get(u, timeout: 15) else { return nil }
        return pick(links(String(decoding: d.prefix(3_000_000), as: UTF8.self), base: u))
    }
}
