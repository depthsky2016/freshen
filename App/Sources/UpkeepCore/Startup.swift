import Foundation
import Darwin
import Collaboration
import HelperShared
import Security
import ServiceManagement

// 启动管理底座（第二十二轮，0.10.0）。
// 一个 App 开机自己跑起来有四条路，系统设置把它们混在两张表里：
//   1. ~/Library/LaunchAgents、/Library/LaunchAgents 里的文件（以你的身份跑）
//   2. /Library/LaunchDaemons 里的文件（以系统身份跑，动它要管理员）
//   3. 随 App 带着、登记给系统的（Contents/Library/LoginItems、LaunchAgents、LaunchDaemons）
//   4. 系统设置「登录时打开」那张名单
// 前三条不需要任何授权就读得到（2026-12-24 本机实测）：文件本身可读，系统开关有公开接口，登记过的都在 launchd 的服务清单里。
// 第 4 条只记在系统的后台项数据库里，常新有完全磁盘访问才读得到，读不到就如实说。
//
// 四类都在常新里关、都开得回来（第二十四轮，12-24 作者「让用户感觉经常像买了一台新电脑」；原来只关第 1 类，其余带去系统设置）：
//   1、3 用 launchctl disable；2 和 3 里以系统身份跑的也是 disable，但要管理员：走免密小助手，没开就输一次密码；
//   4 从名单里移除，开回时放回去（见 LoginItems）。
// launchctl 的停用和系统设置里的开关是两套记录：这里关了，系统设置里看起来还是开着，所以「开没开」要两边一起看。

public struct StartupItem: Hashable, Sendable {
    public enum Kind: String, Sendable { case agent, daemon, embedded, login }
    /// 什么时候跑：开机（登录）就跑、按时间表跑、别的程序叫它才跑
    public enum When: String, Sendable { case login, scheduled, onDemand }
    public enum State: String, Sendable { case on, offHere, offInSystem }

    public let label: String
    public let kind: Kind
    public let when: When
    public var state: State
    /// 启动文件；「登录时打开」没有
    public let plist: String?
    public let program: String?
    /// 解释器跑脚本时，脚本的路径
    public let script: String?
    public let pid: Int?
    /// 程序文件已经不在了
    public let broken: Bool
    /// 以系统身份跑，动它要管理员
    public let system: Bool

    public init(label: String, kind: Kind, when: When, state: State, plist: String? = nil, program: String? = nil,
                script: String? = nil, pid: Int? = nil, broken: Bool = false, system: Bool? = nil) {
        self.system = system ?? (kind == .daemon)
        self.label = label; self.kind = kind; self.when = when; self.state = state; self.plist = plist
        self.program = program; self.script = script; self.pid = pid; self.broken = broken
    }

    /// 是哪一项：标签会重（同一个标签在两个文件夹各有一份，或 App 自己又在「登录时打开」里），核对关没关成要认到文件
    public var key: String { kind.rawValue + ":" + (plist ?? label) }
    public var isOn: Bool { state == .on }
    /// 标签要拼进 launchctl 的命令里：空的、带斜杠空格的一律不碰（标签为空时 bootout 会作用到整个登录会话）
    public var safeLabel: Bool { PrivOp.safeLabel(label) }
    /// 常新能直接关的
    public var closable: Bool { isOn && (kind == .login || safeLabel) && label != HelperIDs.machService }
    /// 常新关过、能直接开回的
    public var reopenable: Bool { state == .offHere && (kind == .login ? program != nil : safeLabel) }
    /// 放在你自己的 Library 里，不用管理员就能挪走
    public func movable(home: String = NSHomeDirectory()) -> Bool { kind == .agent && plist?.hasPrefix(home + "/Library/LaunchAgents/") == true }
}

/// 关掉会影响正在用的功能的几类，不建议关、也不替用户勾上
public enum StartupCaution: String, Sendable, CaseIterable { case security, network, remote, input, sync, systemExtension }

public struct StartupOwner: Hashable, Sendable {
    public enum Kind: String, Sendable {
        case app        // 认得出是哪个 App，App 还在
        case gone       // App 或程序已经不在了
        case program    // 单独的后台程序（多半是更新程序），不属于某个装着的 App
        case script     // 脚本、命令行工具
    }
    public let id: String
    public let kind: Kind
    /// App 的路径；program 是后台程序自己所在的 .app（没有就是空）
    public let path: String?
    public let title: String
    public var items: [StartupItem]
    public var caution: StartupCaution?

    public init(id: String, kind: Kind, path: String?, title: String, items: [StartupItem], caution: StartupCaution? = nil) {
        self.id = id; self.kind = kind; self.path = path; self.title = title; self.items = items; self.caution = caution
    }

    /// 开机（登录）就会跑起来
    public var startsAtLogin: Bool { items.contains { $0.isOn && $0.when == .login } }
    public var scheduled: Bool { items.contains { $0.isOn && $0.when == .scheduled } }
    public var isOn: Bool { items.contains(where: \.isOn) }
    /// App 已经删了，留下的启动文件也早就关着：不会再跑，不用摆出来给用户看
    public var dormant: Bool { kind == .gone && !isOn }
    public var closable: [StartupItem] { items.filter(\.closable) }
    public var reopenable: [StartupItem] { items.filter(\.reopenable) }
    /// 还开着、但只能去系统设置里关的
    public var elsewhere: [StartupItem] { items.filter { $0.isOn && !$0.closable } }
    /// 它的后台部分现在正在跑
    public var running: Bool { items.contains { $0.pid != nil } }
}

public struct StartupOverview: Hashable, Sendable {
    public var owners: [StartupOwner] = []
    /// 「登录时打开」那张名单读到了没有
    public var loginListRead = false
    /// 没读到是因为没有完全磁盘访问（false 就是有权限但这个系统的格式读不懂，再去授权也没用）
    public var loginListDenied = false
    public init(owners: [StartupOwner] = [], loginListRead: Bool = false) { self.owners = owners; self.loginListRead = loginListRead }

