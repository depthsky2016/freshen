import Foundation
import Security
import HelperShared

// 系统插件（第四十二轮，12-26 作者 给 KnockKnock 的截图「能做得更简洁易懂一些，让用户一眼就知道这是解决什么问题」）。
// KnockKnock 按技术类别列路径；这里只回答三件事：是谁装的、它能做什么、那个 App 还在不在。只借思路，没有用它的代码（GPL-3.0）。

public enum Addons {
    /// 它是什么。说法都按「能做什么」，不按系统里的叫法
    public enum Kind: String, Sendable, CaseIterable {
        case network, security, camera, driver, sound, helper, login, preview, search, pane, web, script, saver
        /// 装进来以后归到哪一栏
        public var column: Column {
            switch self {
            case .network, .security: return .traffic
            case .sound, .camera: return .media
            case .helper: return .admin
            default: return .other
            }
        }
    }
    public enum Column: String, Sendable, CaseIterable { case traffic, media, admin, other }

    public struct Item: Sendable, Equatable, Identifiable {
        public var id: String { path + "|" + label }
        public let kind: Kind
        public let path: String
        /// 系统扩展的标识、文件里写的标识
        public let label: String
        public let team: String?
        /// 系统扩展：只有用户自己能在系统设置里关
        public var system = false
        /// 这版 macOS 已经不加载这一类了，留着没有任何作用
        public var dead = false
        /// 和它一起的启动文件
        public var plists: [String] = []
        /// 启动文件里的标签，挪之前先让系统停下
        public var labels: [String] = []
        /// 系统设置里显示的名字，常常是内部代号
        public var shown: String?
        /// 和 live() 对得上的那个键
        public var key: String { (team ?? "") + "|" + label }
        /// 能不能由常新拿掉。登录窗口的插件拿掉可能登不进去
        public var removable: Bool { !system && kind != .login }
        public var files: [String] { [path] + plists }
    }

