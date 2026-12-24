import XCTest
@testable import UpkeepCore

/// 启动管理：2026-12-24 独立复查找出来的几种会动错东西、丢记录、崩溃的情形
final class StartupReviewTests: XCTestCase {
    var root = ""
    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "startup-review-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root + "/agents", withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }

    func write(_ d: [String: Any]) { XCTAssertTrue((d as NSDictionary).write(toFile: "\(root)/agents/\(d["Label"]!).plist", atomically: true)) }
    func overview(installed: [(bundleID: String, path: String)] = [], user: LaunchdDump = .init(), list: LoginList? = nil, missing: Set<String> = []) -> StartupOverview {
        StartupStore.overview(installed: installed, folders: [.init(root + "/agents", .agent)], user: user, system: .init(), list: list,
                              probe: .init(systemOff: { _ in false }, exists: { !missing.contains($0) }, locate: { _ in nil }, team: { _ in nil }, teams: { _ in [:] }, known: [:]))
    }

    /// 脚本后面跟的参数、自己写的脚本不在了，都不能说成「App 已经删了」（那会默认勾上、挪走用户自己的文件）
    func testScriptArgumentsNeverMakeItGone() {
        let foo = "/Applications/Foo.app"
        write(["Label": "u.cmd", "ProgramArguments": ["/bin/sh", "-c", foo + "/Contents/MacOS/Foo --bg"]])
        write(["Label": "u.arg", "ProgramArguments": ["/bin/bash", "/opt/w.sh", "/Applications/Gone.app"]])
        write(["Label": "u.lost", "ProgramArguments": ["/bin/bash", "/opt/lost.sh"]])
        write(["Label": "u.long", "ProgramArguments": ["/bin/zsh", "-lc", "cd /x && /Applications/Gone.app/Contents/MacOS/g"]])
        write(["Label": "u.dead", "ProgramArguments": ["/bin/sh", "-c", "exec '/Applications/Gone App.app/Contents/MacOS/g' -x"]])
        let o = overview(installed: [("com.f.foo", foo)], missing: ["/Applications/Gone.app", "/Applications/Gone App.app", "/opt/lost.sh", foo + "/Contents/MacOS/Foo --bg"])
        XCTAssertEqual(o.owner(path: foo)?.items.map(\.label), ["u.cmd"])
        XCTAssertEqual(o.owners.filter { $0.kind == .gone }.flatMap(\.items).map(\.label), ["u.dead"], "只有跑的就是那个 App、App 真不在了的才算")
        XCTAssertEqual(Set(o.owners.filter { $0.kind == .script }.flatMap(\.items).map(\.label)), ["u.arg", "u.lost", "u.long"])
    }

    /// 卸载不能带走：拿 App 当参数的用户脚本、标签更像另一个 App 的、几个 App 共用的
    func testUninstallLeavesOthersFiles() {
        write(["Label": "u.backup", "ProgramArguments": ["/bin/bash", "/opt/w.sh", "/Applications/A.app"]])
        write(["Label": "com.v.a.pro.helper", "Program": "/opt/h"])
        write(["Label": "x.shared", "Program": "/opt/h", "AssociatedBundleIdentifiers": ["com.v.a", "com.v.b"]])
        write(["Label": "x.own", "Program": "/opt/h", "AssociatedBundleIdentifiers": ["com.v.a", "com.v.gone"]])
        let f = StartupStore.files(of: "com.v.a", app: "/Applications/A.app", others: ["com.v.a.pro", "com.v.b"], in: root + "/agents", probe: .init(exists: { _ in true }, known: [:]))
        XCTAssertEqual(f.map(\.label), ["x.own"])
    }

    /// 启动文件的标签和 App 标识相同、App 又在「登录时打开」里：关了文件那一项，核对时不能被另一项盖住
    func testSameLabelInTwoPlaces() throws {
        write(["Label": "com.e.app", "Program": "/Applications/E.app/Contents/MacOS/E", "RunAtLoad": true])
        let list = LoginList(opens: [.init(bundleID: "com.e.app", path: "/Applications/E.app", allowed: true)])
        let o = overview(installed: [("com.e.app", "/Applications/E.app")], user: .init(overrides: ["com.e.app": true]), list: list)
        let agent = try XCTUnwrap(o.items.first { $0.kind == .agent })
        XCTAssertFalse(o.onKeys.contains(agent.key)); XCTAssertFalse(o.onLabels.contains("com.e.app"))
        XCTAssertTrue(o.owners[0].startsAtLogin)
        XCTAssertFalse(o.sharesLabel(agent))
    }

