import Foundation

/// 上一次检查的结果，落在本机（2026-12-24 作者「打开之后就进行一次全面检索，这个速度太慢了」）。
/// 原来常新不留结果：每次打开都从空白开始把所有 App 联网查一遍，本机 650 个 App 要 30～45 秒，查完之前窗口里什么都没有。
/// 现在打开先把上次的结果摆出来，再对照本机现状：没变的 App 沿用上次的结论，只查装了新的、换了版本的；
/// 上次检查太久以前的，整轮在后台重查，查完换上，期间照常能看能点。
public struct CheckSnapshot: Codable, Sendable {
    public var date: Date
    public var results: [CheckResult]
    /// 哪一版常新查的。换了版本，找安装包的办法可能变了，旧结论不能接着用（12-26：0.11 查出的「到官网更新」在 0.12 里挂了一下午）
    public var by: String?
    public init(date: Date, results: [CheckResult], by: String? = CheckCache.build) { self.date = date; self.results = results; self.by = by }
}

public enum CheckCache {
    public static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    public static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.local.freshen").appendingPathComponent("last-check.json")
    }

    /// 这么久以内查过的算新鲜，打开时不整轮重查（和开着时的定时检查同一个间隔）
    public static let freshFor: TimeInterval = 6 * 3600
    /// 超过这么久的不拿出来给人看：一个月前的「有新版本」多半早就不对了
    public static let maxAge: TimeInterval = 30 * 86400

    public static func load(file: URL = defaultFile, now: Date = Date()) -> CheckSnapshot? {
        guard let d = try? Data(contentsOf: file),
              let s = try? JSONDecoder().decode(CheckSnapshot.self, from: d),
              !s.results.isEmpty, now.timeIntervalSince(s.date) < maxAge, s.date <= now.addingTimeInterval(60) else { return nil }
        return s
    }

    public static func save(_ results: [CheckResult], date: Date, file: URL = defaultFile) {
        guard !results.isEmpty, let d = try? JSONEncoder().encode(CheckSnapshot(date: date, results: results)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: file, options: .atomic)
    }

    public struct Diff: Sendable {
        /// 和上次一样的：沿用上次的结论
        public var keep: [CheckResult] = []
        /// 新装的、换了版本的：要重新查
        public var recheck: [InstalledApp] = []
        /// 上次有、现在没了的个数
        public var removed = 0
        /// 没了的那几个（路径）
        public var gone: Set<String> = []
        public var changed: Bool { !recheck.isEmpty || removed > 0 }
    }

    /// 上次的结果对照本机现状。同一个位置、同一个 Bundle ID、版本和构建号都没变，才算没变。
    public static func diff(cached: [CheckResult], now: [InstalledApp]) -> Diff {
        let old = Dictionary(cached.map { ($0.app.path, $0) }, uniquingKeysWith: { a, _ in a })
        var d = Diff()
        var seen = Set<String>()
        for app in now {
            seen.insert(app.path)
            if let c = old[app.path], c.app.bundleID == app.bundleID, c.app.version == app.version, c.app.build == app.build {
                d.keep.append(c)
            } else {
                d.recheck.append(app)
            }
        }
        d.gone = Set(old.keys.filter { !seen.contains($0) })
        d.removed = d.gone.count
        return d
    }
}
