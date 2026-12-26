import Testing
import Foundation
import AppKit
@testable import UpkeepCore

@Test func onlyInstallerDisksAreOffered() throws {
    func img(_ path: String, _ mount: String?, writeable: Bool = false) -> [String: Any] {
        ["image-path": path, "writeable": writeable, "system-entities": [["dev-entry": "/dev/disk9"], mount.map { ["dev-entry": "/dev/disk9s1", "mount-point": $0] } ?? ["dev-entry": "/dev/disk9s1"]]]
    }
    let d = try PropertyListSerialization.data(fromPropertyList: ["images": [
        img("/Users/a/Downloads/T3.dmg", "/Volumes/T3"), img("/Users/a/Work.dmg", "/Volumes/Work", writeable: true), img("/Users/a/Photos.dmg", "/Volumes/Photos"),
        img("/System/Library/x.dmg", "/Volumes/Sys"), img("/Users/a/sim.dmg", "/Library/Developer/x"), img("/Users/a/none.dmg", nil), img("/Users/a/v.sparsebundle", "/Volumes/V")]], format: .xml, options: 0)
    let l = Chores.disks(info: d) { $0 == "/Volumes/Photos" ? ["a.jpg"] : ["T3.app", "Applications"] }
    #expect(l == [.init(name: "T3", mount: "/Volumes/T3", dev: "/dev/disk9")])
    #expect(Chores.disks(info: Data("x".utf8)) { _ in [] }.isEmpty)
}

@Test func awakeNeedsTwoHoursAndSkipsToolsMadeForIt() {
    let now = Date(); func t(_ h: Double) -> Date { now.addingTimeInterval(-h * 3600) }
    let l = Chores.awake([("/Applications/A.app", "a", t(1)), ("/Applications/A.app", "a", t(6.7)), ("/Applications/B.app", "b", t(1.9)), ("/Applications/Amphetamine.app", "com.if.Amphetamine", t(9)), ("/System/X.app", "x", t(9))], now: now)
    #expect(l.map(\.app) == ["/Applications/A.app"])
    #expect(l.first?.hours(now) == 6)
}

@Test func intelMeansNoAppleSiliconCode() {
    let x = NSBundleExecutableArchitectureX86_64, a = NSBundleExecutableArchitectureARM64
    #expect(Chores.onlyIntel([x])); #expect(!Chores.onlyIntel([x, a])); #expect(!Chores.onlyIntel([a])); #expect(!Chores.onlyIntel([]))
}

@Test func autoQuitIsStricterThanTheButton() async {
    let now = Date()
    func r(_ h: Double, windows: Bool = false, cores: Double = 0, id: String = "com.microsoft.edgemac", awake: Bool = false, visible: Bool = false) -> Bool {
        AutoQuit.ready(.init(path: "/Applications/None.app", id: id, visible: visible, awake: awake, used: now.addingTimeInterval(-h * 3600)), windows: windows, cores: cores, now: now)
    }
    #expect(r(3.1)); #expect(!r(2.9)); #expect(!r(9, windows: true)); #expect(!r(9, cores: 0.2)); #expect(!r(9, id: "com.tencent.xinWeChat")); #expect(!r(9, awake: true)); #expect(!r(9, visible: true))
    #expect(!AutoQuit.ready(.init(path: "/Applications/None.app", id: "a.b"), windows: false, cores: 0, now: now))
    // 刚开始看着，不知道之前有没有人用
    #expect(await AutoQuit.look([(1, "/Applications/None.app", "a.b", nil, false)], touched: [:], since: now).isEmpty)
}

@Test func deletedAppsLeaveFilesWeCanNameRightAway() throws {
    let h = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("gone-\(UUID().uuidString)").path, lib = h + "/Library/Application Support/"
    defer { try? FileManager.default.removeItem(atPath: h) }
    for id in ["com.justgone.App", "com.never.Seen", "com.still.Here"] {
        try FileManager.default.createDirectory(atPath: lib + id, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 6_000_000).write(to: URL(fileURLWithPath: lib + id + "/a"))
    }
    let suite = "gone-\(UUID().uuidString)", d = UserDefaults(suiteName: suite)!
    defer { d.removePersistentDomain(forName: suite) }
    #expect(Space.removed(now: ["com.justgone.App", "com.still.Here"], store: d).isEmpty)
    let gone = Space.removed(now: ["com.still.Here"], store: d)
    #expect(gone == ["com.justgone.App"])
    #expect(Space.leftovers(installed: ["com.still.Here"], gone: gone, home: h, knows: { _ in false }).map(\.id) == ["left:com.justgone"])
    #expect(Space.leftovers(installed: ["com.still.Here"], gone: gone, home: h, knows: { _ in true }).isEmpty)
    // 又装回来了
    #expect(Space.removed(now: ["com.justgone.App", "com.still.Here"], store: d).isEmpty)
}

/// 装完的盘一定要推掉：看系统里还有没有这一张
@Test func diskIsGoneAfterUnpacking() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("site-\(UUID().uuidString)"), src = dir.appendingPathComponent("src"), dmg = dir.appendingPathComponent("q.dmg")
    try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data("x".utf8).write(to: src.appendingPathComponent("a.txt"))
    #expect(Shell.run("/usr/bin/hdiutil", ["create", "-srcfolder", src.path, "-volname", "Q", dmg.path], timeout: 100)?.status == 0)
    _ = try? Installer.shared.extractApp(dmg, kind: .dmg, bundleID: "x.y", into: dir)
    let info = Shell.run("/usr/bin/hdiutil", ["info"], timeout: 30)?.stdout ?? ""
    #expect(!info.isEmpty && !info.contains(dir.lastPathComponent))
}
