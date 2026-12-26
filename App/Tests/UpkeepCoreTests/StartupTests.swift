import XCTest
@testable import UpkeepCore

/// 启动项底座：读启动文件、归到 App 名下、判断开没开、关和开回发哪些命令。
final class StartupTests: XCTestCase {
    var root = ""
    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "startup-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root + "/agents", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root + "/daemons", withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }

    func write(_ dir: String, _ d: [String: Any]) { XCTAssertTrue((d as NSDictionary).write(toFile: "\(root)/\(dir)/\(d["Label"]!).plist", atomically: true)) }

    func overview(installed: [(bundleID: String, path: String)] = [], user: LaunchdDump = .init(), system: LaunchdDump = .init(), list: LoginList? = nil,
                  off: Set<String> = [], missing: Set<String> = [], teams: [String: String] = [:], known: [String: [String]] = [:], locate: [String: String] = [:]) -> StartupOverview {
        StartupStore.overview(installed: installed, folders: [.init(root + "/agents", .agent), .init(root + "/daemons", .daemon)], user: user, system: system, list: list,
                              probe: .init(systemOff: { off.contains($0.deletingPathExtension().lastPathComponent) }, exists: { !missing.contains($0) },
                                           locate: { locate[$0] }, team: { teams[$0] }, teams: { p in teams.filter { p.contains($0.key) } }, known: known))
    }

    func testParseLaunchctlPrint() {
        let d = LaunchdDump.parse("gui/501 = {\n\ttype = login\n\n\tservices = {\n\t\t   30686      - \tapplication.com.a.b.1\n\t\t       0      0 \tcom.c d\n\t}\n\n\tdisabled services = {\n\t\t\"com.x\" => disabled\n\t\t\"com.y\" => enabled\n\t}\n}\n")
        XCTAssertEqual(d.services, ["application.com.a.b.1": .some(30686), "com.c d": nil as Int?] as [String: Int?])
        XCTAssertEqual(d.overrides, ["com.x": true, "com.y": false])
    }

    func testWhen() {
        XCTAssertEqual(StartupStore.when(["RunAtLoad": true]), .login)
        XCTAssertEqual(StartupStore.when(["KeepAlive": ["SuccessfulExit": false]]), .login)
        XCTAssertEqual(StartupStore.when(["KeepAlive": false, "StartInterval": 60]), .scheduled)
        XCTAssertEqual(StartupStore.when(["StartCalendarInterval": ["Hour": 3]]), .scheduled)
        XCTAssertEqual(StartupStore.when(["MachServices": ["a": true]]), .onDemand)
    }

    /// 两套开关记录：系统设置里关的、用 launchctl 关的、文件里写着默认关的
    func testStateMergesBothRecords() {
        for l in ["com.v.on", "com.v.sys", "com.v.here", "com.v.def", "com.v.def2"] {
            write("agents", ["Label": l, "Program": "/opt/x", "RunAtLoad": true, "Disabled": l.hasPrefix("com.v.def")])
        }
        let o = overview(user: .init(overrides: ["com.v.here": true, "com.v.def2": false, "com.v.sys": true]), off: ["com.v.sys"])
        let s = Dictionary(uniqueKeysWithValues: o.owners.flatMap(\.items).map { ($0.label, $0.state) })
        XCTAssertEqual(s, ["com.v.on": .on, "com.v.sys": .offInSystem, "com.v.here": .offHere, "com.v.def": .offHere, "com.v.def2": .on])
    }

