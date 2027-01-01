import XCTest
import AppKit
import ImageIO
import UniformTypeIdentifiers
@testable import UpkeepCore

final class HandyMoreTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("more-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testTranslateGoesHomeOrOut() {
        XCTAssertEqual(TranslateWay.target(from: "en", home: "zh-Hans", other: "ja"), "zh-Hans")
        XCTAssertEqual(TranslateWay.target(from: "zh-Hant", home: "zh-Hans", other: "ja"), "ja")
        XCTAssertEqual(TranslateWay.target(from: "en", home: "en", other: "en"), "zh-Hans")
        XCTAssertEqual(TranslateWay.target(from: "zh-Hans", home: "zh-Hans", other: "zh-Hant"), "en")
        XCTAssertEqual(TranslateWay.target(from: nil, home: "de", other: "fr"), "de")
        XCTAssertEqual(TranslateWay.detect("会议改到下午三点"), "zh-Hans")
        XCTAssertEqual(TranslateWay.detect("明日の会議は何時からですか"), "ja")
        XCTAssertEqual(TranslateWay.detect("Could we move the meeting to three?"), "en")
    }
    func testCountdown() {
        let n = Date()
        XCTAssertEqual(Countdown.left(n.addingTimeInterval(299.2), now: n), 300)
        XCTAssertEqual(Countdown.left(n.addingTimeInterval(-5), now: n), 0)
        XCTAssertEqual(Countdown.text(65), "1:05"); XCTAssertEqual(Countdown.text(3725), "1:02:05")
    }
    func testPasswords() {
        var seen = Set<String>()
        for _ in 0..<300 {
            let p = Passwords.make(length: 16, marks: true); seen.insert(p)
            XCTAssertEqual(p.count, 16)
            for s in [Passwords.lower, Passwords.upper, Passwords.digits, Passwords.marks] { XCTAssertTrue(p.contains { s.contains($0) }) }
            XCTAssertFalse(p.contains { "0O1lIo".contains($0) })
        }
        XCTAssertEqual(seen.count, 300)
        XCTAssertFalse(Passwords.make(length: 30, marks: false).contains { Passwords.marks.contains($0) })
        XCTAssertEqual(Passwords.make(length: 2, marks: true).count, 8)
    }

    private func picture(_ name: String, _ type: UTType, w: Int = 900, h: Int = 600, clear: Bool = false, gps: Bool = false, words: String? = nil) throws -> URL {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if !clear { c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        if let words {
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            (words as NSString).draw(at: NSPoint(x: 80, y: h / 2), withAttributes: [.font: NSFont.systemFont(ofSize: 72), .foregroundColor: NSColor.black])
            NSGraphicsContext.restoreGraphicsState()
        } else {
            // 照片那样每个点都不一样
            let b = c.data!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<(clear ? h / 2 : h) { for x in 0..<w { let o = y * c.bytesPerRow + x * 4, n = Int.random(in: 0..<24); b[o] = UInt8(x * 200 / w + n); b[o + 1] = UInt8(y * 200 / h + n); b[o + 2] = UInt8(120 + n); b[o + 3] = 255 } }
        }
        let u = dir.appendingPathComponent(name), d = CGImageDestinationCreateWithURL(u as CFURL, type.identifier as CFString, 1, nil)!
        var p: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 1.0]
        if gps { p[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 31.2, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 121.4, kCGImagePropertyGPSLongitudeRef: "E"] }
        CGImageDestinationAddImage(d, c.makeImage()!, p as CFDictionary); XCTAssertTrue(CGImageDestinationFinalize(d))
        return u
    }
    private func info(_ u: URL) -> [CFString: Any] { CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(u as CFURL, nil)!, 0, nil) as! [CFString: Any] }

    func testShrinkKeepsOriginalAndDropsPlace() throws {
        let u = try picture("海边.jpg", .jpeg, gps: true), was = try Data(contentsOf: u)
        XCTAssertNotNil(info(u)[kCGImagePropertyGPSDictionary])
        let m = try Pictures.shrink(u, format: .auto, side: 800, spare: nil)
        XCTAssertEqual(m.out.lastPathComponent, "海边-small.jpg"); XCTAssertLessThan(m.after, m.before)
        XCTAssertEqual(info(m.out)[kCGImagePropertyPixelWidth] as? Int, 800); XCTAssertNil(info(m.out)[kCGImagePropertyGPSDictionary])
        XCTAssertEqual(try Data(contentsOf: u), was)
        XCTAssertEqual(try Pictures.shrink(u, format: .auto, side: 800, spare: nil).out.lastPathComponent, "海边-small-2.jpg")
    }
    func testFormatFollowsTransparency() throws {
        let solid = try picture("a.png", .png), clear = try picture("b.png", .png, clear: true)
        XCTAssertEqual(try Pictures.shrink(solid, format: .auto, side: 0, spare: nil).out.pathExtension, "jpg")
        XCTAssertEqual(try Pictures.shrink(clear, format: .auto, side: 300, spare: nil).out.pathExtension, "png")
        XCTAssertEqual(try Pictures.shrink(clear, format: .heic, side: 0, spare: nil).out.pathExtension, "heic")
    }
    func testNoGainAndBadFilesLeaveNothing() throws {
        let u = try picture("s.jpg", .jpeg, w: 300, h: 200), small = try Pictures.shrink(u, format: .auto, side: 0, spare: nil).out
        let n = try FileManager.default.contentsOfDirectory(atPath: dir.path).count
        XCTAssertThrowsError(try Pictures.shrink(small, format: .auto, side: 0, spare: nil)) { XCTAssertEqual($0 as? Pictures.Trouble, .noGain) }
        let bad = dir.appendingPathComponent("x.jpg"); try Data("hi".utf8).write(to: bad)
        XCTAssertThrowsError(try Pictures.shrink(bad, format: .jpeg, side: 0, spare: nil)) { XCTAssertEqual($0 as? Pictures.Trouble, .unreadable) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, n + 1)
    }
    func testLockedFolderGoesToSpare() throws {
        let u = try picture("c.png", .png), spare = dir.appendingPathComponent("spare"), locked = dir.appendingPathComponent("locked")
        for d in [spare, locked] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        let v = locked.appendingPathComponent("c.png"); try FileManager.default.moveItem(at: u, to: v)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        XCTAssertEqual(try Pictures.shrink(v, format: .jpeg, side: 0, spare: spare).out.deletingLastPathComponent().lastPathComponent, "spare")
        XCTAssertThrowsError(try Pictures.shrink(v, format: .jpeg, side: 0, spare: nil)) { XCTAssertEqual($0 as? Pictures.Trouble, .noWrite) }
    }
    func testReadsWords() throws {
        let t = try Pictures.text(try picture("w.png", .png, w: 1600, h: 1000, words: "周三下午三点开会 Room 302"), languages: ["zh-Hans", "en-US"])
        XCTAssertTrue(t.contains("开会") && t.contains("302"), t)
        XCTAssertEqual(try Pictures.text(try picture("e.png", .png, w: 200, h: 200, words: " "), languages: ["en-US"]), "")
    }
    func testPopularSkipsWhatIsCovered() {
        XCTAssertEqual(Popular.missing(installed: []).count, Popular.needs.count)
        let l = Popular.missing(installed: ["com.raycast.macos", "com.bjango.istatmenus7", "com.jordanbaird.ice"]).map(\.id)
        XCTAssertFalse(l.contains("maccy") || l.contains("rectangle") || l.contains("stats") || l.contains("thaw")); XCTAssertTrue(l.contains("localsend"))
        XCTAssertEqual(Popular.count(166472).zh, "17 万"); XCTAssertEqual(Popular.count(33125).en, "33K")
    }
    /// 列出来的每一款软件库里都得有，点了才装得上
    func testPopularIsInTheLibrary() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let j = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Resources/Picks/library.json"))) as! [String: Any]
        let ids = Set((j["apps"] as! [[String: Any]]).compactMap { $0["id"] as? String })
        XCTAssertEqual(Popular.needs.map(\.id).filter { !ids.contains($0) }, [])
    }

    func testStoreLinkRegion() {
        let u = URL(string: "https://apps.apple.com/app/id6824264781?pt=1&ct=upkeep-app&mt=8")!
        XCTAssertEqual(StoreLink.inRegion(u, "CN").absoluteString, "https://apps.apple.com/cn/app/id6824264781?pt=1&ct=upkeep-app&mt=8")
        XCTAssertEqual(StoreLink.inRegion(u, nil).path, "/us/app/id6824264781")
        XCTAssertEqual(StoreLink.inRegion(u, "419").path, "/us/app/id6824264781")   // 「拉丁美洲」这类数字地区
        let site = URL(string: "https://voiceinput.app/zh/")!
        XCTAssertEqual(StoreLink.inRegion(site, "CN"), site)
    }

    /// 切回常新时后台看一眼：本机跟上了才换成已是最新，没变化就什么都不动（不动才不会整窗重画）
    func testCaughtUpOnlyWhenChanged() {
        func app(_ v: String) -> InstalledApp { InstalledApp(path: "/Applications/A.app", name: "A", bundleID: "x.a", version: v, build: v, minimumSystem: nil, hints: .init()) }
        let i = UpdateInfo(source: .appStore, version: "2.0")
        let store = CheckResult(app: app("1.0"), status: .managedByAppStore(i)), site = CheckResult(app: app("1.0"), status: .manual(i))
        XCTAssertNil(store.caughtUp(app("1.0"))); XCTAssertNil(site.caughtUp(app("1.0")))
        XCTAssertEqual(store.caughtUp(app("2.0")), CheckResult(app: app("2.0"), status: .managedByAppStore(nil)))
        XCTAssertEqual(site.caughtUp(app("2.0")), CheckResult(app: app("2.0"), status: .upToDate(.appStore)))
        XCTAssertNil(CheckResult(app: app("1.0"), status: .upToDate(.appStore)).caughtUp(app("2.0")))
    }
}
