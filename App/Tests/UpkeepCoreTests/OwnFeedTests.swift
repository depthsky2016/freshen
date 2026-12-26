import Testing
import Foundation
@testable import UpkeepCore

// App 自己写在程序里的更新地址、官网页面里的安装包（第四十轮）

private func fake(_ code: String, name: String = "Demo", id: String = "com.x.demo", version: String = "1.2.0", yml: String? = nil) throws -> InstalledApp {
    let app = FileManager.default.temporaryDirectory.appendingPathComponent("own-\(UUID().uuidString)/\(name).app"), c = app.appendingPathComponent("Contents")
    for d in ["MacOS", "Resources"] { try FileManager.default.createDirectory(at: c.appendingPathComponent(d), withIntermediateDirectories: true) }
    let p: [String: Any] = ["CFBundleExecutable": "run", "CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleVersion": "7", "CFBundleName": name]
    try PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0).write(to: c.appendingPathComponent("Info.plist"))
    try Data("#!/bin/sh".utf8).write(to: c.appendingPathComponent("MacOS/run"))
    var d = Data(repeating: 0, count: 5000); d.append(Data(code.utf8)); d.append(Data([0, 1, 2]))
    try d.write(to: c.appendingPathComponent("MacOS/zz-core"))
    if let yml { try Data(yml.utf8).write(to: c.appendingPathComponent("Resources/app-update.yml")) }
    return try #require(Inventory.read(app))
}

@Test func readsFeedsGluedToOtherStrings() throws {
    // Go / Rust 的字符串首尾相连：结尾后面粘着别的字
    let a = try fake("xxhttps://up.demo.com/mac/latest.jsonAndroidhttps://github.com/me/Demo/releases/latestandroidhttps://github.com/lib/zstd/releases/tag")
    let c = OwnFeed.read(a.url)
    #expect(c.feeds == ["https://up.demo.com/mac/latest.json"])
    #expect(OwnFeed.own(c.repos, a) == ["me/Demo"])
}

@Test func ignoresBetaAndWindowsFeeds() {
    #expect(OwnFeed.feed("storage.x.com/app-macos-beta/appcast.xml") == nil)
    #expect(OwnFeed.feed("x.com/windows/latest.json") == nil)
    #expect(OwnFeed.feed("storage.x.com/app-macos/appcast.xml") == "storage.x.com/app-macos/appcast.xml")
}

@Test func repoMentionMustBeExact() throws {
    let a = try fake("api https://api.github.com/repos/GyulyVGC/sniffnethttps://x github.com/me/app-tools github.com/evil/thing2")
    #expect(OwnFeed.mentions(a.url, repo: "gyulyvgc/Sniffnet"))
    #expect(!OwnFeed.mentions(a.url, repo: "me/app"))
    #expect(!OwnFeed.mentions(a.url, repo: "evil/thing"))
    let b = try fake("nothing", yml: "owner: Me\nrepo: thing\nprovider: github\n")
    #expect(OwnFeed.mentions(b.url, repo: "me/thing"))
}

@Test func hostMentionStopsAtDomainEnd() throws {
    let a = try fake("https://demo.com.cn/x https://peazip.github.io/help")
    #expect(!OwnFeed.mentions(a.url, host: "demo.com"))
    #expect(OwnFeed.mentions(a.url, host: "peazip.github.io"))
}

