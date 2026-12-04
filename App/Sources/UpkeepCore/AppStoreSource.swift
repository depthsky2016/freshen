import Foundation

/// App Store：按 Bundle ID 批量查 iTunes lookup，先查中国区，查不到的再查美区。
public enum AppStoreSource {
    public struct Hit: Sendable { public let version: String; public let url: URL?; public let releaseDate: Date?; public var notes: String? = nil }

    public static func lookup(_ bundleIDs: [String], countries: [String] = ["cn", "us"]) async -> [String: Hit] {
        var found: [String: Hit] = [:]
        var pending = Array(Set(bundleIDs))
        for country in countries where !pending.isEmpty {
            let chunks = stride(from: 0, to: pending.count, by: 50).map { Array(pending[$0..<min($0 + 50, pending.count)]) }
            let results = await concurrentMap(chunks, limit: 4) { chunk -> [String: Hit] in
                await fetch(chunk, country: country)
            }
            for r in results { found.merge(r) { a, _ in a } }
            pending = pending.filter { found[$0] == nil }
        }
        return found
    }

    static func fetch(_ ids: [String], country: String) async -> [String: Hit] {
        var comps = URLComponents(string: "https://itunes.apple.com/lookup")!
        comps.queryItems = [.init(name: "bundleId", value: ids.joined(separator: ",")),
                            .init(name: "country", value: country),
                            .init(name: "entity", value: "macSoftware")]
        guard let url = comps.url, let data = try? await HTTP.get(url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["results"] as? [[String: Any]] else { return [:] }
        var out: [String: Hit] = [:]
        for r in results {
            guard let b = r["bundleId"] as? String, let v = r["version"] as? String else { continue }
            out[b] = Hit(version: v, url: (r["trackViewUrl"] as? String).flatMap(URL.init(string:)),
                         releaseDate: (r["currentVersionReleaseDate"] as? String).flatMap { ISO8601DateFormatter.flexible($0) },
                         notes: (r["releaseNotes"] as? String).flatMap { ReleaseNotes.plainText($0) })
        }
        return out
    }
}
