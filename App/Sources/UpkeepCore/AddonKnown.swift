import Foundation

// 认得的系统插件（第四十三轮，12-26 作者「对不上是谁装的 27」「这些你也是可以调整和学习的」）。
// 文件里写的是 Byteview、Lusun 这种内部代号，开发者签名常常也是别的名字，用户认不出来。
// 这里只收核实过的：代号对应哪个 App，或者它本来就没有 App、是干什么用的。

extension Addons {
    struct Known: Sendable {
        /// 标识或文件名（小写）里带着这一段
        let keys: [String]
        let zh: String, en: String
        /// 它的 App：标识或文件名里带着这一段就算装着。空的表示它没有 App
        var apps: [String] = []
        /// 没有 App 的，说它是干什么的
        var about: String? = nil
        var name: String { L10n.t(zh, en) }
    }

    static func known(_ id: String, _ file: String) -> Known? {
        let s = (id + " " + file).lowercased()
        return table.first { k in k.keys.contains { s.contains($0) } }
    }

    /// 每次现取，说明跟着界面语言走
    static var table: [Known] { [
        // 国内
        Known(keys: ["byteview"], zh: "飞书会议", en: "Lark Meetings", apps: ["com.electron.lark", "feishu", "飞书", "lark"]),
        Known(keys: ["com.bot.pc.doubao", "doubaoaudio"], zh: "豆包", en: "Doubao", apps: ["com.bot.pc.doubao", "doubao.app", "豆包.app"]),
        Known(keys: ["iflyrec"], zh: "讯飞听见", en: "iFlyrec", apps: ["iflyrec", "讯飞听见"]),
        Known(keys: ["com.baidu.hi.", "infoflow"], zh: "如流", en: "Infoflow", apps: ["com.baidu.hi", "infoflow", "如流"]),
        Known(keys: ["com.lusun"], zh: "芦笋录屏", en: "Lusun", apps: ["lusun", "芦笋"]),
        Known(keys: ["todesk"], zh: "ToDesk", en: "ToDesk", apps: ["com.youqu.todesk", "todesk"]),
        Known(keys: ["raylink"], zh: "RayLink", en: "RayLink", apps: ["raylink"]),
        Known(keys: ["oray.sunlogin", "sunlogin"], zh: "向日葵", en: "Sunlogin", apps: ["sunlogin", "向日葵"]),
        Known(keys: ["com.netease.uuremote"], zh: "UU 远程", en: "UU Remote", apps: ["uuremote", "uu远程"]),
        Known(keys: ["com.clashmac"], zh: "ClashMac", en: "ClashMac", apps: ["clashmac"]),
        // 国外
        Known(keys: ["com.anydesk", "com.philandro.anydesk"], zh: "AnyDesk", en: "AnyDesk", apps: ["anydesk"]),
        Known(keys: ["ai.krisp"], zh: "Krisp", en: "Krisp", apps: ["ai.krisp", "krisp"]),
        Known(keys: ["com.globaldelight.boom"], zh: "Boom 3D", en: "Boom 3D", apps: ["com.globaldelight.boom", "boom 2.app", "boom 3d.app"]),
        Known(keys: ["com.globaldelight.driver.capto"], zh: "Capto", en: "Capto", apps: ["com.globaldelight.capto", "capto.app"]),
        Known(keys: ["com.splashtop"], zh: "Splashtop", en: "Splashtop", apps: ["splashtop"]),
        Known(keys: ["teamviewer"], zh: "TeamViewer", en: "TeamViewer", apps: ["teamviewer"]),
        Known(keys: ["com.idrive.remotepc"], zh: "RemotePC", en: "RemotePC", apps: ["remotepc"]),
        Known(keys: ["com.acronis"], zh: "Acronis", en: "Acronis", apps: ["acronis"]),
        Known(keys: ["com.softraid"], zh: "SoftRAID", en: "SoftRAID", apps: ["softraid"]),
        Known(keys: ["com.digiarty"], zh: "MacX 系列", en: "MacX Apps", apps: ["digiarty", "macx", "videoproc", "5kplayer"]),
        Known(keys: ["com.openai.sky", "codexcomputeruse"], zh: "ChatGPT", en: "ChatGPT", apps: ["com.openai."]),
        Known(keys: ["zoomaudiodevice"], zh: "Zoom", en: "Zoom", apps: ["us.zoom."]),
        Known(keys: ["msteamsaudiodevice", "msloopbackdriver"], zh: "Microsoft Teams", en: "Microsoft Teams", apps: ["com.microsoft.teams"]),
        Known(keys: ["synologysimbl"], zh: "群晖 Synology", en: "Synology", about: L10n.t("旧版群晖同步用来在访达里显示同步状态", "Older Synology sync apps used it to show status in Finder")),
        // 本来就没有 App
        Known(keys: ["existential.blackhole"], zh: "BlackHole", en: "BlackHole", about: L10n.t("把电脑里的声音转给录音软件，录系统声音时用", "Routes this Mac’s sound to recording apps")),
        Known(keys: ["io.macfuse", "osxfuse"], zh: "macFUSE", en: "macFUSE", about: L10n.t("让 Mac 读写别的磁盘格式，一些网盘和 NTFS 工具要靠它", "Lets this Mac use other disk formats; some cloud drive and NTFS tools need it")),
        Known(keys: ["com.realtek"], zh: "Realtek 网卡", en: "Realtek Ethernet", about: L10n.t("插网线的转接头用的驱动", "Driver for a USB Ethernet adapter")),
        Known(keys: ["com.asix"], zh: "ASIX 网卡", en: "ASIX Ethernet", about: L10n.t("插网线的转接头用的驱动", "Driver for a USB Ethernet adapter")),
        Known(keys: ["com.joshbutts.launchrocket"], zh: "LaunchRocket", en: "LaunchRocket", about: L10n.t("在系统设置里管 Homebrew 服务，2014 年后没再更新", "Manages Homebrew services from System Settings; not updated since 2014")),
    ] }

