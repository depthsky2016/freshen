import XCTest
import HelperShared

/// 免密小助手的放行规则：只挪 .app，只在「应用程序」和用户自己的地方之间挪。
final class HelperPolicyTests: XCTestCase {
    let home = "/Homes/u"
    func policy() -> HelperPolicy {
        HelperPolicy(home: home, uid: 501, applicationsRoots: ["/Applications"], ownerOf: { $0.hasPrefix("/Homes/u") || $0.hasPrefix("/private/var/folders/") ? 501 : 0 })
    }
    let none: (String) -> Bool = { _ in false }

    func testReplaceFlowAllowed() {
        let p = policy()
        let backup = "/Homes/u/Library/Application Support/Upkeep/Backups/X 1.0.app"
        XCTAssertNil(p.check(.move("/Applications/X.app", backup), exists: none))
        XCTAssertNil(p.check(.move("/private/var/folders/ab/cd/T/stage/X.app", "/Applications/X.app"), exists: none))
        XCTAssertNil(p.check(.chown(backup), exists: none))
        XCTAssertNil(p.check(.touch(backup), exists: none))
        XCTAssertNil(p.check(.chown("/Applications/X.app"), exists: none))
        XCTAssertNil(p.check(.move("/Applications/Utilities/Y.app", backup), exists: none))
    }

    func testRejects() {
        let p = policy()
        XCTAssertNotNil(p.check(.move("/Applications/X.app", "/Applications/Y.app"), exists: none), "应用程序内部搬")
        XCTAssertNotNil(p.check(.move("/etc/passwd", "/Homes/u/p"), exists: none), "不是 .app")
        XCTAssertNotNil(p.check(.move("/System/Applications/Mail.app", "/Homes/u/Mail.app"), exists: none), "系统位置")
        XCTAssertNotNil(p.check(.move("/Applications/../etc/X.app", "/Homes/u/X.app"), exists: none), "含 ..")
        XCTAssertNotNil(p.check(.move("/Homes/other/X.app", "/Applications/X.app"), exists: none), "别的用户")
        XCTAssertNotNil(p.check(.move("/Homes/u/X.app", "/Applications/X.app"), exists: { _ in true }), "目标已存在")
        XCTAssertNotNil(p.check(.chown("/Library/LaunchDaemons/evil.app"), exists: none), "chown 范围")
        XCTAssertNotNil(p.check(.move("relative/X.app", "/Applications/X.app"), exists: none), "相对路径")
    }

    func testWireRoundTripAndShell() {
        for op in [PrivOp.move("/a/X.app", "/b/X.app"), .chown("/a/X.app"), .touch("/a/X.app")] {
            XCTAssertEqual(PrivOp(wire: op.wire), op)
        }
        XCTAssertNil(PrivOp(wire: ["rm", "-rf", "/"]))
        XCTAssertEqual(PrivOp.move("/a/it's.app", "/b/x.app").shell(user: "u"), "/bin/mv '/a/it'\\''s.app' '/b/x.app'")
    }
}
