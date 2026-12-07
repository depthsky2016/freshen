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
        req.timeoutInterval = timeout
        let (data, resp) = try await session.data(for: req)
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
