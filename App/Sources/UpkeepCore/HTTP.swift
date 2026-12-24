import Foundation

/// 用户在设置里填的代理。
public struct ProxyConfig: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case http, socks5 }
    public var kind: Kind
    public var host: String
    public var port: Int
    public init(kind: Kind, host: String, port: Int) { self.kind = kind; self.host = host; self.port = port }

    /// URLSessionConfiguration.connectionProxyDictionary 用的字典。HTTP 代理同时管 http 和 https。
    public var dictionary: [AnyHashable: Any] {
        switch kind {
        case .http:
            return [kCFNetworkProxiesHTTPEnable as String: 1, kCFNetworkProxiesHTTPProxy as String: host, kCFNetworkProxiesHTTPPort as String: port,
                    kCFNetworkProxiesHTTPSEnable as String: 1, kCFNetworkProxiesHTTPSProxy as String: host, kCFNetworkProxiesHTTPSPort as String: port]
        case .socks5:
            return [kCFNetworkProxiesSOCKSEnable as String: 1, kCFNetworkProxiesSOCKSProxy as String: host, kCFNetworkProxiesSOCKSPort as String: port]
        }
    }

    /// 交给 brew、curl 这类命令行工具的环境变量
    public var environment: [String: String] {
        let u = (kind == .http ? "http://" : "socks5h://") + "\(host):\(port)"
        return ["HTTP_PROXY": u, "HTTPS_PROXY": u, "ALL_PROXY": u, "http_proxy": u, "https_proxy": u, "all_proxy": u]
    }

    public var display: String { (kind == .http ? "HTTP " : "SOCKS5 ") + "\(host):\(port)" }
}

/// 网络请求：默认走系统代理（URLSession 默认行为）；设置里填了代理时，按「正在处理哪个 App」决定走不走。统一超时与 UA。
public enum HTTP {
    /// 当前这段异步代码在替哪个 App 查更新或下载（Checker、Installer 设置）；子任务自动继承。
    @TaskLocal public static var forApp: String? = nil

    /// 替某个 App 做事：里面的所有请求按这个 App 的代理设置走。
    public static func on<T>(_ bundleID: String?, _ body: () async throws -> T) async rethrows -> T {
        try await $forApp.withValue(bundleID) { try await body() }
    }

    /// 普通请求：单次 20 秒、整个 60 秒
    public static var session: URLSession { cached(.normal, Settings.shared.proxy(for: forApp)) }
    /// 下载安装包：单次等待 60 秒，整个下载最长 1 小时（之前整包 60 秒上限，大包必超时）。
    public static var downloadSession: URLSession { cached(.download, Settings.shared.proxy(for: forApp)) }

    public enum Purpose: Hashable, Sendable { case normal, download }
    private struct Key: Hashable { let purpose: Purpose; let proxy: ProxyConfig? }
    nonisolated(unsafe) private static var pool: [Key: URLSession] = [:]
    private static let lock = NSLock()

    static func cached(_ purpose: Purpose, _ proxy: ProxyConfig?) -> URLSession {
        lock.lock(); defer { lock.unlock() }
        let k = Key(purpose: purpose, proxy: proxy)
        if let s = pool[k] { return s }
        let s = make(purpose, proxy)
        pool[k] = s
        return s
    }

    public static func make(_ purpose: Purpose, _ proxy: ProxyConfig?) -> URLSession {
        let c = URLSessionConfiguration.default
        switch purpose {
        case .normal: c.timeoutIntervalForRequest = 20; c.timeoutIntervalForResource = 60
        case .download: c.timeoutIntervalForRequest = 60; c.timeoutIntervalForResource = 3600
        }
        c.httpAdditionalHeaders = ["User-Agent": "Upkeep/0.2 (macOS; +https://freshen.gatheon.com)"]
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        if let p = proxy { c.connectionProxyDictionary = p.dictionary }
        return URLSession(configuration: c)
    }