    /// 安装包收据：同一个安装包当初还装了哪几个 App。App 名对应的位置都没了，这样东西就没有主人了
    static func receiptApps(_ path: String) -> [String] {
        func ask(_ a: [String]) -> [String] {
            let p = Process(), o = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/pkgutil"); p.arguments = a
            p.standardOutput = o; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return [] }
            let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            return String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)
        }
        var out: [String] = []
        for l in ask(["--file-info", path]) where l.hasPrefix("pkgid: ") {
            let id = String(l.dropFirst(7))
            if id.hasPrefix("com.apple.") { continue }
            out += topApps(ask(["--files", id]))
        }
        return out
    }
    /// 收据里最外层的 App，去掉装在它肚子里的
    static func topApps(_ files: [String]) -> [String] {
        var out: [String] = []
        for f in files where f.hasSuffix(".app") && !f.dropLast(4).contains(".app/") && !f.contains("Library/") { let n = (f as NSString).lastPathComponent; if !out.contains(n) { out.append(n) } }
        return out
    }

    /// 这块芯片能不能跑它。Apple 芯片加载不了只有 Intel 版的内核驱动，转译也管不到内核
    static func loads(_ kext: String) -> Bool {
        var arm: Int32 = 0, n = MemoryLayout<Int32>.size
        sysctlbyname("hw.optional.arm64", &arm, &n, nil, 0)
        guard arm == 1, let a = Bundle(path: kext)?.executableArchitectures, !a.isEmpty else { return true }
        return a.contains { $0.intValue == NSBundleExecutableArchitectureARM64 }
    }

    /// 证书上的公司名：Developer ID Application: Omi Software Studio Inc. (W6TYCWRYPK) → Omi Software Studio Inc.
    static func company(_ summary: String) -> String? {
        guard summary.hasPrefix("Developer ID Application: ") else { return nil }
        let s = summary.dropFirst(26)
        let n = (s.range(of: " (", options: .backwards).map { s[..<$0.lowerBound] } ?? s).trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? nil : n
    }

    /// 还开着的系统扩展：开发者|标识。用户在系统设置里删掉或关掉以后，这里就没有它了
    public static func live(root: String = "") -> Set<String> {
        Set(extensions(URL(fileURLWithPath: root + "/Library/SystemExtensions/db.plist")).map { ($0.team ?? "") + "|" + $0.id })
    }
}

/// 系统设置里管系统扩展的那几个小窗。一个小窗一类
public enum ExtensionSheet: String, Sendable, CaseIterable {
    case network = "network_extension", security = "endpoint_security", camera = "cmio", driver = "driver_extension"
    public init(_ k: Addons.Kind) { self = k == .network ? .network : k == .security ? .security : k == .camera ? .camera : .driver }
    /// 直接打开这个小窗（27.3 实测；前一个小窗没点「完成」时系统会忽略）
    public var url: URL { URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences?extensionPointIdentifier=com.apple.system_extension.\(rawValue).extension-point")! }

    static let words = SystemNames.strings(url: URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions/SettingsSystemExtensionController.appex/Contents/Resources/Localizable.loctable"))
    static func word(_ k: String) -> String? { (words[k] as? String).flatMap { $0.isEmpty || $0.count > 60 ? nil : $0 } }
    /// 系统界面上的原文；「删除扩展」老系统没有，就只能关开关
    public static var delete: String? { word("SYSTEM_EXTENSIONS_DELETE_EXTENSION") }
    public static var done: String { word("SYSTEM_EXTENSIONS_DONE") ?? L10n.t("完成", "Done") }
    public var title: String {
        switch self {
        case .network: return Self.word("NETWORK_EXTENSIONS") ?? L10n.t("网络扩展", "Network Extensions")
        case .security: return Self.word("ENDPOINT_SECURITY_EXTENSIONS") ?? L10n.t("端点安全性扩展", "Endpoint Security Extensions")
        case .camera: return Self.word("CMIO_EXTENSIONS") ?? L10n.t("相机扩展", "Camera Extensions")
        case .driver: return Self.word("DRIVERKIT_EXTENSIONS") ?? L10n.t("驱动程序扩展", "Driver Extensions")
        }
    }
}
