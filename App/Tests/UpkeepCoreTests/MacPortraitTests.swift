import XCTest
import AppKit
import UniformTypeIdentifiers
@testable import UpkeepCore

final class MacPortraitTests: XCTestCase {
    func icon(_ model: String) -> CGImage? {
        guard let t = UTType(tag: model, tagClass: UTTagClass(rawValue: "com.apple.device-model-code"), conformingTo: nil), !t.identifier.hasPrefix("dyn.") else { return nil }
        var r = CGRect(x: 0, y: 0, width: 1024, height: 1024)
        return NSWorkspace.shared.icon(for: t).cgImage(forProposedRect: &r, context: nil, hints: nil)
    }

    /// 画一台假电脑：黑框、蓝屏幕、上沿一块刘海
    func fake(_ screen: CGColor) -> CGImage {
        let c = MacPortrait.context(512)!
        c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 90, y: 180, width: 332, height: 220))
        c.setFillColor(CGColor(red: 0.7, green: 0.7, blue: 0.7, alpha: 1)); c.fill(CGRect(x: 40, y: 160, width: 432, height: 20))
        c.setFillColor(screen); c.fill(CGRect(x: 100, y: 190, width: 312, height: 200))
        c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 236, y: 382, width: 40, height: 8))
        return c.makeImage()!
    }
    let blue = CGColor(srgbRed: 0.25, green: 0.55, blue: 0.85, alpha: 1), red = CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)

    func testFindsScreenAndPaintsWallpaperOnlyThere() throws {
        let s = try XCTUnwrap(MacPortrait.screen(of: fake(blue), side: 512))
        XCTAssertEqual(s.rect.minX, 99, accuracy: 1); XCTAssertEqual(s.rect.width, 314, accuracy: 2)
        XCTAssertEqual(s.rect.minY, 121, accuracy: 1); XCTAssertEqual(s.rect.height, 202, accuracy: 2)
        let w = MacPortrait.context(64)!; w.setFillColor(red); w.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let out = try XCTUnwrap(MacPortrait.compose(device: fake(blue), screen: s, wallpaper: w.makeImage()!, side: 512))
        XCTAssertEqual(out.width, 432)   // 四周裁掉了
        let c = MacPortrait.context(512)!; c.draw(out, in: CGRect(x: 0, y: 512 - out.height, width: out.width, height: out.height))
        let p = c.data!.bindMemory(to: UInt8.self, capacity: 512 * 512 * 4)
        func px(_ x: Int, _ y: Int) -> [UInt8] { let i = (y * 512 + x) * 4; return [p[i], p[i + 1], p[i + 2]] }
        XCTAssertGreaterThan(px(216, 100)[0], 200, "屏幕中间是壁纸")
        XCTAssertLessThan(px(216, 13)[0], 40, "刘海还是黑的")
        XCTAssertLessThan(px(54, 100)[0], 40, "边框没被盖住")
    }

    func testLightScreenOnlyWhenAsked() {
        let gray = fake(CGColor(srgbRed: 0.9, green: 0.9, blue: 0.92, alpha: 1))
        XCTAssertNil(MacPortrait.screen(of: gray))
        XCTAssertNotNil(MacPortrait.screen(of: gray, light: true))
    }

    func testRealModels() throws {
        for m in ["Mac15,3", "Mac16,1", "Mac16,5", "MacBookPro18,1", "MacBookPro16,1", "MacBookPro17,1", "MacBookAir10,1", "Mac14,2", "Mac16,12", "Mac16,13", "iMac19,1", "iMac21,1", "Mac16,3"] {
            guard let i = icon(m) else { continue }
            XCTAssertNotNil(MacPortrait.screen(of: i, light: m.hasPrefix("iMac") || m == "Mac16,3"), m)
        }
        for m in ["Macmini9,1", "Mac16,10", "Mac13,1", "Mac14,8"] { if let i = icon(m) { XCTAssertNil(MacPortrait.screen(of: i), "\(m) 没有屏幕") } }
    }

    func testWallpaperThatWouldPromptIsSkipped() {
        XCTAssertFalse(MacPortrait.canRead("/Volumes/U/x.png", home: "/home/a", fullDisk: true))
        let h = "/home/a"
        for p in ["/System/Library/Desktop Pictures/x.heic", "/Library/x.jpg", "/home/Shared/x.jpg", "/home/a/Pictures/壁纸/x.png", "/home/a/Library/Application Support/com.apple.wallpaper/x.heic"] { XCTAssertTrue(MacPortrait.canRead(p, home: h, fullDisk: false), p) }
        for p in ["/home/a/Downloads/x.png", "/home/a/Desktop/x.png", "/home/a/Documents/x.png", "/home/a/Library/Containers/b/x.png", "/home/a/Library/Mobile Documents/x.png", "/home/a/Pictures/a.photoslibrary/x.png", "/home/a/Pictures/../Desktop/x.png"] {
            XCTAssertFalse(MacPortrait.canRead(p, home: h, fullDisk: false), p); XCTAssertTrue(MacPortrait.canRead(p, home: h, fullDisk: true), p)
        }
    }
}
