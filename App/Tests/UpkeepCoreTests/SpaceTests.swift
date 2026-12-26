import Testing
import Foundation
@testable import UpkeepCore

private func tempHome() throws -> String {
    let h = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("space-\(UUID().uuidString)").path
    try FileManager.default.createDirectory(atPath: h + "/Library", withIntermediateDirectories: true)
    return h
}
private func put(_ p: String, bytes: Int = 6_000_000, days: Double = 60) throws {
    let u = URL(fileURLWithPath: p)
    try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(repeating: 7, count: bytes).write(to: u)
    let d = Date().addingTimeInterval(-days * 86400)
    try FileManager.default.setAttributes([.modificationDate: d], ofItemAtPath: p)
    try FileManager.default.setAttributes([.modificationDate: d], ofItemAtPath: u.deletingLastPathComponent().path)
}

private func plist(_ p: String, _ d: [String: Any] = ["NSWindow Frame main": "0 0 10 10"]) throws {
    try put(p, bytes: 1)
    try PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0).write(to: URL(fileURLWithPath: p))
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60 * 86400)], ofItemAtPath: p)
}

@Test func leftoversOnlyWhenTheWholeVendorIsGone() throws {
    let h = try tempHome(); defer { try? FileManager.default.removeItem(atPath: h) }
    let lib = h + "/Library/"
    try put(lib + "Application Support/com.gone.Paint/a.bin"); try plist(lib + "Preferences/com.gone.Paint.plist")
    try put(lib + "Application Support/com.here.Old/a.bin"); try plist(lib + "Preferences/com.here.Old.plist")      // 同一开发者还有别的 App
    try put(lib + "Application Support/com.fresh.App/a.bin", days: 3); try plist(lib + "Preferences/com.fresh.App.plist")   // 最近还在用
    try put(lib + "Caches/com.tool.cli/a.bin")                                                                                  // 只有缓存，看不出是 App
    try put(lib + "Application Support/com.outside.App/a.bin"); try plist(lib + "Preferences/com.outside.App.plist")   // 装在别处，系统认得
    try put(lib + "Application Support/com.cli.Sync/a.bin"); try plist(lib + "Preferences/com.cli.Sync.plist", ["token": "x"])      // 命令行工具也写设置
    try put(lib + "Application Support/com.apple.Thing/a.bin"); try plist(lib + "Preferences/com.apple.Thing.plist")
    let l = Space.leftovers(installed: ["com.here.New"], home: h, knows: { $0 == "com.outside.App" })
    #expect(l.map(\.id) == ["left:com.gone"])
    #expect(l.first?.urls.count == 2)
}

@Test func vendorKeepsSharedHostsApart() {
    #expect(Space.vendor("com.Foo.Bar.helper") == "com.foo")
    #expect(Space.vendor("io.github.alice.app") == "io.github.alice")
    #expect(Space.vendor("Readme.plist") == nil)
    #expect(Space.vendor("6N38VWS5BX.ru.app") == nil)
}

@Test func cachesSkipLinksMediaAndUserData() throws {
    let h = try tempHome(); defer { try? FileManager.default.removeItem(atPath: h) }
    let lib = h + "/Library/"
    try put(lib + "Caches/com.a.Chat/x"); try put(lib + "Application Support/Chat/Cache/x"); try put(lib + "Application Support/Chat/GPUCache/x", bytes: 9)
    try put(lib + "Application Support/Chat/Local State", bytes: 9); try put(lib + "Application Support/Chat/messages.db")
    let got = Set(Space.cacheFolders(id: "com.a.Chat", name: "Chat", home: h).map { $0.path.dropFirst(lib.count) })
    #expect(got == ["Caches/com.a.Chat", "Application Support/Chat/Cache", "Application Support/Chat/GPUCache"])
    // 缓存文件夹是指到别处的链接：不认，不会顺着清到用户的文件
    try put(h + "/Documents/precious/x")
    try FileManager.default.createSymbolicLink(atPath: lib + "Caches/com.b.Link", withDestinationPath: h + "/Documents/precious")
    #expect(Space.cacheFolders(id: "com.b.Link", name: "Link", home: h).isEmpty)
    #expect(Space.keepsMedia(id: "com.spotify.client", category: ""))
    #expect(Space.keepsMedia(id: "com.x.y", category: "public.app-category.music"))
    #expect(!Space.keepsMedia(id: "com.x.y", category: "public.app-category.business"))
}

