import XCTest
@testable import UpkeepCore

final class TypingTests: XCTestCase {
    func testTarget() throws {
        var r = TypingRules(); r.main = "pinyin"; r.apps = ["com.apple.Terminal": "abc", "com.game": ""]
        XCTAssertNil(r.target("com.apple.mail"), "没开就不动")
        r.on = true
        XCTAssertEqual(r.target("com.apple.mail"), "pinyin"); XCTAssertEqual(r.target("com.apple.Terminal"), "abc"); XCTAssertNil(r.target("com.game")); XCTAssertEqual(r.target(nil), "pinyin")
        XCTAssertEqual(try JSONDecoder().decode(TypingRules.self, from: JSONEncoder().encode(r)), r)
    }
    @MainActor func testList() { let l = InputSources.list(); XCTAssertFalse(l.isEmpty); XCTAssertEqual(Set(l.map(\.id)).count, l.count); XCTAssertNotNil(InputSources.current) }
    /// 请前面那个 App 换成它现在就在用的那个：走一遍真路，又不改变任何东西。平时跳过
    @MainActor func testAskSame() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_LIVE"] == "1")
        for s in InputSources.list() { print("实测 输入法 \(s.id) \(s.name) \(s.method)") }
        let now = try XCTUnwrap(InputSources.current), pid = try XCTUnwrap(NSWorkspace.shared.frontmostApplication?.processIdentifier)
        let ok = await withCheckedContinuation { c in InputSources.select(now, in: pid) { c.resume(returning: $0) } }
        print("实测 请它换 \(ok) 现在 \(now) → \(InputSources.current ?? "-")"); XCTAssertTrue(ok); XCTAssertEqual(InputSources.current, now)
    }
}
