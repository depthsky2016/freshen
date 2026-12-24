import Foundation

/// Homebrew cask 目录：7000 多个 cask 的公开 JSON，按 App 文件名对上本机 App。
/// 只拿它当「最新版本 + 下载地址」的数据源；本机用 brew 装的 App，更新时直接走 brew upgrade。
public final class HomebrewCatalog: @unchecked Sendable {
    public struct Cask: Sendable {
        public let token: String
        public let version: String
        public let url: URL?
        public var homepage: URL? = nil
        public let appNames: [String]
        public let autoUpdates: Bool
        /// uninstall / zap 里出现的反向域名标识（用来确认是不是同一款 App）
        public let identifiers: [String]
        /// 卸载时该清的路径（zap / uninstall 里的 trash、delete、rmdir 原文，带 ~ 和通配符）
        public var leftovers: [String] = []
        /// 下载文件的 sha256（小写十六进制）；cask 写 no_check 时为空
        public var sha256: String? = nil
        /// cask 的 name（给人看的名字，可以有几个）；只有安装包类的 cask 填
        public var displayNames: [String] = []

        /// 同名 App 是否真的是这个 cask：cask 里写了标识的，必须包含本机 Bundle ID。
        public func matches(bundleID: String) -> Bool {
            let id = bundleID.lowercased()
            if identifiers.isEmpty { return true }
            return identifiers.contains { $0 == id || $0.hasPrefix(id + ".") || id.hasPrefix($0 + ".") }
        }
    }

