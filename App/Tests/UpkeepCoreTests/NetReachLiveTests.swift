import XCTest
@testable import UpkeepCore

/// 真连外面的一遍，平时跳过：UPKEEP_LIVE=1 swift test --filter NetReachLive。不打印 IP
final class NetReachLiveTests: XCTestCase {
    override func setUpWithError() throws { try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_LIVE"] == "1") }
    func testAI() async {
        let t = Date()
        await withTaskGroup(of: AIReach.Found.self) { g in
            for s in AIReach.Service.allCases { g.addTask { await AIReach.look(s) } }
            for await f in g { print("实测 \(f.service) \(f.state) \(f.country ?? "-") \(f.ms ?? 0)ms 状态页 \(f.trouble.map { "\($0)" } ?? "正常") 累计 \(String(format: "%.1f", Date().timeIntervalSince(t)))s") }
        }
    }
    func testIP() async throws {
        let mine = await NetInfo.outside(); XCTAssertNotNil(mine)
        for (n, ip) in [("自己", mine?.ip ?? ""), ("1.1.1.1", "1.1.1.1"), ("v6", "2001:4860:4860::8888")] {
            let r = await IPRecord.look(ip)
            if case .success(let v) = r { print("实测 IP \(n) \(v.grade) \(v.kind.map { "\($0)" } ?? "-") \(v.marks) \(v.risk ?? -1)") } else { XCTFail("\(n) \(r)") }
        }
    }
    func testSites() async {
        for s in ["apple.com", "https://www.apple.com/this-page-is-not-there", "expired.badssl.com", "no-such-site-20270101.com", "https://httpbingo.org/status/503", "10.255.255.1"] { print("实测 网站 \(s) \(await SiteCheck.run(s))") }
    }
}
