import XCTest
@testable import UpkeepCore

/// 真下载、真验签，装进临时目录（不碰「应用程序」、不写更新记录）。要联网，UPKEEP_NET_TEST=1 时才跑。
final class InstallNewTests: XCTestCase {
    let src = NewAppSource(name: "Filewise", bundleIDs: ["fyi.jiang.guiwei"],
                           feed: URL(string: "https://dl-filewise.gatheon.com/appcast-slim.xml")!,
                           teamID: "295NB7L9NZ", edKey: "WmDaydtvU3BNq/uwy99XVscvffty42CT+u52/hhYhkA=")

    func tmp() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("upk-new-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func testInstallsIntoFolder() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_NET_TEST"] != nil)
        let dir = try tmp(); defer { try? FileManager.default.removeItem(at: dir) }
        let app = try await Installer.shared.installNew(src, destDir: dir, record: false)
        XCTAssertEqual(Inventory.read(app)?.bundleID, "fyi.jiang.guiwei")
        XCTAssertEqual(Installer.teamID(app), "295NB7L9NZ")
        // 再装一次：已经有了，不覆盖
        do { try await Installer.shared.installNew(src, destDir: dir, record: false); XCTFail("should refuse") }
        catch Installer.InstallError.shell { }
    }

    /// Inner Hours 从自己的更新源真下载、验签、装进临时目录
    func testInstallsInnerHours() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_NET_TEST"] != nil)
        let dir = try tmp(); defer { try? FileManager.default.removeItem(at: dir) }
        let s = NewAppSource(name: "Inner Hours", bundleIDs: ["com.gatheon.worklab"], feed: URL(string: "https://dl.innerhours.app/appcast.xml")!,
                             teamID: "295NB7L9NZ", edKey: "iMCjwPz28MXaTzIqqrxmpB4GtVmA/xHsRPm3dW9mbHY=")
        let app = try await Installer.shared.installNew(s, destDir: dir, record: false)
        XCTAssertEqual(Inventory.read(app)?.bundleID, "com.gatheon.worklab")
    }

    func testRejectsWrongTeamAndWrongKey() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_NET_TEST"] != nil)
        let dir = try tmp(); defer { try? FileManager.default.removeItem(at: dir) }
        guard case .appcast(let feed, let key) = src.origin else { return XCTFail("appcast source expected") }
        let wrongTeam = NewAppSource(name: src.name, bundleIDs: src.bundleIDs, feed: feed, teamID: "AAAAAAAAAA", edKey: key)
        do { try await Installer.shared.installNew(wrongTeam, destDir: dir, record: false); XCTFail("should reject team") }
        catch Installer.InstallError.teamMismatch { }
        let wrongKey = NewAppSource(name: src.name, bundleIDs: src.bundleIDs, feed: feed, teamID: src.teamID ?? "", edKey: "mSDJaOziuidq0Hv6Js+25Wt55RGynbHrVm7fpRJ0tZQ=")
        do { try await Installer.shared.installNew(wrongKey, destDir: dir, record: false); XCTFail("should reject key") }
        catch Installer.InstallError.edSignatureInvalid { }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }
}

/// 严选真下载：装到临时目录，不进「应用程序」。UPKEEP_PICKS_TEST=rectangle,chatgpt 指定要试的条目。
final class PickInstallTests: XCTestCase {
    func testInstallPicksIntoTempDir() async throws {
        guard let list = ProcessInfo.processInfo.environment["UPKEEP_PICKS_TEST"] else { throw XCTSkip("UPKEEP_PICKS_TEST 才跑") }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Picks/picks.json")
        let cat = try XCTUnwrap(PickCatalog.load(url))
        let brew = await HomebrewCatalog.load()
        for id in list.split(separator: ",").map(String.init) {
            let p = try XCTUnwrap(cat.picks.first { $0.id == id }, id)
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(id)-\(UUID().uuidString.prefix(6))")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            do {
                let app = try await Installer.shared.installPick(p, catalog: brew, destDir: dir)
                let info = try XCTUnwrap(Inventory.read(app))
                XCTAssertEqual(info.bundleID, p.bundleID, id)
                XCTAssertEqual(Installer.teamID(app), p.team, id)
                print("PICK OK \(id) \(info.version)")
            } catch {
                XCTFail("PICK FAILED \(id): \(error)")
            }
        }
    }
}

/// 软件库：真下载、核 sha256、验签、过公证，装进临时目录。UPKEEP_NET_TEST=1 时才跑。
final class LibraryInstallTests: XCTestCase {
    func lib(_ id: String, bundle: String?) -> LibraryApp {
        LibraryApp(id: id, name: id, nameEn: id, desc: "-", descEn: "-", group: "tools", homepage: "https://x", price: "free", bundleID: bundle)
    }
    func run(_ a: LibraryApp) async throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("upk-lib-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        let cat = await HomebrewCatalog.load()
        return try await Installer.shared.installLibrary(a, catalog: cat, destDir: d)
    }
    /// 知道 Bundle ID 的
    func testInstallsWithBundleID() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_NET_TEST"] != nil)
        let u = try await run(lib("bluesnooze", bundle: "com.oliverpeate.Bluesnooze"))
        XCTAssertEqual(Inventory.read(u)?.bundleID, "com.oliverpeate.Bluesnooze")
        XCTAssertNotNil(Installer.teamID(u))
    }
    /// 不知道 Bundle ID 的：按 Homebrew 记录的 App 名找
    func testInstallsWithoutBundleID() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_NET_TEST"] != nil)
        let u = try await run(lib("deskpad", bundle: nil))
        XCTAssertEqual(u.lastPathComponent, "DeskPad.app")
    }

    /// 12-11：快贴的 OSS 防盗链，按真实 Homebrew 目录带上 Referer 后能下到、且和 cask sha256 一致
    func testKuaitieDownloadWithReferer() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UPKEEP_NET_TEST"] != nil)
        let cat = await HomebrewCatalog.load()
        let c = try XCTUnwrap(cat.byToken["kuaitie"]); let url = try XCTUnwrap(c.url)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = try await Installer().download(url, to: dir) { _ in }
        XCTAssertEqual(Installer.sha256(of: f), c.sha256)
    }
}
