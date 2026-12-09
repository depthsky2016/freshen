import XCTest
@testable import UpkeepCore

/// 0.8.12：失败率归因（12-09，近 28 天 0.8.6 起的失败里超时 + 下载类占 81%）。
/// 下载自动重试并断点续传、同时最多下 3 个；拦下类和更新页「要你决定」同口径记 blocked。
final class DownloadRetryTests: XCTestCase {
    func testBlockedMatchesNeedsYourOK() {
        XCTAssertEqual(TelemetryEvent.result(Installer.InstallError.notarizationUnchecked), .blocked)
        XCTAssertEqual(TelemetryEvent.result(Installer.InstallError.bundleMismatch("x")), .blocked)
        XCTAssertEqual(TelemetryEvent.result(Installer.InstallError.renamed(name: "X", id: "x")), .blocked)
        XCTAssertEqual(TelemetryEvent.result(Installer.InstallError.checksumMismatch), .failed)
        XCTAssertEqual(TelemetryEvent.result(Installer.InstallError.network(host: "h", why: .timedOut)), .failed)
        // 新版没签名：「仍然更新」不给，再试也一样，按「跳过这一版」处理
        XCTAssertTrue(Installer.InstallError.teamMismatch(old: "A", new: L10n.t("没有开发者签名", "unsigned")).isPermanent)
        XCTAssertFalse(Installer.InstallError.teamMismatch(old: "A", new: "B").isPermanent)
    }

    func testNetworkReasons() {
        XCTAssertEqual(TelemetryEvent.reason(Installer.InstallError.network(host: "h", why: .timedOut)), .timeout)
        XCTAssertEqual(TelemetryEvent.reason(Installer.InstallError.network(host: "h", why: .dropped)), .download)
        XCTAssertEqual(NetworkWhy(URLError(.timedOut)), .timedOut)
        XCTAssertEqual(NetworkWhy(URLError(.cannotConnectToHost)), .unreachable)
        XCTAssertEqual(NetworkWhy(URLError(.networkConnectionLost)), .dropped)
        XCTAssertTrue(Installer.retriable(.timedOut))
        XCTAssertTrue(Installer.retriable(.networkConnectionLost))
        XCTAssertFalse(Installer.retriable(.badURL))
        XCTAssertFalse(Installer.InstallError.network(host: "h", why: .timedOut).isSecurity)   // 还会走 brew 兜底
        XCTAssertTrue(Installer.InstallError.network(host: "dl.example.com", why: .timedOut).description.contains("dl.example.com"))
    }

    func testGateLimitsConcurrency() async {
        let gate = AsyncGate(3)
        let peak = Peak()
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<10 {
                g.addTask {
                    await gate.acquire()
                    peak.enter()
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    peak.leave()
                    gate.release()
                }
            }
        }
        XCTAssertEqual(peak.max, 3)
    }

    /// 本机起一个小服务：第一次连上就掐断，第二次返回 503，第三次正常给文件。下载应自己重试到成功。
    func testDownloadRetriesUntilSuccess() async throws {
        let port = Int.random(in: 40000..<50000)
        let script = """
        import socket, sys
        s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", \(port))); s.listen(5)
        body = b"x" * 200000
        n = 0
        while n < 3:
            c, _ = s.accept(); c.recv(65536); n += 1
            if n == 1: c.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, b"\\x01\\x00\\x00\\x00\\x00\\x00\\x00\\x00"); c.close(); continue
            if n == 2: c.sendall(b"HTTP/1.1 503 Busy\\r\\nContent-Length: 0\\r\\nConnection: close\\r\\n\\r\\n"); c.close(); continue
            c.sendall(b"HTTP/1.1 200 OK\\r\\nContent-Length: %d\\r\\nConnection: close\\r\\n\\r\\n" % len(body) + body); c.close()
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-c", script]
        try p.run()
        defer { p.terminate() }
        try await Task.sleep(nanoseconds: 800_000_000)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let t = Date()
        let f = try await Installer.shared.download(URL(string: "http://127.0.0.1:\(port)/Foo.zip")!, to: dir) { _ in }
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: f.path)[.size] as? Int), 200000)
        // 503 那次一定等过一轮（≥ 3 秒）；掐断那次系统有时自己就重连了，不计时
        XCTAssertGreaterThan(Date().timeIntervalSince(t), 2.5)
    }
}

final class Peak: @unchecked Sendable {
    private let lock = NSLock()
    private var now = 0
    private(set) var max = 0
    func enter() { lock.lock(); now += 1; max = Swift.max(max, now); lock.unlock() }
    func leave() { lock.lock(); now -= 1; lock.unlock() }
}
