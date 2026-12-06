import XCTest
@testable import UpkeepCore

/// 0.8.6：验签前清扩展属性不能把 com.apple.cs.* 一起清掉（VLC、腾讯柠檬「签名校验没过」的真因）
final class SignatureXattrTests: XCTestCase {
    func tmp() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("sigx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }
    func names(_ p: String) -> [String] {
        let n = listxattr(p, nil, 0, XATTR_NOFOLLOW); guard n > 0 else { return [] }
        var b = [CChar](repeating: 0, count: n); _ = listxattr(p, &b, n, XATTR_NOFOLLOW)
        return b.split(separator: 0).compactMap { String(validatingCString: Array($0) + [0]) }.filter { $0 != "com.apple.provenance" }.sorted()   // 系统加的，谁都删不掉
    }
    func set(_ p: String, _ k: String) { let v: [UInt8] = Array(repeating: 1, count: 32); _ = setxattr(p, k, v, v.count, 0, XATTR_NOFOLLOW) }

    func testKeepsCodeSignatureXattrs() throws {
        let d = try tmp()
        let f = d.appendingPathComponent("Contents/MacOS/plugin.jar")
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: f)
        for k in ["com.apple.cs.CodeDirectory", "com.apple.cs.CodeSignature", "com.apple.FinderInfo", "com.apple.quarantine"] { set(f.path, k) }
        set(d.path, "com.apple.FinderInfo")
        Installer.stripDetritus(d)
        XCTAssertEqual(names(f.path), ["com.apple.cs.CodeDirectory", "com.apple.cs.CodeSignature"])
        XCTAssertEqual(names(d.path), [])
    }

    /// 本机装了 VLC / 腾讯柠檬时，用真包验：加上 Finder 杂项后清理，严格验签必须仍然通过
    func testRealAppsStillVerify() throws {
        let apps = ["/Applications/VLC.app", "/Applications/Tencent Lemon.app"].filter { FileManager.default.fileExists(atPath: $0) }
        try XCTSkipIf(apps.isEmpty, "本机没有 VLC / 腾讯柠檬")
        let d = try tmp()
        for a in apps {
            let copy = d.appendingPathComponent((a as NSString).lastPathComponent)
            XCTAssertEqual(Shell.run("/usr/bin/ditto", [a, copy.path], timeout: 300)?.status, 0)
            set(copy.path, "com.apple.FinderInfo")
            set(copy.appendingPathComponent("Contents/Info.plist").path, "com.apple.FinderInfo")
            Installer.stripDetritus(copy)
            let r = Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", copy.path], timeout: 300)
            XCTAssertEqual(r?.status, 0, "\(a): \(r?.stderr ?? "")")
            // 旧做法的对照：全清后必须失败，证明这个测试真的覆盖到了
            _ = Shell.run("/usr/bin/xattr", ["-cr", copy.path], timeout: 120)
            XCTAssertNotEqual(Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", copy.path], timeout: 300)?.status, 0, a)
        }
    }

    func testBlockedIsNotFailure() {
        XCTAssertEqual(TelemetryEvent.result(Installer.InstallError.signatureInvalid("")), .blocked)
        XCTAssertEqual(TelemetryEvent.result(Installer.InstallError.notNotarized), .blocked)
        XCTAssertEqual(TelemetryEvent.result(Installer.InstallError.teamMismatch(old: "A", new: "B")), .blocked)
        XCTAssertEqual(TelemetryEvent.result(Installer.InstallError.download("x")), .failed)
        XCTAssertEqual(TelemetryEvent.reason(Installer.InstallError.notNotarized), .notarization)
    }
}
