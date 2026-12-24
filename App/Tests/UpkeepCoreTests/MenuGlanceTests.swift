import XCTest
import AppKit
@testable import UpkeepCore

final class MenuGlanceTests: XCTestCase {
    func testPhase() {
        XCTAssertEqual(MenuGlance.phase(installing: false, pending: 4, batch: 0, hasResult: false), .ready)
        XCTAssertEqual(MenuGlance.phase(installing: true, pending: 2, batch: 4, hasResult: false), .working)
        XCTAssertEqual(MenuGlance.phase(installing: false, pending: 0, batch: 4, hasResult: true), .finished)
        // 结果看过、面板收起后：没有能装的就是清爽的，还有就接着报
        XCTAssertEqual(MenuGlance.phase(installing: false, pending: 0, batch: 0, hasResult: true), .clean)
        XCTAssertEqual(MenuGlance.phase(installing: false, pending: 1, batch: 0, hasResult: true), .ready)
    }

    func testIconOnlyLooksBusyWhileInstalling() {
        func icon(_ p: MenuGlance.Phase, _ n: Int, _ d: Int = 0, _ t: Int = 0, modern: Bool = true) -> MenuGlance.Icon {
            MenuGlance.icon(phase: p, pending: n, done: d, total: t, modern: modern)
        }
        XCTAssertEqual(icon(.working, 2, 2, 4), .init(symbol: "arrow.down.app", text: "2/4"))
        XCTAssertEqual(icon(.working, 1).text, nil)            // 只剩常新自己在换：不写 0/0
        XCTAssertEqual(icon(.ready, 4), .init(symbol: "app.badge", text: "4"))
        XCTAssertEqual(icon(.finished, 0), .init(symbol: "checkmark.app", text: nil))
        XCTAssertEqual(icon(.clean, 0, modern: false).symbol, "checkmark.square")
        for i in [icon(.ready, 4), icon(.working, 0, 1, 2), icon(.clean, 0, modern: false)] {
            XCTAssertNotNil(NSImage(systemSymbolName: i.symbol, accessibilityDescription: nil))
            XCTAssertFalse(i.symbol.contains("circlepath"))
        }
    }
}