    public func owner(path: String) -> StartupOwner? { owners.first { $0.kind == .app && $0.path == path } }
    public var items: [StartupItem] { owners.flatMap(\.items) }
    /// 现在开着的是哪几项
    public var onKeys: Set<String> { Set(items.filter(\.isOn).map(\.key)) }
    /// 常新能关的那一类里，现在开着的标签
    /// 同名的几项里还有关着的，不算开着（同一个标签可能既有启动文件、又在「登录时打开」里）
    public var onLabels: Set<String> { Set(items.filter(\.closable).map(\.label)).subtracting(items.filter { !$0.isOn }.map(\.label)) }
    /// 同一个标签有不止一个启动文件在用。launchctl 只认标签，停一个等于全停
    public func sharesLabel(_ i: StartupItem) -> Bool { items.contains { $0.label == i.label && $0.kind == .agent && $0.key != i.key } }
}

/// `launchctl print <domain>` 里要用的两段：登记着的服务（带进程号），和被停用 / 启用过的记录
public struct LaunchdDump: Sendable, Equatable {
    public var services: [String: Int?] = [:]
    public var overrides: [String: Bool] = [:]     // true = 停用
    public init(services: [String: Int?] = [:], overrides: [String: Bool] = [:]) { self.services = services; self.overrides = overrides }

    public static func parse(_ text: String) -> LaunchdDump {
        var d = LaunchdDump()
        var block = ""
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            if line == "\tservices = {" { block = "services"; continue }
            if line == "\tdisabled services = {" { block = "disabled"; continue }
            if line == "\t}" { block = ""; continue }
            switch block {
            case "services":
                let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard f.count >= 3 else { continue }
                // 标签里可能有空格：前两栏是进程号和上次退出码，其余都是标签
                d.services[f[2...].joined(separator: " ")] = .some(Int(f[0]).flatMap { $0 > 0 ? $0 : nil })
            case "disabled":
                let f = line.components(separatedBy: "\" => ")
                guard f.count == 2, let q = f[0].firstIndex(of: "\"") else { continue }
                let v = f[1].trimmingCharacters(in: .whitespaces)
                d.overrides[String(f[0][f[0].index(after: q)...])] = v == "disabled" || v == "true"
            default: continue
            }
        }
        return d
    }
}

/// 系统后台项数据库里要用的：登录时打开的 App，和随 App 登记的各项开没开
public struct LoginList: Sendable, Equatable {
    public struct App: Sendable, Equatable { public let bundleID: String; public let path: String?; public let allowed: Bool }
    public var opens: [App] = []
    public var embedded: [String: Bool] = [:]
    public init(opens: [App] = [], embedded: [String: Bool] = [:]) { self.opens = opens; self.embedded = embedded }
}

public enum StartupStore {
    public struct Folder: Sendable {
        public let path: String
        public let kind: StartupItem.Kind
        public init(_ path: String, _ kind: StartupItem.Kind) { self.path = path; self.kind = kind }
    }
    public static var folders: [Folder] {
        [Folder(NSHomeDirectory() + "/Library/LaunchAgents", .agent), Folder("/Library/LaunchAgents", .agent), Folder("/Library/LaunchDaemons", .daemon)]
    }

    /// 除了文件本身，判断归属和状态要问系统的几件事；单测里换成假的
    public struct Probe: Sendable {
        /// 系统设置里这个启动文件的开关是不是被关了
        public var systemOff: @Sendable (URL) -> Bool
        public var exists: @Sendable (String) -> Bool
        public var locate: @Sendable (String) -> String?
        public var team: @Sendable (String) -> String?
        /// 一批 App 各是谁签的
        public var teams: @Sendable ([String]) -> [String: String]
        /// 系统自带的一份「启动项是谁家的」对照表：标签 → App 标识
        public var known: [String: [String]]
        public init(systemOff: @escaping @Sendable (URL) -> Bool = { SMAppService.statusForLegacyPlist(at: $0) == .requiresApproval },
                    exists: @escaping @Sendable (String) -> Bool = { StartupStore.present($0) },
                    locate: @escaping @Sendable (String) -> String? = { _ in nil },
                    team: @escaping @Sendable (String) -> String? = { StartupStore.signingTeam($0) },
                    teams: @escaping @Sendable ([String]) -> [String: String] = { StartupStore.signingTeams($0) },
                    known: [String: [String]] = StartupStore.systemAttributions()) {
            self.systemOff = systemOff; self.exists = exists; self.locate = locate; self.team = team; self.teams = teams; self.known = known
        }
    }

    // MARK: 读

    public static func launchd(_ domain: String) -> LaunchdDump {
        LaunchdDump.parse(Shell.run("/bin/launchctl", ["print", domain], timeout: 20)?.stdout ?? "")
    }
    public static var userDomain: String { "gui/\(getuid())" }

