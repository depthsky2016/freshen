import XCTest
@testable import UpkeepCore

final class VersionTests: XCTestCase {
    func testComponents() {
        XCTAssertEqual(Version.components("v1.2.3-beta (456)"), [1, 2, 3])
        XCTAssertEqual(Version.components("2.2.5-804"), [2, 2, 5])
        XCTAssertEqual(Version.components("abc"), [])
    }
    func testOutdated() {
        XCTAssertTrue(Version.isOutdated(installedVersion: "1.2", installedBuild: "1", remoteVersion: "1.2.1", remoteBuild: nil))
        XCTAssertFalse(Version.isOutdated(installedVersion: "1.2.0", installedBuild: "1", remoteVersion: "1.2", remoteBuild: nil))
        XCTAssertFalse(Version.isOutdated(installedVersion: "2.0", installedBuild: "1", remoteVersion: "1.9.9", remoteBuild: nil))
        // 日期型和普通版本不比
        XCTAssertFalse(Version.isOutdated(installedVersion: "1.0", installedBuild: "1", remoteVersion: "20251203", remoteBuild: nil))
    }
    func testTrailingBuild() {
        // 5.11.3 vs 5.11.3.43806934：尾段是 build 哈希，不算更新
        XCTAssertFalse(Version.newerIgnoringTrailingBuild(installed: [5, 11, 3], installedBuild: [5, 11, 3], remote: [5, 11, 3, 43806934]))
        // 7.50 → 7.50.3：补丁版本，算更新
        XCTAssertTrue(Version.newerIgnoringTrailingBuild(installed: [7, 50], installedBuild: [2395], remote: [7, 50, 3]))
        // 5.80.8 (66675) → 5.80.9.66681
        XCTAssertTrue(Version.newerIgnoringTrailingBuild(installed: [5, 80, 8], installedBuild: [66675], remote: [5, 80, 9, 66681]))
    }
}

final class SparkleTests: XCTestCase {
    let feed = """
    <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0"><channel>
    <item><title>1.1</title><sparkle:version>110</sparkle:version><sparkle:shortVersionString>1.1</sparkle:shortVersionString>
      <enclosure url="https://x/1.1.zip" sparkle:edSignature="sig" length="1" type="application/octet-stream"/></item>
    <item><title>1.2b</title><sparkle:channel>beta</sparkle:channel><sparkle:version>120</sparkle:version>
      <enclosure url="https://x/1.2b.zip" sparkle:shortVersionString="1.2b"/></item>
    <item><title>1.0</title><enclosure url="https://x/1.0.zip" sparkle:version="100" sparkle:shortVersionString="1.0"/></item>
    <item><title>9.0</title><sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>
      <enclosure url="https://x/9.zip" sparkle:version="900" sparkle:shortVersionString="9.0"/></item>
    </channel></rss>
    """
    func testBestSkipsBetaAndTooNew() {
        let items = SparkleSource.parse(Data(feed.utf8))
        XCTAssertEqual(items.count, 4)
        let b = SparkleSource.best(items)
        XCTAssertEqual(b?.shortVersion, "1.1")
        XCTAssertEqual(b?.edSignature, "sig")
    }
    func testOutdatedByBuild() {
        let app = InstalledApp(path: "/x.app", name: "x", bundleID: "x", version: "1.1", build: "105", minimumSystem: nil, hints: .init())
        XCTAssertTrue(SparkleSource.isOutdated(app, .init(shortVersion: "1.1", version: "110", url: URL(string: "https://x"))))
        let app2 = InstalledApp(path: "/x.app", name: "x", bundleID: "x", version: "1.1", build: "110", minimumSystem: nil, hints: .init())
        XCTAssertFalse(SparkleSource.isOutdated(app2, .init(shortVersion: "1.1", version: "110", url: URL(string: "https://x"))))
    }
}

