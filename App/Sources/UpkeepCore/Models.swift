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
    /// App 自带的本地化名（启动台、访达里看到的那个），比如 Ahmo.app 在中文系统里叫「阿默」、WeChat.app 叫「微信」。
    /// 和文件名一样时为 nil；旧缓存里没有这个字段也照常解码。
    public var localizedName: String? = nil

    /// 给人看的名字：有本地化名用本地化名，没有用文件名。
    public var title: String { localizedName ?? name }

    /// 搜索：文件名、本地化名都算，中文名还认全拼和首字母（feishu、fs 都能搜到「飞书」）。
    public func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return true }
        if name.lowercased().contains(q) { return true }
        guard let local = localizedName else { return false }
        if local.lowercased().contains(q) { return true }
        let compact = q.replacingOccurrences(of: " ", with: "")
        guard compact.allSatisfy({ $0.isASCII }), local.contains(where: { !$0.isASCII }) else { return false }
        let syllables = Self.pinyin(local)
        return syllables.joined().contains(compact) || syllables.compactMap(\.first).map(String.init).joined().hasPrefix(compact)
    }

    static func pinyin(_ s: String) -> [String] {
        let latin = s.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? s
        return latin.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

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
        public var ownUpdater: String?          // App 自带的更新器（Sparkle / Squirrel / Keystone…），地址读不到时用来说明它归谁更新
        public var isWebApp: Bool?              // 浏览器装的网页 App
        public init() {}
    }

    public var url: URL { URL(fileURLWithPath: path) }

    public init(path: String, name: String, bundleID: String, version: String, build: String, minimumSystem: String?, hints: Hints, localizedName: String? = nil) {
        self.path = path; self.name = name; self.bundleID = bundleID
        self.version = version; self.build = build; self.minimumSystem = minimumSystem; self.hints = hints
        self.localizedName = localizedName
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
        case .catalog: return L10n.t("开发者官网", "Developer’s site")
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
    /// 开发者公布的安装包 sha256（十六进制，GitHub 发布页和 latest.json 里有）
    public var sha256: String? = nil
    /// 本机这份没有开发者签名：安装包取自哪里，这个地方是 App 自己程序里写明的（github.com/owner/repo 或官网域名）
    public var trace: String? = nil
    /// 安装包是从哪个网站的下载页上找到的：取的时候带上，有的站不带来源不给下（闪电说）
    public var referer: String? = nil
    /// 这个 App 自己会更新：常新拿不到安装包时，可以打开它让它自己来
    public var selfUpdates: Bool? = nil
    public var viaInstaller: Bool? = nil // 要过系统安装器（用安装包装的 App）：只在用户自己点的时候装，自动规则不碰

    public init(source: UpdateSource, version: String, build: String? = nil, downloadURL: URL? = nil, storeURL: URL? = nil,
                edSignature: String? = nil, sha512: String? = nil, releaseNotesURL: URL? = nil, brewToken: String? = nil,
                releaseDate: Date? = nil, homepage: URL? = nil, notes: String? = nil, viaInstaller: Bool? = nil) {
        self.source = source; self.version = version; self.build = build; self.downloadURL = downloadURL
        self.storeURL = storeURL; self.edSignature = edSignature; self.sha512 = sha512
        self.releaseNotesURL = releaseNotesURL; self.brewToken = brewToken; self.releaseDate = releaseDate
        self.homepage = homepage; self.notes = notes; self.viaInstaller = viaInstaller
    }

    /// 补上安装包的地址
    func with(version v: String? = nil, file: URL, sha256: String? = nil, trace: String? = nil) -> UpdateInfo {
        var i = UpdateInfo(source: source, version: v ?? version, build: build, downloadURL: file, storeURL: storeURL, edSignature: edSignature, sha512: nil,
                           releaseNotesURL: releaseNotesURL, brewToken: brewToken, releaseDate: releaseDate, homepage: homepage, notes: notes, viaInstaller: viaInstaller)
        i.sha256 = sha256; i.trace = trace; i.selfUpdates = selfUpdates
        return i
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
public enum AppStatus: Hashable, Sendable, Codable {
    case updateAvailable(UpdateInfo)
    case upToDate(UpdateSource)
    case managedBySetapp
    case managedByAppStore(UpdateInfo?)    // 有更新时带 info，交给 App Store
    case system                             // Apple 自带
    case unknown                            // 没查到来源
    case failed(String)                     // 有来源但这次没查成
    case ignored(UpdateInfo)                // 有更新，但用户忽略了（规则见 IgnoreStore）
    case manual(UpdateInfo)                 // 有新版本，要到官网下载（开放目录里只有官网和版本号，没有常新能核对的安装包）
    case external(Origin)                   // 知道它从哪来、归谁更新，版本不由常新查
}

/// 一个 App 的来处：查不到公开更新地址的 App 也有来处（12-24 作者「所有 app 我们都能找到它的来源，或者它的起点」）。
public struct Origin: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case selfUpdating   // App 自带更新器（Sparkle、Squirrel、Keystone 这类），地址写在程序里读不到
        case browserApp     // 浏览器装的网页 App，跟着网页走
        case localBuild     // 没有开发者签名或是开发版签名，多半是自己构建的
        case site           // 开放目录里登记了官网，没有可核对的版本号
        case developer      // 只知道签名里的开发者
    }
    public var kind: Kind
    public var developer: String?      // 签名里的开发者名字
    public var homepage: URL?          // 官网（开放目录）
    public var ended: Bool?            // 开发者已停止维护（开放目录）
    public var feedError: String?      // 自带的更新地址这次没连上时的原因
    public var listed: Bool?           // 开放目录里有它（没有的可以请常新补上）
    public init(kind: Kind, developer: String? = nil, homepage: URL? = nil, ended: Bool? = nil, feedError: String? = nil) {
        self.kind = kind; self.developer = developer; self.homepage = homepage; self.ended = ended; self.feedError = feedError
    }
}

public struct CheckResult: Identifiable, Hashable, Sendable, Codable {
    public var id: String { app.id }
    public let app: InstalledApp
    public let status: AppStatus
    public init(app: InstalledApp, status: AppStatus) { self.app = app; self.status = status }
}

