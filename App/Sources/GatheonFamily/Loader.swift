import Foundation

/// 取表：取到后隔一小段再取（默认 15 分钟，表里 `spot_policy.refresh_minutes` 可调，5 分钟到 1 天）；没取到隔 1 分钟可再试（国行 iPhone 首次启动要先点「允许使用无线数据」，第一次请求必然失败）；取不到用上次缓存，没有缓存用随包带的一份。
public final class FamilyRegistryLoader: @unchecked Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    public static let defaultURL = URL(string: "https://gatheon.com/family/v1.json")!
    /// 表里没写间隔时用这个。活动当天上表，开着应用的人一刻钟内就该看到
    public static let minInterval: TimeInterval = 15 * 60
    public static let intervalRange: ClosedRange<TimeInterval> = (5 * 60)...(24 * 3600)
    public static let retryInterval: TimeInterval = 60

    private let url: URL
    private let directory: URL
    private let bundled: Data?
    private let fetch: Fetch
    private let now: @Sendable () -> Date
    private let lock = NSLock()

    /// - Parameters:
    ///   - directory: 缓存目录（存 registry.json 与 attempt.txt）
    ///   - bundled: 随包带的兜底表原始 JSON
    public init(directory: URL, bundled: Data?, url: URL = FamilyRegistryLoader.defaultURL,
                now: @escaping @Sendable () -> Date = { Date() }, fetch: @escaping Fetch = FamilyRegistryLoader.urlSessionFetch) {
        self.directory = directory; self.bundled = bundled; self.url = url; self.now = now; self.fetch = fetch
    }

    public static let urlSessionFetch: Fetch = { url in
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpShouldHandleCookies = false     // 公开静态文件，不带任何标识
        req.setValue(nil, forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession(configuration: .ephemeral).data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    private var cacheFile: URL { directory.appendingPathComponent("registry.json") }
    /// 存「最早哪一刻可以再取」。老版本的 attempt.txt 不再读：升级上来的人第一次回到前台就取一次，不用再等满一天
    private var nextFile: URL { directory.appendingPathComponent("next.txt") }

    /// 两次取表之间隔多久：以手上这份表写的为准，没写或写坏了用默认
    public func interval() -> TimeInterval {
        guard let m = current()?.spotPolicy?.all.refreshMinutes, m > 0 else { return Self.minInterval }
        return min(max(m * 60, Self.intervalRange.lowerBound), Self.intervalRange.upperBound)
    }

    /// 立即可用的表：缓存 → 随包。同步、不联网。
    public func current() -> FamilyRegistry? {
        lock.lock(); defer { lock.unlock() }
        if let d = try? Data(contentsOf: cacheFile), let r = try? FamilyRegistry.decode(d) { return r }
        if let b = bundled, let r = try? FamilyRegistry.decode(b) { return r }
        return nil
    }

    /// 还没到下次可取的时刻则不取。返回是否真的发起了请求。
    @discardableResult
    public func refreshIfNeeded() async -> Bool {
        guard shouldAttempt() else { return false }
        markNext(in: Self.retryInterval)     // 取到之前只占 1 分钟：取到一半 App 被关掉，下次打开还能取
        do {
            let data = try await fetch(url)
            let r = try FamilyRegistry.decode(data)                  // 解析不过就不覆盖缓存
            if r.version == 1, !r.products.isEmpty {
                lock.lock()
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? data.write(to: cacheFile, options: .atomic)
                lock.unlock()
            }
            markNext(in: interval())          // 用刚取到的这份表里写的间隔
        } catch { markNext(in: Self.retryInterval) }
        return true
    }

    func shouldAttempt() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let s = try? String(contentsOf: nextFile, encoding: .utf8), let t = TimeInterval(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return true }
        let n = now().timeIntervalSince1970
        return n >= t || t - n > Self.intervalRange.upperBound      // 时钟被往回拨过也不会卡死
    }

    private func markNext(in seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? String(now().timeIntervalSince1970 + seconds).write(to: nextFile, atomically: true, encoding: .utf8)
    }
}
