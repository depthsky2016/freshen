import Testing
import Foundation
@testable import UpkeepCore

private func box() throws -> String {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("finds-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d.resolvingSymlinksInPath().path
}

@Test func onlyTheUsersOwnFilesAreListed() {
    let h = "/Users/a"
    #expect(Finds.own(h + "/Movies/trip.mov", home: h))
    for p in ["/Library/Mail/x.mbox", "/.cache/m.bin", "/Dev/node_modules/a.node", "/Pictures/Photos Library.photoslibrary/originals/1.mov", "/Apps/Foo.app/Contents/big.dat"] { #expect(!Finds.own(h + p, home: h), "\(p)") }
    #expect(!Finds.own("/Users/ab/x.mov", home: h))
}

@Test func downloadedTwiceKeepsTheFirst() throws {
    let d = try box(); defer { try? FileManager.default.removeItem(atPath: d) }
    let same = Data(repeating: 7, count: 1_200_000), other = Data(repeating: 8, count: 1_200_000)
    for (n, c) in [("a.zip", same), ("a (1).zip", same), ("b.zip", other)] { try c.write(to: URL(fileURLWithPath: d + "/" + n)); Thread.sleep(forTimeInterval: 0.05) }
    try Data("tiny".utf8).write(to: URL(fileURLWithPath: d + "/c.txt")); try Data("tiny".utf8).write(to: URL(fileURLWithPath: d + "/c2.txt"))
    #expect(Finds.twice(in: d).map(\.name) == ["a (1).zip"])
}

@Test func twinsNeedSameNameToo() {
    let l = Finds.twins([("org.x.Flux", "Flux", "/Applications/Flux.app"), ("org.x.flux", "Flux", "/Users/a/Applications/Flux.app"), ("b", "Mindbox", "/Applications/Mindbox.app"), ("b", "Neatify", "/Applications/Neatify.app"), ("c", "C", "/Applications/C.app"), ("c", "C", "/Volumes/C/C.app")])
    #expect(l.map(\.name) == ["Flux"]); #expect(l.first?.paths.count == 2)
}

@Test func emptyingTrashLeavesLaterArrivals() throws {
    let h = try box(); defer { try? FileManager.default.removeItem(atPath: h) }
    let t = h + "/.Trash"
    try FileManager.default.createDirectory(atPath: t + "/old", withIntermediateDirectories: true)
    try Data(count: 10).write(to: URL(fileURLWithPath: t + "/old/1")); try Data(count: 10).write(to: URL(fileURLWithPath: t + "/new"))
    try Data(count: 10).write(to: URL(fileURLWithPath: h + "/keep"))
    #expect(Finds.trash(home: h) == nil)   // 太小不提
    #expect(Finds.empty(.init(names: ["old", "../keep", ".."], bytes: 10), home: h) <= 2)
    #expect(try FileManager.default.contentsOfDirectory(atPath: t) == ["new"])
    #expect(FileManager.default.fileExists(atPath: h + "/keep"))
}

@Test func changedFilesAreNotDiscarded() throws {
    let d = try box(); defer { try? FileManager.default.removeItem(atPath: d) }
    let p = d + "/a.bin"; try Data(repeating: 1, count: 100_000).write(to: URL(fileURLWithPath: p))
    #expect(Finds.discard([.init(path: p, bytes: 1, last: Date())]).isEmpty)
    #expect(FileManager.default.fileExists(atPath: p))
}