    func testOwnership() {
        let apps = [(bundleID: "com.a.one", path: "/Applications/One.app"), (bundleID: "com.b.two", path: "/Applications/Two.app"), (bundleID: "com.b.three", path: "/Applications/Three.app"), (bundleID: "com.c.four", path: "/Applications/Four.app")]
        write("agents", ["Label": "z.inside", "ProgramArguments": ["/Applications/One.app/Contents/MacOS/h"]])
        write("agents", ["Label": "z.assoc", "Program": "/opt/h1", "AssociatedBundleIdentifiers": "com.b.two"])
        write("agents", ["Label": "z.known", "Program": "/opt/h2"])
        write("daemons", ["Label": "com.b.three.helper", "Program": "/opt/h3"])
        write("agents", ["Label": "z.team1", "Program": "/opt/h4"])
        write("agents", ["Label": "z.team2", "Program": "/opt/h5"])
        write("agents", ["Label": "z.team2b", "Program": "/opt/copy/h5"])
        write("agents", ["Label": "z.open", "ProgramArguments": ["/usr/bin/open", "-a", "/Applications/Four.app"]])
        write("agents", ["Label": "z.updater", "Program": "/Library/Application Support/V/Up.app/Contents/MacOS/Up"])
        write("agents", ["Label": "homebrew.mxcl.redis", "ProgramArguments": ["/bin/zsh", "/opt/run.sh"]])
        write("agents", ["Label": "com.apple.nope", "Program": "/opt/h1"])
        let o = overview(installed: apps, teams: ["/Applications/Four.app": "T4", "/opt/h4": "T4", "/Applications/Two.app": "TB", "/Applications/Three.app": "TB", "/opt/h5": "TB", "/opt/copy/h5": "TB"], known: ["z.known": ["com.b.two"]])
        let by = Dictionary(uniqueKeysWithValues: o.owners.map { ($0.id, Set($0.items.map(\.label))) })
        XCTAssertEqual(by["/Applications/One.app"], ["z.inside"])
        XCTAssertEqual(by["/Applications/Two.app"], ["z.assoc", "z.known"])
        XCTAssertEqual(by["/Applications/Three.app"], ["com.b.three.helper"])
        XCTAssertEqual(by["/Applications/Four.app"], ["z.team1", "z.open"])
        XCTAssertEqual(by["program:TB:h5"], ["z.team2", "z.team2b"])     // 同一个开发者装了两个 App，不猜是哪个；装在两处的同一个程序合成一行
        XCTAssertEqual(by["program:Up"], ["z.updater"])
        XCTAssertEqual(o.owners.first { $0.kind == .script }?.title, "redis")
        XCTAssertFalse(o.owners.flatMap(\.items).contains { $0.label.hasPrefix("com.apple.") })
        XCTAssertTrue(o.owners.first { $0.path == "/Applications/Three.app" }!.items[0].system, "系统级的要管理员")
    }

    func testGoneOnlyWhenProgramIsReallyMissing() {
        write("agents", ["Label": "com.old.agent", "Program": "/Applications/Old.app/Contents/MacOS/x"])
        write("agents", ["Label": "com.rel", "ProgramArguments": ["mytool"]])
        let o = overview(missing: ["/Applications/Old.app/Contents/MacOS/x", "mytool"])
        XCTAssertEqual(o.owners.filter { $0.kind == .gone }.map(\.title), ["Old"])
        XCTAssertTrue(StartupStore.present("/Volumes/没接上的盘-\(UUID().uuidString)/A.app"), "外接盘没接上不能说成已经删了")
        XCTAssertFalse(StartupStore.present(root + "/nope/x"))
    }

    /// 随 App 带着的：在服务清单里才算开着；没登记过的不列出来
    func testEmbeddedNeedsNoAccess() throws {
        let app = root + "/E.app", helper = app + "/Contents/Library/LoginItems/H.app/Contents", agents = app + "/Contents/Library/LaunchAgents"
        try FileManager.default.createDirectory(atPath: helper, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: agents, withIntermediateDirectories: true)
        (["CFBundleIdentifier": "com.e.h"] as NSDictionary).write(toFile: helper + "/Info.plist", atomically: true)
        (["Label": "com.e.a", "BundleProgram": "Contents/MacOS/E", "RunAtLoad": true] as NSDictionary).write(toFile: agents + "/a.plist", atomically: true)
        let o = overview(installed: [("com.e", app)], user: .init(services: ["com.e.h": 42]))
        XCTAssertEqual(o.owners.first?.items.map(\.label), ["com.e.h"])
        XCTAssertEqual(o.owners.first?.items.first?.pid, 42)
        XCTAssertTrue(o.owners.first!.items[0].closable)
        // 停用记录在：常新关的能开回；App 自己关的不列
        let dump = LaunchdDump(services: ["com.e.h": nil], overrides: ["com.e.h": true])
        let ours = StartupStore.overview(installed: [("com.e", app)], folders: [], user: dump, system: .init(), list: LoginList(embedded: ["com.e.h": true]), turnedOff: .init(labels: ["com.e.h"]))
        XCTAssertEqual(ours.owners.first?.reopenable.map(\.label), ["com.e.h"])
        XCTAssertTrue(overview(installed: [("com.e", app)], user: dump).owners.isEmpty)
        XCTAssertTrue(overview(installed: [("com.e", app)]).owners.isEmpty)
        XCTAssertEqual(overview(installed: [("com.e", app)], list: LoginList(embedded: ["com.e.a": true])).owners.first?.items.map(\.label), ["com.e.a"])
    }