    final class Calls: @unchecked Sendable { var list: [[String]] = [] }
    func testCleanWithSharedLabelKeepsTheOtherRunning() {
        let c = Calls(), run: StartupStore.Run = { c.list.append($0); return true }
        let i = StartupItem(label: "nope", kind: .agent, when: .login, state: .on, plist: NSHomeDirectory() + "/Library/LaunchAgents/没有这个文件-\(UUID().uuidString).plist", broken: true)
        XCTAssertTrue(StartupStore.clean(i, shared: true, bin: URL(fileURLWithPath: root + "/bin"), domain: "gui/1", run: run).isEmpty)
        XCTAssertTrue(c.list.isEmpty)
        _ = StartupStore.clean(i, bin: URL(fileURLWithPath: root + "/bin"), domain: "gui/1", run: run)
        XCTAssertEqual(c.list, [["bootout", "gui/1/nope"]])
    }

    /// 一条记录里关了两项，只开回一项，不能整条说成已还原
    func testPartlyTurnedBackOn() {
        let log = StartupLog(folder: URL(fileURLWithPath: root))
        log.add([StartupEntry(action: .off, appName: "A", path: "", labels: ["a", "b"])])
        log.markUndone(labels: ["b"]); XCTAssertFalse(log.all()[0].undone)
        XCTAssertEqual(StartupLog.cameBack(log.all(), on: ["a", "b"]), ["a"])
        log.markUndone(labels: ["a"]); XCTAssertTrue(log.all()[0].undone)
        XCTAssertEqual(StartupLog.cameBack([StartupEntry(action: .clean, appName: "A", path: "", labels: ["c"])], on: ["c"]), [], "清掉后又装回来的不算自己打开")
    }

    func testLinkToUnmountedDiskIsNotGone() throws {
        try FileManager.default.createSymbolicLink(atPath: root + "/L.app", withDestinationPath: "/Volumes/没接上-\(UUID().uuidString)/L.app")
        try FileManager.default.createSymbolicLink(atPath: root + "/D.app", withDestinationPath: root + "/真的没有.app")
        XCTAssertTrue(StartupStore.present(root + "/L.app/Contents/MacOS/L"))
        XCTAssertFalse(StartupStore.present(root + "/D.app/Contents/MacOS/D"))
    }

    // MARK: 系统后台项数据库，类名换成系统的那几个

    @objc(FTStore) final class FTStore: NSObject, NSCoding {
        let r: [FTRecord]
        init(_ r: [FTRecord]) { self.r = r }
        required init?(coder: NSCoder) { nil }
        func encode(with c: NSCoder) { c.encode(r, forKey: "records") }
    }
    @objc(FTOdd) final class FTOdd: NSObject, NSCoding {
        override init() {}
        required init?(coder: NSCoder) { nil }
        func encode(with c: NSCoder) {}
    }
    @objc(FTURL) final class FTURL: NSObject, NSCoding {
        let v: Any
        init(_ v: Any) { self.v = v }
        required init?(coder: NSCoder) { nil }
        func encode(with c: NSCoder) { c.encode(v, forKey: "NS.relative") }
    }
    @objc(FTRecord) final class FTRecord: NSObject, NSCoding {
        let u: NSObject
        init(_ u: NSObject) { self.u = u }
        required init?(coder: NSCoder) { nil }
        func encode(with c: NSCoder) {
            c.encode(2, forKey: "type"); c.encode(3, forKey: "disposition")
            c.encode("2.com.a", forKey: "identifier"); c.encode("com.a", forKey: "bundleIdentifier"); c.encode(u, forKey: "url")
        }
    }
    func database(_ url: NSObject) -> Data {
        let a = NSKeyedArchiver(requiringSecureCoding: false)
        a.setClassName("BTMUserStore", for: FTStore.self); a.setClassName("ItemRecord", for: FTRecord.self)
        a.setClassName("NSURL", for: FTURL.self); a.setClassName("SomeNewSystemClass", for: FTOdd.self)
        a.encode(FTStore([FTRecord(url)]), forKey: "userStore")
        return a.encodedData
    }

    /// 文件里网址那一格坏了（不是字符串），以前会抛系统异常、整个常新退出；不认识的新类也不能让整份读不出
    func testBrokenDatabaseDoesNotCrash() {
        XCTAssertEqual(StartupStore.decode(database(FTURL("file:///Applications/A%20B.app/")), user: "U")?.opens, [.init(bundleID: "com.a", path: "/Applications/A B.app", allowed: true)])
        XCTAssertEqual(StartupStore.decode(database(FTURL(NSNumber(value: 7))), user: "U")?.opens, [.init(bundleID: "com.a", path: nil, allowed: true)])
        XCTAssertEqual(StartupStore.decode(database(FTOdd()), user: "U")?.opens, [.init(bundleID: "com.a", path: nil, allowed: true)])
    }
}
