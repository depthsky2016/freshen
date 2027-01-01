import AppKit
import Foundation
import SQLite3

// 权限（第十九轮，12-22 作者「帮助用户管理好他软件的同时，也帮他管理好软件的权限」）。
// 可行边界见 docs/research/2026-12-22-权限可行边界-本机实测.md：
//   - 看屏幕、控制电脑、读所有文件、记录键盘这四项在系统级权限库里，常新有完全磁盘访问时能读；
//   - 麦克风、摄像头在用户级权限库里，macOS 27 起谁也读不到，只能看 App 自己声明会不会用；
//   - 收回（tccutil reset）不需要先读到，也不要管理员密码；替用户打开做不到，只能直达系统设置。

/// 系统设置「隐私与安全性」里各项的真实叫法。
/// 各版本、各语言叫法不一样（27 的简体是「录屏与系统录音」「无障碍」「输入监控」「完全磁盘访问权限」，14 是「屏幕录制」「辅助功能」），
/// 写死会和用户看到的对不上，所以直接读系统设置自己用的那张翻译表。表在系统分区里，谁都能读；读不到或格式变了就返回空，用内置叫法。
public enum SystemNames {
    public static let tableURL = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/Resources/Localizable.loctable")

    /// 进程里只读一次（表有 3 MB 左右）。读权限前先在后台碰一下它，界面用到时已经在内存里。
    static let picked: [String: Any] = strings()
    public static let current: [Capability: String] = names(in: picked)
    /// 给常新自己授权那几步里，系统对话框上的按钮名
    public static let grant: GrantLabels = grantLabels(in: picked)

    /// 每一项在表里的键，靠前的优先（15 起屏幕录制改叫「录屏与系统录音」，旧系统只有后一个键）
    static let keys: [(Capability, [String])] = [
        (.screen, ["SCREENANDAUDIOCAPTURE", "SCREEN_CAPTURE_HEADER", "SCREEN_CAPTURE"]),
        (.control, ["ACCESSIBILITY_APPS"]),   // 27.3 起要看的是另一页，见 names
        (.allFiles, ["ALL_FILES", "FILES_FULL_DISK_ACCESS"]),
        (.keyboard, ["LISTEN_EVENT"]),
        (.microphone, ["MICROPHONE"]),
        (.camera, ["CAMERA"]),
    ]

    /// 系统翻译表里，跟着系统语言的那一份
    public static func strings(url: URL = tableURL, languages: [String] = Locale.preferredLanguages) -> [String: Any] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let root = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return [:] }
        let available = root.keys.filter { $0 != "LocProvenance" && root[$0] is [String: Any] }
        guard let pick = Bundle.preferredLocalizations(from: available, forPreferences: languages).first,
              let strings = root[pick] as? [String: Any] else { return [:] }
        return strings
    }

    public static func load(url: URL = tableURL, languages: [String] = Locale.preferredLanguages) -> [Capability: String] {
        names(in: strings(url: url, languages: languages))
    }

    /// 授权那几步的按钮名。表里没有「绕过系统保护」这一句的，就是 27.3 之前的系统，走老办法。
    public static func grantLabels(in strings: [String: Any]) -> GrantLabels {
        func label(_ key: String) -> String? {
            guard let s = strings[key] as? String, !s.isEmpty, s.count <= 60 else { return nil }
            return s
        }
        return GrantLabels(bypass: label("FDA_ASK_BYPASS"), chooseFolders: label("FDA_ASK_CHOOSE_FOLDERS"), ok: label("BYPASS_APPROVAL_OK"),
                           turnOn: label("FDA_REVIEW_ALLOW"), quitNow: label("ALL_FILES_FDA_WARNING_QUIT_NOW"))
    }

    static func names(in strings: [String: Any]) -> [Capability: String] {
        var out: [Capability: String] = [:]
        for (cap, names) in keys {
            if let hit = names.lazy.compactMap({ strings[$0] as? String }).first(where: { !$0.isEmpty && $0.count <= 60 }) { out[cap] = hit }
        }
        if isList(strings), let s = strings["ACCESSIBILITY"] as? String, !s.isEmpty, s.count <= 60 { out[.control] = s }
        return out
    }
    /// 27.3 把「控制电脑」单独分成一页，列的是能控制整台 Mac 的 App，没有开关，只能加和减；原来的「无障碍」只剩读屏这类辅助工具
    static func isList(_ strings: [String: Any]) -> Bool { strings["ACCESSIBILITY_ROW_GLOBAL"] is String }
    public static let controlIsList = isList(picked)
}

