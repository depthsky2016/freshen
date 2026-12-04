import Foundation

/// 一个装在本机的 App（B1 清点的产物）。
public struct InstalledApp: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let bundleID: String
    public let version: String       // CFBundleShortVersionString（缺省时用 build）
    public let build: String         // CFBundleVersion
    public let minimumSystem: String?
    public var hints: Hints

    public struct Hints: Hashable, Codable, Sendable {
        public var isAppStore = false
        public var isSetapp = false
        public var isApple = false
        public var sparkleFeed: String?
        public var sparkleEDKey: String?
        public var hasSparkleFramework = false
        public var electronUpdateYML: String?   // app-update.yml 原文
        public var isElectron = false
        public var brewCask: String?            // 通过 brew 安装的 cask token
        public init() {}
    }

    public var url: URL { URL(fileURLWithPath: path) }

    public init(path: String, name: String, bundleID: String, version: String, build: String, minimumSystem: String?, hints: Hints) {
        self.path = path; self.name = name; self.bundleID = bundleID
        self.version = version; self.build = build; self.minimumSystem = minimumSystem; self.hints = hints
    }
}

/// 更新从哪儿查到的。
public enum UpdateSource: String, Codable, Sendable, CaseIterable {
    case appStore, sparkle, electron, homebrew, catalog

    public var label: String {
        switch self {
        case .appStore: return "App Store"
        case .sparkle: return "Sparkle"
        case .electron: return "Electron"
        case .homebrew: return "Homebrew"
        case .catalog: return L10n.t("开放目录", "Open catalog")
        }
    }
}

/// 某个来源查到的最新版本（B2 的统一输出）。
public struct UpdateInfo: Hashable, Codable, Sendable {
    public let source: UpdateSource
    public let version: String          // 对用户展示的版本
    public let build: String?           // 机器比较用（Sparkle 的 sparkle:version 等）
    public let downloadURL: URL?        // nil 表示只能去别处更新（App Store）
    public let storeURL: URL?           // App Store 页
    public let edSignature: String?     // Sparkle EdDSA
    public let sha512: String?          // Electron latest-mac.yml 的 base64 sha512
    public let releaseNotesURL: URL?
    public let brewToken: String?
    public let releaseDate: Date?       // 发布时间（Sparkle pubDate / Electron releaseDate / App Store）；Homebrew 没有
    public let homepage: URL?           // 开发者的下载页 / 官网（自动装不上时给用户的去处）
    public let notes: String?           // 更新说明正文（纯文本；Sparkle 的 description、App Store 的 releaseNotes），没有就是 nil

    public init(source: UpdateSource, version: String, build: String? = nil, downloadURL: URL? = nil, storeURL: URL? = nil,
                edSignature: String? = nil, sha512: String? = nil, releaseNotesURL: URL? = nil, brewToken: String? = nil,
                releaseDate: Date? = nil, homepage: URL? = nil, notes: String? = nil) {
        self.source = source; self.version = version; self.build = build; self.downloadURL = downloadURL
        self.storeURL = storeURL; self.edSignature = edSignature; self.sha512 = sha512
        self.releaseNotesURL = releaseNotesURL; self.brewToken = brewToken; self.releaseDate = releaseDate
        self.homepage = homepage; self.notes = notes
    }

    /// 自动装不上时给用户的去处：来源给的主页，没有就用下载地址的站点根。
    public var fallbackPage: URL? {
        if let h = homepage { return h }
        guard let d = downloadURL, let host = d.host, let scheme = d.scheme else { return nil }
        if host == "github.com" {
            let p = d.pathComponents
            if p.count >= 3 { return URL(string: "https://github.com/\(p[1])/\(p[2])/releases") }
        }
        return URL(string: "\(scheme)://\(host)/")
    }
}

/// 一个 App 检查后的状态（M1 分组的依据）。
public enum AppStatus: Hashable, Sendable {
    case updateAvailable(UpdateInfo)
    case upToDate(UpdateSource)
    case managedBySetapp
    case managedByAppStore(UpdateInfo?)    // 有更新时带 info，交给 App Store
    case system                             // Apple 自带
    case unknown                            // 没查到来源
    case failed(String)                     // 有来源但这次没查成
    case ignored(UpdateInfo)                // 有更新，但用户忽略了（规则见 IgnoreStore）
}

public struct CheckResult: Identifiable, Hashable, Sendable {
    public var id: String { app.id }
    public let app: InstalledApp
    public let status: AppStatus
    public init(app: InstalledApp, status: AppStatus) { self.app = app; self.status = status }
}

/// 极简双语：系统首选语言是中文就用中文。
public enum L10n {
    public static let isChinese: Bool = {
        (Locale.preferredLanguages.first ?? "en").hasPrefix("zh")
    }()
    public static func t(_ zh: String, _ en: String) -> String { isChinese ? zh : en }
}
