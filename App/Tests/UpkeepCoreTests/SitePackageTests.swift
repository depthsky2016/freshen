import Testing
import Foundation
@testable import UpkeepCore

// 官网上的新版本，常新能不能替用户取来装（第三十一轮）

private func urls(_ l: [String]) -> [URL] { l.map { URL(string: "https://github.com/a/b/releases/download/v1/" + $0)! } }

@Test func githubPicksMacPackageForThisChip() {
    let flclash = urls(["FlClash-0.9.7-android-arm64.apk", "FlClash-0.9.7-linux-arm64.deb", "FlClash-0.9.7-macos-amd64.dmg", "FlClash-0.9.7-macos-arm64.dmg",
                        "FlClash-0.9.7-windows-amd64-portable.zip", "FlClash-0.9.7-windows-arm64-portable.zip"])
    #expect(GitHubSource.pick(flclash, arm: true)?.lastPathComponent == "FlClash-0.9.7-macos-arm64.dmg")
    #expect(GitHubSource.pick(flclash, arm: false)?.lastPathComponent == "FlClash-0.9.7-macos-amd64.dmg")
    let folo = urls(["Folo-1.19.0-macos-arm64.dmg", "Folo-1.19.0-macos-arm64.zip", "Folo-1.19.0-macos-x64.dmg", "Folo-1.19.0-windows-x64.exe"])
    #expect(GitHubSource.pick(folo, arm: true)?.lastPathComponent == "Folo-1.19.0-macos-arm64.dmg")
    // 名字里带 window 的 App 不能当成 Windows 版扔掉
    #expect(GitHubSource.pick(urls(["WindowKeys.dmg"]), arm: true) != nil)
}

@Test func githubLeavesAmbiguousOrForeignPackagesAlone() {
    // 国内版、国际版各一份，不替用户挑
    #expect(GitHubSource.pick(urls(["cindy-0.1.206-darwin-arm64-cn.dmg", "cindy-0.1.206-darwin-arm64-global.dmg", "cindy-0.1.206-darwin-x64-cn.dmg"]), arm: true) == nil)
    #expect(GitHubSource.pick(urls(["app-windows-x64.zip", "app-linux.zip"]), arm: true) == nil)
    // Apple 芯片上只有 Intel 版：不自动换成更慢的
    #expect(GitHubSource.pick(urls(["App-x64.dmg"]), arm: true) == nil)
    #expect(GitHubSource.pick(urls(["App.dmg"]), arm: true) != nil)
}

@Test func githubReadsAssetsOnlyFromReleaseDownloads() {
    let h = #"<a href="/o/r/releases/download/v1/A.dmg">x</a><a href="/o/r/releases/download/v1/A.dmg">x</a><a href="/o/r/archive/refs/tags/v1.zip">s</a>"#
    #expect(GitHubSource.assets(h).map(\.lastPathComponent) == ["A.dmg"])
}

private func app(_ v: String) -> InstalledApp { InstalledApp(path: "/x/A.app", name: "A", bundleID: "com.x.a", version: v, build: "1", minimumSystem: nil, hints: .init()) }

@Test func majorVersionsKeepOldCopyLonger() {
    #expect(Installer.keepDays(from: app("2.1.2"), to: "4.18.0") == Installer.keepDaysMajor)
    #expect(Installer.keepDays(from: app("2.1.2"), to: "2.2.0") == Installer.keepDays)
    #expect(Installer.keepDays(from: app("2025.1"), to: "2026.1") == Installer.keepDays)
    // 修改时间往后写，清理时照样按 3 天算
    #expect(abs(Installer.stamp(14).timeIntervalSinceNow - 11 * 86400) < 5)
}

/// 真包核对：UPKEEP_LIVE_OLD 旧版 .app、UPKEEP_LIVE_NEW 新版安装包、UPKEEP_LIVE_SIG 更新源里的签名。不替换任何东西
@Test(.enabled(if: ProcessInfo.processInfo.environment["UPKEEP_LIVE_OLD"] != nil))
func liveKeyRotation() async throws {
    let e = ProcessInfo.processInfo.environment
    let old = try #require(Inventory.read(URL(fileURLWithPath: e["UPKEEP_LIVE_OLD"]!)))
    let file = URL(fileURLWithPath: e["UPKEEP_LIVE_NEW"]!), data = try Data(contentsOf: file), sig = e["UPKEEP_LIVE_SIG"]!
    let job = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: job) }
    #expect(!Installer.verifyEd25519(data: data, signatureB64: sig, publicKeyB64: old.hints.sparkleEDKey ?? ""))
    #expect(Installer.shared.keyRotated(file, data: data, signature: sig, old: old, job: job))
    // 签名换成别的：不认
    #expect(!Installer.shared.keyRotated(file, data: data, signature: Data(repeating: 1, count: 64).base64EncodedString(), old: old, job: job))
    // 整条流程：核对、解包、验签、公证都过
    let info = UpdateInfo(source: .sparkle, version: "4.18.0", downloadURL: URL(string: e["UPKEEP_LIVE_URL"]!), edSignature: sig)
    let r = await Installer.shared.probe(old, info)
    #expect(r.ok, "\(r.detail) \(r.note ?? "")")
    print("probe:", r)
}

/// 网页给的文件名里带引号和分号：只能当文件名，不能被当成命令执行
@Test func archiveNameIsNeverRunAsCommand() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("site-\(UUID().uuidString)"), src = dir.appendingPathComponent("src")
    try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data("x".utf8).write(to: src.appendingPathComponent("a.txt"))
    let mark = "pwned-\(UUID().uuidString.prefix(6))"
    let dmg = dir.appendingPathComponent("a';cd $TMPDIR;touch \(mark);'.dmg"), plain = dir.appendingPathComponent("p.dmg")
    #expect(Shell.run("/usr/bin/hdiutil", ["create", "-srcfolder", src.path, "-volname", "T", plain.path], timeout: 60)?.status == 0)
    try FileManager.default.moveItem(at: plain, to: dmg)
    do { _ = try Installer.shared.extractApp(dmg, kind: .dmg, bundleID: "x.y", into: dir); Issue.record("里面没有 App，不该成功") }
    catch Installer.InstallError.appNotFoundInArchive {} catch { Issue.record("应当能打开、只是里面没有 App：\(error)") }
    #expect(!FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent(mark).path))
}

/// 总量超了：先进来的先删，这一次刚做的不删
@Test func overflowSparesWhatWasJustMade() {
    let t = Date()
    func i(_ n: String, _ ago: Double, _ s: Int64) -> (URL, Date, Int64) { (URL(fileURLWithPath: "/b/\(n)"), t.addingTimeInterval(-ago), s) }
    let l = [i("major", 5000, 900), i("mid", 3000, 50), i("new", 0, 200)]
    #expect(Installer.overflow(l, limit: 1000, sparing: ["new"]).map(\.lastPathComponent) == ["major"])
    #expect(Installer.overflow(l, limit: 100, sparing: ["new"]).map(\.lastPathComponent) == ["major", "mid"])
    #expect(Installer.overflow(l, limit: 5000, sparing: []).count == 0)
}

@Test func splitArmNameIsNotIntel() {
    let u = [URL(string: "https://github.com/a/b/releases/download/v1/App-mac-arm_64.dmg")!]
    #expect(GitHubSource.pick(u, arm: false) == nil)
    #expect(GitHubSource.pick(u, arm: true) == u[0])
}
