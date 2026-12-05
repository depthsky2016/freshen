import Foundation
import CryptoKit

// 软件库（2026-12-05 作者「目标是 1500 款软件库，严选 200 款」）：Homebrew 上装得最多的 1500 个 Mac App。
// 和严选的区别：严选每一款的开发者 Team ID 都核过、写死在目录里；软件库不写死，
// 装的时候要过三查：有开发者签名、通过苹果公证、下载的文件和 Homebrew 公开记录的 sha256 一致（cask 写 no_check 的跳过这一条）。
// 目录随包一份（Resources/Picks/library.json），线上有签名的新版就用新版，签名和严选同一把钥匙。
// 设计全文：docs/research/2026-12-05-软件库与严选扩容.md

public struct LibraryApp: Codable, Identifiable, Sendable, Hashable {
    /// Homebrew cask 名
    public let id: String
    public let name: String
    public let nameEn: String
    public let desc: String
    public let descEn: String
    public let group: String
    public let homepage: String
    /// free / freemium / paid / unknown
    public let price: String
    public let openSource: Bool?
    public let bundleID: String?
    /// Homebrew 近 365 天安装量
    public let installs: Int
    /// 线上 picks/lib-icons/<id>.png 有没有图
    public let icon: Bool
    /// 也在严选里
    public let pick: Bool
    /// 开源的出处：GitHub 仓库（owner/name）和许可证，scripts/verify_open_source.py 逐个读仓库许可证核实；没核实到就是空的
    public let repo: String?
    public let license: String?

    public init(id: String, name: String, nameEn: String, desc: String, descEn: String, group: String, homepage: String,
                price: String, openSource: Bool? = nil, bundleID: String? = nil, installs: Int = 0, icon: Bool = false, pick: Bool = false,
                repo: String? = nil, license: String? = nil) {
        self.id = id; self.name = name; self.nameEn = nameEn; self.desc = desc; self.descEn = descEn; self.group = group
        self.homepage = homepage; self.price = price; self.openSource = openSource; self.bundleID = bundleID
        self.installs = installs; self.icon = icon; self.pick = pick; self.repo = repo; self.license = license
    }

    /// 开源只认核实过的（有仓库和许可证）
    public var isOpenSource: Bool { openSource == true && repo != nil }
    public var repoURL: URL? { repo.flatMap { URL(string: "https://github.com/\($0)") } }

    public var displayName: String { L10n.content(name, nameEn) }
    public var displayDesc: String { L10n.content(desc, descEn) }
    public var priceLabel: String {
        let p: String
        switch price {
        case "paid": p = L10n.t("付费", "Paid")
        case "freemium": p = L10n.t("免费，有付费版", "Free, with paid plan")
        case "free": p = L10n.t("免费", "Free")
        default: p = L10n.t("见官网", "See website")
        }
        return p
    }

    /// 搜索打分：名字开头 > 名字里有 > cask 名里有 > 说明里有；0 是不匹配
    public func score(_ q: String) -> Int {
        let q = q.lowercased()
        let names = [name.lowercased(), nameEn.lowercased()]
        if names.contains(q) || id == q { return 100 }
        if names.contains(where: { $0.hasPrefix(q) }) { return 80 }
        if names.contains(where: { $0.contains(q) }) { return 60 }
        if id.contains(q) { return 50 }
        if desc.lowercased().contains(q) || descEn.lowercased().contains(q) { return 20 }
        return 0
    }
}

public struct LibraryCatalog: Codable, Sendable {
    public let version: Int
    public let updated: String?
    public let apps: [LibraryApp]

    public init(version: Int, updated: String?, apps: [LibraryApp]) {
        self.version = version; self.updated = updated; self.apps = apps
    }