/// 系统设置别处用到的几个原文
public enum SystemWords {
    static func table(_ n: String) -> [String: Any] { SystemNames.strings(url: URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions/\(n).appex/Contents/Resources/Localizable.loctable")) }
    static let updates = table("SoftwareUpdateSettingsExtension")
    public static let update = L10n.t("软件更新", "Software Update")
    public static let autoUpdate = updates["Automatic Updates"] as? String ?? L10n.t("自动更新", "Automatic Updates")
    public static let security = updates["Install system data files and security updates"] as? String ?? L10n.t("安装系统数据文件和安全性更新", "Install system data files and security updates")
    public static let fileVault = SystemNames.picked["FileVault"] as? String ?? L10n.t("文件保险箱", "FileVault")
    public static let knownDevelopers = SystemNames.picked["App Store & Known Developers"] as? String ?? L10n.t("App Store 与已知开发者", "App Store & Known Developers")
    public static let privacy = L10n.t("隐私与安全", "Privacy & Security")
}

/// 一个 App 能做的事。用它能做的事来叫，不用系统的名词（系统的叫法放在 systemName 里，方便对照系统设置）。
public enum Capability: String, CaseIterable, Sendable, Codable, Hashable {
    case screen, control, allFiles, keyboard, microphone, camera

    /// 排序和展示的先后：越能碰到用户东西的越靠前
    public static let ordered: [Capability] = [.screen, .control, .allFiles, .keyboard, .microphone, .camera]

    public var title: String {
        switch self {
        case .screen: return L10n.t("看屏幕", "See the screen")
        case .control: return L10n.t("控制电脑", "Control this Mac")
        case .allFiles: return L10n.t("读所有文件", "Read all files")
        case .keyboard: return L10n.t("记录键盘", "Record keystrokes")
        case .microphone: return L10n.t("用麦克风", "Use the microphone")
        case .camera: return L10n.t("用摄像头", "Use the camera")
        }
    }

    /// 系统设置里这一项的叫法。先从系统自带的翻译表里取（跟着系统版本和系统语言走，和用户在系统设置里看到的一字不差），
    /// 取不到再用内置的叫法。
    public var systemName: String {
        if let name = SystemNames.current[self] { return name }
        switch self {
        case .screen: return L10n.t("屏幕录制", "Screen Recording")
        case .control: return L10n.t("辅助功能", "Accessibility")
        case .allFiles: return L10n.t("完全磁盘访问权限", "Full Disk Access")
        case .keyboard: return L10n.t("输入监控", "Input Monitoring")
        case .microphone: return L10n.t("麦克风", "Microphone")
        case .camera: return L10n.t("摄像头", "Camera")
        }
    }

    /// 记在系统级权限库里的四项（常新有完全磁盘访问时读得到）。
    /// 麦克风、摄像头记在用户级权限库里：macOS 26 及更早读得到，27 起读不到，只能看 App 声明会不会用。
    public static let systemLevel: Set<Capability> = [.screen, .control, .allFiles, .keyboard]

    /// tccutil reset 用的服务名（控制电脑在系统里是两条：辅助功能和模拟输入）
    public var tccServices: [String] {
        switch self {
        case .screen: return ["ScreenCapture"]
        case .control: return ["Accessibility", "PostEvent"]
        case .allFiles: return ["SystemPolicyAllFiles"]
        case .keyboard: return ["ListenEvent"]
        case .microphone: return ["Microphone"]
        case .camera: return ["Camera"]
        }
    }

    static func from(service: String) -> Capability? {
        switch service {
        case "kTCCServiceScreenCapture": return .screen
        case "kTCCServiceAccessibility", "kTCCServicePostEvent": return .control
        case "kTCCServiceSystemPolicyAllFiles": return .allFiles
        case "kTCCServiceListenEvent": return .keyboard
        case "kTCCServiceMicrophone": return .microphone
        case "kTCCServiceCamera": return .camera
        default: return nil
        }
    }

    /// App 自己的 Info.plist 里声明会用这一项的键（没有键的四项看不出来）
    var usageKeys: [String] {
        switch self {
        case .microphone: return ["NSMicrophoneUsageDescription"]
        case .camera: return ["NSCameraUsageDescription"]
        default: return []
        }
    }

    var settingsAnchor: String {
        switch self {
        case .screen: return "Privacy_ScreenCapture"
        case .control: return "Privacy_Accessibility"
        case .allFiles: return "Privacy_AllFiles"
        case .keyboard: return "Privacy_ListenEvent"
        case .microphone: return "Privacy_Microphone"
        case .camera: return "Privacy_Camera"
        }
    }

    /// 系统设置里这一项的那一页
    public var settingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(settingsAnchor)")!
    }
}

/// 系统权限库里的一条登记
public struct PermissionEntry: Sendable, Hashable {
    public enum Client: Sendable, Hashable {
        case bundle(String)     // 按 App 标识登记
        case path(String)       // 按路径登记（命令行工具、App 里的帮手程序）
    }
    public let capability: Capability
    public let client: Client
    public let allowed: Bool
    public let modified: Date