    public enum Why: String, Sendable { case gone, dead, unknown, app }
    /// 同一个主人的几样东西
    public struct Owner: Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String
        /// 主人还在的，是那个 App 的位置
        public var app: String?
        public var why: Why
        public var items: [Item]
        /// 对不上是谁装的，但同一个开发者还有这个 App 装着
        public var maker: String?
        /// 证书上的公司名、它是干什么的：对不上 App 的时候写给用户看
        public var company: String?
        public var about: String?
        public var kinds: [Kind] { Kind.allCases.filter { k in items.contains { $0.kind == k } } }
        public var unsigned: Bool { why == .unknown && items.contains { $0.team == nil } }
    }

    public struct Overview: Sendable, Equatable {
        /// App 已经删了，或系统早就不用了：能直接拿掉
        public var clear: [Owner] = []
        /// App 已经删了，只能由用户在系统设置里关
        public var settings: [Owner] = []
        /// 对不上是谁装的，由用户决定
        public var ask: [Owner] = []
        /// App 还在用着的
        public var stay: [Owner] = []
        public init() {}
        public var count: Int { clear.count + settings.count + ask.count + stay.count }
        public var goneCount: Int { Set((clear + settings).filter { $0.why == .gone }.map { $0.name.lowercased() }).count }
    }

    // MARK: 去哪里找

    struct Place { let dir: String; let exts: [String]; let kind: Kind; var dead = false }
    /// root 换成临时目录就能测
    static func places(_ root: String, _ home: String, major: Int) -> [Place] {
        let l = root + "/Library/", u = home + "/Library/"
        var out = [Place(dir: l + "Audio/Plug-Ins/HAL", exts: ["driver", "plugin"], kind: .sound),
                   Place(dir: l + "CoreMediaIO/Plug-Ins/DAL", exts: ["plugin"], kind: .camera, dead: major >= 15),   // 14.1 起默认不加载，15 起没有了
                   Place(dir: l + "Extensions", exts: ["kext"], kind: .driver),
                   Place(dir: l + "PrivilegedHelperTools", exts: [], kind: .helper),
                   Place(dir: l + "ScriptingAdditions", exts: ["osax"], kind: .script),
                   Place(dir: l + "Security/SecurityAgentPlugins", exts: ["bundle"], kind: .login)]
        for b in [l, u] {
            out += [Place(dir: b + "QuickLook", exts: ["qlgenerator"], kind: .preview, dead: major >= 15),
                    Place(dir: b + "Spotlight", exts: ["mdimporter"], kind: .search),
                    Place(dir: b + "PreferencePanes", exts: ["prefpane"], kind: .pane),
                    Place(dir: b + "Internet Plug-Ins", exts: ["plugin", "webplugin"], kind: .web, dead: true),
                    Place(dir: b + "Screen Savers", exts: ["saver"], kind: .saver)]
        }
        return out
    }

    public struct Signature: Sendable { public var id: String?; public var team: String?; public var apple = false; public var clients: [String] = []; public var company: String?
        public init(id: String? = nil, team: String? = nil, apple: Bool = false, clients: [String] = [], company: String? = nil) { self.company = company; self.id = id; self.team = team; self.apple = apple; self.clients = clients }
    }
    public struct Probe: Sendable {
        public var root = ""
        public var home = NSHomeDirectory()
        public var major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        public var exists: @Sendable (String) -> Bool = { StartupStore.present($0) }
        /// 系统认不认得这个标识的 App（装在别处的也算在）
        public var knows: @Sendable (String) -> Bool = { Space.systemKnows($0) }
        public var sign: @Sendable (String) -> Signature = { Addons.signature($0) }
        public var teams: @Sendable ([String]) -> [String: String] = { StartupStore.signingTeams($0) }
        public var receipt: @Sendable (String) -> [String] = { Addons.receiptApps($0) }
        public var loads: @Sendable (String) -> Bool = { Addons.loads($0) }
        public init() {}
    }

    /// 签名里的标识、开发者，和它自己写明「只听谁的」那几个 App
    public static func signature(_ path: String) -> Signature {
        var out = Signature(), code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess, let d = info as? [String: Any] else { return out }
        out.id = d[kSecCodeInfoIdentifier as String] as? String
        out.team = d[kSecCodeInfoTeamIdentifier as String] as? String
        if let certs = d[kSecCodeInfoCertificates as String] as? [SecCertificate], let c = certs.first, let s = SecCertificateCopySubjectSummary(c) as String? {
            out.company = company(s)
            if out.team == nil { out.apple = s == "Software Signing" || s.hasPrefix("macOS Software Signing") || s.hasPrefix("Apple Mac OS") }
        }
        let plist = d[kSecCodeInfoPList as String] as? [String: Any]
        out.clients = StartupStore.strings(plist?["SMAuthorizedClients"]).compactMap(client)
        return out
    }
    /// identifier "com.foo.bar" and anchor … → com.foo.bar
    static func client(_ requirement: String) -> String? {
        guard let r = requirement.range(of: "identifier ") else { return nil }
        let s = requirement[r.upperBound...].drop { $0 == "\"" }.prefix { $0.isLetter || $0.isNumber || "._-".contains($0) }
        return s.isEmpty ? nil : String(s)
    }

    // MARK: 系统扩展的登记

    struct Extension { let id: String, team: String?, app: String, kind: Kind; var shown: String? }
    static func extensions(_ url: URL) -> [Extension] {
        guard let d = NSDictionary(contentsOf: url) as? [String: Any], let l = d["extensions"] as? [[String: Any]] else { return [] }
        return l.compactMap { e in
            guard e["state"] as? String == "activated_enabled", let id = e["identifier"] as? String, let from = e["originPath"] as? String, let app = PermissionStore.topApp(from) else { return nil }
            let c = StartupStore.strings(e["categories"]).joined(separator: " ")
            return Extension(id: id, team: e["teamID"] as? String, app: app, kind: c.contains("endpoint") ? .security : c.contains("network") ? .network : c.contains("cmio") ? .camera : .driver, shown: ((e["stagedBundleURL"] as? [String: Any])?["relative"] as? String).flatMap(URL.init(string:)).flatMap { shownName($0) })
        }
    }

    /// 扩展自己写的显示名，系统设置列的就是它
    static func shownName(_ url: URL) -> String? {
        guard let b = Bundle(url: url) else { return nil }
        return (b.localizedInfoDictionary?["CFBundleDisplayName"] ?? b.infoDictionary?["CFBundleDisplayName"] ?? b.infoDictionary?["CFBundleName"]) as? String
    }

    // MARK: 归属

    public static func overview(installed: [(bundleID: String, path: String)], removed: Set<String> = [], probe: Probe = Probe()) -> Overview {
        let fm = FileManager.default
        let byID = Dictionary(installed.map { ($0.bundleID.lowercased(), $0.path) }, uniquingKeysWith: { a, _ in a })
        let ids = byID.keys.filter { $0.split(separator: ".").count >= 3 }.sorted { $0.count > $1.count }
        func app(id: String) -> String? {
            let k = id.lowercased()
            return byID[k] ?? ids.first { k.hasPrefix($0 + ".") || k.hasPrefix($0 + "-") }.flatMap { byID[$0] }
        }
        var teams: [String: [String]]?
        // 见过装在这台 Mac 上、后来删掉的
        let past = removed.map { $0.lowercased() }.filter { $0.split(separator: ".").count >= 3 && byID[$0] == nil }
        func wasHere(_ id: String) -> Bool { let k = id.lowercased(); return past.contains { k == $0 || k.hasPrefix($0 + ".") || k.hasPrefix($0 + "-") } }
        // 同一个开发者装着好几个时，挑标识最像的那个
        func app(team: String?, like id: String, _ file: String) -> String? {
            guard let team else { return nil }
            if teams == nil { teams = [:]; for (p, t) in probe.teams(installed.map(\.path).sorted()).sorted(by: { $0.key < $1.key }) { teams![t, default: []].append(p) } }
            let pid = Dictionary(installed.map { ($0.path, $0.bundleID.lowercased()) }, uniquingKeysWith: { a, _ in a }), k = id.lowercased()
            // 名字沾边的优先：同一家的 iShot 和 iDock 不能混
            if let a = teams![team]?.first(where: { akin($0, (id + " " + file).lowercased()) }) { return a }
            return teams![team]?.max { (pid[$0] ?? "").commonPrefix(with: k).count < (pid[$1] ?? "").commonPrefix(with: k).count }
        }
        var owners: [String: Owner] = [:]
        func put(_ name: String, _ app: String?, _ why: Why, _ i: Item, maker: String? = nil, company: String? = nil, about: String? = nil) {
            let key = why.rawValue + ":" + (app ?? name.lowercased())
            owners[key, default: Owner(id: key, name: name, app: app, why: why, items: [], maker: maker, company: company, about: about)].items.append(i)
        }

        for e in extensions(URL(fileURLWithPath: probe.root + "/Library/SystemExtensions/db.plist")) where !e.id.hasPrefix("com.apple.") {
            let i = Item(kind: e.kind, path: e.app, label: e.id, team: e.team, system: true, shown: e.shown)
            if probe.exists(e.app) { put(StartupStore.fileTitle(e.app), e.app, .app, i) }
            else if let a = app(id: e.id) { put(StartupStore.fileTitle(a), a, .app, i) }
            else { put(StartupStore.fileTitle(e.app), nil, .gone, i) }
        }

        let jobs = launchFiles(probe)
        for p in places(probe.root, probe.home, major: probe.major) {
            for f in ((try? fm.contentsOfDirectory(atPath: p.dir)) ?? []).sorted() where !f.hasPrefix(".") && !f.lowercased().hasPrefix("com.apple.") {
                guard p.exts.isEmpty || p.exts.contains((f as NSString).pathExtension.lowercased()) else { continue }
                let path = p.dir + "/" + f, s = probe.sign(path)
                let id = s.id ?? NSDictionary(contentsOfFile: path + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String ?? f
                if s.apple || f == HelperIDs.machService || id == HelperIDs.machService { continue }
                let mine = p.kind == .helper ? jobs.filter { $0.program == path || $0.program?.hasPrefix(path + "/") == true } : []
                let i = Item(kind: p.kind, path: path, label: id, team: s.team, dead: p.dead || path.hasSuffix(".kext") && !probe.loads(path), plists: mine.map(\.file), labels: mine.map(\.label))
                // 系统早就不用的，不管是谁的都没有作用
                let k = known(id, f)
                if i.dead || f == "Flash Player.prefPane" { put(k?.name ?? app(id: id).map(StartupStore.fileTitle) ?? title(id, f), nil, .dead, i); continue }
                if let a = s.clients.lazy.compactMap({ byID[$0.lowercased()] }).first ?? app(id: id) ?? app(id: f) { put(StartupStore.fileTitle(a), a, .app, i); continue }
                if let k, !k.apps.isEmpty {
                    if let a = installed.first(where: { x in k.apps.contains { x.bundleID.lowercased().contains($0) || (x.path as NSString).lastPathComponent.lowercased().contains($0) } }) { put(StartupStore.fileTitle(a.path), a.path, .app, i) }
                    else if k.apps.contains(where: { $0.split(separator: ".").count >= 3 && probe.knows($0) }) { put(k.name, nil, .app, i) }
                    else { put(k.name, nil, .gone, i) }
                    continue
                }
                // 助手自己写明只听哪几个 App 的，那几个一个都不在了，才说已经删了
                // 写的不是 App（macFUSE 写的是自己的安装服务，它本来就没有 App），不能拿来下结论
                let named = s.clients.filter { c in !["xpc", "service", "install", "updat", "agent", "helper", "daemon", "client"].contains { c.lowercased().contains($0) } }
                if s.clients.contains(where: probe.knows) { put(title(s.clients[0], f), nil, .app, i); continue }
                if let n = named.first ?? (wasHere(id) ? id : nil) { put(title(n, f), nil, .gone, i); continue }
                // 只有开发者对得上的，名字也得沾边才算那个 App 的：同一家的 iShot 和 iDock 不能混
                let a = app(team: s.team, like: id, f)
                if let a, akin(a, (id + " " + f).lowercased()) { put(StartupStore.fileTitle(a), a, .app, i); continue }
                // 安装包收据里写着它和哪个 App 一起装的
                let with = k == nil ? probe.receipt(path) : []
                if let b = installed.first(where: { with.contains(($0.path as NSString).lastPathComponent) }) { put(StartupStore.fileTitle(b.path), b.path, .app, i); continue }
                if let n = with.first { put((n as NSString).deletingPathExtension, nil, .gone, i); continue }
                put(k?.name ?? title(id, f), nil, .unknown, i, maker: a, company: s.company, about: k?.about)
            }
        }
        var o = Overview()
        for w in owners.values.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            switch w.why {
            case .app: o.stay.append(w)
            case .dead: o.clear.append(w)
            case .unknown: o.ask.append(w)
            case .gone:
                var a = w, b = w
                a.items = w.items.filter(\.removable); b.items = w.items.filter { !$0.removable }
                if !a.items.isEmpty { o.clear.append(a) }
                if !b.items.isEmpty { o.settings.append(b) }
            }
        }
        // 主人删了的排在前面
        o.clear = o.clear.filter { $0.why == .gone } + o.clear.filter { $0.why != .gone }
        return o
    }

    /// App 的名字里有没有一个词出现在这个标识里
    static func akin(_ app: String, _ id: String) -> Bool {
        StartupStore.fileTitle(app).lowercased().split { !$0.isLetter && !$0.isNumber }.contains { $0.count >= 4 && !plain.contains(String($0)) && id.contains($0) }
    }

    static func launchFiles(_ probe: Probe) -> [(file: String, label: String, program: String?)] {
        ["LaunchDaemons", "LaunchAgents"].flatMap { d -> [(file: String, label: String, program: String?)] in
            let dir = probe.root + "/Library/" + d
            return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".plist") }.compactMap { f in
                guard let p = NSDictionary(contentsOfFile: dir + "/" + f) as? [String: Any], let l = p["Label"] as? String else { return nil }
                return (dir + "/" + f, l, p["Program"] as? String ?? StartupStore.strings(p["ProgramArguments"]).first)
            }
        }
    }

    private static let plain = ["helper", "agent", "daemon", "tool", "broker", "uninstall", "launchservice", "driver", "plugin", "extension", "installer", "preferences", "privileged", "service"]
    /// 从标识里认出人能读的名字：com.macpaw.CleanMyMac-setapp.Agent → CleanMyMac。文件名本来就好读的用文件名
    static func title(_ id: String, _ file: String) -> String {
        let name = ["driver", "plugin", "qlgenerator", "mdimporter", "prefpane", "osax", "saver", "bundle", "kext", "app", "webplugin"].contains((file as NSString).pathExtension.lowercased()) ? (file as NSString).deletingPathExtension : file
        if !name.contains(".") {
            // KrispAudio、BlackHole2ch、RayLinkAudioDriver2ch：留下认得出的那一截
            let n = name.replacingOccurrences(of: #"([ _-]?(Audio|Output|Sound|Virtual|Device|Driver|Plug-?in|\d+ch|Generator|QuickLook|NPAPI|VirtualCam(era)?))+$"#, with: "", options: [.regularExpression, .caseInsensitive])
            return n.count >= 3 ? n : name
        }
        var c = (id.contains(".") ? id : file).split(separator: ".").map(String.init)
        guard c.count > 1 else { return name }
        c.removeFirst()
        while c.count > 1, let e = c.last?.lowercased(), !(e.hasSuffix("agent") && e.count > 8), e == "app" || e == "mac" || plain.contains(where: e.contains) { c.removeLast() }
        if c.last?.lowercased() == "autoupdate" { return StartupStore.readable(id) }   // com.microsoft.autoupdate：单说 Autoupdate 不知道是谁家的
        var n = c.last ?? name
        for s in ["-setapp", "-mac", "-Helper", "-helper", "Agent", "Helper"] where n.hasSuffix(s) && n.count > s.count + 2 { n = String(n.dropLast(s.count)) }
        return n.prefix(1).uppercased() + n.dropFirst()
    }

    // MARK: 拿掉、放回

    /// 收着拿掉的东西。在系统文件夹里、归管理员所有，别的程序改不了里面的东西，放回时才放心
    public static let box = PluginOps.box
}

