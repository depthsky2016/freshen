import XCTest
@testable import UpkeepCore

/// 第一次打开（第二十九轮）：等结果的那一截要短
final class FirstLookTests: XCTestCase {
    let a = URL(string: "https://a.example/x")!, b = URL(string: "https://b.example/x")!

    /// 第一处慢：到点就同时连第二处，不等第一处超时
    func testRaceUsesSecondWhenFirstIsSlow() async throws {
        let a = a, t = Date()
        let d = try await HTTP.race([a, b], headstart: 0.1) { u, _ in
            if u == a { try await Task.sleep(nanoseconds: 5_000_000_000); return Data("a".utf8) }
            return Data("b".utf8)
        }
        XCTAssertEqual(String(decoding: d, as: UTF8.self), "b")
        XCTAssertLessThan(Date().timeIntervalSince(t), 2)
    }

    /// 第一处快：用第一处，不去碰第二处
    func testRaceStaysWithFastFirst() async throws {
        let b = b, hit = Flag()
        let d = try await HTTP.race([a, b], headstart: 0.5) { u, _ in if u == b { hit.set() }; return Data("a".utf8) }
        XCTAssertEqual(String(decoding: d, as: UTF8.self), "a")
        XCTAssertFalse(hit.on)
    }

    /// 第一处给的不是目录（登录页之类）：不认，用第二处；都不行就报错
    func testRaceRejectsWrongContent() async throws {
        let a = a
        let d = try await HTTP.race([a, b], headstart: 0.05, ok: { $0.first == UInt8(ascii: "[") }) { u, _ in Data((u == a ? "<html>" : "[1]").utf8) }
        XCTAssertEqual(String(decoding: d, as: UTF8.self), "[1]")
        do { _ = try await HTTP.race([a, b], headstart: 0.05) { _, _ in throw URLError(.timedOut) }; XCTFail("应该报错") } catch {}
    }

    /// 第一处马上失败：不等 headstart，立刻换第二处
    func testRaceMovesOnAtOnceAfterFailure() async throws {
        let a = a, t = Date()
        let d = try await HTTP.race([a, b], headstart: 5) { u, _ in if u == a { throw URLError(.cannotConnectToHost) }; return Data("b".utf8) }
        XCTAssertEqual(String(decoding: d, as: UTF8.self), "b")
        XCTAssertLessThan(Date().timeIntervalSince(t), 2)
    }

    /// 查到九成再过 3 秒才先摆出来；全查完了就不用它
    func testEarlyResults() {
        let e = EarlyResults(), t = Date()
        func r(_ i: Int) -> CheckResult { CheckResult(app: InstalledApp(path: "/Applications/A\(i).app", name: "A\(i)", bundleID: "x.y.a\(i)", version: "1", build: "1", minimumSystem: nil, hints: .init()), status: .unknown) }
        for i in 1...8 { e.add(.init(done: i, total: 10, last: r(i)), now: t) }
        XCTAssertNil(e.ready(now: t.addingTimeInterval(60)), "才八成，再久也不提前")
        e.add(.init(done: 9, total: 10, last: r(9)), now: t.addingTimeInterval(5))
        XCTAssertNil(e.ready(now: t.addingTimeInterval(7)))
        XCTAssertEqual(e.ready(now: t.addingTimeInterval(8.1))?.count, 9)
        e.add(.init(done: 10, total: 10, last: r(10)), now: t.addingTimeInterval(8.2))
        XCTAssertNil(e.ready(now: t.addingTimeInterval(20)))
    }

    final class Flag: @unchecked Sendable { private let l = NSLock(); private var v = false; var on: Bool { l.withLock { v } }; func set() { l.withLock { v = true } } }
}