@Test func manifestPicksThisChip() throws {
    let j = Data(#"{"version":"v0.8.3","pub_date":"2026-12-10T07:44:42Z","platforms":{"darwin-aarch64":{"url":"https://d.x.cn/a_arm64.app.tar.gz"},"darwin-x86_64":{"url":"https://d.x.cn/a_x64.app.tar.gz"},"windows-x86_64":{"url":"https://d.x.cn/a.exe"}}}"#.utf8)
    #expect(OwnFeed.manifest(j, arm: true)?.file?.lastPathComponent == "a_arm64.app.tar.gz")
    #expect(OwnFeed.manifest(j, arm: false)?.file?.lastPathComponent == "a_x64.app.tar.gz")
    #expect(OwnFeed.manifest(j, arm: true)?.version == "0.8.3")
    // 停用了的清单：地址是空的
    let off = Data(#"{"version":"0.0.0","platforms":{"darwin-aarch64":{"signature":"","url":""}}}"#.utf8)
    #expect(OwnFeed.manifest(off, arm: true)?.file == nil)
    let http = Data(#"{"version":"2.0","platforms":{"darwin-aarch64":{"url":"http://d.x.cn/a.zip"}}}"#.utf8)
    #expect(OwnFeed.manifest(http, arm: true)?.file == nil)
}

@Test func pageFindsNewestMacPackage() {
    let base = URL(string: "https://m.x.com/")!
    let h = #"<a href="package/helper-2.6.1-macos-2026110601.dmg">Mac</a><a href="package/helper-2.8.3-x64-dotnet40-green.zip">Win</a><a href=https://d.x.com/helper-2.5.0-macos.dmg>old</a>"#
    #expect(PageSource.pick(PageSource.links(h, base: base), arm: true)?.absoluteString == "https://m.x.com/package/helper-2.6.1-macos-2026110601.dmg")
    let two = #"href=https://d.y.cn/app_0.8.4_arm64.dmg href=https://d.y.cn/app_0.8.4_x64.dmg"#
    #expect(PageSource.pick(PageSource.links(two, base: base), arm: true)?.lastPathComponent == "app_0.8.4_arm64.dmg")
    #expect(PageSource.pick(PageSource.links(two, base: base), arm: false)?.lastPathComponent == "app_0.8.4_x64.dmg")
    let js = #"{"downloadUrl":"https:\/\/q.cn\/QQ_7.0.6_261216_01.dmg"}"#
    #expect(PageSource.pick(PageSource.links(js, base: base))?.absoluteString == "https://q.cn/QQ_7.0.6_261216_01.dmg")
    #expect(PageSource.links("http://plain.cn/a.dmg", base: base).isEmpty)
}

@Test func githubDigestIsReadPerFile() {
    let a = String(repeating: "a", count: 64), b = String(repeating: "b", count: 64)
    let h = #"<clipboard-copy id="clipboard-button-sha256:\#(a)" aria-label="Copy to clipboard digest for V-64.dmg" ><clipboard-copy id="clipboard-button-sha256:\#(b)" aria-label="Copy to clipboard digest for V-arm64.dmg" >"#
    #expect(GitHubSource.digest(h, URL(string: "https://github.com/a/b/releases/download/v1/V-arm64.dmg")!) == b)
    #expect(GitHubSource.digest(h, URL(string: "https://github.com/a/b/releases/download/v1/other.dmg")!) == nil)
}

@Test func unsignedAlwaysWaitsForThePerson() throws {
    let a = try fake("x")
    let i = UpdateInfo(source: .catalog, version: "1.2.1").with(file: URL(string: "https://github.com/me/Demo/releases/download/v1.2.1/Demo.dmg")!, trace: "github.com/me/Demo")
    let v = Verdict.of(a, i)
    #expect(v.kind == .unsigned && v.needsPerson && v.fact.contains("github.com/me/Demo"))
}

@Test func unsignedWithoutTraceIsStillRefused() async throws {
    let old = try fake("x"), new = try fake("x", version: "1.3.0")
    var rec = Record(app: old, to: "1.3.0", initiator: .manual, source: .catalog)
    let plain = UpdateInfo(source: .catalog, version: "1.3.0", downloadURL: URL(string: "https://x.com/a.dmg")!)
    await #expect(throws: Installer.InstallError.self) { _ = try await Installer.shared.verify(new: new.url, old: old, rec: &rec, info: plain) }
}

@Test func snapshotRemembersWhichBuildMadeIt() throws {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString).json")
    let r = [CheckResult(app: try fake("x"), status: .upToDate(.catalog))]
    let old = try JSONSerialization.data(withJSONObject: {
        var j = try JSONSerialization.jsonObject(with: JSONEncoder().encode(CheckSnapshot(date: Date(), results: r))) as! [String: Any]; j["by"] = nil; return j }())
    try old.write(to: f)
    let s = try #require(CheckCache.load(file: f))      // 旧版留下的照样读得出来
    #expect(s.by == nil && s.by != CheckCache.build)    // 但看得出不是这一版查的
}

@Test func neverSignedIsNotTheSameAsBroken() {
    #expect(Installer.neverSigned("/x/Sniffnet.app: code object is not signed at all"))
    #expect(Installer.neverSigned("/x/peazip.app: code has no resources but signature indicates they must be present"))
    #expect(!Installer.neverSigned("/x/A.app: a sealed resource is missing or invalid"))
    #expect(!Installer.neverSigned("/x/A.app: code object is not signed at all\nIn subcomponent: /x/A.app/Contents/Frameworks/B.framework"))
}

/// 没签名的包：地址是它自己写的、sha256 又对上了才放行，缺一样都不行
@Test func bareAppNeedsTraceAndDigest() async throws {
    let old = try fake("x"), new = try fake("x", version: "1.3.0")
    let u = URL(string: "https://github.com/me/Demo/releases/download/v1.3.0/Demo.dmg")!, base = UpdateInfo(source: .catalog, version: "1.3.0")
    var rec = Record(app: old, to: "1.3.0", initiator: .manual, source: .catalog)
    #expect(try await Installer.shared.verify(new: new.url, old: old, rec: &rec, info: base.with(file: u, sha256: "ab", trace: "github.com/me/Demo")) == "1.3.0")
    await #expect(throws: Installer.InstallError.self) { _ = try await Installer.shared.verify(new: new.url, old: old, rec: &rec, info: base.with(file: u, trace: "github.com/me/Demo")) }
    await #expect(throws: Installer.InstallError.self) { _ = try await Installer.shared.verify(new: new.url, old: old, rec: &rec, info: base.with(file: u, sha256: "ab")) }
    // 标识换了：同名、地址和 sha256 都有据才认；不同名的不要
    let moved = try fake("x", id: "com.new.demo", version: "1.3.0"), other = try fake("x", name: "Other", id: "com.evil.demo", version: "1.3.0")
    #expect(try await Installer.shared.verify(new: moved.url, old: old, rec: &rec, info: base.with(file: u, sha256: "ab", trace: "github.com/me/Demo")) == "1.3.0")
    await #expect(throws: Installer.InstallError.self) { _ = try await Installer.shared.verify(new: moved.url, old: old, rec: &rec, info: base.with(file: u, trace: "github.com/me/Demo")) }
    await #expect(throws: Installer.InstallError.self) { _ = try await Installer.shared.verify(new: other.url, old: old, rec: &rec, info: base.with(file: u, sha256: "ab", trace: "github.com/me/Demo")) }
}

/// 同时跑的命令比系统的工作线程还多，也都要回来（以前会互相等死）
@Test(.timeLimit(.minutes(1))) func manyCommandsAtOnceAllComeBack() async {
    let n = ProcessInfo.processInfo.activeProcessorCount * 3
    let ok = await withTaskGroup(of: Bool.self) { g in
        for i in 0..<n { g.addTask { i % 2 == 0 ? Shell.run("/bin/echo", ["\(i)"])?.stdout == "\(i)\n" : Space.each(Array(0..<20)) { $0 * 2 } == (0..<20).map { $0 * 2 } } }
        return await g.reduce(0) { $0 + ($1 ? 1 : 0) }
    }
    #expect(ok == n)
}

/// 盘里放着别的 App（更新助手）和一个 pkg：安装包是 pkg，不是那个 App；没有 pkg 才说改名了
@Test func helperAppBesidePkgIsNotTheApp() throws {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("pkgdmg-" + UUID().uuidString), src = d.appendingPathComponent("src")
    try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: d) }
    let helper = try fake("x", name: "Demo Update Helper", id: "com.demo.helper")
    try FileManager.default.copyItem(at: helper.url, to: src.appendingPathComponent("Demo Update Helper.app"))
    func unpack(_ n: String) throws -> URL {
        let dmg = d.appendingPathComponent(n + ".dmg"), job = d.appendingPathComponent(n)
        #expect(Shell.run("/usr/bin/hdiutil", ["create", "-quiet", "-srcfolder", src.path, "-volname", n, dmg.path])?.status == 0)
        return try Installer.shared.extractApp(dmg, kind: .dmg, bundleID: "com.demo.app", name: "Demo", into: job)
    }
    #expect { _ = try unpack("a") } throws: { if case Installer.InstallError.renamed = $0 { true } else { false } }
    try Data("xar!".utf8).write(to: src.appendingPathComponent("Install Demo.pkg"))
    #expect { _ = try unpack("b") } throws: { if case Installer.InstallError.pkgInside(let p) = $0 { p.lastPathComponent == "Install Demo.pkg" } else { false } }
}