    func testLoginListItemsGoToTheirApp() {
        let o = overview(installed: [("com.e", "/Applications/E.app")], list: LoginList(opens: [.init(bundleID: "com.e.h", path: "/Applications/E.app/Contents/Library/LoginItems/H.app", allowed: true)]))
        XCTAssertTrue(o.loginListRead)
        XCTAssertEqual(o.owners.map(\.id), ["/Applications/E.app"])
        XCTAssertTrue(o.owners[0].startsAtLogin)
    }

    func testDatabaseFilePicksNewestForThisUser() {
        let n = ["BackgroundItems-v9.btm", "BackgroundItems-v17-U1.btm", "BackgroundItems-v18.btm", "BackgroundItems-v18-U1.btm", "BackgroundItems-v18-U2.btm", "x"]
        XCTAssertEqual(StartupStore.databaseFile(in: n, user: "U1"), "BackgroundItems-v18-U1.btm")
        XCTAssertNil(StartupStore.databaseFile(in: n, user: "U3"))
        XCTAssertEqual(StartupStore.databaseFile(in: ["BackgroundItems-v8.btm"], user: "U1"), "BackgroundItems-v8.btm")
        XCTAssertNil(StartupStore.decode(Data("junk".utf8), user: "U1"))
    }

    final class Calls: @unchecked Sendable { var list: [[String]] = [] }
    func testTurnOffAndOnCommands() {
        let c = Calls(), run: StartupStore.Run = { c.list.append($0); return true }
        let i = StartupItem(label: "com.a", kind: .agent, when: .login, state: .on, plist: "/p.plist")
        XCTAssertTrue(StartupStore.turnOff(i, stopNow: false, domain: "gui/1", run: run))
        XCTAssertEqual(c.list, [["disable", "gui/1/com.a"]]); c.list = []
        XCTAssertTrue(StartupStore.turnOff(i, stopNow: true, domain: "gui/1", run: run))
        XCTAssertEqual(c.list, [["disable", "gui/1/com.a"], ["bootout", "gui/1/com.a"]]); c.list = []
        XCTAssertTrue(StartupStore.turnOn(i, loadNow: true, domain: "gui/1", run: run))
        XCTAssertEqual(c.list, [["enable", "gui/1/com.a"], ["bootstrap", "gui/1", "/p.plist"]]); c.list = []
        XCTAssertFalse(StartupStore.turnOff(StartupItem(label: "d", kind: .daemon, when: .login, state: .on, plist: "/p"), stopNow: true, run: run))
        // 标签为空或带斜杠：绝不能拼成作用到整个会话的命令
        for l in ["", " ", "a/b", "-k", "com.apple.x"] {
            let bad = StartupItem(label: l, kind: .agent, when: .login, state: .on, plist: "/p")
            XCTAssertFalse(bad.closable)
            XCTAssertFalse(StartupStore.turnOff(bad, stopNow: true, run: run)); XCTAssertFalse(StartupStore.stop(bad, run: run)); XCTAssertFalse(StartupStore.turnOn(bad, loadNow: true, run: run))
        }
        XCTAssertTrue(c.list.isEmpty)
    }

    func testSystemOpsAndHelperPolicy() {
        let items = [StartupItem(label: "com.a.d", kind: .daemon, when: .login, state: .on, plist: "/p"), StartupItem(label: "com.a.d", kind: .daemon, when: .login, state: .on, plist: "/q"),
                     StartupItem(label: "com.a.u", kind: .agent, when: .login, state: .on, plist: "/r"), StartupItem(label: "x'; rm -rf /", kind: .daemon, when: .login, state: .on, plist: "/s")]
        XCTAssertEqual(StartupStore.systemOps(items, on: false), [.startup("com.a.d", false)])
        let op = PrivOp.startup("com.a.d", false)
        XCTAssertEqual(PrivOp(wire: op.wire), op)
        XCTAssertEqual(op.shell(user: "u"), "/bin/launchctl disable 'system/com.a.d'")
        let p = HelperPolicy(home: "/tmp/u", uid: 501)
        XCTAssertNil(p.check(op))
        XCTAssertTrue(HelperPolicy.builtInLabels().contains("com.openssh.sshd"), "名字不带 com.apple 的系统服务要认得出")
        for l in ["", "com.apple.x", "a b", "a/b", HelperIDs.machService, "com.openssh.sshd"] { XCTAssertNotNil(p.check(.startup(l, false)), l) }
    }