    public init(capability: Capability, client: Client, allowed: Bool, modified: Date = .distantPast) {
        self.capability = capability; self.client = client; self.allowed = allowed; self.modified = modified
    }
}

public enum PermissionRead: Sendable, Equatable {
    case ok([PermissionEntry])
    /// 常新还没有完全磁盘访问，系统不让读
    case needsAccess
    /// 库不在或者读坏了（附原因，进日志）
    case unavailable(String)
}

/// 这一次读到了什么
public struct PermissionSnapshot: Sendable {
    public var entries: [PermissionEntry] = []
    /// 这次真读到状态的那几项（没读到的只能看 App 声明）
    public var readable: Set<Capability> = []
    /// 系统级权限库被系统拦着：要用户给常新开完全磁盘访问
    public var needsAccess = false
    public init(entries: [PermissionEntry] = [], readable: Set<Capability> = [], needsAccess: Bool = false) {
        self.entries = entries; self.readable = readable; self.needsAccess = needsAccess
    }
}

/// 归到一个 App 名下的权限
public struct AppPermissions: Sendable, Hashable {
    /// 开着的
    public var held: Set<Capability> = []
    /// 登记过但关着的
    public var off: Set<Capability> = []
    /// App 自己声明会用、但系统不让查状态的（macOS 27 上的麦克风、摄像头）
    public var declared: Set<Capability> = []
    /// 收回时要逐个重置的标识（主 App 加它的帮手进程）
    public var bundleClients: Set<String> = []
    /// 最近一次改动
    public var lastChanged: Date?

    public init() {}