extension Installer {
    /// 一次拿掉几个主人的，只输一次密码。返回每个主人拿掉了没有
    public func stow(_ owners: [Addons.Owner], run: ([PrivOp]) -> Bool) -> [Record] {
        let home = fm.homeDirectoryForCurrentUser.path
        var out: [Record] = [], ops: [PrivOp] = [], plan: [(Addons.Owner, String, [String])] = []
        for w in owners {
            let items = w.items.filter(\.removable), files = items.flatMap(\.files)
            guard !files.isEmpty else { continue }
            // 全在用户自己文件夹里的，和清残留走同一套，不用密码
            if files.allSatisfy({ $0.hasPrefix(home + "/Library/") }) {
                let bytes = files.reduce(Int64(0)) { $0 + Installer.size(of: URL(fileURLWithPath: $1)) }
                if let r = try? clearLeftover(Space.Item(id: w.id, kind: .leftover, name: w.name, urls: files.map { URL(fileURLWithPath: $0) }, bytes: bytes, ids: [])) { out.append(r) }
                continue
            }
            let dir = Addons.box + "/" + UUID().uuidString
            ops += items.flatMap(\.labels).filter(PrivOp.safeLabel).map { PrivOp.stopJob($0) }
            ops += files.map { PrivOp.stow($0, dir) }
            plan.append((w, dir, files))
        }
        guard !plan.isEmpty else { return out }
        // 过了 3 天的趁这次密码一起清掉
        let cutoff = Date().addingTimeInterval(-Installer.keepDays * 86400)
        for n in (try? fm.contentsOfDirectory(atPath: Addons.box)) ?? [] {
            let p = Addons.box + "/" + n
            if let d = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date, d < cutoff { ops.append(.purge(p)) }
        }
        guard ops.allSatisfy({ PluginOps.check($0, home: home) == nil }) else { return out }
        _ = run(ops)
        // 不看返回值，看东西是不是真的挪过去了：中途断了的也要能放回
        for (w, dir, files) in plan {
            let moved = files.filter { fm.fileExists(atPath: dir + $0) && !fm.fileExists(atPath: $0) }
            guard let first = moved.first else { continue }
            let bytes = moved.reduce(Int64(0)) { $0 + Installer.size(of: URL(fileURLWithPath: dir + $1)) }
            var r = Record(app: InstalledApp(path: first, name: w.name, bundleID: "", version: "—", build: "", minimumSystem: nil, hints: .init()), to: "—", initiator: .manual, source: nil)
            r.kind = .uninstall; r.leftover = true; r.backupPath = dir; r.dataSnapshotBytes = bytes
            r.keptUntil = Date().addingTimeInterval(Installer.keepDays * 86400)
            r.note = L10n.t("从系统里拿掉 \(moved.count) 项", "Removed \(moved.count) items from macOS")
            records.upsert(r)
            out.append(r)
        }
        return out
    }

