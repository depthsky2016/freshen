import XCTest
@testable import UpkeepCore

final class LibraryCatalogTests: XCTestCase {
    static let groups: Set<String> = ["daily", "ai", "tools", "notes", "read", "system", "security", "media", "design", "comms", "web", "dev"]

    var bundled: LibraryCatalog? {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Picks/library.json")
        return LibraryCatalog.load(url)
    }

    /// 随包的软件库：能解析，条目不重复，分类都在 12 个里面，中英说明都有
    func testBundledLibrary() throws {
        let c = try XCTUnwrap(bundled)
        XCTAssertGreaterThanOrEqual(c.apps.count, 1000)
        XCTAssertEqual(Set(c.apps.map(\.id)).count, c.apps.count)
        for a in c.apps {
            XCTAssertTrue(Self.groups.contains(a.group), "\(a.id) 分类 \(a.group)")
            XCTAssertFalse(a.desc.isEmpty, a.id); XCTAssertFalse(a.descEn.isEmpty, a.id)
            XCTAssertTrue(["free", "freemium", "paid", "unknown"].contains(a.price), "\(a.id) \(a.price)")
            XCTAssertNotNil(URL(string: a.homepage), a.id)
        }
    }

    /// 严选的分类和软件库是同一套
    func testPickGroupsMatchLibrary() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Picks/picks.json")
        let p = try XCTUnwrap(PickCatalog.load(url))
        for pick in p.picks { XCTAssertTrue(Self.groups.contains(pick.group), "\(pick.id) 分类 \(pick.group)") }
    }

    func testSearchOrder() {
        let apps = [
            LibraryApp(id: "chrome-remote-desktop-host", name: "Chrome 远程桌面", nameEn: "Chrome Remote Desktop", desc: "远程控制电脑", descEn: "Remote desktop", group: "system", homepage: "https://x", price: "free", installs: 50),
            LibraryApp(id: "google-chrome", name: "Google Chrome", nameEn: "Google Chrome", desc: "浏览器", descEn: "Web browser", group: "web", homepage: "https://x", price: "free", installs: 900),
            LibraryApp(id: "foo", name: "Foo", nameEn: "Foo", desc: "比 Chrome 省内存的浏览器", descEn: "Lighter than Chrome", group: "web", homepage: "https://x", price: "free", installs: 9999),
        ]
        let c = LibraryCatalog(version: 1, updated: nil, apps: apps)
        XCTAssertEqual(c.search("chrome").map(\.id), ["chrome-remote-desktop-host", "google-chrome", "foo"])
        XCTAssertEqual(c.search("浏览器").map(\.id), ["foo", "google-chrome"])   // 都只在说明里命中，按安装量
        XCTAssertTrue(c.search("  ").isEmpty)
        XCTAssertEqual(c.apps(in: "web").map(\.id), ["foo", "google-chrome"])
    }

    func testSHA256() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("sha-\(UUID().uuidString)")
        try Data("abc".utf8).write(to: f)
        defer { try? FileManager.default.removeItem(at: f) }
        XCTAssertEqual(Installer.sha256(of: f), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    /// 线上目录要过签名：随便改一个字就不认
    func testLibrarySignatureRejectsTampered() {
        let d = Data(#"{"version":2,"apps":[]}"#.utf8)
        XCTAssertNil(LibraryCatalog.verified(d, signature: Data(repeating: 0, count: 64)))
    }

    /// Homebrew 记录的 sha256：64 位十六进制才收，no_check 不收
    func testCaskSHA256Parsed() {
        let json = #"[{"token":"a","version":"1","url":"https://x/a.dmg","sha256":"BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD","artifacts":[{"app":["A.app"]}]},{"token":"b","version":"latest","url":"https://x/b.dmg","sha256":"no_check","artifacts":[{"app":["B.app"]}]}]"#
        let c = HomebrewCatalog(); c.ingest(Data(json.utf8))
        XCTAssertEqual(c.byToken["a"]?.sha256, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertNil(c.byToken["b"]?.sha256)
    }
}

final class SimilarAppsTests: XCTestCase {
    func app(_ id: String, _ en: String, _ g: String = "security", installs: Int = 100) -> LibraryApp {
        LibraryApp(id: id, name: id, nameEn: id, desc: "", descEn: en, group: g, homepage: "https://x", price: "free", installs: installs)
    }
    /// 同类：同分类里说明最像的在前，别的分类不进来，自己不算
    func testSimilarPrefersSharedWords() {
        let t = app("1password", "Password manager that keeps passwords secure")
        let pool = [t, app("bitwarden", "Password manager for teams"), app("vpn", "Encrypted VPN tunnel", installs: 9999),
                    app("lastpass", "Store passwords and autofill"), app("chrome", "Password-free browser", "web")]
            + (0..<20).map { app("filler\($0)", "Firewall number \($0) blocks connections") }   // 真实分类有几十款，词频才有意义
        let ids = LibraryCatalog.similar(to: t, in: pool, limit: 3).map(\.id)
        XCTAssertEqual(Array(ids.prefix(2)).sorted(), ["bitwarden", "lastpass"])
        XCTAssertFalse(ids.contains("chrome")); XCTAssertFalse(ids.contains("1password"))
    }
    /// 开源只认有仓库的
    func testOpenSourceNeedsRepo() {
        let a = LibraryApp(id: "a", name: "a", nameEn: "a", desc: "", descEn: "", group: "dev", homepage: "", price: "free", openSource: true)
        XCTAssertFalse(a.isOpenSource)
        let b = LibraryApp(id: "b", name: "b", nameEn: "b", desc: "", descEn: "", group: "dev", homepage: "", price: "free", openSource: true, repo: "o/b", license: "MIT")
        XCTAssertTrue(b.isOpenSource); XCTAssertEqual(b.repoURL?.absoluteString, "https://github.com/o/b")
    }
}
