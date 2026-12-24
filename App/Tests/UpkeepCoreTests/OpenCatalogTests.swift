import XCTest
@testable import UpkeepCore

/// 12-24 作者「所有 app 我们都能找到它的来源，或者它的起点」：每个 App 都要归到一个来处。
final class OpenCatalogTests: XCTestCase {
    func app(_ name: String, _ v: String, id: String, hints: InstalledApp.Hints = .init()) -> InstalledApp {
        InstalledApp(path: "/Applications/\(name).app", name: name, bundleID: id, version: v, build: v, minimumSystem: nil, hints: hints)
    }
    func checker() -> Checker {
        let suite = "freshen-test-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let k = Checker(roots: [], ignore: IgnoreStore(defaults: UserDefaults(suiteName: suite)!))
        k.siteFinder = nil   // 单测不联网
        return k
    }
    func today(_ offset: TimeInterval = 0) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date().addingTimeInterval(offset))
    }

    // MARK: 目录文件

    func testIngestAndLookupIgnoresCase() {
        let json = #"{"version":1,"updated":"2026-12-24","apps":[{"id":["com.Echo.Client","com.echo.client.beta"],"name":"秘塔回响","home":"https://example.com/","latest":"0.2.0","checked":"2026-12-24"}]}"#
        let c = OpenCatalog(); c.ingest(Data(json.utf8))
        XCTAssertEqual(c.count, 2)
        XCTAssertEqual(c.entry(for: app("秘塔回响", "0.1.16", id: "com.echo.client"))?.name, "秘塔回响")
        XCTAssertNil(c.entry(for: app("别的", "1.0", id: "com.other.app")))
    }

    func testUnknownFileVersionIsNotUsed() {
        let c = OpenCatalog(); c.ingest(Data(#"{"version":2,"apps":[{"id":["a.b.c"],"name":"X"}]}"#.utf8))
        XCTAssertEqual(c.count, 0)
        c.ingest(Data("not json".utf8))
        XCTAssertEqual(c.count, 0)
    }

    /// 版本号是人核对过的，核对超过 21 天就不再当最新版本用
    func testVersionGoesStale() {
        var e = OpenCatalog.Entry(id: ["a.b.c"], name: "X", home: "https://example.com", latest: "2.0", checked: today())
        XCTAssertEqual(OpenCatalog.usableVersion(e), "2.0")
        e.checked = today(-30 * 86400)
        XCTAssertNil(OpenCatalog.usableVersion(e))
        e.checked = nil
        XCTAssertNil(OpenCatalog.usableVersion(e))
        e.checked = today(); e.latest = "最新版"
        XCTAssertNil(OpenCatalog.usableVersion(e))
    }

    // MARK: 版本比较

    func testOpenOutdatedRefusesDifferentVersionLines() {
        XCTAssertTrue(Checker.openOutdated(app("A", "1.3.0", id: "a.b.c"), remote: "1.4.2"))
        XCTAssertFalse(Checker.openOutdated(app("A", "1.4.2", id: "a.b.c"), remote: "1.4.2"))
        XCTAssertFalse(Checker.openOutdated(app("A", "2.0", id: "a.b.c"), remote: "1.4.2"))
        // 本机 7.3，官网 7.3.7.1463：分不出，不报
        XCTAssertFalse(Checker.openOutdated(app("Earth", "7.3", id: "a.b.c"), remote: "7.3.7.1463"))
        // 本机 1.0（壳的版本），官网 6.4.8：不是同一套
        XCTAssertFalse(Checker.openOutdated(app("Nut", "1.0", id: "a.b.c"), remote: "6.4.8"))
        // 按年份编号的照常比
        XCTAssertTrue(Checker.openOutdated(app("Y", "2025.10.186", id: "a.b.c"), remote: "2026.9.3927"))
    }

    // MARK: 检查流程

    func testCatalogVersionGivesManualUpdateOrUpToDate() async {
        let k = checker()
        k.open = OpenCatalog(entries: [.init(id: ["com.echo.client"], name: "回响", home: "https://example.com/", download: "https://example.com/dl", latest: "0.2.0", checked: today())])
        let old = await k.checkInner(app("回响", "0.1.16", id: "com.echo.client"), catalog: HomebrewCatalog(), mas: [:])
        guard case .manual(let i) = old.status else { return XCTFail("\(old.status)") }
        XCTAssertEqual(i.version, "0.2.0"); XCTAssertEqual(i.source, .catalog)
        XCTAssertEqual(i.homepage?.absoluteString, "https://example.com/dl")
        XCTAssertNil(i.downloadURL)
        let cur = await k.checkInner(app("回响", "0.2.0", id: "com.echo.client"), catalog: HomebrewCatalog(), mas: [:])
        XCTAssertEqual(cur.status, .upToDate(.catalog))
    }

    /// 目录里只有官网：归到「开发者官网」，带着官网地址
    func testCatalogSiteOnly() async {
        let k = checker()
        k.open = OpenCatalog(entries: [.init(id: ["com.x.y"], name: "Y", home: "https://y.example.com/", ended: true)])
        let r = await k.checkInner(app("NoSuchAppOnDisk", "1.0", id: "com.x.y"), catalog: HomebrewCatalog(), mas: [:])
        guard case .external(let o) = r.status else { return XCTFail("\(r.status)") }
        XCTAssertEqual(o.kind, .site)
        XCTAssertEqual(o.homepage?.host, "y.example.com")
        XCTAssertEqual(o.ended, true)
    }

    /// 什么都查不到的也有来处：不再出现 unknown 和 failed
    func testNothingIsLeftUnknown() async {
        let k = checker()
        var web = InstalledApp.Hints(); web.isWebApp = true
        var own = InstalledApp.Hints(); own.ownUpdater = "Squirrel"
        let cases: [(InstalledApp, Origin.Kind)] = [
            (app("云鸽", "", id: "com.microsoft.edgemac.Beta.app.abc", hints: web), .browserApp),
            (app("NoSuchAppOnDisk", "1.0", id: "com.nobody.app"), .localBuild),          // 盘上没有这个 App，读不到签名
            (app("NoSuchAppOnDisk2", "1.0", id: "com.nobody.app2", hints: own), .localBuild),
        ]
        for (a, kind) in cases {
            let r = await k.checkInner(a, catalog: HomebrewCatalog(), mas: [:])
            guard case .external(let o) = r.status else { XCTFail("\(a.name): \(r.status)"); continue }
            XCTAssertEqual(o.kind, kind, a.name)
        }
    }

    /// 正式签名的系统自带 App 拿来当样本：读得到开发者签名的归「开发者」或「自己会更新」，不会被当成本机构建
    func testReleasedSignatureIsNotLocalBuild() async throws {
        let safari = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: safari.path))
        let sig = Signature.read(safari)
        XCTAssertTrue(sig.released)
    }

    func testManualRespectsIgnoreAndRelocal() async {
        let k = checker()
        let a = app("回响", "0.1.16", id: "com.echo.client")
        let info = UpdateInfo(source: .catalog, version: "0.2.0", homepage: URL(string: "https://example.com/dl"))
        XCTAssertEqual(k.finish(a, info, outdated: true).status, .manual(info))
        k.ignore.ignoreVersion(a.bundleID, "0.2.0", name: "回响")
        XCTAssertEqual(k.finish(a, info, outdated: true).status, .ignored(info))
        k.ignore.remove(k.ignore.rules[0].id)
        // 取消忽略以后回到「到官网更新」，不会变成常新装不了的「有新版本」
        XCTAssertEqual(k.relocal([CheckResult(app: a, status: .ignored(info))])[0].status, .manual(info))
    }

    // MARK: 用安装包装的 cask

    let pkgJSON = """
    [{"token":"zoom","name":["Zoom"],"version":"7.3.0.93366","url":"https://x/zoom.pkg","artifacts":[{"pkg":["zoomusInstallerFull.pkg"]},{"uninstall":[{"quit":"us.zoom.xos","pkgutil":"us.zoom.pkg.videomeeting"}]}]},
     {"token":"zoom-for-it-admins","name":["Zoom for IT Admins"],"version":"7.3.0.93366","url":"https://x/zoomit.pkg","artifacts":[{"pkg":["ZoomInstallerIT.pkg"]},{"uninstall":[{"quit":"us.zoom.xos"}]}]},
     {"token":"onedrive","name":["OneDrive"],"version":"26.228.1122.0003","url":"https://x/od.pkg","artifacts":[{"pkg":["OneDrive.pkg"]},{"uninstall":[{"quit":"com.microsoft.OneDrive"}]}]},
     {"token":"microsoft-office","name":["Microsoft Office"],"version":"16.118.26121439","url":"https://x/office.pkg","artifacts":[{"pkg":["Office.pkg"]},{"uninstall":[{"quit":["com.microsoft.OneDrive","com.microsoft.Word"]}]}]},
     {"token":"nutstore","name":["Nutstore"],"version":"6.4.8","url":"https://x/n.pkg","artifacts":[{"pkg":["Nutstore.pkg"]},{"uninstall":[{"quit":"net.nutstore.NutstoreJavaBE"}]}]},
     {"token":"sdformatter","name":["SD Formatter"],"version":"5.0.4","url":"https://x/sd.pkg","artifacts":[{"pkg":["Install SD Card Formatter.pkg"]},{"uninstall":[{"quit":"com.tuxera.SDCardFormatter"}]}]},
     {"token":"cloudflare-warp","name":["Cloudflare WARP"],"version":"2026.9.3927.0","url":"https://x/w.pkg","artifacts":[{"pkg":["Cloudflare_WARP.pkg"]},{"uninstall":[{"quit":"com.cloudflare.1dot1dot1dot1.macos"}]}]},
     {"token":"cloudflare-warp@beta","name":["Cloudflare WARP"],"version":"2026.10.2792.1","url":"https://x/wb.pkg","artifacts":[{"pkg":["Cloudflare_WARP.pkg"]},{"uninstall":[{"quit":"com.cloudflare.1dot1dot1dot1.macos"}]}]},
     {"token":"google-earth-pro","name":["Google Earth Pro"],"version":"7.3.7.1463","url":"https://x/e.dmg","artifacts":[{"pkg":["Install Google Earth Pro.pkg"]},{"uninstall":[{"quit":"com.Google.GoogleEarthPro"}]}]}]
    """

    func testPkgCaskMatchesByExactBundleID() {
        let c = HomebrewCatalog(); c.ingest(Data(pkgJSON.utf8))
        XCTAssertEqual(c.pkgCask(for: app("zoom.us", "6.7.2 (72191)", id: "us.zoom.xos"))?.token, "zoom")
        // OneDrive 也写在 microsoft-office 的卸载段里：认名字像的那条
        XCTAssertEqual(c.pkgCask(for: app("OneDrive", "25.222.1112", id: "com.microsoft.OneDrive"))?.token, "onedrive")
        // 名字对不上、但只有一条而且主版本号相同
        XCTAssertEqual(c.pkgCask(for: app("SD Card Formatter", "5.0.3-d2cf865", id: "com.tuxera.SDCardFormatter"))?.token, "sdformatter")
        // 测试版不认
        XCTAssertEqual(c.pkgCask(for: app("Cloudflare WARP", "2025.10.186.0", id: "com.cloudflare.1dot1dot1dot1.macos"))?.token, "cloudflare-warp")
        // 版本号不是同一套的不认
        XCTAssertNil(c.pkgCask(for: app("Nutstore", "1.0", id: "net.nutstore.NutstoreJavaBE")))
        // 标识要一字不差：前缀相同的别的 App 不认
        XCTAssertNil(c.pkgCask(for: app("Zoom Helper", "6.7.2", id: "us.zoom.xos.helper")))
        XCTAssertNil(c.pkgCask(for: app("Word", "16.90", id: "com.microsoft.Word.other")))
    }

    func testPkgVersionPrefixIsNotAnUpdate() {
        XCTAssertEqual(HomebrewCatalog.isPkgOutdated(app("Google Earth Pro", "7.3", id: "x.y.z"), caskVersion: "7.3.7.1463"), false)
        XCTAssertEqual(HomebrewCatalog.isPkgOutdated(app("zoom.us", "6.7.2", id: "x.y.z"), caskVersion: "7.3.0.93366"), true)
        XCTAssertEqual(HomebrewCatalog.isPkgOutdated(app("Windows App", "11.4.5", id: "x.y.z"), caskVersion: "11.4.5"), false)
    }

    func testPkgCaskFlowsIntoCheck() async {
        let c = HomebrewCatalog(); c.ingest(Data(pkgJSON.utf8))
        let r = await checker().checkInner(app("zoom.us", "6.7.2", id: "us.zoom.xos"), catalog: c, mas: [:])
        guard case .updateAvailable(let i) = r.status else { return XCTFail("\(r.status)") }
        XCTAssertEqual(i.source, .homebrew); XCTAssertEqual(i.brewToken, "zoom")
        XCTAssertEqual(i.downloadURL?.absoluteString, "https://x/zoom.pkg")
    }

    // MARK: 小零件

    func testGitHubTagShapes() {
        XCTAssertEqual(GitHubSource.version(fromTag: "v1.35.7"), "1.35.7")
        XCTAssertEqual(GitHubSource.version(fromTag: "1.2.3"), "1.2.3")
        XCTAssertEqual(GitHubSource.version(fromTag: "desktop%2Fv0.9.56"), "0.9.56")
        XCTAssertEqual(GitHubSource.version(fromTag: "release-2.4.0-beta.1"), "2.4.0-beta.1")
        XCTAssertEqual(GitHubSource.version(fromTag: "build42"), "42")
        XCTAssertNil(GitHubSource.version(fromTag: "nightly"))
    }

    func testSignatureCommonNames() {
        let d = Signature.parse(commonName: "Developer ID Application: Example Software Co., Ltd. (ABCDE12345)")
        XCTAssertEqual(d.developer, "Example Software Co., Ltd."); XCTAssertTrue(d.released)
        let dev = Signature.parse(commonName: "Apple Development: Jianfeng chen (9AGU8XXXXX)")
        XCTAssertEqual(dev.developer, "Jianfeng chen"); XCTAssertFalse(dev.released)
        XCTAssertTrue(Signature.parse(commonName: "Apple Mac OS Application Signing").released)
        XCTAssertNil(Signature.parse(commonName: "Apple Mac OS Application Signing").developer)
        XCTAssertFalse(Signature.parse(commonName: "").released)
        XCTAssertFalse(Signature.parse(commonName: "TNT").released)
    }

    func testWebAppsAndOwnUpdaters() {
        XCTAssertTrue(Inventory.isWebApp(bundleID: "com.microsoft.edgemac.Beta.app.gkilelbillebacadnnnggpljfolhhjnl", path: "/Users/x/Applications/Edge Apps.localized/云鸽.app"))
        XCTAssertTrue(Inventory.isWebApp(bundleID: "com.google.Chrome.app.abcdef", path: "/Users/x/Applications/Chrome Apps.localized/Y.app"))
        XCTAssertTrue(Inventory.isWebApp(bundleID: "com.anthropic.claudefordesktop.artifact-app.59818d", path: "/Users/x/Applications/Claude Apps/公司首页.app"))
        XCTAssertFalse(Inventory.isWebApp(bundleID: "com.google.Chrome", path: "/Applications/Google Chrome.app"))
        XCTAssertFalse(Inventory.isWebApp(bundleID: "com.microsoft.edgemac", path: "/Applications/Microsoft Edge.app"))
        // Electron 默认带 Squirrel.framework，不算自带更新；有 app-update.yml 才算
        XCTAssertNil(Inventory.ownUpdater(frameworks: ["Electron Framework.framework", "Squirrel.framework"], plist: [:], hasYML: false))
        XCTAssertEqual(Inventory.ownUpdater(frameworks: ["Electron Framework.framework", "Squirrel.framework"], plist: [:], hasYML: true), "Squirrel")
        XCTAssertEqual(Inventory.ownUpdater(frameworks: ["Squirrel.framework"], plist: [:], hasYML: false), "Squirrel")
        XCTAssertEqual(Inventory.ownUpdater(frameworks: ["Sparkle.framework"], plist: [:], hasYML: false), "Sparkle")
        XCTAssertEqual(Inventory.ownUpdater(frameworks: ["KeystoneRegistration.framework"], plist: [:], hasYML: false), "Keystone")
        XCTAssertEqual(Inventory.ownUpdater(frameworks: [], plist: ["GoogleUpdateIdentifier": "x"], hasYML: false), "Keystone")
        XCTAssertEqual(Inventory.ownUpdater(frameworks: ["zAutoUpdate.bundle"], plist: [:], hasYML: false), "zAutoUpdate")
        XCTAssertNil(Inventory.ownUpdater(frameworks: ["FlutterMacOS.framework"], plist: [:], hasYML: false))
    }

    /// 新加的两种状态要能落盘再读回来；旧版留下的 unknown / failed 也还读得出
    func testNewStatusesSurviveTheCache() throws {
        let info = UpdateInfo(source: .catalog, version: "2.0", homepage: URL(string: "https://example.com/dl"))
        let o = Origin(kind: .selfUpdating, developer: "Zoom Video Communications, Inc.", homepage: URL(string: "https://zoom.us"), feedError: "Sparkle: HTTP 404 x")
        let all: [CheckResult] = [.init(app: app("A", "1", id: "a.b.c"), status: .manual(info)), .init(app: app("B", "1", id: "a.b.d"), status: .external(o)),
                                  .init(app: app("C", "1", id: "a.b.e"), status: .unknown), .init(app: app("D", "1", id: "a.b.f"), status: .failed("x"))]
        let back = try JSONDecoder().decode([CheckResult].self, from: JSONEncoder().encode(all))
        XCTAssertEqual(back, all)
        // 0.9.1 写的缓存里没有 ownUpdater / isWebApp 两个字段
        let old = #"{"isSetapp":false,"isAppStore":false,"isApple":false,"hasSparkleFramework":false,"isElectron":true,"brewCask":"x"}"#
        let h = try JSONDecoder().decode(InstalledApp.Hints.self, from: Data(old.utf8))
        XCTAssertNil(h.ownUpdater); XCTAssertNil(h.isWebApp); XCTAssertTrue(h.isElectron)
    }

    func testPrereleaseOnSiteIsNotAnUpdate() {
        XCTAssertTrue(Checker.isPrerelease("2.0.0-preview"))
        XCTAssertTrue(Checker.isPrerelease("0.8.1-beta.1"))
        XCTAssertTrue(Checker.isPrerelease("1.2.0rc1"))
        XCTAssertFalse(Checker.isPrerelease("11.5.0"))
        XCTAssertFalse(Checker.isPrerelease("2026.1224.1"))
    }

    // MARK: 自己找官网（目录里没有的 App）

    func testSiteCandidatesFromBundleIDAndPlist() {
        let c = SiteFinder.candidates(bundleID: "com.maokebing.mfiles", plistURLs: ["https://update.maokebing.com/appcast.xml"]).map(\.absoluteString)
        XCTAssertEqual(c, ["https://maokebing.com/", "https://www.maokebing.com/"])
        // 托管在 GitHub 的给仓库页
        XCTAssertEqual(SiteFinder.candidates(bundleID: "io.github.someone.tool", plistURLs: []).map(\.absoluteString), ["https://github.com/someone"])
        XCTAssertEqual(SiteFinder.candidates(bundleID: "x", plistURLs: ["https://github.com/a/b/releases.atom"]).map(\.absoluteString), ["https://github.com/a/b"])
        // 模板和占位的标识、对象存储上的更新地址都不当官网
        XCTAssertTrue(SiteFinder.candidates(bundleID: "com.electron.myapp", plistURLs: ["https://bucket.s3.amazonaws.com/feed.xml"]).isEmpty)
        XCTAssertTrue(SiteFinder.candidates(bundleID: "com.example.App", plistURLs: []).isEmpty)
        XCTAssertEqual(SiteFinder.candidates(bundleID: "cn.co.foo", plistURLs: ["http://dl.foo.com.cn/a"]).first?.absoluteString, "https://foo.com.cn/")
    }

    func testSiteFoundOnlyWhenPageNamesTheApp() async {
        let f = SiteFinder(file: nil)
        f.fetch = { u in u.host == "maokebing.com" ? "<title>爱传送 MFiles - 局域网传文件</title><a>下载 Mac 版</a>" : nil }
        let hit = await f.find(app("MFiles", "2.5", id: "com.maokebing.mfiles"))
        XCTAssertEqual(hit?.absoluteString, "https://maokebing.com/")
        // 页面打得开、但没提这个 App：不认
        let g = SiteFinder(file: nil)
        g.fetch = { _ in "<title>Welcome to nginx</title>" }
        let miss = await g.find(app("Scherlokk", "7.2", id: "com.naarak.Scherlokk"))
        XCTAssertNil(miss)
        XCTAssertFalse(SiteFinder.mentions("<title>Go</title> go go download", names: ["Go"]))   // 名字太短的不认
        XCTAssertFalse(SiteFinder.mentions("<title>Helio Capital</title> invest with helio", names: ["Helio"]))   // 同名的别的公司
        // 域名就是名字时，光有「download」不够，得明说 Mac；脚本里的字不算
        XCTAssertFalse(SiteFinder.mentions("<title>Helio</title><p>Download our pharmacy report</p><script>isMac=1; github</script>", names: ["Helio"], host: "helio.com"))
        XCTAssertTrue(SiteFinder.mentions("<title>Helio</title><p>Helio for macOS</p>", names: ["Helio"], host: "helio.com"))
        XCTAssertTrue(SiteFinder.mentions("<title>幕布 - 极简大纲笔记</title><a>下载 Mac 版</a>", names: ["幕布"], host: "mubu.com"))   // 两个字的中文名
    }

    func testSiteCandidatesSkipLocalAndIPHosts() {
        XCTAssertTrue(SiteFinder.candidates(bundleID: "local.me.tool", plistURLs: ["http://192.168.1.10/appcast.xml", "https://updates.corp.local/a", "http://127.0.0.1:8080/x"]).isEmpty)
        XCTAssertEqual(SiteFinder.candidates(bundleID: "x", plistURLs: ["https://someone.github.io/MyApp/appcast.xml"]).map(\.absoluteString), ["https://someone.github.io/"])
    }

    func testOfflineIsNotRememberedAsNoSite() async {
        let f = SiteFinder(file: nil)
        f.fetch = { _ in nil }   // 没连上
        let a = app("Scherlokk", "7.2", id: "com.naarak.Scherlokk")
        let first = await f.find(a)
        XCTAssertNil(first)
        f.endRun()
        f.fetch = { _ in "<title>Scherlokk</title> for Mac" }
        let second = await f.find(a)
        XCTAssertEqual(second?.host, "naarak.com")
    }

    func testCannotTellVersionGoesToSiteGroupNotUpToDate() async {
        let k = checker()
        k.open = OpenCatalog(entries: [.init(id: ["a.b.c"], name: "Earth", home: "https://e.example/", latest: "7.3.7.1463", checked: today())])
        let r = await k.checkInner(app("Earth", "7.3", id: "a.b.c"), catalog: HomebrewCatalog(), mas: [:])
        guard case .external = r.status else { return XCTFail("\(r.status)") }
        XCTAssertNil(Checker.openVerdict(app("A", "1.0", id: "a.b.c"), remote: "6.4.8"))
        XCTAssertEqual(Checker.openVerdict(app("A", "1.4.2", id: "a.b.c"), remote: "1.4.2"), false)
    }

    func testFoundSiteMovesAppToSiteGroup() async {
        let k = checker()
        let f = SiteFinder(file: nil)
        f.fetch = { _ in "<h1>Scherlokk for Mac</h1><a>Download</a>" }
        k.siteFinder = f
        let r = await k.checkInner(app("Scherlokk", "7.2", id: "com.naarak.Scherlokk"), catalog: HomebrewCatalog(), mas: [:])
        guard case .external(let o) = r.status else { return XCTFail("\(r.status)") }
        XCTAssertEqual(o.kind, .site)
        XCTAssertEqual(o.homepage?.host, "naarak.com")
    }

    func testTemplateBundleIDNeedsMatchingName() {
        let cat = OpenCatalog(entries: [.init(id: ["org.simulatedgreg.electron-vue"], name: "Photon", home: "https://github.com/zmzhang8/Photon")])
        XCTAssertNotNil(cat.entry(for: app("Photon", "0.4.0", id: "org.simulatedgreg.electron-vue")))
        XCTAssertNil(cat.entry(for: app("Other", "0.2.0", id: "org.simulatedgreg.electron-vue")))
    }

    func testOneBadEntryDoesNotDropTheCatalog() {
        let cat = OpenCatalog()
        cat.ingest(Data(#"{"version":1,"apps":[{"id":["a.b.c"],"name":"A","selfUpdates":"yes"},{"id":["d.e.f"],"name":"D","home":"https://d.example/"}]}"#.utf8))
        XCTAssertEqual(cat.count, 1)
        XCTAssertNotNil(cat.entry(for: app("D", "1.2", id: "d.e.f")))
    }

    func testPlaceholderVersionOnlyGetsSite() async {
        let k = checker()
        k.open = OpenCatalog(entries: [.init(id: ["com.linkease.x"], name: "LinkEase", home: "https://www.linkease.com/", latest: "1.7.5", checked: today())])
        let a = app("LinkEase", "1.0", id: "com.linkease.x")
        let r = await k.checkInner(a, catalog: HomebrewCatalog(), mas: [:])
        guard case .external(let o) = r.status else { return XCTFail("\(r.status)") }
        XCTAssertEqual(o.homepage?.host, "www.linkease.com")
    }
}

final class BackupLimitTests: XCTestCase {
    func testLimitFollowsFreeSpace() {
        XCTAssertEqual(Installer.backupLimit(free: nil), 5_000_000_000)
        XCTAssertEqual(Installer.backupLimit(free: 200_000_000_000), 5_000_000_000)   // 空间宽裕：5 GB
        XCTAssertEqual(Installer.backupLimit(free: 12_000_000_000), 3_000_000_000)    // 只剩 12 GB：3 GB
        XCTAssertEqual(Installer.backupLimit(free: 2_000_000_000), 1_000_000_000)     // 再少也留 1 GB
    }
}
