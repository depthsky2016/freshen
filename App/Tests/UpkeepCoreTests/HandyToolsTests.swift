import XCTest
import CoreImage
@testable import UpkeepCore

final class HandyToolsTests: XCTestCase {
    static let out = """
    ,bytes_in,bytes_out,
    Old.1,999999999,5,
    ,bytes_in,bytes_out,
    App Helper.12,2000000,0,
    App.11,500000,500000,
    my.tool.13,250000,0,
    nsurlsessiond.14,1000000,0,
    quiet.15,100,0,
    gone,1,2,
    """
    func testOnlyTheLastSampleCounts() {
        let r = NetUse.rows(Self.out)
        XCTAssertEqual(r.map(\.name), ["App Helper", "App", "my.tool", "nsurlsessiond", "quiet"])
        XCTAssertTrue(NetUse.rows(",bytes_in,bytes_out,\nA.1,5,5,\n").isEmpty)
        XCTAssertTrue(NetUse.rows("").isEmpty)
    }
    func testHelpersCountForTheirApp() {
        let p: [Int32: String] = [12: "/Applications/App.app/Contents/Frameworks/App Helper.app/Contents/MacOS/App Helper", 11: "/Applications/App.app/Contents/MacOS/App", 13: "/opt/homebrew/bin/my.tool", 14: "/usr/libexec/nsurlsessiond"]
        let l = NetUse.gather(NetUse.rows(Self.out), seconds: 2) { p[$0] }
        XCTAssertEqual(l.map(\.id), ["/Applications/App.app", NetUse.systemID, "my.tool"])
        XCTAssertEqual(l[0].down, 10, accuracy: 0.001); XCTAssertEqual(l[0].up, 2, accuracy: 0.001)
        XCTAssertTrue(l[0].app); XCTAssertTrue(l[1].system); XCTAssertFalse(l[2].app)
        XCTAssertTrue(NetUse.owner("/System/Library/CoreServices/X.app/Contents/MacOS/X", name: "X").system)
        XCTAssertEqual(NetUse.owner("/System/Applications/TV.app/Contents/MacOS/TV", name: "TV").id, "/System/Applications/TV.app")
    }
    /// 画出来的真的扫得出原文
    func testQRCodeReadsBack() throws {
        let s = "https://freshen.gatheon.com/?q=常新"
        let i = try XCTUnwrap(QRCode.make("  \(s)\n"))
        let d = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil)
        let big = CIImage(cgImage: i).transformed(by: .init(translationX: 40, y: 40)).composited(over: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: i.width + 80, height: i.height + 80)))
        XCTAssertEqual((d?.features(in: big).first as? CIQRCodeFeature)?.messageString, s)
        XCTAssertNil(QRCode.make(" \n")); XCTAssertNil(QRCode.make(String(repeating: "a", count: QRCode.limit + 1)))
    }
    func testDeskKeyFollowsStageManager() {
        XCTAssertEqual(DeskIcons.key(stage: false), "StandardHideDesktopIcons"); XCTAssertEqual(DeskIcons.key(stage: true), "HideDesktop")
    }
    func testScreenOffHoldsAndLetsGo() {
        let s = ScreenOff()
        XCTAssertTrue(s.hold()); XCTAssertTrue(s.holding); s.release(); XCTAssertFalse(s.holding)
    }
    /// 真机上读一遍，平时跳过。声音只设回它自己，不换地方；桌面开关只读
    func testLive() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_TOOLS_LIVE"] == "1")
        let l = try XCTUnwrap(NetUse.look()); print("LIVE 用网", l.prefix(4).map { (($0.id as NSString).lastPathComponent, $0.down, $0.up) })
        let c = try XCTUnwrap(SoundOut.current); print("LIVE 声音", SoundOut.list().map(\.name))
        XCTAssertTrue(SoundOut.list().contains { $0.id == c }); XCTAssertTrue(SoundOut.use(c)); XCTAssertEqual(SoundOut.current, c)
        print("LIVE 桌面图标藏着", DeskIcons.hidden)
    }

    func testDeskSwitchHidesWhenFinderDrawsNoDesktop() {
        XCTAssertTrue(DeskIcons.works(createDesktop: nil))
        XCTAssertTrue(DeskIcons.works(createDesktop: NSNumber(value: true)))
        XCTAssertFalse(DeskIcons.works(createDesktop: NSNumber(value: false)))
        XCTAssertFalse(DeskIcons.works(createDesktop: "false"))
        XCTAssertFalse(DeskIcons.works(createDesktop: "0"))
        XCTAssertTrue(DeskIcons.works(createDesktop: "1"))
    }
}