    public var heldOrdered: [Capability] { Capability.ordered.filter(held.contains) }
}

public struct PermissionOverview: Sendable, Equatable {
    /// App 路径 → 它的权限（包括不在常新清单里的：系统自带的终端、输入法、开发目录里的构建）
    public var apps: [String: AppPermissions] = [:]
    /// 开着权限、文件还在、但不属于哪个 App 的（bash、node 这类命令行工具）：路径 → 哪几项
    public var tools: [String: Set<Capability>] = [:]
    /// 登记还在、东西已经不在这台 Mac 上的：标识或文件名 → 哪几项
    public var gone: [String: Set<Capability>] = [:]
    public var readable: Set<Capability> = []
    public init() {}
}

public enum PermissionStore {
    public static let systemDB = "/Library/Application Support/com.apple.TCC/TCC.db"
    /// macOS 26 及更早，麦克风、摄像头在这里；27 起这个文件不在了
    public static var userDB: String { NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db" }
    /// 权限页算「很久没打开」的门槛：30 天。比卸载页的 90 天短，因为收回以后系统还会再问，代价小。
    public static let idleDays = 30

    // MARK: 读

    /// 读一个权限库。没有完全磁盘访问时返回 .needsAccess。
    public static func read(path: String) -> PermissionRead {
        guard FileManager.default.fileExists(atPath: path) else { return .unavailable("no database") }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let rc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)
        if rc != SQLITE_OK { return denied(rc) ? .needsAccess : .unavailable("open \(rc)") }
        var st: OpaquePointer?
        defer { sqlite3_finalize(st) }
        let prc = sqlite3_prepare_v2(db, "SELECT service, client, client_type, auth_value, last_modified FROM access", -1, &st, nil)
        if prc != SQLITE_OK { return denied(prc) ? .needsAccess : .unavailable("prepare \(prc)") }
        var out: [PermissionEntry] = []
        while true {
            let s = sqlite3_step(st)
            if s == SQLITE_DONE { break }
            guard s == SQLITE_ROW else { return denied(s) ? .needsAccess : .unavailable("step \(s)") }
            guard let svc = sqlite3_column_text(st, 0), let cli = sqlite3_column_text(st, 1),
                  let cap = Capability.from(service: String(cString: svc)) else { continue }
            let client = String(cString: cli)
            let type = sqlite3_column_int(st, 2)
            // auth_value：0 拒绝，2 允许，3 有限允许
            let auth = sqlite3_column_int(st, 3)
            let when = Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(st, 4)))
            out.append(.init(capability: cap, client: type == 1 ? .path(client) : .bundle(client), allowed: auth >= 2, modified: when))
        }
        return .ok(out)
    }

    /// 系统级权限库现在读不读得到（等用户在系统设置里打开开关时，隔两秒问一次）
    public static func systemReadable(path: String = systemDB) -> Bool {
        if case .ok = read(path: path) { return true }
        return false
    }

    /// 系统拦着不让读时 SQLite 报的几种码（没有完全磁盘访问时本机实测是 SQLITE_AUTH）
    static func denied(_ rc: Int32) -> Bool { rc == SQLITE_AUTH || rc == SQLITE_PERM || rc == SQLITE_CANTOPEN }

    /// 两个库各读一遍：系统级的四项，加上旧系统上用户级的麦克风、摄像头
    public static func snapshot(systemDB: String = systemDB, userDB: String = userDB) -> PermissionSnapshot {
        var s = PermissionSnapshot()
        switch read(path: systemDB) {
        case .ok(let e):
            s.entries += e.filter { Capability.systemLevel.contains($0.capability) }
            s.readable.formUnion(Capability.systemLevel)
        case .needsAccess: s.needsAccess = true
        case .unavailable: break
        }
        if case .ok(let e) = read(path: userDB) {
            s.entries += e.filter { !Capability.systemLevel.contains($0.capability) }
            s.readable.formUnion([.microphone, .camera])
        }
        return s
    }

    /// App 自己声明会用的（读它的 Info.plist，不需要任何授权）
    public static func declared(appPath: String) -> Set<Capability> {
        let plist = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/Info.plist")
        guard let d = NSDictionary(contentsOf: plist) as? [String: Any] else { return [] }
        return Set(Capability.allCases.filter { c in c.usageKeys.contains { d[$0] != nil } })
    }

    // MARK: 归到 App 名下

    /// 现在开着的 App。每个都要隔着进程问路径，别在主线程调
    public static func openApps() -> Set<String> { Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }.compactMap(topApp)) }
    /// 路径所在的最外层 App（/Applications/A.app/Contents/…/B.app → /Applications/A.app）；不在哪个 App 里返回 nil
    public static func topApp(_ path: String) -> String? {
        if let r = path.range(of: ".app/") { return String(path[..<r.lowerBound]) + ".app" }
        return path.hasSuffix(".app") ? path : nil
    }

    /// 把登记归到 App 上。
    /// 按标识登记的：先看是不是常新清单里的 App；不是就问系统这个标识装在哪（locate），归到它所在的最外层 App，
    ///   帮手进程因此跟着主 App；系统也找不到的，再看是不是某个已装 App 的标识后面加了一段（.helper、-helper）。
    /// 按路径登记的：在某个 App 里面的归那个 App；单独的可执行文件算命令行工具。
    /// 哪儿都找不到的，算已经不在这台 Mac 上。
    public static func overview(snapshot: PermissionSnapshot, installed: [(bundleID: String, path: String)],
                                declared: [String: Set<Capability>] = [:],
                                locate: (String) -> String? = { _ in nil },
                                exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> PermissionOverview {
        var o = PermissionOverview()
        o.readable = snapshot.readable
        var byID: [String: String] = [:]
        // 同一个标识装了多份时，认「应用程序」文件夹里的那份
        for a in installed.sorted(by: { rank($0.path) > rank($1.path) }) { byID[a.bundleID] = a.path }
        let idsLongestFirst = byID.keys.sorted { $0.count > $1.count }
        var located: [String: String?] = [:]

        func owner(_ e: PermissionEntry) -> String? {
            switch e.client {
            case .bundle(let id):
                if let p = byID[id] { return p }
                if located[id] == nil { located[id] = .some(locate(id).flatMap(topApp)) }
                if let p = located[id] ?? nil { return p }
                return idsLongestFirst.first { id.hasPrefix($0 + ".") || id.hasPrefix($0 + "-") }.flatMap { byID[$0] }
            case .path(let p):
                guard exists(p), let app = topApp(p) else { return nil }
                return app
            }
        }

        for e in snapshot.entries {
            if let app = owner(e) {
                var a = o.apps[app] ?? AppPermissions()
                if e.allowed { a.held.insert(e.capability) } else { a.off.insert(e.capability) }
                if case .bundle(let id) = e.client { a.bundleClients.insert(id) }
                a.lastChanged = max(a.lastChanged ?? .distantPast, e.modified)
                o.apps[app] = a
            } else if case .path(let p) = e.client, exists(p) {
                if e.allowed { o.tools[p, default: []].insert(e.capability) }
            } else {
                let label: String
                switch e.client { case .bundle(let id): label = id; case .path(let p): label = (p as NSString).lastPathComponent }
                o.gone[label, default: []].insert(e.capability)
            }
        }
        // 同一项既有开着又有关着的登记（主 App 开着、帮手关着）：算开着
        for (k, var a) in o.apps { a.off.subtract(a.held); o.apps[k] = a }
        // 状态读得到的那几项不看声明；读不到的才用声明顶上
        for (path, caps) in declared {
            let d = caps.subtracting(snapshot.readable)
            guard !d.isEmpty else { continue }
            var a = o.apps[path] ?? AppPermissions()
            a.declared = d
            o.apps[path] = a
        }
        // 每个 App 自己的标识总要在收回名单里（收回查不到状态的麦克风、摄像头时用）
        for a in installed where o.apps[a.path] != nil { o.apps[a.path]!.bundleClients.insert(a.bundleID) }
        return o
    }

    static func rank(_ path: String) -> Int { path.hasPrefix("/Applications/") ? 0 : 1 }

    // MARK: 收回

    /// 收回一个 App 的几项权限：逐个标识、逐个服务重置。收回后它下次要用时系统会重新问。
    /// 成没成以调用方回读权限库为准；这里返回 tccutil 没成功的条数只进日志。
    @discardableResult
    public static func revoke(_ caps: Set<Capability>, clients: Set<String>,
                              run: (String, [String]) -> Bool = { exe, args in Shell.run(exe, args, timeout: 20)?.status == 0 }) -> Int {
        var failed = 0
        for id in clients.sorted() {
            for c in Capability.ordered where caps.contains(c) {
                for s in c.tccServices where !run("/usr/bin/tccutil", ["reset", s, id]) { failed += 1 }
            }
        }
        return failed
    }
}