    public static func load(_ url: URL) -> LibraryCatalog? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return decode(d)
    }
    public static func decode(_ d: Data) -> LibraryCatalog? { try? JSONDecoder().decode(LibraryCatalog.self, from: d) }

    /// 线上目录要过签名，公钥和严选同一把
    public static func verified(_ data: Data, signature: Data, publicKey: String = PickCatalog.publicKey) -> LibraryCatalog? {
        guard PickCatalog.signatureOK(data, signature: signature, publicKey: publicKey) else { return nil }
        return decode(data)
    }

    /// 一个分类里的：按安装量从多到少
    public func apps(in group: String) -> [LibraryApp] {
        apps.filter { $0.group == group }.sorted { $0.installs > $1.installs }
    }

    /// 同类推荐：同一个分类里，说明用词最接近的（少见的词分量重），同分按安装量；不够的用这个分类里装得最多的补
    public static func similar(to t: LibraryApp, in pool: [LibraryApp], limit: Int = 6) -> [LibraryApp] {
        let same = pool.filter { $0.group == t.group && $0.id != t.id }
        guard !same.isEmpty else { return [] }
        var df: [String: Int] = [:]
        let toks = Dictionary(same.map { ($0.id, words($0)) }, uniquingKeysWith: { a, _ in a })
        for w in toks.values.flatMap({ $0 }) { df[w, default: 0] += 1 }
        let mine = words(t)
        let n = Double(same.count)
        let scored = same.map { a -> (LibraryApp, Double) in
            let shared = mine.intersection(toks[a.id] ?? [])
            let s = shared.reduce(0) { $0 + log(n / Double(df[$1] ?? 1)) }
            // 用词接近的里面，装的人多的略靠前（冷门同名工具别压过大家常用的）
            return (a, s > 0.5 ? s + 0.3 * log10(Double(a.installs) + 10) : 0)
        }
        let ranked = scored.filter { $0.1 > 0.5 }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.installs > $1.0.installs }.map(\.0)
        let rest = same.filter { a in !ranked.contains { $0.id == a.id } }.sorted { $0.installs > $1.installs }
        return Array((ranked + rest).prefix(limit))
    }

    static let stop: Set<String> = ["the", "and", "for", "with", "your", "you", "app", "apps", "mac", "macos", "tool", "tools",
                                    "client", "desktop", "from", "that", "this", "all", "into", "via", "use", "using", "based",
                                    "open", "source", "free", "simple", "lightweight", "native", "application", "manager"]
    static func words(_ a: LibraryApp) -> Set<String> {
        let text = (a.descEn + " " + a.nameEn).lowercased()
        let parts = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var out = Set<String>()
        for w in parts where w.count >= 3 && !stop.contains(w) {
            out.insert(w.hasSuffix("s") && w.count > 4 ? String(w.dropLast()) : w)   // 粗略合并单复数
        }
        // 中文说明按两个字一组切，补英文说明太短的情况
        let zh = Array(a.desc.filter { $0.unicodeScalars.first.map { (0x4E00...0x9FFF).contains($0.value) } ?? false })
        if zh.count >= 2 { for i in 0..<(zh.count - 1) { out.insert(String(zh[i...i + 1])) } }
        return out
    }

    /// 搜索：打分高的在前，同分按安装量
    public func search(_ q: String) -> [LibraryApp] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return apps.compactMap { a -> (LibraryApp, Int)? in
            let s = a.score(q)
            return s > 0 ? (a, s) : nil
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.installs > $1.0.installs }
        .map(\.0)
    }
}

extension Installer {
    /// 装一个软件库里的 App：地址取 Homebrew 条目；不认定开发者，要求有开发者签名、过公证、文件校验值和 Homebrew 记录一致。
    @discardableResult
    public func installLibrary(_ a: LibraryApp, catalog: HomebrewCatalog, destDir: URL = URL(fileURLWithPath: "/Applications"),
                               progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> URL {
        guard let c = catalog.byToken[a.id] else {
            Telemetry.shared.track(.libraryInstall(target: a.id, ok: false, reason: .no_download))
            throw InstallError.noDownload
        }
        let fix = HomebrewCatalog.downloadFix(token: c.token, version: c.version)
        guard let url = fix ?? c.url else {
            Telemetry.shared.track(.libraryInstall(target: a.id, ok: false, reason: .no_download))
            throw InstallError.noDownload
        }
        let appFile = c.appNames.first
        let appName = appFile.map { ($0 as NSString).deletingPathExtension } ?? a.nameEn
        var src = NewAppSource(name: appName, bundleIDs: a.bundleID.map { [$0] } ?? [], url: url, teamID: nil,
                               note: L10n.t("从「软件库」安装，下载自开发者官方地址", "Installed from the Library, downloaded from the developer"))
        // 换成开发者直链时，Homebrew 记的校验值对不上那个文件，不比
        src.sha256 = fix == nil ? c.sha256 : nil
        src.appFile = appFile
        do {
            let u = try await installNew(src, destDir: destDir, record: destDir.path == "/Applications", progress: progress)
            Telemetry.shared.track(.libraryInstall(target: a.id, ok: true, reason: .none))
            return u
        } catch {
            Telemetry.shared.track(.libraryInstall(target: a.id, ok: false, reason: TelemetryEvent.reason(error)))
            throw error
        }
    }
}

extension Installer {
    /// 文件的 sha256（小写十六进制），按块读，不整个载进内存
    public static func sha256(of file: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try? h.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
