import Foundation
@testable import UpkeepCore

/// 测试用的镜像都从这里造。几张一起造时，hdiutil 会报成功却把盘留在系统里（2027-01-01 实测六张漏一张），
/// 接着挂载就回「资源暂时不可用」，查残留的测试也会误报。XCTest 和 Swift Testing 是两个进程，所以用文件锁排队，造完再核一遍。
func makeImage(_ dmg: URL, from src: URL, name: String) -> Bool {
    let fd = open(FileManager.default.temporaryDirectory.appendingPathComponent("upkeep-tests-hdiutil.lock").path, O_CREAT | O_RDWR, 0o600)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    flock(fd, LOCK_EX)
    guard Shell.run("/usr/bin/hdiutil", ["create", "-quiet", "-srcfolder", src.path, "-volname", name, dmg.path], timeout: 100)?.status == 0 else { return false }
    for _ in 0..<5 {
        guard let dev = attachedDevice(dmg) else { return true }
        _ = Shell.run("/usr/bin/hdiutil", ["detach", "-force", dev], timeout: 30)
    }
    return attachedDevice(dmg) == nil
}

/// 这张镜像现在挂在哪个盘号上
private func attachedDevice(_ dmg: URL) -> String? {
    guard let out = Shell.run("/usr/bin/hdiutil", ["info", "-plist"], timeout: 30)?.stdout,
          let root = try? PropertyListSerialization.propertyList(from: Data(out.utf8), format: nil) as? [String: Any], let images = root["images"] as? [[String: Any]] else { return nil }
    let tail = dmg.pathComponents.suffix(2).joined(separator: "/")
    guard let hit = images.first(where: { ($0["image-path"] as? String)?.hasSuffix(tail) == true }), let all = hit["system-entities"] as? [[String: Any]] else { return nil }
    return all.compactMap { $0["dev-entry"] as? String }.min { $0.count == $1.count ? $0 < $1 : $0.count < $1.count }
}
