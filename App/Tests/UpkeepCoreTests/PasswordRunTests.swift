import XCTest
import HelperShared
@testable import UpkeepCore

final class PasswordRunTests: XCTestCase {
    func testScriptEscapesQuotesAndBackslashes() {
        let s = PasswordRun.script([.move(#"/Applications/A "b".app"#, #"/tmp/c\d.app"#)], user: "u")
        XCTAssertEqual(s, #"do shell script "/bin/mv '/Applications/A \"b\".app' '/tmp/c\\d.app'" with administrator privileges"#)
    }

    func testDecodeRejectsUnknownOps() {
        let ok = try! JSONEncoder().encode([PrivOp.touch("/Applications/A.app").wire])
        XCTAssertEqual(PasswordRun.decode(ok), [.touch("/Applications/A.app")])
        XCTAssertNil(PasswordRun.decode(Data(#"[["sh","rm -rf /"]]"#.utf8)))
        XCTAssertNil(PasswordRun.decode(Data("[]".utf8)))
    }

    /// 子进程等用户输密码的这段时间（这里用睡 2 秒的脚本顶替），主线程要照常接活
    func testWaitingForChildKeepsMainThreadFree() throws {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("slow-\(UUID().uuidString).sh")
        try "#!/bin/sh\ncat >/dev/null\nsleep 2\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        defer { try? FileManager.default.removeItem(at: script) }
        let done = expectation(description: "child")
        var worst = 0.0, last = Date()
        let beat = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            worst = max(worst, Date().timeIntervalSince(last)); last = Date()
        }
        DispatchQueue.global().async {
            XCTAssertTrue(PasswordRun.viaChild([.touch("/nowhere.app")], executable: script))
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        beat.invalidate()
        print("PASSWORDRUN worst main-thread gap \(Int(worst * 1000)) ms")
        XCTAssertLessThan(worst, 0.5)
    }

    func testFailedChildReportsFalse() {
        XCTAssertFalse(PasswordRun.viaChild([.touch("/nowhere.app")], executable: URL(fileURLWithPath: "/usr/bin/false")))
    }

    /// 子进程抢在写之前退出：内容比管道缓冲（64 KB）大，写到一半对面已经没了，不能把常新一起带走
    func testChildGoneBeforeWriteDoesNotKillUs() {
        let ops = (0..<4000).map { PrivOp.touch("/nowhere/\($0)/some-long-name.app") }
        for _ in 0..<20 { XCTAssertFalse(PasswordRun.viaChild(ops, executable: URL(fileURLWithPath: "/usr/bin/false"))) }
    }
}