// MARK: - 卸载时一并收回

extension PermissionStore {
    /// 一个 App 和它里面帮手程序的标识。卸载前收回权限用：很多 App 的权限登记在帮手名下（X Helper.app、登录项、扩展）。
    /// 只往下找六层，不进资源目录，够到 Contents/Frameworks/X.framework/Versions/A/Helpers/X Helper.app。
    public static func bundleIDs(inApp path: String) -> Set<String> {
        func id(_ bundle: String) -> String? {
            let s = NSDictionary(contentsOfFile: bundle + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String
            return s.flatMap { $0.isEmpty ? nil : $0 }
        }
        var ids = Set<String>()
        if let main = id(path) { ids.insert(main) }
        let kinds: Set<String> = ["app", "xpc", "appex"]
        let skip: Set<String> = ["Resources", "_CodeSignature", "Headers", "Modules", "MacOS"]
        guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: path + "/Contents"), includingPropertiesForKeys: [.isDirectoryKey],
                                                     options: [.skipsHiddenFiles]) else { return ids }
        for case let u as URL in e {
            let ext = u.pathExtension.lowercased()
            if kinds.contains(ext) {
                if let i = id(u.path) { ids.insert(i) }
                e.skipDescendants()
            } else if e.level >= 6 || skip.contains(u.lastPathComponent) || ext == "lproj" || ext == "bundle" {
                e.skipDescendants()
            }
        }
        return ids
    }

    /// 把这些标识名下的权限登记全部重置（屏幕录制、辅助功能、麦克风、摄像头、文件夹这些都算）。
    /// 系统只认还装在本机的 App，所以卸载时要在挪走之前做；删掉以后再收回会被拒，登记就留在系统设置里清不掉了。
    /// 返回至少成功了一条。
    @discardableResult
    public static func resetAll(clients: Set<String>,
                                run: (String, [String]) -> Bool = { exe, args in Shell.run(exe, args, timeout: 15)?.status == 0 }) -> Bool {
        var ok = false
        for id in clients.sorted() where run("/usr/bin/tccutil", ["reset", "All", id]) { ok = true }
        return ok
    }
}