    static let idRegex = try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_-])([A-Za-z][A-Za-z0-9-]*\\.[A-Za-z0-9-]+\\.[A-Za-z0-9._-]+)")

    static func identifiers(in artifacts: [[String: Any]]) -> [String] {
        var out = Set<String>()
        for a in artifacts {
            // uninstall 里的 quit 值一定是 Bundle ID，段数少也收
            for st in (a["uninstall"] as? [[String: Any]]) ?? [] {
                let q = st["quit"]
                for v in (q as? [String]) ?? ((q as? String).map { [$0] } ?? []) { out.insert(v.lowercased()) }
            }
            guard let v = a["uninstall"] ?? a["zap"],
                  let d = try? JSONSerialization.data(withJSONObject: v), let s = String(data: d, encoding: .utf8) else { continue }
            let ns = s as NSString
            for m in idRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                var t = ns.substring(with: m.range(at: 1)).lowercased()
                for suf in [".plist", ".savedstate", ".sfl", ".sfl2", ".sfl3", ".binarycookies", ".*"] where t.hasSuffix(suf) { t = String(t.dropLast(suf.count)) }
                t = t.trimmingCharacters(in: CharacterSet(charactersIn: ".*"))
                if t.hasPrefix("com.apple.") || t.contains("$(") || t.split(separator: ".").count < 3 { continue }
                out.insert(t)
            }
        }
        return Array(out)
    }

    public private(set) var byAppName: [String: [Cask]] = [:]
    public private(set) var byToken: [String: Cask] = [:]
    /// 用安装包装的 cask：卸载段里的标识 → cask
    public private(set) var byPkgID: [String: [Cask]] = [:]

    /// zap / uninstall 里写明要清的路径
    static func leftovers(in artifacts: [[String: Any]]) -> [String] {
        var out: [String] = []
        func strings(_ v: Any?) -> [String] { (v as? [String]) ?? ((v as? String).map { [$0] } ?? []) }
        for a in artifacts {
            for key in ["zap", "uninstall"] {
                for st in (a[key] as? [[String: Any]]) ?? [] {
                    for k in ["trash", "delete", "rmdir"] { out += strings(st[k]) }
                }
            }
        }
        return out
    }
    public private(set) var count = 0

    public static let sources = [
        URL(string: "https://formulae.brew.sh/api/cask.json")!,
        URL(string: "https://mirrors.ustc.edu.cn/homebrew-bottles/api/cask.json")!,
    ]

    public static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cask.json")
    }

    public init() {}

    /// 读缓存，超过 maxAge 再拉新的；拉不到就用旧缓存。
    /// cask 里的下载地址已知坏掉时用开发者自己的直链（12-04 Warp：app.warp.dev/download/brew?version=… 对 GET 回 404，
    /// 它自己的 releases.warp.dev 直链正常）。只放核实过的，Homebrew 修好后删掉对应一行。
    static let downloadFixes: [String: String] = [
        "warp": "https://releases.warp.dev/stable/v{version}/Warp.dmg",
    ]
    public static func downloadFix(token: String, version: String) -> URL? {
        downloadFixes[token].flatMap { URL(string: $0.replacingOccurrences(of: "{version}", with: version)) }
    }

    static let staleLimit: TimeInterval = 3 * 86400
    private static let refreshLock = NSLock()
    nonisolated(unsafe) private static var refreshing = false
    static func refreshInBackground(to cache: URL) {
        refreshLock.lock()
        if refreshing { refreshLock.unlock(); return }
        refreshing = true
        refreshLock.unlock()
        Task.detached(priority: .utility) {
            if let d = try? await HTTP.getFirst(sources, timeout: 60), (try? JSONSerialization.jsonObject(with: d)) is [Any] {
                try? d.write(to: cache, options: .atomic)
            }
            refreshLock.withLock { refreshing = false }
        }
    }

    /// allowStale：常新 App 打开时用，过期不到 3 天的目录先用着；upk 查完就退出，后台那次下载来不及写完，所以它照旧等下完。
    public static func load(maxAge: TimeInterval = 12 * 3600, allowStale: Bool = false) async -> HomebrewCatalog {
        let cat = HomebrewCatalog()
        let fm = FileManager.default
        let cache = cacheURL
        let age = (try? fm.attributesOfItem(atPath: cache.path)[.modificationDate] as? Date).map { Date().timeIntervalSince($0) } ?? .infinity
        var data: Data? = nil
        if age > maxAge {
            // 目录 20 MB，重新下载要好几秒，原来整个检查都等在它后面（12-24 实测 7.7 秒）。
            // 过期不到 3 天的先用手上这份，新的在后台下，下一次检查用上；更旧的或没有缓存才等它下完。
            if allowStale, age < staleLimit, let old = try? Data(contentsOf: cache) {
                data = old
                refreshInBackground(to: cache)
            } else {
                data = try? await HTTP.race(sources, ok: { $0.first == UInt8(ascii: "[") })
                if let d = data { try? d.write(to: cache, options: .atomic) }
            }
        }
        if data == nil { data = try? Data(contentsOf: cache) }
        if let d = data { cat.ingest(d) }
        return cat
    }

    public func ingest(_ data: Data) {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        var map: [String: [Cask]] = [:]
        var tokens: [String: Cask] = [:]
        var pkgs: [String: [Cask]] = [:]
        for c in arr {
            guard let token = c["token"] as? String, let version = c["version"] as? String else { continue }
            if c["disabled"] as? Bool == true || c["deprecated"] as? Bool == true { continue }
            var names: [String] = []
            for a in (c["artifacts"] as? [[String: Any]]) ?? [] {
                guard let apps = a["app"] as? [Any] else { continue }
                for x in apps {
                    if let s = x as? String { names.append((s as NSString).lastPathComponent) }
                    else if let d = x as? [String: Any], let t = d["target"] as? String { names.append((t as NSString).lastPathComponent) }
                }
            }
            if names.isEmpty {
                // 用安装包装的 App（Zoom、Tailscale、Google Drive、OneDrive）：cask 里没有 .app 这一项，只能按卸载段里写的 Bundle ID 对上
                let arts = (c["artifacts"] as? [[String: Any]]) ?? []
                guard arts.contains(where: { $0["pkg"] != nil }), let u = (c["url"] as? String).flatMap(URL.init(string:)) else { continue }
                var cask = Cask(token: token, version: version, url: u, appNames: [], autoUpdates: c["auto_updates"] as? Bool ?? false,
                                identifiers: HomebrewCatalog.identifiers(in: arts))
                cask.homepage = (c["homepage"] as? String).flatMap(URL.init(string:))
                cask.displayNames = (c["name"] as? [String]) ?? []
                if let s = (c["sha256"] as? String)?.lowercased(), s.count == 64, s.allSatisfy(\.isHexDigit) { cask.sha256 = s }
                for i in cask.identifiers { pkgs[i, default: []].append(cask) }
                continue
            }
            var cask = Cask(token: token, version: version, url: (c["url"] as? String).flatMap(URL.init(string:)),
                            appNames: names, autoUpdates: c["auto_updates"] as? Bool ?? false,
                            identifiers: HomebrewCatalog.identifiers(in: (c["artifacts"] as? [[String: Any]]) ?? []))
            cask.homepage = (c["homepage"] as? String).flatMap(URL.init(string:))
            cask.leftovers = HomebrewCatalog.leftovers(in: (c["artifacts"] as? [[String: Any]]) ?? [])
            if let s = (c["sha256"] as? String)?.lowercased(), s.count == 64, s.allSatisfy(\.isHexDigit) { cask.sha256 = s }
            if let u = cask.url, let spec = c["url_specs"] as? [String: Any] {
                DownloadHints.shared.setHeaders(DownloadHints.headers(fromURLSpecs: spec), for: u)
            }
            for n in names { map[n.lowercased(), default: []].append(cask) }
            tokens[token] = cask
        }
        byAppName = map
        byToken = tokens
        byPkgID = pkgs
        count = arr.count
    }

    /// 本机 App 对应的 cask：同名 App 有多个 cask 时，优先 brew 实际装的那个，其次不带 @ 的正式版。
    public func cask(for app: InstalledApp) -> Cask? {
        guard let list = byAppName[app.url.lastPathComponent.lowercased()], !list.isEmpty else { return nil }
        if let t = app.hints.brewCask, let c = list.first(where: { $0.token == t }) { return c }
        // 同名不同款的 App 很多（Helio、Tabby、Telegram），标识对不上的不认
        let same = list.filter { $0.matches(bundleID: app.bundleID) }
        let stable = same.filter { !$0.token.contains("@") }
        let list2 = stable.isEmpty ? same : stable
        guard list2.count > 1 else { return list2.first }
        // 同一个 App 有几条 cask（WPS 有国际版 wpsoffice 和国内版 wpsoffice-cn，Bundle ID 相同、版本线不同）：
        // 版本和本机一样的那条就是本机这条线；没有一样的，就取比本机新的那条（比本机还旧的那条不可能是本机的来源）。
        // 12-04 作者「WPS 明明有新的版本，但是我们就没有给它检测出来」
        if let cur = list2.first(where: { Self.sameVersion(app, caskVersion: $0.version) }) { return cur }
        if let newer = list2.first(where: { Self.isOutdated(app, caskVersion: $0.version) == true }) { return newer }
        return list2.first
    }

    /// 用安装包装的 App 对应的 cask：Bundle ID 必须和卸载段里的标识一字不差。
    /// 一个标识会出现在几条 cask 里（OneDrive 也写在 microsoft-office 的卸载段里），所以还要名字像或者主版本号相同；
    /// 版本号不是同一套的不认（坚果云本机写 1.0，cask 是 6.4.8）。
    public func pkgCask(for app: InstalledApp) -> Cask? {
        guard let all = byPkgID[app.bundleID.lowercased()] else { return nil }
        let iv = Version.components(app.version)
        guard let im = iv.first else { return nil }
        func norm(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
        let names = [norm(app.name), norm(app.title)].filter { $0.count >= 3 }
        func alike(_ c: Cask) -> Bool {
            ([c.token] + c.displayNames).map(norm).filter { $0.count >= 3 }.contains { t in names.contains { $0.hasPrefix(t) || t.hasPrefix($0) } }
        }
        func major(_ c: Cask) -> Int? {
            c.version.split(separator: ",").compactMap { Version.components(String($0)).first }.first
        }
        func sameLine(_ c: Cask) -> Bool { guard let m = major(c) else { return false }; return m >= im && m <= im * 2 + 2 }
        // 同一产品的卸载程序、安装器、小帮手也写在 cask 的卸载段里（Chrome 远程桌面的卸载程序）：cask 名字里没有这个词就不是它
        let role = ["uninstall", "installer", "helper", "updater", "卸载"]
        let me = (app.bundleID + " " + app.name + " " + app.title).lowercased()
        func sameRole(_ c: Cask) -> Bool {
            let cn = ([c.token] + c.displayNames).joined(separator: " ").lowercased()
            return role.allSatisfy { !me.contains($0) || cn.contains($0) }
        }
        let stable = all.filter { !$0.token.contains("@") && sameLine($0) && sameRole($0) }
        let like = stable.filter(alike)
        if like.count == 1 { return like[0] }
        if like.isEmpty, stable.count == 1, major(stable[0]) == im { return stable[0] }
        return nil
    }

    /// 安装包类 cask 的版本比较：本机版本号比 cask 的短、且是它的开头（Google Earth 本机 7.3，cask 7.3.7.1463），分不出新旧，当作没有新版本。
    public static func isPkgOutdated(_ app: InstalledApp, caskVersion: String) -> Bool? {
        let iv = Version.components(app.version)
        for p in caskVersion.split(separator: ",") {
            let pc = Version.components(String(p))
            if pc.count > iv.count, !iv.isEmpty, Array(pc.prefix(iv.count)) == iv {
                // build 写的是完整的那一套（Google Earth：版本 7.3，build 7.3.7.1327）就拿它比
                let ib = Version.components(app.build)
                if ib.count == pc.count, Array(ib.prefix(iv.count)) == iv { return Version.compare(ib, pc) == .orderedAscending }
                return false
            }
        }
        return isOutdated(app, caskVersion: caskVersion)
    }

    /// cask 版本串里有一段和本机版本（或 build）相同
    public static func sameVersion(_ app: InstalledApp, caskVersion: String) -> Bool {
        let iv = Version.components(app.version), ib = Version.components(app.build)
        guard !iv.isEmpty else { return false }
        return caskVersion.split(separator: ",").contains { p in
            let pc = Version.components(String(p))
            return !pc.isEmpty && (Version.compare(pc, iv) == .orderedSame || (!ib.isEmpty && Version.compare(pc, ib) == .orderedSame))
        }
    }

    /// brew 已装 cask 的 token → App 文件名（小写），供清点时标记「由 brew 管」。
    public func installedCaskApps(tokens: [String]) -> [String: String] {
        var out: [String: String] = [:]
        let set = Set(tokens)
        for (name, casks) in byAppName {
            if let c = casks.first(where: { set.contains($0.token) }) { out[name] = c.token }
        }
        return out
    }

    /// cask 版本串经常是「展示版本,build」或「文件名里的号,真实版本,哈希」。
    /// 规则：本机版本和任一段相同就算最新；否则找段数最接近本机版本的一段比较；版本是 latest 的不判。
    public static func isOutdated(_ app: InstalledApp, caskVersion: String) -> Bool? {
        if caskVersion == "latest" { return nil }
        let parts = caskVersion.split(separator: ",").map(String.init)
        let iv = Version.components(app.version), ib = Version.components(app.build)
        guard !iv.isEmpty else { return nil }
        for p in parts {
            let pc = Version.components(p)
            if pc.isEmpty { continue }
            if Version.compare(pc, iv) == .orderedSame || (!ib.isEmpty && Version.compare(pc, ib) == .orderedSame) { return false }
        }
        let candidates = parts.map { ($0, Version.components($0)) }.filter { !$0.1.isEmpty && !Version.looksLikeDate($0.1) }
        guard let best = candidates.min(by: { abs($0.1.count - iv.count) < abs($1.1.count - iv.count) }) else { return nil }
        // 段数差 2 以上的说明不是同一套版本号，不判
        if abs(best.1.count - iv.count) >= 2 && iv.count > 1 { return nil }
        // 首段相差太大（比如本机 6.x，cask 段 260812）也说明不是同一套
        if let a = best.1.first, let b = iv.first, a > b * 10 + 10 { return nil }
        return Version.newerIgnoringTrailingBuild(installed: iv, installedBuild: ib, remote: best.1)
    }

    public static func displayVersion(_ caskVersion: String, near app: InstalledApp) -> String {
        let parts = caskVersion.split(separator: ",").map(String.init)
        let iv = Version.components(app.version)
        return parts.min { abs(Version.components($0).count - iv.count) < abs(Version.components($1).count - iv.count) } ?? caskVersion
    }
}