final class ElectronTests: XCTestCase {
    func testFeedBase() {
        XCTAssertEqual(ElectronSource.feedBase("provider: generic\nurl: 'https://a.com/up'\n")?.absoluteString, "https://a.com/up/")
        XCTAssertEqual(ElectronSource.feedBase("owner: o\nrepo: r\nprovider: github\n")?.absoluteString, "https://github.com/o/r/releases/latest/download/")
        XCTAssertNil(ElectronSource.feedBase("owner: o\nrepo: r\nprovider: github\nprivate: true\n"))
    }
    func testPickArm() {
        let yml = """
        version: 2.0.0
        files:
          - url: App-2.0.0-mac.zip
            sha512: AAA
          - url: App-2.0.0-arm64-mac.zip
            sha512: BBB
          - url: App-2.0.0-arm64.dmg
            sha512: CCC
        path: App-2.0.0-mac.zip
        """
        XCTAssertEqual(ElectronSource.flat(yml)["version"], "2.0.0")
        let f = ElectronSource.pick(ElectronSource.files(yml), arm: true)
        XCTAssertEqual(f?.url, "App-2.0.0-arm64-mac.zip")
        XCTAssertEqual(f?.sha512, "BBB")
        XCTAssertEqual(ElectronSource.pick(ElectronSource.files(yml), arm: false)?.url, "App-2.0.0-mac.zip")
    }
}

final class HomebrewTests: XCTestCase {
    func app(_ v: String, _ b: String, id: String = "com.x") -> InstalledApp {
        InstalledApp(path: "/Applications/X.app", name: "X", bundleID: id, version: v, build: b, minimumSystem: nil, hints: .init())
    }
    func testCaskVersionShapes() {
        XCTAssertEqual(HomebrewCatalog.isOutdated(app("4.2.1.12", "270604"), caskVersion: "4.2.1.12,270604"), false)
        XCTAssertEqual(HomebrewCatalog.isOutdated(app("4.1.0", "260000"), caskVersion: "4.2.1.12,270604"), true)
        XCTAssertNil(HomebrewCatalog.isOutdated(app("1.0", "1"), caskVersion: "latest"))
    }
    func testIdentityGuard() {
        let json = """
        [{"token":"helio","version":"3.18","url":"https://x/h.dmg","artifacts":[{"app":["Helio.app"]},{"uninstall":[{"quit":"fm.helio"}]}]},
         {"token":"tabby","version":"1.0.238","url":"https://x/t.zip","artifacts":[{"app":["Tabby.app"]},{"zap":[{"trash":["~/Library/Caches/org.tabby.ShipIt","~/Library/Preferences/org.tabby.helper.plist"]}]}]}]
        """
        let c = HomebrewCatalog(); c.ingest(Data(json.utf8))
        let helio = InstalledApp(path: "/Applications/Helio.app", name: "Helio", bundleID: "app.helio.desktop", version: "0.4.9", build: "1", minimumSystem: nil, hints: .init())
        XCTAssertNil(c.cask(for: helio))
        let tabbyMine = InstalledApp(path: "/Applications/Tabby.app", name: "Tabby", bundleID: "com.jiangfyi.tabby", version: "0.1", build: "1", minimumSystem: nil, hints: .init())
        XCTAssertNil(c.cask(for: tabbyMine))
        let tabbyReal = InstalledApp(path: "/Applications/Tabby.app", name: "Tabby", bundleID: "org.tabby", version: "1.0.200", build: "1", minimumSystem: nil, hints: .init())
        XCTAssertEqual(c.cask(for: tabbyReal)?.token, "tabby")
    }
    /// 同一个 App 两条 cask（WPS 国际版 / 国内版）：取本机这条版本线
    func testSameAppTwoCasks() {
        let json = """
        [{"token":"wpsoffice","version":"12.1.26032,0024.21300060","url":"https://x/i18n.dmg","artifacts":[{"app":["wpsoffice.app"]}]},
         {"token":"wpsoffice-cn","version":"12.1.30313","url":"https://x/cn.dmg","artifacts":[{"app":["wpsoffice.app"]}]}]
        """
        let c = HomebrewCatalog(); c.ingest(Data(json.utf8))
        func wps(_ v: String, _ b: String) -> InstalledApp {
            InstalledApp(path: "/Applications/wpsoffice.app", name: "WPS Office", bundleID: "com.kingsoft.wpsoffice.mac", version: v, build: b, minimumSystem: nil, hints: .init())
        }
        XCTAssertEqual(c.cask(for: wps("12.1.29182", "29182"))?.token, "wpsoffice-cn")      // 国内版用户，国内版有新的
        XCTAssertEqual(c.cask(for: wps("12.1.26032", "26032"))?.token, "wpsoffice")         // 国际版用户，已是国际版最新，不该被推国内版
        XCTAssertEqual(c.cask(for: wps("12.1.30313", "30313"))?.token, "wpsoffice-cn")      // 国内版最新
    }
}