    /// 从「登录时打开」移除的：名单上没有了，照记录列出来，开回时放回原来的位置
    func testLoginItemOffAndBack() {
        let log = StartupLog(folder: URL(fileURLWithPath: root)), app = "/Applications/E.app"
        let i = StartupItem(label: "com.e", kind: .login, when: .login, state: .on, program: app)
        var gone: [String?] = [], back: [String] = []
        XCTAssertTrue(StartupStore.turnOff(i, stopNow: false, unlist: { p, id in gone += [p, id]; return true }))
        XCTAssertEqual(gone, [app, "com.e"])
        log.add([StartupEntry(action: .off, appName: "E", path: app, labels: ["com.e"], logins: ["com.e": app])])
        let t = StartupLog.turnedOff(log.all())
        XCTAssertEqual(t.logins, ["com.e": app])
        func read(_ l: LoginList) -> StartupOwner? { StartupStore.overview(installed: [("com.e", app)], folders: [], user: .init(), system: .init(), list: l, turnedOff: t, probe: .init(exists: { _ in true })).owners.first }
        XCTAssertEqual(read(LoginList())?.reopenable.map(\.label), ["com.e"])
        XCTAssertTrue(StartupStore.turnOn(read(LoginList())!.items[0], loadNow: false, list: { back.append($0); return true }))
        XCTAssertEqual(back, [app])
        XCTAssertEqual(read(LoginList(opens: [.init(bundleID: "com.e", path: app, allowed: true)]))?.items.map(\.state), [.on], "又在名单上了就不重复列")
        // 不在装着的清单里（系统自带的、放在别处的）也要列得出来，不然开不回
        let other = StartupStore.overview(installed: [], folders: [], user: .init(), system: .init(), list: LoginList(), turnedOff: t, probe: .init(exists: { _ in true })).owners.first
        XCTAssertEqual(other?.reopenable.map(\.label), ["com.e"])
        log.add([StartupEntry(action: .on, appName: "E", path: app, labels: ["com.e"])])
        XCTAssertTrue(StartupLog.turnedOff(log.all()).logins.isEmpty)
    }

    /// 随 App 带的开回后，下次登录前系统还没登记：照记录算开着，重启以后照实读
    func testEmbeddedJustTurnedBackOnStaysListed() throws {
        let app = root + "/J.app", lib = app + "/Contents/Library/LaunchAgents"
        try FileManager.default.createDirectory(atPath: lib, withIntermediateDirectories: true)
        (["Label": "com.j.h", "BundleProgram": "Contents/MacOS/h", "RunAtLoad": true] as NSDictionary).write(toFile: lib + "/h.plist", atomically: true)
        let l = [StartupEntry(action: .on, appName: "J", path: app, labels: ["com.j.h"])]
        func on(_ t: StartupStore.TurnedOff, _ list: LoginList? = nil) -> Bool { StartupStore.overview(installed: [("com.j", app)], folders: [], user: .init(), system: .init(), list: list, turnedOff: t).owners.first?.startsAtLogin ?? false }
        XCTAssertTrue(on(StartupLog.turnedOff(l, boot: .distantPast)))
        XCTAssertFalse(on(StartupLog.turnedOff(l, boot: .distantFuture)), "重启以后照实读")
        XCTAssertFalse(on(StartupLog.turnedOff(l, boot: .distantPast), LoginList(embedded: ["com.j.h": false])), "系统名单说关着就是关着")
        XCTAssertLessThan(StartupStore.bootDate(), Date())
    }