    /// 放回拿掉的系统插件：里面按原来的位置摆着，照着搬回去
    func unstow(_ orig: Record, run: ([PrivOp]) -> Bool) throws -> Record {
        guard let dir = orig.backupPath else { throw InstallError.shell("—") }
        let home = fm.homeDirectoryForCurrentUser.path
        let files = PluginOps.folders(home: home).flatMap { f in ((try? fm.contentsOfDirectory(atPath: dir + f)) ?? []).filter { !$0.hasPrefix(".") }.map { f + "/" + $0 } }
        let back = files.filter { !fm.fileExists(atPath: $0) }
        let ops = back.map { PrivOp.unstow(dir, $0) }
        if back.isEmpty { throw InstallError.shell(L10n.t("原来的位置已经有新的了，没有放回。", "Newer files are already in place, so nothing was put back.")) }
        guard ops.allSatisfy({ PluginOps.check($0, home: home) == nil }) else { throw InstallError.permissionDenied(orig.path) }
        _ = run(ops)
        guard back.allSatisfy({ fm.fileExists(atPath: $0) }) else { throw InstallError.permissionDenied(orig.path) }
        var o = orig, rec = orig
        rec.id = UUID(); rec.date = Date(); rec.kind = .rollback; rec.rollbackOf = orig.id; rec.initiator = .manual
        rec.backupPath = nil; rec.keptUntil = nil; rec.dataSnapshotBytes = nil; rec.fromVersion = "—"
        rec.note = L10n.t("放回原处，重启后生效", "Put back; takes effect after a restart")
        records.upsert(rec)
        o.rolledBackAt = Date(); records.upsert(o)
        return rec
    }
}