    /// 设置页的「试一下」：经这个代理取一次 GitHub，返回耗时或错误。
    public static func testProxy(_ p: ProxyConfig) async -> Result<TimeInterval, Error> {
        let s = make(.normal, p)
        defer { s.finishTasksAndInvalidate() }
        var req = URLRequest(url: URL(string: "https://github.com/")!)
        req.httpMethod = "HEAD"; req.timeoutInterval = 10
        let t = Date()
        do {
            let (_, resp) = try await s.data(for: req)
            if let h = resp as? HTTPURLResponse, h.statusCode >= 500 { throw StatusError(code: h.statusCode, url: req.url!) }
            return .success(Date().timeIntervalSince(t))
        } catch { return .failure(error) }
    }

    public struct StatusError: LocalizedError, CustomStringConvertible {
        public var errorDescription: String? { description }
        public let code: Int; public let url: URL
        public var description: String { "HTTP \(code) \(url.host ?? "")" }
    }

    public static func get(_ url: URL, timeout: TimeInterval = 20) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = FeedHealth.shared.timeout(for: url, normal: timeout)
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) }
        catch let e as URLError { FeedHealth.shared.record(url, error: e); throw e }
        FeedHealth.shared.record(url, error: nil)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            throw StatusError(code: h.statusCode, url: url)
        }
        return data
    }

    /// 依次尝试多个地址，返回第一个成功的。
    public static func getFirst(_ urls: [URL], timeout: TimeInterval = 20) async throws -> Data {
        var last: Error = URLError(.badURL)
        for u in urls {
            do { return try await get(u, timeout: timeout) } catch { last = error }
        }
        throw last
    }

    /// 目录这种「没有它就什么都查不了」的文件：先连第一处；它失败了马上换下一处，过了 headstart 还没下完就同时连下一处，谁先给出能用的就用谁。
    /// 原来 getFirst 要等第一处满 60 秒超时才换（12-25 遥测：新用户第一次检查约四分之一要 25 秒以上）。
    public static func race(_ urls: [URL], timeout: TimeInterval = 60, headstart: TimeInterval = 5, ok: @escaping @Sendable (Data) -> Bool = { !$0.isEmpty },
                            fetch: @escaping @Sendable (URL, TimeInterval) async throws -> Data = { try await HTTP.get($0, timeout: $1) }) async throws -> Data {
        enum Step: Sendable { case got(Data), failed, late(Int) }
        return try await withThrowingTaskGroup(of: Step.self) { g in
            var started = 0, running = 0
            func next() {
                guard started < urls.count else { return }
                let u = urls[started]; started += 1; running += 1
                let n = started
                g.addTask { if let d = try? await fetch(u, timeout), ok(d) { return .got(d) }; return .failed }
                if n < urls.count { g.addTask { try? await Task.sleep(nanoseconds: UInt64(headstart * 1e9)); return .late(n) } }
            }
            next()
            while let s = try await g.next() {
                switch s {
                case .got(let d): g.cancelAll(); return d
                case .failed: running -= 1; next(); if running == 0 { g.cancelAll(); throw URLError(.cannotLoadFromNetwork) }
                case .late(let n): if started == n { next() }
                }
            }
            throw URLError(.cannotLoadFromNetwork)
        }
    }
}

/// 有上限的并发执行。
public func concurrentMap<T: Sendable, R: Sendable>(_ items: [T], limit: Int, _ body: @escaping @Sendable (T) async -> R) async -> [R] {
    await withTaskGroup(of: (Int, R).self) { group in
        var results = [R?](repeating: nil, count: items.count)
        var next = 0
        func add(_ i: Int) { let it = items[i]; group.addTask { (i, await body(it)) } }
        while next < min(limit, items.count) { add(next); next += 1 }
        for await (i, r) in group {
            results[i] = r
            if next < items.count { add(next); next += 1 }
        }
        return results.map { $0! }
    }
}

