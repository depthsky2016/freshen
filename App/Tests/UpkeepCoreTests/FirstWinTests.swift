import XCTest
@testable import UpkeepCore

final class FirstWinTests: XCTestCase {
    private func record(_ kind: Record.Kind, _ outcome: Record.Outcome) -> Record {
        var r = Record(app: InstalledApp(path: "/tmp/A.app", name: "A", bundleID: "x.a", version: "1", build: "1", minimumSystem: nil, hints: .init()), to: "2", initiator: .manual, source: nil)
        r.kind = kind; r.outcome = outcome
        return r
    }

    func testNewUserReportsFirstSuccessOnce() {
        var w = FirstWin()
        XCTAssertNil(w.see([]))
        XCTAssertNil(w.see([record(.update, .failed)]))
        XCTAssertFalse(w.won)
        XCTAssertEqual(w.see([record(.update, .installed)]), .update)
        XCTAssertNil(w.see([record(.update, .installed), record(.install, .installed)]))
        XCTAssertTrue(w.won)
    }

    func testOldUserWithHistoryIsNotReported() {
        var w = FirstWin()
        XCTAssertNil(w.see([record(.update, .installed)]))
        XCTAssertTrue(w.won)
    }

    func testChainEventsStayWithinAllowedKeys() {
        for e in [TelemetryEvent.firstWin(kind: "update"), .familyClose(target: "shotbox", slot: "home")] {
            XCTAssertEqual(Set(e.properties.keys), TelemetryEvent.allowedKeys[e.name])
        }
    }
}
