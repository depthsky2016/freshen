import XCTest
@testable import UpkeepCore

final class NetReachTests: XCTestCase {
    func json(type: String?, risk: Int, on: [String] = [], attacks: Bool = false) -> Data {
        var x: [String: Any] = ["proxy": false, "vpn": false, "compromised": false, "scraper": false, "tor": false, "hosting": false, "anonymous": false, "risk": risk]
        on.forEach { x[$0] = true }
        let r: [String: Any] = ["network": ["provider": "Example Net", "type": type as Any? ?? NSNull()], "location": ["country_code": "US"], "detections": x, "attack_history": attacks ? ["login_attempt": 3] : NSNull()]
        return try! JSONSerialization.data(withJSONObject: ["status": "ok", "8.8.4.4": r, "query_time": 3])
    }
    func grade(_ d: Data) -> IPRecord.Grade? { try? IPRecord.parse(d, ip: "8.8.4.4").get().grade }

    func testGrades() {
        XCTAssertEqual(grade(json(type: "Residential", risk: 0)), .clean)
        XCTAssertEqual(grade(json(type: "Wireless", risk: 12)), .clean)
        XCTAssertEqual(grade(json(type: "Hosting", risk: 33, on: ["hosting"])), .known)
        XCTAssertEqual(grade(json(type: "Residential", risk: 20, on: ["vpn"])), .known)
        XCTAssertEqual(grade(json(type: "Residential", risk: 50)), .known)
        XCTAssertEqual(grade(json(type: "Residential", risk: 70)), .bad)
        XCTAssertEqual(grade(json(type: "Business", risk: 0, on: ["tor"])), .bad)
        XCTAssertEqual(grade(json(type: "Residential", risk: 0, attacks: true)), .bad)
        // 不知道是什么网，不说干净
        XCTAssertEqual(grade(json(type: nil, risk: 0)), .unknown)
    }
    func testRecordFields() throws {
        let r = try IPRecord.parse(json(type: "Hosting", risk: 50, on: ["vpn", "hosting"]), ip: "8.8.4.4").get()
        XCTAssertEqual(r.provider, "Example Net"); XCTAssertEqual(r.country, "US"); XCTAssertEqual(r.kind, .hosting); XCTAssertEqual(r.marks, [.vpn]); XCTAssertEqual(r.risk, 50)
    }
    func testFailures() {
        func f(_ s: String) -> IPRecord.Failure? { if case .failure(let e) = IPRecord.parse(Data(s.utf8), ip: "8.8.4.4") { return e }; return nil }
        XCTAssertEqual(f(#"{"status":"error","message":"No valid IP Addresses supplied."}"#), .inside)
        XCTAssertEqual(f(#"{"status":"denied","message":"1,000 Free queries exhausted. Please try the API again tomorrow or purchase a higher paid plan."}"#), .limit)
        XCTAssertEqual(f(#"{"status":"denied","message":"Your access to the API has been blocked due to an invalid API key."}"#), .badKey)
        XCTAssertEqual(f("<html>"), .offline)
    }
    func testUsable() {
        func ok(_ s: String) -> Bool { if case .success = IPRecord.usable(s) { return true }; return false }
        func why(_ s: String) -> IPRecord.Failure? { if case .failure(let e) = IPRecord.usable(s) { return e }; return nil }
        XCTAssertTrue(ok(" 8.8.8.8 ")); XCTAssertTrue(ok("2001:4860:4860::8888"))
        for s in ["192.168.1.1", "10.0.0.2", "172.20.1.1", "127.0.0.1", "169.254.3.4", "100.64.0.1", "fe80::1", "fd00::1"] { XCTAssertEqual(why(s), .inside, s) }
        for s in ["", "abc", "1.2.3", "8.8.8.8.8", "example.com", "8.8.8.8/24"] { XCTAssertEqual(why(s), .notIP, s) }
    }

    func testAIStates() {
        typealias F = AIReach.Facts
        XCTAssertEqual(AIReach.judge(.chatgpt, F(code: 200, country: "US")), .open)
        XCTAssertEqual(AIReach.judge(.claude, F(code: 200, country: "TW")), .open)
        for c in ["CN", "HK", "RU", "KP"] { XCTAssertEqual(AIReach.judge(.chatgpt, F(code: 200, country: c)), .region, c); XCTAssertEqual(AIReach.judge(.claude, F(code: 200, country: c)), .region, c) }
        XCTAssertEqual(AIReach.judge(.chatgpt, F(code: 200, country: "US", refused: true)), .region)
        // 没有公开名单的不下结论
        XCTAssertEqual(AIReach.judge(.grok, F(code: 200, country: "HK")), .reached)
        XCTAssertEqual(AIReach.judge(.gemini, F(code: 200)), .reached)
        XCTAssertEqual(AIReach.judge(.mistral, F(code: 403)), .reached)
        XCTAssertEqual(AIReach.judge(.chatgpt, F(code: 200)), .reached)
        XCTAssertEqual(AIReach.judge(.kimi, F()), .cut)
        XCTAssertEqual(AIReach.judge(.doubao, F(code: 503)), .cut)
        XCTAssertEqual(AIReach.judge(.gemini, F(code: 451)), .region)
    }
    func testAISplitAndStatus() {
        XCTAssertFalse(AIReach.split([.init(.chatgpt, .open, country: "US"), .init(.gemini, .reached), .init(.grok, .reached, country: "US")]))
        XCTAssertTrue(AIReach.split([.init(.chatgpt, .open, country: "US"), .init(.claude, .open, country: "JP")]))
        XCTAssertEqual(AIReach.trouble(Data(#"{"status":{"indicator":"minor"}}"#.utf8)), .some)
        XCTAssertEqual(AIReach.trouble(Data(#"{"status":{"indicator":"critical"}}"#.utf8)), .down)
        XCTAssertNil(AIReach.trouble(Data(#"{"status":{"indicator":"none"}}"#.utf8))); XCTAssertNil(AIReach.trouble(Data("x".utf8)))
        XCTAssertTrue(AIReach.Service.list(chinese: true).contains(.doubao)); XCTAssertFalse(AIReach.Service.list(chinese: false).contains(.doubao))
        for s in AIReach.Service.allCases { XCTAssertNotNil(URL(string: s.probe)); XCTAssertNotNil(URL(string: s.site)) }
    }

    func testSiteURL() {
        XCTAssertEqual(SiteCheck.url("example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(SiteCheck.url(" http://example.com/a?token=1#x ")?.absoluteString, "https://example.com/a")
        XCTAssertEqual(SiteCheck.url("https://me:pw@example.com/")?.absoluteString, "https://example.com/")
        for s in ["", "hello", "two words.com x", "ftp://example.com", "file:///etc/hosts", ".com"] { XCTAssertNil(SiteCheck.url(s), s) }
    }
    func testSiteJudge() {
        typealias F = SiteCheck.Facts
        XCTAssertEqual(SiteCheck.judge(F(code: 200, ms: 120)), .fine(ms: 120))
        XCTAssertEqual(SiteCheck.judge(F(code: 404)), .missing); XCTAssertEqual(SiteCheck.judge(F(code: 403)), .refused(403)); XCTAssertEqual(SiteCheck.judge(F(code: 502)), .broken(502))
        XCTAssertEqual(SiteCheck.judge(F(error: .cannotFindHost)), .noName); XCTAssertEqual(SiteCheck.judge(F(error: .serverCertificateHasBadDate)), .badCert)
        XCTAssertEqual(SiteCheck.judge(F(error: .timedOut)), .silent); XCTAssertEqual(SiteCheck.judge(F(error: .secureConnectionFailed)), .silent)
        // 别的网站也打不开时，先怪自己这边
        XCTAssertEqual(SiteCheck.judge(F(error: .cannotFindHost, online: false)), .mine)
        XCTAssertTrue(SiteCheck.Result.broken(502).theirs); XCTAssertFalse(SiteCheck.Result.silent.theirs)
    }

    func testTips() {
        typealias F = ToolTip.Facts
        XCTAssertEqual(ToolTip.pick(F(), gone: []), [])
        XCTAssertEqual(ToolTip.pick(F(tunnel: true), gone: []), [.ai, .exit])
        XCTAssertEqual(ToolTip.pick(F(weak: true, tunnel: true, drives: 1), gone: ["ai"]), [.signal, .exit])
        XCTAssertEqual(ToolTip.pick(F(open: 12, hour: 18), gone: []), [.wrap]); XCTAssertEqual(ToolTip.pick(F(open: 12, hour: 10), gone: []), [])
        XCTAssertEqual(ToolTip.pick(F(used: 2), gone: []), [.menubar]); XCTAssertEqual(ToolTip.pick(F(used: 1), gone: []), [])
    }

    func testPaceOrder() {
        let l = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(Checker.Pace.order(l, by: [:]) { $0 }, l)
        // 慢的早开始，和别的一个隔一个
        XCTAssertEqual(Checker.Pace.order(l, by: ["e": 7, "c": 3]) { $0 }, ["e", "a", "c", "b", "d"])
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("pace-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: f) }
        let p = Checker.Pace(file: f); p.note("x", 4.26); p.note("y", 0.3); p.save()
        XCTAssertEqual(Checker.Pace(file: f).last, ["x": 4.3])
        let q = Checker.Pace(file: f); q.note("x", 0.2); XCTAssertEqual(q.last, [:])
    }
}