    /// 文件在不在。所在文件夹没有权限进去看的、在没接上的外接盘上的，一律当作在：不能把看不到说成已经删了
    public static func present(_ path: String) -> Bool { present(path, hops: 0) }
    static func present(_ path: String, hops: Int) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: path) { return true }
        if path.hasPrefix("/Volumes/") {
            let parts = path.split(separator: "/")
            if parts.count >= 2, !fm.fileExists(atPath: "/Volumes/\(parts[1])") { return true }
        }
        // 路上有替身链接的（把 App 放在外接盘上、「应用程序」里只留一个链接），顺着链接看
        if hops < 8 {
            var at = ""
            let parts = path.split(separator: "/")
            for (n, c) in parts.enumerated() {
                at += "/" + c
                guard let to = try? fm.destinationOfSymbolicLink(atPath: at) else { continue }
                let base = to.hasPrefix("/") ? to : ((at as NSString).deletingLastPathComponent as NSString).appendingPathComponent(to)
                return present((([base] + parts[(n + 1)...].map(String.init)).joined(separator: "/") as NSString).standardizingPath, hops: hops + 1)
            }
        }
        var dir = (path as NSString).deletingLastPathComponent
        while dir != "/", !dir.isEmpty {
            if fm.fileExists(atPath: dir) { return access(dir, X_OK) != 0 }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return false
    }

    public static func signingTeam(_ path: String) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// 几百个 App 的签名第一次读要半分钟（冷盘）：并行读，按「路径 + 签名文件的修改时间」记在缓存里，以后只读新装和换过版本的
    public static func signingTeams(_ apps: [String], cache url: URL = teamCacheURL) -> [String: String] {
        struct Entry: Codable { let stamp: Double; let team: String }
        let old = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: url))) ?? [:]
        func stamp(_ p: String) -> Double {
            let a = try? FileManager.default.attributesOfItem(atPath: p + "/Contents/_CodeSignature/CodeResources")
            return (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        }
        let stamps = apps.map(stamp)
        let lock = NSLock()
        var now: [String: Entry] = [:]
        var todo: [Int] = []
        for (i, p) in apps.enumerated() where stamps[i] > 0 { if let e = old[p], e.stamp == stamps[i] { now[p] = e } else { todo.append(i) } }
        DispatchQueue.concurrentPerform(iterations: todo.count) { k in
            let i = todo[k], t = signingTeam(apps[i]) ?? ""
            lock.lock(); now[apps[i]] = Entry(stamp: stamps[i], team: t); lock.unlock()
        }
        if !todo.isEmpty || now.count != old.count {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(now).write(to: url, options: .atomic)
        }
        return now.compactMapValues { $0.team.isEmpty ? nil : $0.team }
    }
    public static var teamCacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen/app-teams.json")
    }

    public static func systemAttributions() -> [String: [String]] {
        let p = "/System/Library/PrivateFrameworks/BackgroundTaskManagement.framework/Versions/A/Resources/attributions.plist"
        guard let d = NSDictionary(contentsOfFile: p) as? [String: [String: Any]] else { return [:] }
        return d.compactMapValues { $0["AssociatedBundleIdentifiers"] as? [String] }
    }

    static func strings(_ v: Any?) -> [String] { (v as? [String]) ?? (v as? String).map { [$0] } ?? [] }

    /// 什么时候跑。RunAtLoad 和 KeepAlive 都会在登录（开机）时拉起来
    static func when(_ d: [String: Any]) -> StartupItem.When {
        if d["RunAtLoad"] as? Bool == true { return .login }
        if let k = d["KeepAlive"] { if (k as? Bool) ?? true { return .login } }
        if d["StartInterval"] != nil || d["StartCalendarInterval"] != nil { return .scheduled }
        return .onDemand
    }

    static let interpreters: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "tcsh", "csh", "fish", "env", "python", "python2", "python3", "perl", "ruby", "node", "bun", "deno", "osascript", "open", "caffeinate", "nohup", "php", "java", "swift"]
    static func isInterpreter(_ p: String) -> Bool {
        let n = (p as NSString).lastPathComponent
        return interpreters.contains(n) || n.hasPrefix("python3.") || n.hasPrefix("node@")
    }

    /// 解释器真正跑的是什么。返回（给用户看的脚本路径，跑的是某个 App 时那个 App 里的路径）
    static func runs(_ interpreter: String, _ rest: [String]) -> (String?, String?) {
        let paths = rest.filter { $0.hasPrefix("/") && !$0.hasPrefix("/dev/") }
        if interpreter == "open" { let a = paths.first { $0.contains(".app") }; return (a ?? paths.first, a) }
        // sh -c 后面是一整句命令：只有一开头就是某个 App 的才算那个 App 的，截到 .app 为止
        if let n = rest.firstIndex(where: { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.hasSuffix("c") }), n + 1 < rest.count,
           ["sh", "bash", "zsh", "dash", "ksh", "tcsh", "csh", "fish"].contains(interpreter) {
            var c = rest[n + 1].trimmingCharacters(in: .whitespaces)
            if c.hasPrefix("exec ") { c = String(c.dropFirst(5)) }
            c = c.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            guard c.hasPrefix("/"), let e = c.range(of: ".app/") else { return (nil, nil) }
            let app = String(c[..<e.lowerBound]) + ".app"
            return app.contains(where: { ";&|\"'$".contains($0) }) ? (nil, nil) : (app, app)
        }
        let s = paths.first
        return (s, s.flatMap { $0.contains(".app/") || $0.hasSuffix(".app") ? $0 : nil })
    }

    struct Raw { let item: StartupItem; let app: String?; let ids: [String] }

    static func read(_ file: String, kind: StartupItem.Kind, inApp app: String? = nil, dump: LaunchdDump, probe: Probe) -> Raw? {
        guard let d = NSDictionary(contentsOfFile: file) as? [String: Any],
              let label = d["Label"] as? String, !label.isEmpty, !label.hasPrefix("com.apple.") else { return nil }
        let args = strings(d["ProgramArguments"])
        var program = d["Program"] as? String ?? args.first
        if let app, let b = d["BundleProgram"] as? String { program = app + "/" + b }
        var script: String?, target = program
        if let p = program, isInterpreter(p) {
            (script, target) = runs((p as NSString).lastPathComponent, Array(args.dropFirst()))
        }
        // 只认绝对路径：写成相对名字的由系统按 PATH 去找，找不到也不能说它没了。
        // 解释器跑的，只有跑的就是某个 App 时才判断在不在；脚本后面跟的参数、自己写的脚本，都不能拿来说「App 已经删了」
        let broken = (target ?? program).map { $0.hasPrefix("/") && !probe.exists($0) } ?? false
        let state: StartupItem.State
        if app != nil { state = dump.services[label] != nil && dump.overrides[label] != true ? .on : .offInSystem }   // 常新关的在 overview 里改成 offHere
        else if probe.systemOff(URL(fileURLWithPath: file)) { state = .offInSystem }
        else if dump.overrides[label] ?? (d["Disabled"] as? Bool ?? false) { state = .offHere }
        else { state = .on }
        let item = StartupItem(label: label, kind: app == nil ? kind : .embedded, when: when(d), state: state, plist: file, program: program,
                               script: script, pid: dump.services[label] ?? nil, broken: broken, system: app == nil ? nil : kind == .daemon)
        let known = probe.known[label] ?? []
        return Raw(item: item, app: target.flatMap(PermissionStore.topApp), ids: strings(d["AssociatedBundleIdentifiers"]) + known)
    }

    /// 随 App 带着的几项
    static func embedded(in app: String, user: LaunchdDump, system: LaunchdDump, list: LoginList?, probe: Probe) -> [StartupItem] {
        let fm = FileManager.default, lib = app + "/Contents/Library/"
        var out: [StartupItem] = []
        for f in (try? fm.contentsOfDirectory(atPath: lib + "LoginItems")) ?? [] where f.hasSuffix(".app") {
            let p = lib + "LoginItems/" + f
            guard let id = NSDictionary(contentsOfFile: p + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String else { continue }
            let loaded = user.services[id] != nil && user.overrides[id] != true
            out.append(StartupItem(label: id, kind: .embedded, when: .login, state: user.overrides[id] != true && ((list?.embedded[id] ?? false) || loaded) ? .on : .offInSystem,
                                   program: p, pid: user.services[id] ?? nil))
        }
        for (dir, dump) in [("LaunchAgents", user), ("LaunchDaemons", system)] {
            for f in (try? fm.contentsOfDirectory(atPath: lib + dir)) ?? [] where f.hasSuffix(".plist") {
                guard var i = read(lib + dir + "/" + f, kind: dir == "LaunchDaemons" ? .daemon : .agent, inApp: app, dump: dump, probe: probe)?.item else { continue }
                if list?.embedded[i.label] == true, dump.overrides[i.label] != true { i.state = .on }
                out.append(i)
            }
        }
        return out
    }

    // MARK: 归属

    /// 把每一项归到 App 名下。顺序：程序就在某个 App 里面 → 文件里写明的 App 标识（没写的查系统自带的对照表）→ 标签以某个 App 的标识开头 →
    /// 签名的开发者只有一个装着的 App。都对不上的，不猜是谁的，照它自己的名字单列。
    public static func overview(installed: [(bundleID: String, path: String)], folders: [Folder] = StartupStore.folders,
                                user: LaunchdDump, system: LaunchdDump, list: LoginList?, turnedOff: TurnedOff = TurnedOff(), probe: Probe = Probe()) -> StartupOverview {
        var byID: [String: String] = [:]
        for a in installed.sorted(by: { PermissionStore.rank($0.path) > PermissionStore.rank($1.path) }) { byID[a.bundleID] = a.path }
        let paths = Set(installed.map(\.path))
        let idsLongestFirst = byID.keys.filter { $0.split(separator: ".").count >= 3 }.sorted { $0.count > $1.count }
        var owners: [String: StartupOwner] = [:]
        func add(_ id: String, _ kind: StartupOwner.Kind, _ path: String?, _ title: @autoclosure () -> String, _ item: StartupItem) {
            if owners[id] == nil { owners[id] = StartupOwner(id: id, kind: kind, path: path, title: title(), items: []) }
            if !owners[id]!.items.contains(where: { $0.key == item.key }) { owners[id]!.items.append(item) }
        }
        func addApp(_ path: String, _ item: StartupItem) { add(path, .app, path, fileTitle(path), item) }

        // 只有真有对不上的才去读每个 App 的签名（几百个 App 要零点几秒）
        var teams: [String: Set<String>]?
        func onlyApp(ofTeam t: String) -> String? {
            if teams == nil { teams = [:]; for (p, x) in probe.teams(paths.sorted()) { teams![x, default: []].insert(p) } }
            guard let s = teams![t], s.count == 1 else { return nil }
            return s.first
        }

        for folder in folders {
            for f in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() where f.hasSuffix(".plist") {
                guard let r = read(folder.path + "/" + f, kind: folder.kind, dump: folder.kind == .daemon ? system : user, probe: probe) else { continue }
                let i = r.item
                if let a = r.app, paths.contains(a), !i.broken { addApp(a, i); continue }
                if let a = r.ids.lazy.compactMap({ byID[$0] }).first { addApp(a, i); continue }
                if let a = idsLongestFirst.first(where: { i.label == $0 || i.label.hasPrefix($0 + ".") || i.label.hasPrefix($0 + "-") }).flatMap({ byID[$0] }) { addApp(a, i); continue }
                if i.broken {
                    // 同一个删掉的 App 常留下好几个启动文件（小米互联 6 个），按名字合成一个
                    let t = goneTitle(r)
                    add("gone:" + t.lowercased(), .gone, nil, t, i); continue
                }
                if let a = r.ids.lazy.compactMap({ probe.locate($0).flatMap(PermissionStore.topApp) }).first, probe.exists(a), !a.hasPrefix(NSHomeDirectory() + "/Library/"), !a.hasPrefix("/Library/") { addApp(a, i); continue }
                let program = i.program ?? ""
                if program.isEmpty || isInterpreter(program) {
                    if let a = r.app { add("program:" + fileTitle(a), .program, a, fileTitle(a), i) } else { add("script:" + i.label, .script, nil, scriptTitle(i.label), i) }
                    continue
                }
                let team = probe.team(program)
                let file = (program as NSString).lastPathComponent
                if let t = team, let a = onlyApp(ofTeam: t) { addApp(a, i); continue }
                if let a = r.app { add("program:" + fileTitle(a), .program, a, fileTitle(a), i) }
                else if let t = team { add("program:\(t):\(file)", .program, nil, file, i) }   // 同一个开发者装在两处的同一个程序（蒲公英 2 份）合成一个
                else { add("script:" + i.label, .script, nil, scriptTitle(i.label), i) }
            }
        }
        for a in installed {
            for var i in embedded(in: a.path, user: user, system: system, list: list, probe: probe) {
                // 停用记录 App 自己也会写（在它设置里关掉时），只有常新关过的才说「开得回来」
                if !i.isOn, turnedOff.labels.contains(i.label), (i.system ? system : user).overrides[i.label] == true { i.state = .offHere }
                // 刚开回的要到下次登录才真登记，这之前读不到「开着」，照记录算开着，不然整行会不见
                if !i.isOn, turnedOff.justOn.contains(i.label), (i.system ? system : user).overrides[i.label] != true, list?.embedded[i.label] != false { i.state = .on }
                addApp(a.path, i)
            }
        }
        for l in list?.opens ?? [] {
            let item = StartupItem(label: l.bundleID, kind: .login, when: .login, state: l.allowed ? .on : .offInSystem, program: l.path)
            // 登记的是 App 里面的帮手时，归到外层那个 App
            if let a = l.path.flatMap(PermissionStore.topApp), probe.exists(a) { addApp(a, item) }
            else if let a = byID[l.bundleID] { addApp(a, item) }
        }
        // 从名单里移除了的，名单上已经没有它，照记录补一行，才开得回来
        let listed = Set((list?.opens ?? []).map(\.bundleID))
        for (id, p) in turnedOff.logins where !listed.contains(id) && probe.exists(p) {
            // 不要求在装着的清单里：系统自带的、放在别处的也可能登记过，漏列就再也开不回来
            guard let a = PermissionStore.topApp(p) else { continue }
            addApp(a, StartupItem(label: id, kind: .login, when: .login, state: .offHere, program: p))
        }
        // 从来没打开过的那些（App 带着但没登记）不是启动项，不列
        var o = StartupOverview(loginListRead: list != nil)
        o.owners = owners.values.compactMap { w in
            var w = w
            w.items = w.items.filter { $0.isOn || $0.kind == .agent || $0.kind == .daemon || $0.kind == .login || $0.state == .offHere }
            guard !w.items.isEmpty else { return nil }
            if w.kind == .app, let p = w.path { w.caution = caution(bundleID: installed.first { $0.path == p }?.bundleID ?? "", path: p) }
            // 单独的后台程序没有 App 标识，按启动项的标签认
            if w.kind == .program { w.caution = w.items.lazy.compactMap { caution(bundleID: $0.label, path: $0.program ?? "") }.first }
            return w
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return o
    }

    static func fileTitle(_ path: String) -> String {
        let n = (path as NSString).lastPathComponent
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }
    /// 已经不在了的：程序原来在某个 App 里就用那个 App 的名字，否则从标签里认
    static func goneTitle(_ r: Raw) -> String { r.app.map(fileTitle) ?? readable(r.item.label) }

    private static let domains: Set<String> = ["com", "cn", "org", "net", "io", "us", "co", "app", "me", "dev", "ai", "de", "uk", "jp", "fr", "tv", "pro", "fm", "at", "ch", "eu", "ru", "kr", "ws", "im", "cc", "xyz", "github"]
    private static let parts: Set<String> = ["helper", "daemon", "agent", "launcher", "launch", "launchd", "launchagent", "launchdaemon", "updater", "update", "service", "services", "login", "loginitem", "startup", "autostart", "autolaunch", "plist", "wake", "system", "xpc", "xpcservice", "mac", "macos", "osx", "app", "main", "privileged", "privilegedhelper", "background", "server", "monitor", "watchdog", "scheduler", "check"]
    /// 从启动项的标签里认出人能读的名字：com.xiaomi.pcsuite.launcher → Xiaomi pcsuite。认不出就原样
    public static func readable(_ label: String) -> String {
        var l = (label as NSString).lastPathComponent
        if l.hasSuffix(".plist") { l = String(l.dropLast(6)) }
        var c = l.split(separator: ".").map(String.init)
        guard c.count > 1 else { return l.isEmpty ? label : l }
        // 开头的开发者编号（10 位大写字母数字）和域名
        if let f = c.first, f.count == 10, f.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) { c.removeFirst() }
        while c.count > 1, domains.contains(c[0].lowercased()) { c.removeFirst() }
        while c.count > 1, let e = c.last, parts.contains(e.lowercased()) || e.allSatisfy(\.isNumber) { c.removeLast() }
        guard let vendor = c.first, let name = c.last else { return label }
        let head = vendor.prefix(1).uppercased() + vendor.dropFirst()
        // 公司名就是一句广告、以产品名收尾的（com.browsewithnook.nook），只说产品名
        if c.count > 1, name.count >= 3, vendor.count > name.count, vendor.lowercased().hasSuffix(name.lowercased()) { return name.prefix(1).uppercased() + name.dropFirst() }
        return c.count == 1 || name.lowercased().hasPrefix(vendor.lowercased()) ? (c.count == 1 ? head : name) : "\(head) \(name)"
    }
    static func scriptTitle(_ label: String) -> String {
        for p in ["homebrew.mxcl."] where label.hasPrefix(p) { return String(label.dropFirst(p.count)) }
        return label
    }

    /// 不建议关的几类。按公开的 App 标识认，外加两条看得见的事实：带着系统扩展、装在输入法文件夹
    static let cautious: [(StartupCaution, [String])] = [
        (.security, ["com.1password.", "com.agilebits.", "com.bitwarden.", "com.dashlane.", "com.lastpass.", "com.objective-see.", "at.obdev.", "com.malwarebytes.", "com.avast.", "com.bitdefender.", "com.eset.", "com.kaspersky.", "com.sophos.", "com.symantec.", "com.norton", "com.intego.", "com.trendmicro.", "com.crowdstrike.", "com.sentinelone.", "com.microsoft.wdav", "com.qihoo.", "com.huorong.", "com.yubico."]),
        (.network, ["io.tailscale.", "com.tailscale.", "com.wireguard.", "com.nssurge.", "ws.stash.", "com.cloudflare.1dot1dot1dot1", "com.nordvpn.", "com.expressvpn.", "com.surfshark.", "ch.protonvpn.", "net.mullvad.", "com.cisco.", "com.paloaltonetworks.", "com.fortinet.", "net.tunnelblick.", "org.openvpn.", "com.zerotier.", "com.west2online.clash", "com.metacubex.", "io.github.clash-verge-rev", "com.v2ray", "com.proxyman.", "com.adguard."]),
        (.remote, ["com.netease.uuremote", "com.oray.", "com.teamviewer.", "com.youqu.todesk", "com.philandro.anydesk", "com.carriez.rustdesk", "com.reddawn.tailremote"]),
        (.input, ["com.logi.", "com.logitech.", "org.pqrs.", "com.naotanhaocan.BetterMouse", "com.hegenberg.BetterTouchTool", "com.nuebling.mac-mouse-fix", "com.caldis.Mos", "com.lujjjh.LinearMouse", "com.wacom.", "com.razer", "com.steelseries.", "com.corsair.", "com.elgato.", "com.kensington.", "com.runjuu.Input-Source-Pro", "com.sogou.inputmethod", "com.tencent.inputmethod", "com.baidu.inputmethod", "im.rime.", "com.iflytek.inputmethod"]),
        (.sync, ["com.getdropbox.", "com.dropbox.", "com.microsoft.OneDrive", "com.google.drivefs", "com.box.", "ch.protonmail.drive", "com.synology.", "com.nextcloud.", "com.owncloud.", "com.resilio.", "com.syncthing", "com.github.xor-gate.syncthing", "com.backblaze.", "com.baidu.netdisk", "com.jianguoyun.", "com.alicloud.", "com.adobe.accmac", "com.adobe.acc."]),
    ]
    public static func caution(bundleID id: String, path: String) -> StartupCaution? {
        if path.contains("/Input Methods/") { return .input }
        for (c, prefixes) in cautious where prefixes.contains(where: { id.lowercased().hasPrefix($0.lowercased()) }) { return c }
        if let l = try? FileManager.default.contentsOfDirectory(atPath: path + "/Contents/Library/SystemExtensions"), l.contains(where: { $0.hasSuffix(".systemextension") || $0.hasSuffix(".dext") }) { return .systemExtension }
        return nil
    }

    /// 卸载时跟着 App 一起走的启动文件。只认有出处的：程序就在这个 App 里面、文件里写明是它的、标签以它的标识开头；靠开发者推断的不算。
    /// others 是还装着的别的 App 的标识：几个 App 共用的、标签更像别的 App 的，都留下
    public static func files(of bundleID: String, app: String, others: Set<String>, in folder: String, probe: Probe = Probe()) -> [(path: String, label: String)] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted().compactMap { f in
            guard f.hasSuffix(".plist"), let r = read(folder + "/" + f, kind: .agent, dump: .init(), probe: probe) else { return nil }
            let l = r.item.label
            func like(_ id: String) -> Bool { id.split(separator: ".").count >= 3 && (l == id || l.hasPrefix(id + ".") || l.hasPrefix(id + "-")) }
            let named = like(bundleID) && !others.contains { $0.count > bundleID.count && like($0) }
            let shared = r.ids.contains { others.contains($0) }
            // 程序在另一个 App 里的，不能因为标签像就带走
            let mine = r.app == app || (r.app.map { !$0.hasPrefix("/Applications/") && !$0.hasPrefix(NSHomeDirectory() + "/Applications/") } ?? true) && !shared && (r.ids.contains(bundleID) || named)
            return mine ? (folder + "/" + f, l) : nil
        }
    }

    // MARK: 登录时打开（要完全磁盘访问）

    public static let databaseFolder = "/private/var/db/com.apple.backgroundtaskmanagement"

    /// 版本号最高的那一份；新系统一个用户一个文件，旧系统所有用户在一个文件里
    static func databaseFile(in names: [String], user: String) -> String? {
        func version(_ n: String) -> Int { Int(n.dropFirst("BackgroundItems-v".count).prefix { $0.isNumber }) ?? 0 }
        let all = names.filter { $0.hasPrefix("BackgroundItems-v") && $0.hasSuffix(".btm") }
        guard let top = all.map(version).max() else { return nil }
        let now = all.filter { version($0) == top }
        return now.first { $0.contains(user) } ?? (now.count == 1 ? now[0] : nil)
    }

    /// 当前用户在目录服务里的标识（数据库文件名里带着它）
    public static func userUUID() -> String {
        CBUserIdentity(posixUID: getuid(), authority: .default())?.uniqueIdentifier.uuidString ?? ""
    }

    /// 有没有权限看那个文件夹
    public static func canReadDatabase(folder: String = databaseFolder) -> Bool { (try? FileManager.default.contentsOfDirectory(atPath: folder)) != nil }

    public static func loginList(folder: String = databaseFolder, user: String = userUUID()) -> LoginList? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder), let f = databaseFile(in: names, user: user),
              let data = try? Data(contentsOf: URL(fileURLWithPath: folder + "/" + f)) else { return nil }
        return decode(data, user: user)
    }

    /// 「登录时打开」以旧接口为准（不要授权，移除后马上反映；数据库文件会晚一点）；随 App 登记的各项开没开，有权限时看数据库
    public static func lists() -> LoginList? {
        let db = loginList()
        guard let l = LoginItems.all() else { return db }
        return LoginList(opens: l.map { .init(bundleID: $0.bundleID, path: $0.path, allowed: true) }, embedded: db?.embedded ?? [:])
    }

    static func decode(_ data: Data, user: String) -> LoginList? {
        guard let u = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        u.requiresSecureCoding = false
        u.decodingFailurePolicy = .setErrorAndReturn
        // 里面是系统私有的几个类，只取用得上的字段；别的类一律换成空壳，不让解档因为不认识而中断。
        // 网址也换成自己的壳：文件坏了时系统的 NSURL 解档会抛异常，整个常新跟着退出（2026-12-24 随机改字节复现）
        let shell = BTMUnknown()
        u.delegate = shell
        u.setClass(BTMURL.self, forClassName: "NSURL")
        for n in ["ItemRecord", "BTMItemRecord"] { u.setClass(BTMRecord.self, forClassName: n) }
        for n in ["BTMUserStore", "Storage", "BTMStorage", "BTMStore"] { u.setClass(BTMStore.self, forClassName: n) }
        for n in ["BTMUserSettings", "UserSettings", "MDMPayload"] { u.setClass(BTMBlank.self, forClassName: n) }
        let root = (u.decodeObject(forKey: "userStore") ?? u.decodeObject(forKey: "store")) as? BTMStore
        u.finishDecoding()
        withExtendedLifetime(shell) {}
        guard let root, let records = root.records ?? root.byUser?[user] else { return nil }
        var out = LoginList()
        for r in records {
            let on = r.disposition & 0x1 != 0, allowed = r.disposition & 0x2 != 0
            if r.type == 0x2 {
                guard on, let id = r.bundleID else { continue }
                out.opens.append(.init(bundleID: id, path: r.path, allowed: allowed))
            } else if r.type & 0x1C != 0, r.type & 0x10000 == 0, let dot = r.identifier.firstIndex(of: ".") {
                let id = String(r.identifier[r.identifier.index(after: dot)...])
                out.embedded[id] = (out.embedded[id] ?? false) || (on && allowed)
            }
        }
        return out
    }

    // MARK: 关、开回

    public typealias Run = @Sendable ([String]) -> Bool
    public static let launchctl: Run = { Shell.run("/bin/launchctl", $0, timeout: 20)?.status == 0 }

    /// 常新关过、还没开回的（从记录里算）：标签，和从「登录时打开」移除的那些 App 在哪
    public struct TurnedOff: Sendable, Equatable {
        public var labels: Set<String> = [], logins: [String: String] = [:]
        /// 这次开机以后在常新里开回的
        public var justOn: Set<String> = []
        public init(labels: Set<String> = [], logins: [String: String] = [:], justOn: Set<String> = []) { self.labels = labels; self.logins = logins; self.justOn = justOn }
    }

    /// 关掉一项：以后登录不再起。stopNow 时连正在跑的后台部分一起停（App 自己开着时不停，免得打断正在用的东西）。
    /// 以系统身份跑的不在这里，见 systemOps
    public static func turnOff(_ i: StartupItem, stopNow: Bool, domain: String = userDomain, run: Run = launchctl,
                               unlist: (String?, String) -> Bool = LoginItems.remove) -> Bool {
        if i.kind == .login { return unlist(i.program, i.label) }
        guard !i.system, i.safeLabel, !domain.isEmpty else { return false }
        guard run(["disable", "\(domain)/\(i.label)"]) else { return false }
        if stopNow { _ = run(["bootout", "\(domain)/\(i.label)"]) }
        return true
    }

    /// 这次开机的时刻。不用 systemUptime：它不算睡眠，合盖一晚就估错
    public static func bootDate() -> Date {
        var t = timeval(), n = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &t, &n, nil, 0) == 0, t.tv_sec > 0 else { return .distantFuture }
        return Date(timeIntervalSince1970: TimeInterval(t.tv_sec))
    }

    /// 停下正在跑的后台部分（已经关掉的才停）
    public static func stop(_ i: StartupItem, domain: String = userDomain, run: Run = launchctl) -> Bool {
        guard i.kind != .login, !i.system, i.safeLabel, !domain.isEmpty else { return false }
        return run(["bootout", "\(domain)/\(i.label)"])
    }

    /// 开回。loadNow 时马上登记回去（会立刻跑起来），否则等下次登录
    public static func turnOn(_ i: StartupItem, loadNow: Bool, domain: String = userDomain, run: Run = launchctl, list: (String) -> Bool = LoginItems.add) -> Bool {
        if i.kind == .login { return i.program.map(list) ?? false }
        guard !i.system, i.safeLabel, !domain.isEmpty else { return false }
        guard run(["enable", "\(domain)/\(i.label)"]) else { return false }
        if loadNow, i.kind == .agent, let p = i.plist { _ = run(["bootstrap", domain, p]) }
        return true
    }

    /// 以系统身份跑的那几项要管理员做的步骤。攒成一次，密码最多输一遍。只改以后开机，不当场停：里面有 VPN、远程控制这类
    public static func systemOps(_ items: [StartupItem], on: Bool) -> [PrivOp] {
        var seen = Set<String>()
        return items.filter { $0.system && $0.safeLabel && seen.insert($0.label).inserted }.map { .startup($0.label, on) }
    }

    /// 清掉：App 已经不在的，停掉并把启动文件挪进 bin。返回「原处 → 挪去的地方」
    /// shared：同一个标签还有别的启动文件在用，只挪文件、不停服务
    public static func clean(_ i: StartupItem, shared: Bool = false, bin: URL, domain: String = userDomain, run: Run = launchctl) -> [String: String] {
        guard i.movable(), i.safeLabel, let p = i.plist else { return [:] }
        if !shared { _ = run(["bootout", "\(domain)/\(i.label)"]) }
        let fm = FileManager.default
        try? fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let dst = bin.appendingPathComponent("\(UUID().uuidString.prefix(8))-\((p as NSString).lastPathComponent)").path
        return (try? fm.moveItem(atPath: p, toPath: dst)) != nil ? [p: dst] : [:]
    }

    /// 把挪走的启动文件放回原处，下次登录生效。带着隔离标记的文件系统不会加载，放回时去掉
    public static func putBack(_ moved: [String: String]) -> Bool {
        var ok = true
        for (orig, now) in moved {
            let fm = FileManager.default
            guard fm.fileExists(atPath: now), !fm.fileExists(atPath: orig) else { ok = false; continue }
            try? fm.createDirectory(atPath: (orig as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            if (try? fm.moveItem(atPath: now, toPath: orig)) == nil { ok = false } else { removexattr(orig, "com.apple.quarantine", 0) }
        }
        return ok
    }
}

@objc(FreshenBTMBlank) final class BTMBlank: NSObject, NSCoding {
    override init() { super.init() }
    init?(coder: NSCoder) { super.init() }
    func encode(with coder: NSCoder) {}
}

final class BTMUnknown: NSObject, NSKeyedUnarchiverDelegate {
    func unarchiver(_ unarchiver: NSKeyedUnarchiver, cannotDecodeObjectOfClassName name: String, originalClasses classNames: [String]) -> AnyClass? { BTMBlank.self }
}

@objc(FreshenBTMURL) final class BTMURL: NSObject, NSCoding {
    let path: String?
    init?(coder: NSCoder) {
        let s = coder.decodeObject(forKey: "NS.relative") as? String
        path = s.flatMap { $0.hasPrefix("file:") ? URL(string: $0)?.path : nil }
        super.init()
    }
    func encode(with coder: NSCoder) {}
}

@objc(FreshenBTMStore) final class BTMStore: NSObject, NSCoding {
    let records: [BTMRecord]?
    let byUser: [String: [BTMRecord]]?
    init?(coder: NSCoder) {
        records = coder.decodeObject(forKey: "records") as? [BTMRecord]
        byUser = coder.decodeObject(forKey: "itemsByUserIdentifier") as? [String: [BTMRecord]]
        super.init()
    }
    func encode(with coder: NSCoder) {}
}

@objc(FreshenBTMRecord) final class BTMRecord: NSObject, NSCoding {
    let type: Int, disposition: Int
    let identifier: String
    let bundleID: String?
    let path: String?
    init?(coder: NSCoder) {
        type = coder.decodeInteger(forKey: "type")
        disposition = coder.decodeInteger(forKey: "disposition")
        identifier = coder.decodeObject(forKey: "identifier") as? String ?? ""
        bundleID = coder.decodeObject(forKey: "bundleIdentifier") as? String
        path = (coder.decodeObject(forKey: "url") as? BTMURL)?.path
        super.init()
    }
    func encode(with coder: NSCoder) {}
}

// MARK: - 做过的记录

/// 关过、开回过、清掉过的启动项。单独一个文件：安装记录的种类加新值会让旧版整份读不出（和 RevokeEntry 同一个原因）
public struct StartupEntry: Codable, Hashable, Sendable, Identifiable {
    public enum Action: String, Codable, Sendable { case off, on, clean }
    public var id = UUID()
    public var date = Date()
    public let action: Action
    public let appName: String
    /// 画图标用；已经不在的 App 是空
    public let path: String
    public let labels: [String]
    /// 清掉时启动文件挪去了哪：原处 → 备份
    public var moved: [String: String] = [:]
    /// 其中已经开回 / 放回的。一条里可能有几项，全都回来了才算这一条还原了
    public var back: Set<String> = []
    public var undone: Bool { back.isSuperset(of: labels) }
    /// 从「登录时打开」移除的：标识 → 位置。放回时要用。可空：0.10.0 早先写的记录没有这一栏
    public var logins: [String: String]?

    public init(action: Action, appName: String, path: String, labels: [String], moved: [String: String] = [:], logins: [String: String] = [:]) {
        self.logins = logins.isEmpty ? nil : logins
        self.action = action; self.appName = appName; self.path = path; self.labels = labels; self.moved = moved
    }
}

public final class StartupLog: @unchecked Sendable {
    public static let shared = StartupLog(folder: ProcessInfo.processInfo.environment["UPKEEP_STARTUP_DIR"].map { URL(fileURLWithPath: $0) }   // 自检时写到别处
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen"))
    private let url: URL, lock = NSLock()
    /// 清掉的启动文件放这里
    public let bin: URL

    public init(folder: URL) {
        url = folder.appendingPathComponent("startup.json"); bin = folder.appendingPathComponent("StartupItems")
    }

    private func load() -> [StartupEntry] { (try? JSONDecoder().decode([StartupEntry].self, from: Data(contentsOf: url))) ?? [] }
    private func save(_ l: [StartupEntry]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Array(l.prefix(500))).write(to: url, options: .atomic)
    }
    /// 最新的在前
    public func all() -> [StartupEntry] { lock.lock(); defer { lock.unlock() }; return load() }
    public func add(_ e: [StartupEntry]) {
        guard !e.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        save(e + load())
    }
    /// 先记下已经动过的，全部做完核对过再换成准的。中途退出时至少留着前一份
    public func replace(_ ids: Set<UUID>, with e: [StartupEntry]) {
        lock.lock(); defer { lock.unlock() }
        save(e + load().filter { !ids.contains($0.id) })
    }
    public func markUndone(labels: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        save(load().map { e in var e = e; if e.action != .on { e.back.formUnion(labels.intersection(e.labels)) }; return e })
    }

    /// 现在算「常新关着」的：每个标签看最近一次动作
    public static func turnedOff(_ log: [StartupEntry], boot: Date = StartupStore.bootDate()) -> StartupStore.TurnedOff {
        var seen = Set<String>(), out = StartupStore.TurnedOff()
        for e in log { for l in e.labels where seen.insert(l).inserted {
            if e.action == .on, e.date > boot { out.justOn.insert(l) }
            guard e.action == .off, !e.back.contains(l) else { continue }
            out.labels.insert(l)
            if let p = e.logins?[l] { out.logins[l] = p }
        } }
        return out
    }

    /// 关过、之后又自己开了的（App 更新或打开时重新登记了）：最近一次动作是关，现在却开着。清掉的不算：后来又装回那个 App，启动文件本来就该在
    public static func cameBack(_ log: [StartupEntry], on: Set<String>) -> Set<String> {
        var seen = Set<String>(), back = Set<String>()
        for e in log { for l in e.labels where seen.insert(l).inserted { if e.action == .off, !e.back.contains(l), on.contains(l) { back.insert(l) } } }
        return back
    }
}

/// 系统设置里登录项那一页的叫法，从系统自己的翻译表读：26 叫「App Background Activity」，27 改成「Background App Activity」，中文也跟着变过
public enum StartupNames {
    static let table = SystemNames.strings(url: URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions/LoginItems.appex/Contents/Resources/Localizable.loctable"))
    static func pick(_ keys: [String], in t: [String: Any]) -> String? { keys.lazy.compactMap { t[$0] as? String }.first }
    public static let pane = pick(["Login Items & Extensions", "Login Items"], in: table) ?? L10n.t("登录项与扩展", "Login Items & Extensions")
    public static let openAtLogin = pick(["Open at Login"], in: table) ?? L10n.t("登录时打开", "Open at Login")
    public static let background = pick(["Background App Activity", "App Background Activity", "Allow in the Background"], in: table) ?? L10n.t("允许在后台", "Allow in the Background")
}
