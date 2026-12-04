import Foundation

/// 网络请求：走系统代理（URLSession 默认行为），统一超时与 UA。
public enum HTTP {
    public static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 60
        c.httpAdditionalHeaders = ["User-Agent": "Upkeep/0.1 (macOS; +https://freshen.gatheon.com)"]
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// 下载安装包：单次等待 60 秒，整个下载最长 1 小时（之前整包 60 秒上限，大包必超时）。
    public static let downloadSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 3600
        c.httpAdditionalHeaders = ["User-Agent": "Upkeep/0.2 (macOS; +https://freshen.gatheon.com)"]
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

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