// MARK: - 收回记录

/// 一次收回：哪天收回了哪个 App 的哪几项。和安装记录分开存（revokes.json）：
/// 安装记录的种类是定死的几种，往里加新种类，旧版本的常新会整份读不出来。
public struct RevokeEntry: Codable, Identifiable, Sendable, Hashable {
    public var id = UUID()
    public var date = Date()
    public var appName: String
    public var bundleID: String
    public var path: String
    /// 存原始名字：以后多出新的权限种类，旧版本读到不认识的就跳过
    public var capabilities: [String]
    public var caps: [Capability] { Capability.ordered.filter { capabilities.contains($0.rawValue) } }

    public init(appName: String, bundleID: String, path: String, caps: [Capability], date: Date = Date()) {
        self.appName = appName; self.bundleID = bundleID; self.path = path
        self.capabilities = caps.map(\.rawValue); self.date = date
    }
}

public final class PermissionLog: @unchecked Sendable {
    public static let shared = PermissionLog()
    let url: URL
    private let lock = NSLock()

    public init(url: URL? = nil) {
        if let url { self.url = url; return }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.url = dir.appendingPathComponent("revokes.json")
    }

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    /// 最新的在前
    public func all() -> [RevokeEntry] {
        lock.lock(); defer { lock.unlock() }
        return read().sorted { $0.date > $1.date }
    }

    public func add(_ entries: [RevokeEntry]) {
        guard !entries.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let list = Array((read() + entries).sorted { $0.date > $1.date }.prefix(1000))
        if let d = try? Self.encoder.encode(list) { try? d.write(to: url, options: .atomic) }
    }

    func read() -> [RevokeEntry] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? Self.decoder.decode([RevokeEntry].self, from: d)) ?? []
    }
}

// MARK: - 给常新自己授权，系统要用户怎么点

/// macOS 27.3 把「完全磁盘访问权限」的授权改了三处（12-22 本机实测加外部资料，见 docs/research/2026-12-22-权限可行边界-本机实测.md）：
/// 链接只能到「隐私与安全」这一层，进不了那张列表；往列表里拖图标的做法被去掉；点 + 选了 App 以后多了一串确认。
public enum GrantFlow: String, Sendable {
    /// 27.3 起：自己点进列表，点 + 选 App，再过确认
    case review
    /// 更早的系统：链接直接打开列表，打开开关（或把图标拖进去）
    case toggle
}

