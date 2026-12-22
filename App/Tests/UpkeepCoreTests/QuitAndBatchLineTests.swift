import XCTest
@testable import UpkeepCore

/// 0.8.18：退出不弹确认框，只等「正在换 App」那一小段；菜单栏写清正在装谁。
final class QuitAndBatchLineTests: XCTestCase {
    func testNoSwapMeansQuitNow() {
        let i = Installer.shared
        XCTAssertFalse(i.isSwapping)
        let t = Date()
        XCTAssertTrue(i.waitForSwaps(timeout: 5))
        XCTAssertLessThan(Date().timeIntervalSince(t), 0.2)
    }

    func testQuitWaitsUntilSwapFinishes() {
        let i = Installer.shared
        let started = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            i.swapping { started.signal(); Thread.sleep(forTimeInterval: 0.4) }
        }
        started.wait()
        XCTAssertTrue(i.isSwapping)
        let t = Date()
        XCTAssertTrue(i.waitForSwaps(timeout: 5))
        let waited = Date().timeIntervalSince(t)
        XCTAssertGreaterThan(waited, 0.25)
        XCTAssertLessThan(waited, 2)
        XCTAssertFalse(i.isSwapping)
    }

    func testQuitGivesUpAfterTimeout() {
        let i = Installer.shared
        let started = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            i.swapping { started.signal(); Thread.sleep(forTimeInterval: 0.6) }
            finished.signal()
        }
        started.wait()
        let t = Date()
        XCTAssertFalse(i.waitForSwaps(timeout: 0.1))
        XCTAssertLessThan(Date().timeIntervalSince(t), 0.4)
        finished.wait()
    }

    func testSwapCountComesBackAfterThrow() {
        struct Boom: Error {}
        let i = Installer.shared
        XCTAssertThrowsError(try i.swapping { throw Boom() })
        XCTAssertFalse(i.isSwapping)
    }

    func testBatchLine() {
        XCTAssertNil(BatchLine.text([]))
        let zh = L10n.lang == .zhHans
        let one = BatchLine.text([.init(name: "Gemini", stage: .downloading, fraction: 0.789)])!
        XCTAssertTrue(one.hasPrefix("Gemini · "))
        XCTAssertTrue(one.hasSuffix("78%"), one)
        if zh { XCTAssertEqual(one, "Gemini · 下载中 78%") }
        // 几个一起装：写下载里进度最慢的那个
        let many = BatchLine.text([
            .init(name: "Raycast", stage: .installing, fraction: 1),
            .init(name: "Warp", stage: .downloading, fraction: 0.6),
            .init(name: "Gemini", stage: .downloading, fraction: 0.12),
        ])!
        XCTAssertTrue(many.hasPrefix("Gemini"), many)
        XCTAssertTrue(many.contains("12%"), many)
        if zh { XCTAssertEqual(many, "Gemini 等 3 个 · 下载中 12%") }
        // 进度越界不出怪数
        XCTAssertTrue(BatchLine.text([.init(name: "A", stage: .downloading, fraction: 1.7)])!.hasSuffix("100%"))
        XCTAssertTrue(BatchLine.text([.init(name: "A", stage: .downloading, fraction: -1)])!.hasSuffix(" 0%"))
        // 不在下载的不带百分比
        XCTAssertFalse(BatchLine.text([.init(name: "A", stage: .verifying, fraction: 0.5)])!.contains("%"))
    }
}