final class InstallerTests: XCTestCase {
    func testEd25519() throws {
        let key = Curve25519SigningKeyForTest()
        let data = Data("hello".utf8)
        let sig = try key.signature(for: data).base64EncodedString()
        XCTAssertTrue(Installer.verifyEd25519(data: data, signatureB64: sig, publicKeyB64: key.publicKey.rawRepresentation.base64EncodedString()))
        XCTAssertFalse(Installer.verifyEd25519(data: Data("tampered".utf8), signatureB64: sig, publicKeyB64: key.publicKey.rawRepresentation.base64EncodedString()))
    }
}

import CryptoKit
func Curve25519SigningKeyForTest() -> Curve25519.Signing.PrivateKey { Curve25519.Signing.PrivateKey() }

final class SparkleDeltaTests: XCTestCase {
    func testDeltaSignatureNotUsed() {
        let feed = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
        <sparkle:version>112</sparkle:version><sparkle:shortVersionString>2.0.5</sparkle:shortVersionString>
        <enclosure url="https://x/full.dmg" sparkle:edSignature="FULL"/>
        <sparkle:deltas><enclosure url="https://x/d.delta" sparkle:deltaFrom="111" sparkle:edSignature="DELTA"/></sparkle:deltas>
        </item></channel></rss>
        """
        let it = SparkleSource.parse(Data(feed.utf8)).first
        XCTAssertEqual(it?.url?.absoluteString, "https://x/full.dmg")
        XCTAssertEqual(it?.edSignature, "FULL")
    }
}

final class SniffAndIgnoreTests: XCTestCase {
    /// 元宝 2.95：xz 压缩的 dmg，开头是 xz 魔数，尾部是 koly。要认成 dmg。
    func testXZCompressedDMGIsDMG() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("upk-sniff-\(UUID().uuidString)")
        var d = Data([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) + Data(repeating: 0, count: 2000)
        var tail = Data("koly".utf8); tail.append(Data(repeating: 0, count: 508))
        d.append(tail)
        try d.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(Installer.sniff(url), .dmg)
    }

    func testTarStillTar() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("upk-sniff-\(UUID().uuidString).tar.gz")
        try (Data([0x1F, 0x8B]) + Data(repeating: 1, count: 2000)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(Installer.sniff(url), .tar)
    }

    func testIgnoreRules() {
        let suite = "upk-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let s = IgnoreStore(defaults: d)
        let app = InstalledApp(path: "/Applications/X.app", name: "X", bundleID: "com.x", version: "3.2.1", build: "1", minimumSystem: nil, hints: .init())
        s.ignoreVersion("com.x", "3.3.0", name: "X")
        XCTAssertNotNil(s.blocking(app: app, version: "3.3.0"))
        XCTAssertNil(s.blocking(app: app, version: "3.4.0"))
        s.holdMajor(app)                                 // 替换上一条
        XCTAssertEqual(s.rules.count, 1)
        XCTAssertNil(s.blocking(app: app, version: "3.9.0"))
        XCTAssertNotNil(s.blocking(app: app, version: "4.0.0"))
        s.ignoreApp("com.x", name: "X")
        XCTAssertNotNil(s.blocking(app: app, version: "3.2.2"))
        s.remove(s.rules[0].id)
        XCTAssertTrue(s.rules.isEmpty)
    }

    func testMigrateOldLists() {
        let suite = "upk-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        d.set(["com.a"], forKey: "ignoredApps"); d.set(["com.b|2.0"], forKey: "ignoredVersions")
        let s = IgnoreStore(defaults: d)
        XCTAssertEqual(Set(s.rules.map(\.kind)), [.app, .version])
        XCTAssertNil(d.stringArray(forKey: "ignoredApps"))
    }
}

final class TelemetryTests: XCTestCase {
    /// 每个事件的属性键都在白名单里；没有路径、App 名称这类字段混进来。
    func testPropertiesWithinAllowedKeys() {
        let events: [TelemetryEvent] = [
            .appOpen(first: true),
            .checkDone(apps: 120, updates: 12, safe: 8, major: 2, fresh: 1, ignored: 1, appStore: 3, unknown: 30, failed: 2, timeouts: 1, seconds: 42),
            .installResult(bundleID: "com.google.Chrome", toVersion: "131.0", source: "sparkle", initiator: .manual, verdict: "safe", result: .installed, reason: .none, seconds: 20),
            .installBatch(count: 5, selected: 4, initiator: .manual),
            .rollback(bundleID: "com.google.Chrome", badVersion: "131.0", initiator: .ai, ok: true, hoursSinceInstall: 3),
            .ignoreSet(kind: "version", initiator: .manual),
            .ignoreRemoved(kind: "app"),
            .ui(.tab_history),
            .settingChanged(key: "analytics", on: false),
            .aiCall(tool: "status", client: .claude_code, allowed: true),
            .familyImpression(target: "zapthen", slot: "bottom", primary: true),
            .familyClick(target: "voiceinput", slot: "bottom", primary: false),
            .familyClose(target: "shotbox", slot: "home"), .firstWin(kind: "update"),
            .ui(.send_feedback),
            .libraryOpen(group: "dev"), .libraryInstall(target: "docker-desktop", ok: false, reason: .checksum),
            .uiHang(seconds: 1.4, checking: true, installing: false, page: .tools, back: true),
            .permissionsSeen(access: "ready", holding: 85, idle: 7, gone: 11), .permissionRevoke(apps: 3, caps: 5, refused: 0, idleLeft: 4),
            .startupSeen(list: true, atLogin: 12, idle: 3, gone: 1, back: 0), .startupChange(action: "off", apps: 2, items: 3, refused: 0, atLoginLeft: 10),
            .openReady(cached: true, ageHours: 30, awayDays: 6, rhythm: "weekly"), .reminderPlan(count: 4, pending: 12, auth: "quiet"),
            .firstLook(end: "landed", seconds: 12, updates: 9, startup: 3), .launchReady(ms: 445),
        ]
        for e in events {
            let allowed = TelemetryEvent.allowedKeys[e.name]
            XCTAssertNotNil(allowed, e.name)
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed ?? []), "\(e.name): \(e.properties.keys)")
        }
    }

    /// 不像 Bundle ID 的字符串（路径、带空格的名字）一律记 other。
    func testUnsafeIdentifiersMasked() {
        let e = TelemetryEvent.installResult(bundleID: "/Users/someone/Applications/Secret.app", toVersion: "1.0 (beta) ../../x", source: "dmg",
                                             initiator: .manual, verdict: "safe", result: .failed, reason: .other, seconds: 1)
        XCTAssertEqual(e.properties["bundle_id"] as? String, "other")
        XCTAssertEqual(e.properties["to_version"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.familyClick(target: "/Users/x", slot: "bottom", primary: true).properties["target"] as? String, "other")
        XCTAssertEqual(Bucket.count(37), "20-49")
        XCTAssertEqual(Bucket.seconds(200), "3-10m")
    }

    /// 2026-12-11：卡顿只发分桶时长和两个开关，键集合正好是白名单
    func testUIHangBucketsAndKeys() {
        let p = TelemetryEvent.uiHang(seconds: 0.7, checking: false, installing: true, page: .mac, back: true).properties
        XCTAssertEqual(Set(p.keys), TelemetryEvent.allowedKeys["ui_hang"]!)
        XCTAssertEqual(p["ms"] as? String, "500-999")
        XCTAssertEqual(p["page"] as? String, "mac")
        XCTAssertEqual(p["back"] as? Bool, true)
        for q in HangPage.allCases { XCTAssertTrue(q.rawValue.allSatisfy(\.isLowercase), q.rawValue) }
        XCTAssertEqual(Bucket.hang(1.5), "1000-1999")
        XCTAssertEqual(Bucket.hang(3), "2000-4999")
        XCTAssertEqual(Bucket.hang(12), "5000+")
    }

    /// 2026-12-07：家族卡在「获取」之外的出口（官网、右键官网、搜索结果里的 iPhone App）用的 slot 都要原样过白名单，带上目标产品
    func testFamilyClickSlotsForNewExitsPassWhitelist() {
        for slot in ["detail-site", "discover-site", "search-site", "search"] {
            let p = TelemetryEvent.familyClick(target: "shotbox", slot: slot, primary: false).properties
            XCTAssertEqual(p["slot"] as? String, slot)
            XCTAssertEqual(p["target"] as? String, "shotbox")
            XCTAssertTrue(Set(p.keys).isSubset(of: TelemetryEvent.allowedKeys["family_click"]!))
        }
    }
}

/// 12-04 三个没装上的：Gridea 的 yml 写了 zip 但只传了 dmg；Warp 的 brew 地址 404；Synology 的真安装包藏在 dmg 里的 .pkg
final class FailedTrioTests: XCTestCase {
    func testRankedKeepsFallbacks() {
        let files = [ElectronSource.FileEntry(url: "Gridea-0.9.3-mac.zip", sha512: nil),
                     ElectronSource.FileEntry(url: "Gridea-0.9.3.dmg", sha512: nil)]
        XCTAssertEqual(ElectronSource.ranked(files, arm: true).map(\.url), ["Gridea-0.9.3-mac.zip", "Gridea-0.9.3.dmg"])
        XCTAssertEqual(ElectronSource.pick(files, arm: true)?.url, "Gridea-0.9.3-mac.zip")
    }

    func testWarpDownloadFix() {
        XCTAssertEqual(HomebrewCatalog.downloadFix(token: "warp", version: "0.2026.12.02.08.21.stable_02")?.absoluteString,
                       "https://releases.warp.dev/stable/v0.2026.12.02.08.21.stable_02/Warp.dmg")
        XCTAssertNil(HomebrewCatalog.downloadFix(token: "iterm2", version: "3.5"))
    }

    func testFindsHiddenPkg() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d.appendingPathComponent("Stub.app"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: d.appendingPathComponent(".real.installer.pkg").path, contents: Data())
        defer { try? FileManager.default.removeItem(at: d) }
        XCTAssertEqual(Installer.findPkg(in: d)?.lastPathComponent, ".real.installer.pkg")
    }
}

// 卸载与严选（0.7）
final class UninstallTests: XCTestCase {
    let home = "/Users/x"

    func testSafeLeftoverBoundaries() {
        XCTAssertTrue(Installer.safeLeftover("/Users/x/Library/Application Support/com.foo.bar", home: home))
        XCTAssertTrue(Installer.safeLeftover("/Users/x/Library/Preferences/com.foo.bar.plist", home: home))
        XCTAssertFalse(Installer.safeLeftover("/Users/x/Library/Application Support", home: home), "公共目录本身不能删")
        XCTAssertFalse(Installer.safeLeftover("/Users/x/Library", home: home))
        XCTAssertFalse(Installer.safeLeftover("/Users/x/Documents/foo", home: home), "文稿不碰")
        XCTAssertFalse(Installer.safeLeftover("/Users/x/Desktop/foo", home: home))
        XCTAssertFalse(Installer.safeLeftover("/Library/Application Support/foo", home: home), "系统级不碰")
        XCTAssertFalse(Installer.safeLeftover("/Users/x/Library/Containers/com.foo.bar", home: home), "Containers 会弹授权，不碰")
        XCTAssertFalse(Installer.safeLeftover("/Users/x/Library/Group Containers/group.foo", home: home))
        XCTAssertFalse(Installer.safeLeftover("/Users/x/Library/Preferences/com.apple.finder.plist", home: home))
    }

    func testZapLeftoversParsed() {
        let arts: [[String: Any]] = [["zap": [["trash": ["~/Library/Caches/com.foo", "~/Library/Preferences/com.foo.plist"], "rmdir": "~/Library/Foo"]]],
                                     ["uninstall": [["quit": "com.foo", "delete": "/Library/Foo"]]]]
        let l = HomebrewCatalog.leftovers(in: arts)
        XCTAssertEqual(Set(l), ["~/Library/Caches/com.foo", "~/Library/Preferences/com.foo.plist", "~/Library/Foo", "/Library/Foo"])
    }

    func testExpandGlob() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("upk-glob-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["com.foo.a", "com.foo.b", "com.bar"] { FileManager.default.createFile(atPath: dir.appendingPathComponent(n).path, contents: nil) }
        let got = Installer.expand(dir.path + "/com.foo.*", home: "/nonexistent")
        XCTAssertEqual(Set(got.map { ($0 as NSString).lastPathComponent }), ["com.foo.a", "com.foo.b"])
    }

    func testPicksCatalogIsValid() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Picks/picks.json")
        let c = try XCTUnwrap(PickCatalog.load(url))
        XCTAssertGreaterThanOrEqual(c.picks.count, 30)
        let groups = Set(c.groups.map(\.id))
        for p in c.picks {
            XCTAssertTrue(groups.contains(p.group), p.id)
            XCTAssertEqual(p.team.count, 10, "Team ID 必须写死：\(p.id)")
            XCTAssertTrue(p.bundleID.contains("."), p.id)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appendingPathComponent("icons/\(p.id).png").path), "缺图标 \(p.id)")
        }
        XCTAssertEqual(Set(c.picks.map(\.id)).count, c.picks.count, "id 重复")
    }

    /// 真机端到端：在「应用程序」放一个假 App 和它的设置，卸载、再撤销。只在 UPKEEP_E2E=1 时跑（会往真实记录里写两条，跑完删掉）。
    func testUninstallRoundTrip() throws {
        guard ProcessInfo.processInfo.environment["UPKEEP_E2E"] == "1" else { throw XCTSkip("UPKEEP_E2E=1 才跑") }
        let fm = FileManager.default
        let id = "com.gatheon.uninstall-dummy"
        let app = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/UpkeepDummy.app")
        try? fm.removeItem(at: app)
        try fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": "UpkeepDummy", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1", "CFBundleExecutable": "x"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        let lib = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        let pref = lib.appendingPathComponent("Preferences/\(id).plist"), sup = lib.appendingPathComponent("Application Support/\(id)")
        try PropertyListSerialization.data(fromPropertyList: ["k": 1], format: .xml, options: 0).write(to: pref)
        try fm.createDirectory(at: sup, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: sup.appendingPathComponent("data.txt"))
        defer { try? fm.removeItem(at: app); try? fm.removeItem(at: pref); try? fm.removeItem(at: sup) }
        // 卸载和撤销各写一条记录进真实的记录文件，跑完把这个假 App 的记录删掉，不留在用户的「最近 3 天」里
        defer { RecordStore.shared.withLock { RecordStore.shared.write(RecordStore.shared.read().filter { $0.bundleID != id }) } }

        let installed = try XCTUnwrap(Inventory.read(app))
        let plan = Installer.shared.planUninstall(installed, cask: nil, others: [])
        XCTAssertEqual(plan.items.count, 3)
        XCTAssertFalse(plan.fromCatalog)
        // 权限要在 App 挪走之前收回（挪走以后系统不认它的标识）
        let was = Installer.shared.resetPermissions
        defer { Installer.shared.resetPermissions = was }
        nonisolated(unsafe) var asked: (ids: Set<String>, appStillThere: Bool)?
        Installer.shared.resetPermissions = { ids in asked = (ids, FileManager.default.fileExists(atPath: app.path)); return true }
        let rec = try Installer.shared.uninstall(plan)
        XCTAssertEqual(asked?.ids, [id]); XCTAssertEqual(asked?.appStillThere, true)
        XCTAssertTrue(rec.note?.contains(L10n.t("系统权限已一并收回", "permissions were taken back")) == true)
        XCTAssertFalse(fm.fileExists(atPath: app.path)); XCTAssertFalse(fm.fileExists(atPath: sup.path))
        XCTAssertTrue(rec.canRollBack)
        _ = try Installer.shared.restoreUninstall(rec.id)
        XCTAssertTrue(fm.fileExists(atPath: app.path))
        XCTAssertEqual(try String(contentsOf: sup.appendingPathComponent("data.txt"), encoding: .utf8), "hello")
        XCTAssertTrue(fm.fileExists(atPath: pref.path))
    }

    // 12-11：快贴的阿里云 OSS 防盗链要 Referer；Homebrew url_specs 里的请求头要带上
    func testDownloadHintsFromURLSpecs() {
        let h = DownloadHints.headers(fromURLSpecs: ["referer": "https://kuaitie.cloud/", "user_agent": ":fake", "cookies": ["b": "2", "a": "1"]])
        XCTAssertEqual(h["Referer"], "https://kuaitie.cloud/")
        XCTAssertTrue(h["User-Agent"]?.contains("Safari") == true)
        XCTAssertEqual(h["Cookie"], "a=1; b=2")
        XCTAssertTrue(DownloadHints.headers(fromURLSpecs: [:]).isEmpty)
        let cat = HomebrewCatalog()
        let json = #"[{"token":"kuaitie","version":"6.0.0","url":"https://example.com/k.zip","url_specs":{"referer":"https://kuaitie.cloud/"},"artifacts":[{"app":["kuaitie.app"]}]}]"#
        cat.ingest(Data(json.utf8))
        XCTAssertEqual(DownloadHints.shared.headers(for: URL(string: "https://example.com/k.zip")!)["Referer"], "https://kuaitie.cloud/")
    }

    func testSparkleEnclosureLength() {
        let xml = #"<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><sparkle:version>9</sparkle:version><enclosure url="https://example.com/a.dmg" length="176714638" sparkle:edSignature="x"/></item></channel></rss>"#
        XCTAssertEqual(SparkleSource.parse(Data(xml.utf8)).first?.length, 176714638)
    }

    // 12-11：连不上的源下次只等 6 秒，连上即恢复；落盘后新实例能读回
    func testFeedHealthShortensDeadHosts() {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("fh-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: f) }
        let h = FeedHealth(file: f)
        let u = URL(string: "https://dead.example.com/appcast.xml")!
        XCTAssertEqual(h.timeout(for: u, normal: 20), 20)
        h.beginRun()
        h.record(u, error: URLError(.timedOut))
        XCTAssertEqual(h.timeout(for: u, normal: 20), FeedHealth.shortTimeout)
        XCTAssertEqual(h.endRun(), 1)
        XCTAssertEqual(FeedHealth(file: f).timeout(for: u, normal: 20), FeedHealth.shortTimeout)
        h.record(u, error: nil)
        XCTAssertEqual(h.timeout(for: u, normal: 20), 20)
        h.record(u, error: URLError(.badServerResponse))
        XCTAssertEqual(h.timeout(for: u, normal: 20), 20)
    }
}