@Test func clearEmptiesTheFolderButNotWhileOpen() throws {
    let h = try tempHome(); defer { try? FileManager.default.removeItem(atPath: h) }
    let dir = h + "/Library/Caches/com.a.Chat"
    try put(dir + "/x"); try put(h + "/Documents/keep")
    try FileManager.default.createSymbolicLink(atPath: dir + "/link", withDestinationPath: h + "/Documents")
    let i = Space.Item(id: "c", kind: .cache, name: "Chat", urls: [URL(fileURLWithPath: dir)], apps: ["/Users/x/Applications/Chat.app", "/Applications/Chat.app"])
    #expect(Space.clear(i, running: .init(apps: ["/Applications/Chat.app"], names: []), home: h) == 0)
    #expect(FileManager.default.fileExists(atPath: dir + "/x"))
    #expect(Space.clear(i, running: .init(apps: [], names: []), home: h) >= 6_000_000)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir).isEmpty)
    #expect(FileManager.default.fileExists(atPath: h + "/Documents/keep"))
    // 不是缓存的，这条路清不动
    let left = Space.Item(id: "l", kind: .leftover, name: "", urls: [URL(fileURLWithPath: h + "/Documents")])
    #expect(Space.clear(left, running: .init(apps: [], names: []), home: h) == 0)
}

@Test func oldInstallersOnly() throws {
    let h = try tempHome(); defer { try? FileManager.default.removeItem(atPath: h) }
    try put(h + "/Downloads/New.dmg"); try put(h + "/Downloads/report.pdf")
    #expect(Space.installers(home: h).isEmpty)   // 刚放进「下载」的不算，哪怕文件本身很旧
    #expect(Space.installers(home: h, now: Date().addingTimeInterval(8 * 86400)).map(\.name) == ["New.dmg"])
}

@Test func healthyMacHasNothingToSay() throws {
    var r = SystemHealth.Raw()
    #expect(SystemHealth.issues(r).isEmpty)   // 都没读到也不猜
    let plist = { (d: [String: Any]) in try PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0) }
    r.update = try plist(["RecommendedUpdates": [[String: Any]]()])
    r.fileVault = "FileVault is On."; r.gatekeeper = "assessments enabled"; r.sip = "System Integrity Protection status: enabled."
    r.timeMachine = try plist(["Destinations": [["SnapshotDates": [Date()]]]])
    r.power = Data(#"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"86%"}}]}"#.utf8)
    r.disk = try plist(["SMARTStatus": "Verified"]); r.bootDays = 5
    #expect(SystemHealth.issues(r).isEmpty)
    // 列成「正常」的只有真查到的；系统很久没查过更新，不说是最新的
    #expect(SystemHealth.fine(SystemHealth.Raw()).isEmpty)
    #expect(SystemHealth.fine(r) == [.securityUpdates, .diskEncrypted, .gatekeeper, .sip, .backup, .battery(percent: 86), .disk])
    r.update = try plist(["RecommendedUpdates": [[String: Any]](), "LastFullSuccessfulDate": Date().addingTimeInterval(-86400)])
    #expect(SystemHealth.fine(r).first == .upToDate)
    r.update = try plist(["LastFullSuccessfulDate": Date().addingTimeInterval(-40 * 86400)])
    #expect(SystemHealth.fine(r).first == .securityUpdates)
}

@Test func eachProblemIsNamed() throws {
    var r = SystemHealth.Raw()
    let plist = { (d: [String: Any]) in try PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0) }
    r.update = try plist(["RecommendedUpdates": [["Display Name": "Command Line Tools", "Display Version": "27"], ["Display Name": "macOS Tahoe 27.4", "Display Version": "27.4"]], "CriticalUpdateInstall": false])
    r.fileVault = "FileVault is Off."; r.gatekeeper = "assessments disabled"; r.sip = "System Integrity Protection status: disabled."
    r.timeMachine = try plist(["AutoBackup": false])
    r.power = Data(#"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health":"Fair","sppower_battery_health_maximum_capacity":"71%"}}]}"#.utf8)
    r.disk = try plist(["SMARTStatus": "Failing"]); r.bootDays = 44
    #expect(SystemHealth.issues(r) == [.macUpdate("macOS Tahoe 27.4"), .securityUpdatesOff, .diskNotEncrypted, .gatekeeperOff, .sipOff, .noBackup, .battery(percent: 71), .diskFailing, .restart(days: 44)])
    #expect(SystemHealth.fine(r).isEmpty)
}

