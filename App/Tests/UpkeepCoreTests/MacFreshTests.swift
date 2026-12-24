import XCTest
@testable import UpkeepCore

final class MacFreshTests: XCTestCase {
    func testPhase() {
        func p(_ loaded: Bool = true, _ working: Bool = false, _ u: Int = 0, _ s: Int = 0, _ r: Bool = false) -> MacFresh.Phase {
            MacFresh.phase(loaded: loaded, working: working, updates: u, startup: s, hasResult: r)
        }
        XCTAssertEqual(p(false), .looking)          // 没读完不能说清爽
        XCTAssertEqual(p(true, false, 3, 0), .ready)
        XCTAssertEqual(p(true, false, 0, 2), .ready)
        XCTAssertEqual(p(true, true, 0, 0, true), .working)
        XCTAssertEqual(p(true, false, 1, 0, true), .done)   // 有几个没选，结果照样先报
        XCTAssertEqual(p(), .fresh)
    }

    func testMonthCountsOnlyWhatStuck() {
        let now = Date(), old = now.addingTimeInterval(-31 * 86400)
        var undone = StartupEntry(action: .off, appName: "B", path: "/tmp/B.app", labels: ["b"])
        undone.back = ["b"]
        var stale = StartupEntry(action: .off, appName: "C", path: "/tmp/C.app", labels: ["c"])
        stale.date = old
        let m = MacFresh.month(
            records: [(.update, .installed, now), (.update, .failed, now), (.update, .waitingForQuit, now), (.update, .installed, old), (.uninstall, .installed, now), (.rollback, .installed, now)],
            startup: [StartupEntry(action: .off, appName: "A", path: "/tmp/A.app", labels: ["a"]), StartupEntry(action: .off, appName: "A", path: "/tmp/A.app", labels: ["a2"]),
                      StartupEntry(action: .clean, appName: "Gone", path: "", labels: ["g"]), StartupEntry(action: .on, appName: "D", path: "/tmp/D.app", labels: ["d"]), undone, stale],
            revokes: [now, old], now: now)
        XCTAssertEqual(m, .init(updated: 1, startupOff: 2, removed: 1, revoked: 1))
        XCTAssertTrue(MacFresh.month(records: [], startup: [], revokes: [], now: now).isEmpty)
    }
}
