import Foundation
import CoreServices

/// 卸载页要的两个数：App 本体占多大、上次打开是什么时候（12-08 作者「卸载的模块功能更明显一些」）。
/// 大小要遍历整个 .app，几百个 App 首次要几秒，所以按「路径 + 版本 + 构建号」缓存到本机，版本变了才重算。
public struct AppFootprint: Codable, Sendable, Hashable {
    public let bytes: Int64
    /// Spotlight 记的上次打开时间；Spotlight 关着或从没记录过时为 nil（此时不说「很久没打开」）
    public let lastUsed: Date?

    public init(bytes: Int64, lastUsed: Date?) { self.bytes = bytes; self.lastUsed = lastUsed }

    /// 上次打开距今的天数；没有记录为 nil
    public func idleDays(now: Date = Date()) -> Int? {
        guard let d = lastUsed else { return nil }
        return max(0, Calendar.current.dateComponents([.day], from: d, to: now).day ?? 0)
    }

    /// 算「很久没打开」的门槛：90 天
    public static let idleThreshold = 90

    public static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    // MARK: 大小缓存

    struct Entry: Codable { let version: String; let build: String; let bytes: Int64 }

    static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen/app-sizes.json")
    }

    /// 逐个算，每算完一批回调一次（界面边算边出数）。上次打开时间每次都重新取，不进缓存。
    public static func measure(_ apps: [InstalledApp], progress: @escaping @Sendable ([String: AppFootprint]) -> Void) -> [String: AppFootprint] {
        var cache = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: cacheURL))) ?? [:]
        var out: [String: AppFootprint] = [:]
        var pending: [String: AppFootprint] = [:]
        // 先出缓存里有的
        for a in apps {
            if let e = cache[a.path], e.version == a.version, e.build == a.build {
                out[a.path] = AppFootprint(bytes: e.bytes, lastUsed: lastUsed(a.url))
            }
        }
        if !out.isEmpty { progress(out) }
        for a in apps where out[a.path] == nil {
            let b = Installer.size(of: a.url)
            cache[a.path] = Entry(version: a.version, build: a.build, bytes: b)
            let f = AppFootprint(bytes: b, lastUsed: lastUsed(a.url))
            out[a.path] = f
            pending[a.path] = f
            if pending.count >= 20 { progress(pending); pending = [:] }
        }
        if !pending.isEmpty { progress(pending) }
        // 卸掉了的不留在缓存里
        let alive = Set(apps.map(\.path))
        cache = cache.filter { alive.contains($0.key) }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(cache).write(to: cacheURL, options: .atomic)
        return out
    }
}