/// 系统对话框上的按钮名，取自系统翻译表；取不到的是 nil，界面用自己的译文补
public struct GrantLabels: Sendable, Equatable {
    public var bypass: String?
    public var chooseFolders: String?
    public var ok: String?
    public var turnOn: String?
    public var quitNow: String?
    public init(bypass: String? = nil, chooseFolders: String? = nil, ok: String? = nil, turnOn: String? = nil, quitNow: String? = nil) {
        self.bypass = bypass; self.chooseFolders = chooseFolders; self.ok = ok; self.turnOn = turnOn; self.quitNow = quitNow
    }
    public var flow: GrantFlow { bypass == nil ? .toggle : .review }
}

/// 访达和系统的选择窗口里，一个 App 显示成什么名字：App 包里跟着系统语言的那份显示名。
/// 引导里让用户「选常新」，写出来的名字要和他在选择窗口里看到的一样（中文系统显示「常新」，文件名是 Freshen.app）。
public enum AppDisplayName {
    public static func localized(appPath: String, languages: [String] = Locale.preferredLanguages) -> String? {
        let res = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/Resources")
        let lprojs = ((try? FileManager.default.contentsOfDirectory(atPath: res.path)) ?? [])
            .filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }
        guard let pick = Bundle.preferredLocalizations(from: lprojs, forPreferences: languages).first,
              let d = NSDictionary(contentsOf: res.appendingPathComponent("\(pick).lproj/InfoPlist.strings")) as? [String: String],
              let name = d["CFBundleDisplayName"] ?? d["CFBundleName"], !name.isEmpty else { return nil }
        return name
    }
}

/// 27.3 授权完成后系统让常新退出，但不再替它重新打开。只有这次退出是系统设置发起的，常新才自己重开一次；
/// 用户自己退出（菜单、⌘Q、Dock）一律不重开。
public enum GrantRelaunch {
    public static func isSystemSettings(path: String) -> Bool {
        path.contains("/System Settings.app/") || path.contains("/System Preferences.app/") || path.contains("SecurityPrivacyExtension")
    }
}

// MARK: - 授权小窗摆在哪

/// 点「去允许」后跟在系统设置旁边的小窗：右边放得下放右边，放不下放左边，再不行放它下面或上面；
/// 屏幕太小都放不下，就放屏幕右下角。坐标都是 AppKit 的（原点在左下）。
public enum GrantPanelLayout {
    public enum Side: Sendable { case right, left, below, above, free }

    public static func place(settings: CGRect?, screen: CGRect, size: CGSize, gap: CGFloat = 14) -> (origin: CGPoint, side: Side) {
        let margin: CGFloat = 10
        let corner = CGPoint(x: screen.maxX - size.width - 24, y: screen.minY + 24)
        guard let s = settings else { return (corner, .free) }
        func clampY(_ y: CGFloat) -> CGFloat { min(max(y, screen.minY + margin), screen.maxY - size.height - margin) }
        func clampX(_ x: CGFloat) -> CGFloat { min(max(x, screen.minX + margin), screen.maxX - size.width - margin) }
        // 竖直方向放在列表差不多的高度（窗口顶往下 150 上下），拖过去的路短
        let y = clampY(s.maxY - 150 - size.height)
        if s.maxX + gap + size.width <= screen.maxX - margin { return (CGPoint(x: s.maxX + gap, y: y), .right) }
        if s.minX - gap - size.width >= screen.minX + margin { return (CGPoint(x: s.minX - gap - size.width, y: y), .left) }
        // 两边都放不下：放下面或上面，横向靠窗口右半边（列表在右半边）
        let x = clampX(s.maxX - size.width - 20)
        if s.minY - gap - size.height >= screen.minY + margin { return (CGPoint(x: x, y: s.minY - gap - size.height), .below) }
        if s.maxY + gap + size.height <= screen.maxY - margin { return (CGPoint(x: x, y: s.maxY + gap), .above) }
        return (corner, .free)
    }

    /// 系统给的窗口位置原点在主屏左上角，AppKit 在左下角
    public static func flipped(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
}