    func testDraftIsReplacedByFinal() {
        let log = StartupLog(folder: URL(fileURLWithPath: root)), old = StartupEntry(action: .off, appName: "O", path: "", labels: ["o"])
        let draft = StartupEntry(action: .off, appName: "A", path: "", labels: ["a", "b"])
        log.add([old]); log.add([draft])
        log.replace([draft.id], with: [StartupEntry(action: .off, appName: "A", path: "", labels: ["a"])])
        XCTAssertEqual(log.all().map(\.labels), [["a"], ["o"]])
    }

    /// 0.10.0 (53)、(54) 写的记录没有 logins 这一栏，要读得出来
    func testOldLogStillReads() throws {
        let old = #"[{"appName":"A","labels":["com.a"],"id":"A1474662-170A-4C7D-888B-4217AEAF6344","action":"off","date":819807579,"back":[],"path":"/A.app","moved":{}}]"#
        try Data(old.utf8).write(to: URL(fileURLWithPath: root + "/startup.json"))
        XCTAssertEqual(StartupLog.turnedOff(StartupLog(folder: URL(fileURLWithPath: root)).all()).labels, ["com.a"])
    }

    func testMemoryCountsOnlyThatApp() {
        XCTAssertTrue(AppMemory.processes(in: ["/usr", ""]).isEmpty, "只认 .app")
        XCTAssertTrue(AppMemory.processes(in: ["/Applications/没有这个.app"]).isEmpty)
        let f = AppMemory.processes(in: ["/System/Library/CoreServices/Finder.app"])
        if let p = f.first { XCTAssertGreaterThan(p.bytes, 0); XCTAssertTrue(AppMemory.alive(p)) }
    }

    func testLogAndCameBack() {
        let log = StartupLog(folder: URL(fileURLWithPath: root))
        log.add([StartupEntry(action: .off, appName: "A", path: "/A.app", labels: ["a", "b"])])
        XCTAssertEqual(StartupLog.cameBack(log.all(), on: ["b", "z"]), ["b"])
        log.add([StartupEntry(action: .on, appName: "A", path: "/A.app", labels: ["b"])])
        XCTAssertEqual(StartupLog.cameBack(log.all(), on: ["b"]), [], "自己开回的不算它又打开了")
        XCTAssertEqual(log.all().map(\.action), [.on, .off])
    }

    /// 卸载时带走哪些启动文件：有出处的才算，长得像的不算
    func testFilesOfAppForUninstall() {
        write("agents", ["Label": "x.inside", "Program": "/Applications/A.app/Contents/MacOS/h"])
        write("agents", ["Label": "com.v.a.updater", "Program": "/opt/up"])
        write("agents", ["Label": "x.assoc", "Program": "/opt/h", "AssociatedBundleIdentifiers": ["com.v.a"]])
        write("agents", ["Label": "com.v.a.pro.helper", "Program": "/Applications/A Pro.app/Contents/MacOS/h"])
        write("agents", ["Label": "com.v.ab", "Program": "/opt/h"])
        let f = StartupStore.files(of: "com.v.a", app: "/Applications/A.app", others: ["com.v.a.pro"], in: root + "/agents", probe: .init(exists: { _ in true }, known: [:]))
        XCTAssertEqual(Set(f.map(\.label)), ["x.inside", "com.v.a.updater", "x.assoc"])
    }

    func testPutBack() throws {
        write("agents", ["Label": "com.x"])
        let orig = root + "/agents/com.x.plist", kept = root + "/bin/k.plist"
        try FileManager.default.createDirectory(atPath: root + "/bin", withIntermediateDirectories: true)
        try FileManager.default.moveItem(atPath: orig, toPath: kept)
        XCTAssertTrue(StartupStore.putBack([orig: kept]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: orig))
        XCTAssertFalse(StartupStore.putBack([orig: kept]), "备份已经不在了要说没放回")
    }

    func testCaution() {
        XCTAssertEqual(StartupStore.caution(bundleID: "com.logi.optionsplus", path: "/A.app"), .input)
        XCTAssertEqual(StartupStore.caution(bundleID: "io.tailscale.ipn.macsys", path: "/A.app"), .network)
        XCTAssertEqual(StartupStore.caution(bundleID: "x", path: "/Library/Input Methods/A.app"), .input)
        XCTAssertNil(StartupStore.caution(bundleID: "com.example.notes", path: "/A.app"))
    }
}
