import XCTest
import AVFoundation
import PDFKit
@testable import UpkeepCore

final class DeskToolsTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    func u(_ k: Units.Kind, _ i: String) -> Units.Unit { Units.units(k).first { $0.id == i }! }

    func testUnits() {
        XCTAssertEqual(Units.turn(1, u(.length, "in"), u(.length, "cm")), 2.54, accuracy: 1e-9)
        XCTAssertEqual(Units.turn(100, u(.temperature, "C"), u(.temperature, "F")), 212, accuracy: 1e-9)
        XCTAssertEqual(Units.turn(0, u(.temperature, "K"), u(.temperature, "C")), -273.15, accuracy: 1e-9)
        XCTAssertEqual(Units.turn(2, u(.mass, "jin"), u(.mass, "kg")), 1, accuracy: 1e-9)
        XCTAssertEqual(Units.turn(1, u(.area, "mu"), u(.area, "m2")), 666.6667, accuracy: 1e-3)
        XCTAssertEqual(Units.turn(100, u(.data, "Mbit"), u(.data, "MB")), 12.5, accuracy: 1e-9)
        for (s, v) in [("1,234", 1234.0), ("1,234.5", 1234.5), ("12,5", 12.5), ("1.234,5", 1234.5), ("3。5", 3.5), ("-4", -4)] { XCTAssertEqual(Units.number(s), v, s) }
        XCTAssertNil(Units.number("")); XCTAssertNil(Units.number("abc"))
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(Units.text(1234.567, locale: en), "1,234.57"); XCTAssertEqual(Units.text(0.00012345, locale: en), "0.0001234"); XCTAssertEqual(Units.text(2.54, locale: en), "2.54")
    }
    func testRates() throws {
        let r = try JSONDecoder().decode(Rates.self, from: Data(#"{"amount":1.0,"base":"EUR","date":"2026-12-31","rates":{"USD":1.06,"CNY":7.06}}"#.utf8))
        XCTAssertEqual(r.turn(100, "USD", "CNY")!, 666.0377, accuracy: 1e-3); XCTAssertEqual(r.turn(1, "EUR", "USD"), 1.06); XCTAssertNil(r.turn(1, "USD", "XXX")); XCTAssertTrue(r.codes.contains("EUR"))
    }
    func testZones() {
        let sh = TimeZone(identifier: "Asia/Shanghai")!, ny = TimeZone(identifier: "America/New_York")!, d = ISO8601DateFormatter().date(from: "2027-01-01T01:00:00Z")!
        XCTAssertEqual(Zones.shift(d, ny, from: sh), -1); XCTAssertEqual(Zones.shift(d, sh, from: ny), 1); XCTAssertEqual(Zones.shift(d, sh, from: sh), 0)
        XCTAssertTrue(Zones.awake(d, sh)); XCTAssertFalse(Zones.awake(d.addingTimeInterval(-6 * 3600), sh))
        XCTAssertFalse(Zones.first(sh).contains("Asia/Shanghai")); XCTAssertEqual(Zones.first(sh).count, 3)
        for z in Zones.all { XCTAssertNotNil(TimeZone(identifier: z), z); XCTAssertFalse(Zones.city(z, locale: Locale(identifier: "zh_CN")).isEmpty) }
        XCTAssertEqual(Zones.city("America/New_York", locale: Locale(identifier: "zh_CN")), "纽约"); XCTAssertEqual(Zones.city("Asia/Tokyo", locale: Locale(identifier: "de")), "Tokio")
    }
    func testDays() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!
        func d(_ y: Int, _ m: Int, _ x: Int) -> Date { c.date(from: DateComponents(year: y, month: m, day: x, hour: 15))! }
        XCTAssertEqual(DayMath.gap(d(2027, 1, 1), d(2027, 1, 8), c), .init(days: 7, work: 5))
        XCTAssertEqual(DayMath.gap(d(2027, 1, 1), d(2027, 1, 4), c), .init(days: 3, work: 1))
        XCTAssertEqual(DayMath.gap(d(2027, 1, 4), d(2027, 1, 1), c).days, -3)
        XCTAssertEqual(DayMath.gap(d(2027, 3, 1), d(2027, 4, 1), c).days, 31, "跨夏令时")
        XCTAssertEqual(DayMath.gap(d(2027, 1, 1), d(2027, 1, 1), c), .init(days: 0, work: 0))
        XCTAssertEqual(c.component(.day, from: DayMath.after(d(2027, 1, 31), 30, c)), 2)
    }
    func testTidy() {
        XCTAssertEqual(Tidy.join("这是从 PDF\n拷出来的\n一段字。\n\n第二段\n接着写"), "这是从 PDF拷出来的一段字。\n\n第二段接着写")
        XCTAssertEqual(Tidy.join("The quick brown\nfox jum-\nped over"), "The quick brown fox jumped over")
        XCTAssertEqual(Tidy.join("清单\n1. 买菜\n2. 取快递\n- 别忘了"), "清单\n1. 买菜\n2. 取快递\n- 别忘了")
        XCTAssertEqual(Tidy.run(.blank, "a\n\n  b  \n\n\nc"), "a\nb\nc")
        XCTAssertEqual(Tidy.run(.trad, "简体"), "簡體"); XCTAssertEqual(Tidy.run(.simple, "簡體"), "简体")
        XCTAssertEqual(Tidy.run(.json, #"{"b":1.10,"a":["x, y",{}],"c":"\"{"}"#), "{\n  \"b\": 1.10,\n  \"a\": [\n    \"x, y\",\n    {}\n  ],\n  \"c\": \"\\\"{\"\n}")
        XCTAssertTrue(Tidy.isJSON("[1]")); XCTAssertFalse(Tidy.isJSON("[1")); XCTAssertFalse(Tidy.isJSON("hi"))
        XCTAssertEqual(Tidy.count("你好 world, don’t").words, 4); XCTAssertEqual(Tidy.count("a b\n").chars, 2)
    }
    func testWiFiAndHolders() {
        XCTAssertEqual(WiFiCode.text(name: "My;Home", password: #"a\b:c"#), #"WIFI:T:WPA;S:My\;Home;P:a\\b\:c;;"#)
        XCTAssertEqual(WiFiCode.text(name: "Cafe", password: ""), "WIFI:T:nopass;S:Cafe;;"); XCTAssertEqual(WiFiCode.text(name: "", password: "x"), "")
        let h = FileJob.holders("p12\ncPreview\nf3\np99\ncGoogle Chrome\nf1\nf2\n")
        XCTAssertEqual(h.map(\.pid), [12, 99]); XCTAssertEqual(h.map(\.name), ["Preview", "Google Chrome"])
    }
    func testOpensClean() {
        let l = ["/Applications/A.app", "/Volumes/X/A.app", "/Users/x/build/B.app", "/System/Applications/Preview.app", "/Applications/Old/A.app"].map { URL(fileURLWithPath: $0) }
        XCTAssertEqual(OpensWith.clean(l, now: l[3], id: { $0.lastPathComponent }), ["/System/Applications/Preview.app", "/Applications/A.app"])
    }
    func testActs() {
        func f(_ n: String...) -> [URL] { n.map { dir.appendingPathComponent($0) } }
        XCTAssertEqual(FileJob.acts(f("a.mov")), [.shrinkVideo, .sound, .zip, .holder]); XCTAssertEqual(FileJob.acts(f("a.pdf", "b.PDF")), [.join, .shrinkPDF, .pages, .zip])
        XCTAssertEqual(FileJob.acts(f("a.pdf", "b.jpg")), [.join, .zip]); XCTAssertEqual(FileJob.acts(f("a.docx")), [.zip, .holder]); XCTAssertEqual(FileJob.acts([]), [])
    }
    func picture(_ n: String, _ w: Int, _ h: Int) throws -> URL {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        // 带噪点，像照片一样压得动
        for y in stride(from: 0, to: h, by: 4) { for x in stride(from: 0, to: w, by: 4) { c.setFillColor(red: .random(in: 0...1), green: Double(x) / Double(w), blue: Double(y) / Double(h), alpha: 1); c.fill(CGRect(x: x, y: y, width: 4, height: 4)) } }
        let u = dir.appendingPathComponent(n); try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: u); return u
    }
    func testPDF() throws {
        let a = try picture("一.png", 1600, 1200), b = try picture("二.png", 900, 1600)
        let j = try FileJob.join([a, b], name: "合并")
        let d = try XCTUnwrap(PDFDocument(url: j.out)); XCTAssertEqual(d.pageCount, 2); XCTAssertEqual(d.page(at: 0)!.bounds(for: .mediaBox).width, 595, accuracy: 1)
        let k = try FileJob.join([j.out, a], name: "合并"); XCTAssertEqual(k.out.lastPathComponent, "合并 2.pdf"); XCTAssertEqual(PDFDocument(url: k.out)?.pageCount, 3)
        let p = try FileJob.pages(k.out); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: p.out.path).sorted(), ["1.jpg", "2.jpg", "3.jpg"])
        // 没压过的大图 PDF 压得下去，原文件还在
        let huge = try picture("大.png", 3600, 2400), big = PDFDocument(); big.insert(PDFPage(image: NSImage(contentsOf: huge)!)!, at: 0); let bu = dir.appendingPathComponent("大.pdf"); big.write(to: bu)
        let s = try FileJob.shrink(pdf: bu, suffix: " 小"); XCTAssertLessThan(s.after, s.before); XCTAssertTrue(FileManager.default.fileExists(atPath: bu.path))
        let lock = dir.appendingPathComponent("锁.pdf"); big.write(to: lock, withOptions: [.userPasswordOption: "1", .ownerPasswordOption: "2"])
        XCTAssertThrowsError(try FileJob.pages(lock)) { XCTAssertEqual($0 as? FileJob.Trouble, .locked) }
    }
    func testZipForWindows() throws {
        let f = dir.appendingPathComponent("资料"); try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        // 名字存成拆开的写法，像老磁盘上拷来的
        try Data("x".utf8).write(to: f.appendingPathComponent("临时"))
        XCTAssertEqual(rename(f.path + "/临时", f.path + "/" + "Café 報告 보고서.txt".decomposedStringWithCanonicalMapping), 0); XCTAssertTrue(FileJob.split(f)); try Data("y".utf8).write(to: f.appendingPathComponent(".DS_Store"))
        let z = try FileJob.zip([f], name: "打包")
        XCTAssertEqual(z.out.lastPathComponent, "资料.zip")
        let d = try Data(contentsOf: z.out)
        XCTAssertNotNil(d.range(of: Data("资料/Café 報告 보고서.txt".precomposedStringWithCanonicalMapping.utf8)), "文件名要是合在一起的写法")
        XCTAssertNil(d.range(of: Data(".DS_Store".utf8))); XCTAssertNil(d.range(of: Data("__MACOSX".utf8))); XCTAssertNil(d.range(of: Data("./".utf8)))
        // 目录区每条都要带「名字是 UTF‑8」的记号
        var at = d.startIndex, n = 0
        while let r = d.range(of: Data([0x50, 0x4B, 1, 2]), in: at..<d.endIndex) { XCTAssertEqual(d[r.lowerBound + 9] & 8, 8); n += 1; at = r.upperBound }
        XCTAssertGreaterThan(n, 0)
    }
    func testHoldingFile() throws {
        let u = dir.appendingPathComponent("占着.txt"); try Data("x".utf8).write(to: u)
        XCTAssertEqual(FileJob.holding(u), [])
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tail"); p.arguments = ["-f", u.path]; p.standardOutput = FileHandle.nullDevice; try p.run(); defer { p.terminate() }
        usleep(400_000); XCTAssertEqual(FileJob.holding(u), [NetUse.systemID])
    }
    func testCodes() throws {
        let c = try XCTUnwrap(QRCode.make("https://example.com/a")), x = CGContext(data: nil, width: 500, height: 500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        x.setFillColor(.white); x.fill(CGRect(x: 0, y: 0, width: 500, height: 500)); x.interpolationQuality = .none; x.draw(c, in: CGRect(x: 80, y: 80, width: 340, height: 340))
        let u = dir.appendingPathComponent("码.png"); try NSBitmapImageRep(cgImage: x.makeImage()!).representation(using: .png, properties: [:])!.write(to: u)
        XCTAssertEqual(FileJob.codes(u), ["https://example.com/a"])
    }
    /// 现做一段带声音的视频来压
    func testVideo() async throws {
        let u = dir.appendingPathComponent("片.mov"), w = try AVAssetWriter(outputURL: u, fileType: .mov)
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 60_000_000]])
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 1920, kCVPixelBufferHeightKey as String: 1080])
        w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero)
        for n in 0..<30 {
            while !i.isReadyForMoreMediaData { usleep(5000) }
            var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, a.pixelBufferPool!, &b); CVPixelBufferLockBaseAddress(b!, [])
            arc4random_buf(CVPixelBufferGetBaseAddress(b!)!, CVPixelBufferGetDataSize(b!)); CVPixelBufferUnlockBaseAddress(b!, [])
            a.append(b!, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 30))
        }
        i.markAsFinished(); await w.finishWriting()
        let m = try await FileJob.video(u, clear: false, suffix: " 小") { _ in }
        XCTAssertLessThan(m.after, m.before); XCTAssertEqual(m.out.pathExtension, "mp4")
        let s = try await AVURLAsset(url: m.out).loadTracks(withMediaType: .video).first!.load(.naturalSize); XCTAssertEqual(s.height, 720)
        do { _ = try await FileJob.sound(u, suffix: "") { _ in }; XCTFail("没有声音") } catch { XCTAssertEqual(error as? FileJob.Trouble, .noSound) }
    }
    /// 自己起一个会被再拉起来的假进程，不碰真的访达和程序坞
    func testRestart() throws {
        let b = dir.appendingPathComponent("FakeAgent"); try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: b)
        // 系统程序照抄到别处不让跑，换成自己的签名
        let sign = Process(); sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign"); sign.arguments = ["-f", "-s", "-", b.path]; sign.standardError = FileHandle.nullDevice; try sign.run(); sign.waitUntilExit()
        XCTAssertEqual(QuickFix.restart(["FakeAgent"], allowed: { _ in true }, wait: 1), .nothing)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "for i in 1 2 3; do '\(b.path)' 30; done"]; try p.run()
        usleep(500_000); XCTAssertEqual(QuickFix.restart(["FakeAgent"], allowed: { _ in true }, wait: 4), .done)
        p.terminate(); for x in QuickFix.running(["FakeAgent"], allowed: { _ in true }).keys { kill(x, SIGKILL) }
        XCTAssertFalse(QuickFix.system("/opt/tool/Finder")); XCTAssertTrue(QuickFix.system("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"))
    }
    func testMacInfo() {
        let i = MacInfo.look(); XCTAssertFalse(i.chip.isEmpty); XCTAssertFalse(i.memory.isEmpty); XCTAssertGreaterThan(i.disk, 0); XCTAssertNotNil(i.since)
    }

    /// 真取一次汇率；把 PDF 的默认 App 设成它现在就是的那个。平时跳过
    func testLive() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_LIVE"] == "1")
        let f = await Rates.fetch(), r = try XCTUnwrap(f); print("实测 汇率 \(r.date) 100 美元 = \(r.turn(100, "USD", "CNY") ?? 0) 人民币，\(r.codes.count) 种")
        XCTAssertEqual(try XCTUnwrap(r.turn(100, "USD", "CNY")), 700, accuracy: 150)
        let l = OpensWith.look(); for x in l { print("实测 \(x.kind) \(x.now ?? "-") 共 \(x.apps.count)") }
        let now = try XCTUnwrap(l.first { $0.kind == .pdf }?.now), ok = await OpensWith.set(.pdf, now)
        XCTAssertTrue(ok); XCTAssertEqual(OpensWith.look().first { $0.kind == .pdf }?.now, now)
        let m = MacInfo.look(); print("实测 本机 \(m.model)｜\(m.chip)｜\(m.memory)｜\(m.system)｜序列号 \(m.serial.count) 位")
    }
}
