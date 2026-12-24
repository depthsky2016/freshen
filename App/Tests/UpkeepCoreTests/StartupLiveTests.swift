import XCTest
@testable import UpkeepCore

/// 真的走一遍系统：自造一个只会 sleep 的启动文件，关掉、开回、清掉、放回，最后收拾干净。
/// 会动本机的 launchd，平时跳过；要跑时 UPKEEP_LIVE=1 swift test --filter StartupLiveTests
final class StartupLiveTests: XCTestCase {
    let label = "com.example.freshen.livetest"
    var file: String { NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist" }
    var domain: String { StartupStore.userDomain }

    override func tearDown() {
        guard ProcessInfo.processInfo.environment["UPKEEP_LIVE"] == "1" else { return }
        _ = StartupStore.launchctl(["bootout", "\(domain)/\(label)"])
        _ = StartupStore.launchctl(["enable", "\(domain)/\(label)"])
        try? FileManager.default.removeItem(atPath: file)
    }

    func item() throws -> StartupItem {
        let o = StartupStore.overview(installed: [], user: StartupStore.launchd(domain), system: .init(), list: nil)
        return try XCTUnwrap(o.owners.flatMap(\.items).first { $0.label == label })
    }

    func testOffOnCleanPutBack() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_LIVE"] == "1", "要动本机 launchd，平时不跑")
        try XCTSkipIf(FileManager.default.fileExists(atPath: file), "同名文件已经在，不碰")
        let d: [String: Any] = ["Label": label, "ProgramArguments": ["/bin/sleep", "600"], "RunAtLoad": true]
        XCTAssertTrue((d as NSDictionary).write(toFile: file, atomically: true))
        XCTAssertTrue(StartupStore.launchctl(["bootstrap", domain, file]))
        var i = try item()
        XCTAssertEqual(i.state, .on); XCTAssertNotNil(i.pid)

        XCTAssertTrue(StartupStore.turnOff(i, stopNow: true))
        i = try item()
        XCTAssertEqual(i.state, .offHere); XCTAssertNil(i.pid)
        XCTAssertFalse(StartupStore.launchctl(["bootstrap", domain, file]), "关着的不该登记得回去")

        XCTAssertTrue(StartupStore.turnOn(i, loadNow: true))
        i = try item()
        XCTAssertEqual(i.state, .on); XCTAssertNotNil(i.pid)

        let bin = URL(fileURLWithPath: NSTemporaryDirectory() + "startup-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: bin) }
        let moved = StartupStore.clean(i, bin: bin)
        XCTAssertEqual(Array(moved.keys), [file])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file))
        XCTAssertNil(StartupStore.launchd(domain).services[label] as Any?)

        XCTAssertTrue(StartupStore.putBack(moved))
        XCTAssertEqual(try item().state, .on)
        XCTAssertTrue(StartupStore.launchctl(["bootstrap", domain, file]), "放回以后要登记得上")
    }

    /// 「登录时打开」：自造一个空 App，加进名单、移除、再放回，最后收拾干净
    func testLoginItemsRoundTrip() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_LIVE"] == "1", "要动本机的登录项名单，平时不跑")
        let app = NSTemporaryDirectory() + "FreshenLive-\(UUID().uuidString).app", id = "com.example.freshen.liveapp"
        try FileManager.default.createDirectory(atPath: app + "/Contents/MacOS", withIntermediateDirectories: true)
        (["CFBundleIdentifier": id, "CFBundleExecutable": "x", "CFBundlePackageType": "APPL"] as NSDictionary).write(toFile: app + "/Contents/Info.plist", atomically: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: app + "/Contents/MacOS/x")
        defer { _ = LoginItems.remove(path: app, bundleID: id); try? FileManager.default.removeItem(atPath: app) }
        let before = try XCTUnwrap(LoginItems.all())
        func listed() -> Bool { LoginItems.all()?.contains { $0.bundleID == id } == true }
        for _ in 0..<2 {
            XCTAssertTrue(LoginItems.add(path: app)); XCTAssertTrue(listed())
            XCTAssertTrue(LoginItems.remove(path: app, bundleID: id)); XCTAssertFalse(listed())
        }
        XCTAssertEqual(LoginItems.all().map(Set.init), Set(before), "别的登录项一个都不能少")
    }
}
