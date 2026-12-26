import XCTest
import IOKit.pwr_mgt
@testable import UpkeepCore

final class ToolsTests: XCTestCase {
    func testAccessoriesMatchBatteryByAddress() {
        let j = #"{"SPBluetoothDataType":[{"device_connected":[{"板":{"device_address":"64:B0:A6:00:00:14","device_minorType":"Magic Trackpad"}},{"耳机":{"device_address":"AA","device_minorType":"Headphones","device_batteryLevelLeft":"82%","device_batteryLevelRight":"74%","device_batteryLevelCase":"10%"}},{"音箱":{"device_address":"BB","device_minorType":"Speaker"}}],"device_not_connected":[{"旧":{"device_batteryLevelMain":"5%"}}]}]}"#
        let l = Accessory.read(bluetooth: Data(j.utf8), input: ["64-b0-a6-00-00-14": 9])
        XCTAssertEqual(l.map(\.name), ["板", "耳机"])
        XCTAssertEqual(l.map(\.percent), [9, 74])
        XCTAssertTrue(l[0].low); XCTAssertEqual(l[1].kind, .headphones)
        XCTAssertTrue(Accessory.read(bluetooth: Data("x".utf8), input: [:]).isEmpty)
    }
    func testNetSpeed() {
        let n = NetSpeed.parse(Data(#"{"dl_throughput":234598224,"ul_throughput":80970712,"base_rtt":474.18,"other":{"proxy_state":{"proxied":73}}}"#.utf8))
        XCTAssertEqual(n.map { Int($0.down) }, 234); XCTAssertEqual(n?.verdict, .fast); XCTAssertEqual(n?.proxied, true)
        XCTAssertNil(NetSpeed.parse(Data("{}".utf8)))
        XCTAssertNil(NetSpeed.parse(Data(#"{"dl_throughput":0,"ul_throughput":0}"#.utf8)))
        XCTAssertEqual(NetSpeed(down: 20, up: 3, delay: nil, proxied: false).verdict, .fine)
        XCTAssertEqual(NetSpeed(down: 90, up: 1, delay: nil, proxied: false).verdict, .slow)
    }
    func testOnlyExternalDrivesCount() {
        XCTAssertTrue(Drives.counts(root: false, local: true, browsable: true, inside: false, ejectable: true))
        XCTAssertTrue(Drives.counts(root: false, local: true, browsable: true, inside: nil, ejectable: true))
        XCTAssertFalse(Drives.counts(root: true, local: true, browsable: true, inside: false, ejectable: true))
        XCTAssertFalse(Drives.counts(root: false, local: false, browsable: true, inside: nil, ejectable: true))
        XCTAssertFalse(Drives.counts(root: false, local: true, browsable: true, inside: true, ejectable: true))
        XCTAssertFalse(Drives.look().contains { $0.path == "/" })
    }
    func testRecentSkipsHalfDownloaded() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("recent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        for n in ["a.pdf", "b.crdownload", ".hidden", "c.dmg", "d.download"] { try Data("x".utf8).write(to: d.appendingPathComponent(n)) }
        XCTAssertEqual(Set(Recent.look(d).map(\.name)), ["a.pdf", "c.dmg"])
        XCTAssertEqual(Recent.look(d, limit: 1).count, 1)
        XCTAssertTrue(Recent.look(d, now: Date().addingTimeInterval(8 * 86400)).isEmpty)
    }
    func testReopenList() {
        let t = Date(), l = WrapUp.Last(paths: ["/A.app", "/B.app", "/C.app"], at: t)
        XCTAssertEqual(WrapUp.toReopen(l, running: ["/A.app"], exists: { $0 != "/C.app" }, now: t), ["/B.app"])
        XCTAssertEqual(WrapUp.toReopen(l, running: [], exists: { _ in true }, now: t.addingTimeInterval(4 * 86400)), [])
        XCTAssertEqual(WrapUp.toReopen(nil, running: []), [])
    }
    func testTraceAndProxy() {
        let t = NetInfo.trace("fl=1\nip=203.0.113.9\nloc=CN\n")
        XCTAssertEqual(t?.ip, "203.0.113.9"); XCTAssertEqual(t?.country, "CN")
        XCTAssertNil(NetInfo.trace("<html>ip=login</html>")); XCTAssertNil(NetInfo.trace("ip=<b>\n"))
        XCTAssertEqual(NetInfo.proxy(["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 7890])?.port, 7890)
        XCTAssertNil(NetInfo.proxy(["HTTPEnable": 0, "HTTPProxy": "127.0.0.1", "HTTPPort": 7890]))
    }
    /// 断在几处时，报离这台 Mac 最近的
    func testNetCheckNamesTheNearestBreak() {
        var f = NetCheck.Facts(); f.local = "192.168.1.2"; f.web = 80
        XCTAssertEqual(NetCheck.judge(f), .fine(ms: 80))
        f.web = nil; XCTAssertEqual(NetCheck.judge(f), .blocked)
        f.names = false; XCTAssertEqual(NetCheck.judge(f), .noNames)
        f.direct = false; XCTAssertEqual(NetCheck.judge(f), .noInternet)
        f.portal = true; XCTAssertEqual(NetCheck.judge(f), .signIn)
        f.proxy = "127.0.0.1:7890"; f.proxyAlive = false; XCTAssertEqual(NetCheck.judge(f), .deadProxy("127.0.0.1:7890"))
        f.local = "169.254.3.4"; XCTAssertEqual(NetCheck.judge(f), .noAddress)
        f.linked = false; XCTAssertEqual(NetCheck.judge(f), .noLink)
    }
    /// 没人听的端口马上知道，不用等超时
    func testDeadLocalPortIsNoticed() async {
        let t = Date(), up = await NetCheck.open("127.0.0.1", 1)
        XCTAssertFalse(up); XCTAssertLessThan(Date().timeIntervalSince(t), 3)
    }
    func testBattery() {
        let b = Battery.read(["CurrentCapacity": 64, "Voltage": 12500, "InstantAmperage": NSNumber(value: UInt64(bitPattern: -800)), "ExternalConnected": false, "IsCharging": false, "TimeRemaining": 65535, "CycleCount": 248], health: 86)
        XCTAssertEqual(b?.watts ?? 0, 10, accuracy: 0.01); XCTAssertNil(b?.minutes); XCTAssertNil(b?.adapter)
        XCTAssertEqual(Battery.health(Data(#"{"sppower_battery_health_maximum_capacity" : "86%"}"#.utf8)), 86)
        XCTAssertNil(Battery.read([:], health: nil))
    }
    /// 真的拦住、真的放开：看系统记的名单
    func testKeepAwakeIsHeldAndReleased() {
        func held() -> Bool {
            var r: Unmanaged<CFDictionary>?
            IOPMCopyAssertionsByProcess(&r)
            let mine = (r?.takeRetainedValue() as? [NSNumber: [[String: Any]]])?[NSNumber(value: ProcessInfo.processInfo.processIdentifier)] ?? []
            return mine.contains { $0["AssertName"] as? String == "Freshen keep awake" }
        }
        let k = KeepAwake()
        XCTAssertTrue(k.start(hours: 1)); XCTAssertTrue(held())
        XCTAssertTrue(k.start(hours: nil)); XCTAssertTrue(held())
        k.stop(); XCTAssertFalse(held()); XCTAssertFalse(k.on)
    }
    /// 在真机上走一遍，平时跳过。麦克风有人在用就不碰；只推自己建的盘
    func testLive() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_TOOLS_LIVE"] == "1")
        let n = NetInfo.look(), o = await NetInfo.outside(), c = await NetCheck.run()
        print("LIVE 本机", n.local != nil, "路由器", n.router != nil, "隧道", n.tunnel, "代理", n.proxy != nil, "信号", n.signal ?? 0, "频段", n.band ?? 0, "公网", o != nil, o?.country ?? "-", "自查", c)
        print("LIVE 电池", Battery.look() as Any, "配件", Accessory.look().map { ($0.kind, $0.percent) })
        if Mic.inUse || Mic.muted != false { print("LIVE 麦克风 跳过", Mic.muted as Any) } else {
            let m = Mic.mute(), held = Mic.held; Mic.unmute()
            print("LIVE 麦克风 静音", m, "记下", held, "开回", Mic.muted == false, "清空", !Mic.held)
            XCTAssertTrue(m); XCTAssertEqual(Mic.muted, false)
        }
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("upk-\(UUID().uuidString)").path
        _ = Shell.run("/usr/bin/hdiutil", ["create", "-size", "2m", "-fs", "HFS+", "-volname", "UpkToolTest", "-attach", d], timeout: 40)
        let mine = Drives.look().filter { $0.name == "UpkToolTest" }
        XCTAssertEqual(mine.count, 1); XCTAssertEqual(Drives.eject(mine), []); XCTAssertFalse(Drives.look().contains { $0.name == "UpkToolTest" })
        try? FileManager.default.removeItem(atPath: d + ".dmg")
    }
}
