import Foundation
import CryptoKit

// 严选（2026-12-04 作者「就叫软件严选」「照做」）：我们核过的 App，点「获取」在常新里装好。
// 规则：常新不存安装包，只从开发者官方地址下载（地址取自 Homebrew 条目）；装前核签名、过公证，
// 开发者 Team ID 必须和目录里写死的一致；本机已有同一个 App 时绝不覆盖。推荐不收钱。
// 目录随包一份（Resources/Picks/picks.json），每一条的 Team ID 都在本机核对过。

public struct Pick: Codable, Identifiable, Sendable, Hashable {
    /// Homebrew cask 名，也当目录 key
    public let id: String
    public let name: String
    public let nameEn: String?
    public let bundleID: String
    public let team: String
    public let developer: String
    public let group: String
    public let tagline: String
    public let taglineEn: String
    /// free / freemium / paid
    public let price: String
    public let homepage: String
    /// 介绍页（12-04 23:4x 作者「是不是有必要给严选的产品一个介绍页」）：是什么、为什么选它，两三句
    public let about: String?
    public let aboutEn: String?
    /// 装了以后可以做的三件事
    public let uses: [String]?
    public let usesEn: [String]?
    /// 装之前要知道的：付费点、要给的权限、要登录、国内网络
    public let notes: [String]?
    public let notesEn: [String]?
    /// 加进目录的日期（yyyy-MM-dd）；首批没有这个字段。近 45 天加的放在「最近加入」
    public let added: String?

    public var displayName: String { L10n.content(name, nameEn ?? name) }
    public var displayTagline: String { L10n.content(tagline, taglineEn) }
    public var displayAbout: String { L10n.content(about, aboutEn) ?? displayTagline }
    public var displayUses: [String] { L10n.content(uses, usesEn) ?? [] }
    public var displayNotes: [String] { L10n.content(notes, notesEn) ?? [] }
    public func isRecent(now: Date = Date(), days: Int = 45) -> Bool {
        guard let a = added, let d = PickCatalog.parseDay(a) else { return false }
        return now.timeIntervalSince(d) < Double(days) * 86400
    }
    public var priceLabel: String {
        switch price {
        case "paid": return L10n.t("付费", "Paid")
        case "freemium": return L10n.t("免费，有付费版", "Free, with paid plan")
        default: return L10n.t("免费", "Free")
        }
    }
}

public struct PickGroup: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let titleEn: String
    public var displayTitle: String { L10n.t(title, titleEn) }
}

/// 严选顶上的大卡：为什么值得装，一句话写给第一次听说它的人（第十四轮）
public struct PickFeature: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let kicker: String
    public let kickerEn: String
    public let why: String
    public let whyEn: String
    /// 浅色底色，十六进制
    public let tint: String
    public init(id: String, kicker: String, kickerEn: String, why: String, whyEn: String, tint: String) {
        self.id = id; self.kicker = kicker; self.kickerEn = kickerEn; self.why = why; self.whyEn = whyEn; self.tint = tint
    }
    public var displayKicker: String { L10n.t(kicker, kickerEn) }
    public var displayWhy: String { L10n.content(why, whyEn) }
}

/// 我们自己做的 Mac App 在严选里归哪一类、介绍页写什么（App 本身的名字、图标、下载地址来自家族登记表）
public struct PickOurs: Codable, Sendable, Hashable {
    public let id: String
    public let group: String
    public let about: String?
    public let aboutEn: String?
    public let uses: [String]?
    public let usesEn: [String]?
    public let notes: [String]?
    public let notesEn: [String]?
    public var displayAbout: String? { L10n.content(about, aboutEn) }
    public var displayUses: [String] { L10n.content(uses, usesEn) ?? [] }
    public var displayNotes: [String] { L10n.content(notes, notesEn) ?? [] }
}

public struct PickCatalog: Codable, Sendable {
    public let version: Int
    /// 目录最近一次改动的日期（yyyy-MM-dd），页头显示
    public let updated: String?
    public let groups: [PickGroup]
    public let picks: [Pick]
    public let featured: [PickFeature]?
    public let ours: [PickOurs]?

    public static func load(_ url: URL) -> PickCatalog? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return decode(d)
    }
    public static func decode(_ d: Data) -> PickCatalog? { try? JSONDecoder().decode(PickCatalog.self, from: d) }

    static let day: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "Asia/Shanghai"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    public var updatedDate: Date? { updated.flatMap { Self.parseDay($0) } }

    /// 「yyyy-MM-dd」转日期，转过的记住。严选页每次重画都要判 200 个 App 是不是最近加入的，
    /// DateFormatter 每次现转占了检查结果落地那一秒主线程的 8%（12-11 卡顿体检）
    private static let dayLock = NSLock()
    nonisolated(unsafe) private static var dayMemo: [String: Date] = [:]
    public static func parseDay(_ s: String) -> Date? {
        dayLock.lock(); defer { dayLock.unlock() }
        if let d = dayMemo[s] { return d }
        guard let d = day.date(from: s) else { return nil }
        dayMemo[s] = d
        return d
    }

    /// 线上目录要过签名：目录里的 Team ID 决定装谁签的包，不能让改过的目录生效。公钥写死在 App 里，私钥只在发布机上
    public static let publicKey = "Xr5iVDH+Ka0G4/V5XQRfA/ZUGjeyYC7j6mEbYOr9BJY="
    public static func verified(_ data: Data, signature: Data, publicKey: String = publicKey) -> PickCatalog? {
        guard signatureOK(data, signature: signature, publicKey: publicKey) else { return nil }
        return decode(data)
    }
    public static func signatureOK(_ data: Data, signature: Data, publicKey: String = publicKey) -> Bool {
        guard let raw = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return false }
        return key.isValidSignature(signature, for: data)
    }
    public func picks(in g: PickGroup) -> [Pick] { picks.filter { $0.group == g.id } }
}

extension Installer {
    /// 装一个严选 App：下载地址取 Homebrew 条目（已知坏掉的用开发者直链），其余检查和「发现」一样。
    @discardableResult
    public func installPick(_ p: Pick, catalog: HomebrewCatalog, destDir: URL = URL(fileURLWithPath: "/Applications"),
                            progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> URL {
        guard let c = catalog.byToken[p.id], let url = HomebrewCatalog.downloadFix(token: c.token, version: c.version) ?? c.url else {
            Telemetry.shared.track(.pickInstall(target: p.id, ok: false, reason: .no_download))
            throw InstallError.noDownload
        }
        let appName = c.appNames.first.map { ($0 as NSString).deletingPathExtension } ?? p.name
        let src = NewAppSource(name: appName, bundleIDs: [p.bundleID], url: url, teamID: p.team,
                               note: L10n.t("从「严选」安装，下载自开发者官方地址", "Installed from Picks, downloaded from the developer"))
        do {
            let u = try await installNew(src, destDir: destDir, record: destDir.path == "/Applications", progress: progress)
            Telemetry.shared.track(.pickInstall(target: p.id, ok: true, reason: .none))
            return u
        } catch {
            Telemetry.shared.track(.pickInstall(target: p.id, ok: false, reason: TelemetryEvent.reason(error)))
            throw error
        }
    }
}