/// 某些下载地址要带特定请求头才给文件：阿里云 OSS 防盗链要来源页（快贴：不带 Referer 一律 403），
/// 有的站只认浏览器 UA 或要 Cookie。Homebrew cask 的 url_specs 里写着这些，解析目录时登记，下载时按地址取。
/// 另外登记更新源写明的文件大小（Sparkle enclosure length），下载完核对，短了就整包重下。
public final class DownloadHints: @unchecked Sendable {
    public static let shared = DownloadHints()
    private let lock = NSLock()
    private var headers: [String: [String: String]] = [:]
    private var lengths: [String: Int64] = [:]

    static let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// cask url_specs → 请求头（referer / user_agent / cookies）
    public static func headers(fromURLSpecs s: [String: Any]) -> [String: String] {
        var h: [String: String] = [:]
        if let r = s["referer"] as? String, !r.isEmpty { h["Referer"] = r }
        if let ua = s["user_agent"] as? String, !ua.isEmpty {
            switch ua {
            case ":fake", ":browser", ":default": h["User-Agent"] = browserUA
            case ":curl": h["User-Agent"] = "curl/8.7.1"
            default: h["User-Agent"] = ua
            }
        }
        if let c = s["cookies"] as? [String: Any], !c.isEmpty {
            h["Cookie"] = c.keys.sorted().map { "\($0)=\(c[$0].map { "\($0)" } ?? "")" }.joined(separator: "; ")
        }
        return h
    }

    public func setHeaders(_ h: [String: String], for url: URL) {
        guard !h.isEmpty else { return }
        lock.lock(); headers[url.absoluteString] = h; lock.unlock()
    }
    public func headers(for url: URL) -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        return headers[url.absoluteString] ?? [:]
    }
    public func setLength(_ n: Int64, for url: URL) {
        guard n > 0 else { return }
        lock.lock(); lengths[url.absoluteString] = n; lock.unlock()
    }
    public func length(for url: URL) -> Int64? {
        lock.lock(); defer { lock.unlock() }
        return lengths[url.absoluteString]
    }
}

/// 连不上的更新源别每次都等满 20 秒（12-11 Air：每次检查 50～99 个源失败，检查拖到 1～3 分钟）。
/// 按主机记：上次超时或连不上的，下次只等 6 秒；一旦连上就恢复正常。记在缓存目录，跨次检查保留，7 天没碰过的忘掉。
public final class FeedHealth: @unchecked Sendable {
    public static let shared = FeedHealth(file: FeedHealth.defaultFile)
    public static let shortTimeout: TimeInterval = 6
    static var defaultFile: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.local.freshen").appendingPathComponent("feed-health.json")
    }
    private let file: URL?
    private let lock = NSLock()
    private var dead: [String: Date] = [:]
    private var loaded = false
    private var dirty = false
    /// 这次检查里超时（含缩短后的超时）的请求数，给 check_done 埋点
    private var timeouts = 0

    public init(file: URL?) { self.file = file }

    static func isDeadSign(_ e: URLError) -> Bool {
        [.timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed, .networkConnectionLost].contains(e.code)
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let f = file, let d = try? Data(contentsOf: f),
              let m = try? JSONDecoder().decode([String: Date].self, from: d) else { return }
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        dead = m.filter { $0.value > cutoff }
    }

    public func timeout(for url: URL, normal: TimeInterval) -> TimeInterval {
        guard let h = url.host else { return normal }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return dead[h] != nil ? min(normal, FeedHealth.shortTimeout) : normal
    }

    public func record(_ url: URL, error: URLError?) {
        guard let h = url.host else { return }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        if let e = error {
            if e.code == .timedOut { timeouts += 1 }
            if FeedHealth.isDeadSign(e) { dead[h] = Date(); dirty = true }
        } else if dead.removeValue(forKey: h) != nil { dirty = true }
    }

    /// 检查开始时清零计数；结束时取计数并落盘
    public func beginRun() { lock.lock(); timeouts = 0; lock.unlock() }
    public func endRun() -> Int {
        lock.lock(); defer { lock.unlock() }
        if dirty, let f = file, let d = try? JSONEncoder().encode(dead) {
            try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: f, options: .atomic)
            dirty = false
        }
        return timeouts
    }
}
