import XCTest
@testable import UpkeepCore

/// 12-08 作者：「Mac 里装了，但是搜不到」——Ahmo.app 在启动台里叫「阿默」，常新只认文件名。
final class LocalizedNameTests: XCTestCase {
    func app(_ name: String, local: String?) -> InstalledApp {
        InstalledApp(path: "/Applications/\(name).app", name: name, bundleID: "x.\(name)", version: "1", build: "1", minimumSystem: nil, hints: .init(), localizedName: local)
    }

    func testSearchByLocalizedAndFileName() {
        let ahmo = app("Ahmo", local: "阿默")
        XCTAssertEqual(ahmo.title, "阿默")
        XCTAssertTrue(ahmo.matches("阿默"))
        XCTAssertTrue(ahmo.matches("ahmo"))
        XCTAssertTrue(ahmo.matches(" 阿 ".trimmingCharacters(in: .whitespaces)))
        XCTAssertFalse(ahmo.matches("微信"))
        XCTAssertTrue(app("Ahmo", local: nil).matches(""))
        XCTAssertEqual(app("Ahmo", local: nil).title, "Ahmo")
    }

    func testPinyin() {
        let lark = app("Lark", local: "飞书")
        XCTAssertTrue(lark.matches("feishu"))
        XCTAssertTrue(lark.matches("fei shu"))
        XCTAssertTrue(lark.matches("fs"))
        XCTAssertFalse(lark.matches("weixin"))
        XCTAssertTrue(app("WeChat", local: "微信").matches("weixin"))
    }

    func testReadsInfoPlistStrings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ln-\(UUID().uuidString)/Ahmo.app/Contents")
        let res = root.appendingPathComponent("Resources")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent().deletingLastPathComponent()) }
        for (loc, name) in [("en", "Ahmo"), ("zh-Hans", "阿默")] {
            let d = res.appendingPathComponent("\(loc).lproj")
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            try "\"CFBundleDisplayName\" = \"\(name)\";\n\"CFBundleName\" = \"\(name)\";\n".write(to: d.appendingPathComponent("InfoPlist.strings"), atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(Inventory.localizedName(contents: root, fileName: "Ahmo", preferences: ["zh-Hans-CN"]), "阿默")
        XCTAssertEqual(Inventory.localizedName(contents: root, fileName: "Ahmo", preferences: ["zh-Hant-TW", "zh-Hans"]), "阿默")
        XCTAssertNil(Inventory.localizedName(contents: root, fileName: "Ahmo", preferences: ["en-US"]))
        XCTAssertNil(Inventory.localizedName(contents: root, fileName: "Ahmo", preferences: ["ja-JP"]))   // 没有日文时回落英文，和文件名一样
    }

    func testOldCacheDecodes() throws {
        let json = #"{"path":"/Applications/Ahmo.app","name":"Ahmo","bundleID":"a","version":"1","build":"1","hints":{"isAppStore":false,"isSetapp":false,"isApple":false,"hasSparkleFramework":false,"isElectron":false}}"#
        let a = try JSONDecoder().decode(InstalledApp.self, from: Data(json.utf8))
        XCTAssertNil(a.localizedName)
        XCTAssertEqual(a.title, "Ahmo")
    }

    func testIdleDays() {
        let now = Date()
        XCTAssertEqual(AppFootprint(bytes: 1, lastUsed: now.addingTimeInterval(-86400 * 100)).idleDays(now: now), 100)
        XCTAssertNil(AppFootprint(bytes: 1, lastUsed: nil).idleDays(now: now))
    }
}