@Test func leftoverRecordStaysReadableByOlderVersions() throws {
    var r = Record(app: InstalledApp(path: "/x", name: "X", bundleID: "", version: "—", build: "", minimumSystem: nil, hints: .init()), to: "—", initiator: .manual, source: nil)
    r.kind = .uninstall; r.leftover = true
    let s = String(decoding: try RecordStore.encoder.encode([r]), as: UTF8.self)
    #expect(s.contains("\"uninstall\"") && s.contains("\"leftover\" : true"))
}

/// 真的走一遍备份和放回。要在临时主目录里跑：CFFIXED_USER_HOME=<空目录> UPKEEP_SPACE_LIVE=1，平时跳过
@Test(.enabled(if: ProcessInfo.processInfo.environment["UPKEEP_SPACE_LIVE"] != nil && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil))
func leftoverGoesToBackupAndComesBack() throws {
    let h = NSHomeDirectory(), lib = h + "/Library/"
    try #require(h.contains("/scratchpad/") || h.contains("/T/"))   // 只许在临时目录里跑
    try put(lib + "Application Support/com.gone.Paint/a.bin"); try plist(lib + "Preferences/com.gone.Paint.plist")
    let i = try #require(Space.leftovers(installed: [], home: h, knows: { _ in false }).first)
    #expect(throws: (any Error).self) { try Installer.shared.clearLeftover(i, knows: { $0 == "com.gone.Paint" }) }   // 刚装回来的不动
    let r = try Installer.shared.clearLeftover(i)
    #expect(!FileManager.default.fileExists(atPath: lib + "Application Support/com.gone.Paint"))
    #expect(r.canRollBack && r.leftover == true)
    // 带着「留满 3 天」的标记，总量淘汰不碰它
    #expect(FileManager.default.fileExists(atPath: try #require(r.backupPath) + "/" + Installer.keepMark))
    Installer.shared.pruneBackups()
    #expect(FileManager.default.fileExists(atPath: try #require(r.backupPath)))
    // 原处又长出新的：不盖，备份不丢
    try put(lib + "Preferences/com.gone.Paint.plist", bytes: 5)
    #expect(throws: (any Error).self) { try Installer.shared.restoreUninstall(r.id) }
    #expect(FileManager.default.fileExists(atPath: lib + "Application Support/com.gone.Paint/a.bin"))
    #expect(FileManager.default.fileExists(atPath: try #require(r.backupPath)))
    try FileManager.default.removeItem(atPath: lib + "Preferences/com.gone.Paint.plist")
    _ = try Installer.shared.restoreUninstall(r.id)
    #expect((try FileManager.default.attributesOfItem(atPath: lib + "Preferences/com.gone.Paint.plist")[.size] as? Int) ?? 0 > 20)
    #expect(RecordStore.shared.all().first { $0.id == r.id }?.rolledBackAt != nil)
}

@Test func scriptedToolsCountAsRunning() {
    let n = Space.Running.names("/bin/bash /opt/homebrew/bin/brew upgrade\n/usr/bin/python3 /usr/local/bin/pip3 install x\n/usr/sbin/cfprefsd agent\n")
    #expect(n.isSuperset(of: ["brew", "pip3", "cfprefsd"]))
}

@Test func batteryAndStaleUpdateDontContradict() throws {
    var r = SystemHealth.Raw(); r.os = "27.4"
    r.power = Data(#"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health":"Fair","sppower_battery_health_maximum_capacity":"86%"}}]}"#.utf8)
    r.update = try PropertyListSerialization.data(fromPropertyList: ["RecommendedUpdates": [["Display Name": "macOS Tahoe 27.4", "Display Version": "27.4"]]], format: .binary, options: 0)
    #expect(SystemHealth.issues(r) == [.battery(percent: nil)])
}

@Test func sharedCacheNeedsBothAppsClosed() throws {
    let h = try tempHome(); defer { try? FileManager.default.removeItem(atPath: h) }
    try put(h + "/Library/Caches/com.a.Chat/x", bytes: 101_000_000)
    let l = Space.caches(["/A/Chat.app", "/B/Chat.app"].map { InstalledApp(path: $0, name: "Chat", bundleID: "com.a.Chat", version: "1", build: "1", minimumSystem: nil, hints: .init()) }, home: h)
    #expect(l.count == 1 && l.first?.apps == ["/A/Chat.app", "/B/Chat.app"])
    #expect(Space.Running(apps: ["/B/Chat.app"], names: []).blocks(try #require(l.first)))
}
