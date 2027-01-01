import XCTest
import Network
import GatheonFamily

/// 取线上推荐表：没网用随包表、间隔内不再取、请求里没有多余的头。
final class FamilyTableTests: XCTestCase {
    private var dir: URL!
    private let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Family")

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("family-table-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func bundled() throws -> Data { try Data(contentsOf: resources.appendingPathComponent("family-spot-v1.json")) }

    func testOfflineUsesBundledTable() async throws {
        let loader = FamilyRegistryLoader(directory: dir, bundled: try bundled(), fetch: { _ in throw URLError(.notConnectedToInternet) })
        await loader.refreshIfNeeded()
        XCTAssertNotNil(loader.current()?.products["upkeep"])
    }

    func testBundledTableHasIconsAndNoPreviewSwitch() throws {
        XCTAssertFalse(String(decoding: try bundled(), as: UTF8.self).contains("preview_testflight"))
        let table = try FamilyRegistry.decode(try bundled())
        for key in table.products.keys {
            XCTAssertTrue(FileManager.default.fileExists(atPath: resources.appendingPathComponent("family-icons/\(key).png").path), key)
        }
    }

    func testFetchedTableIsFetchedAgainOnlyAfterTheInterval() async throws {
        let data = try bundled()
        let calls = Counter()
        let start = Date()
        func loader(after: TimeInterval) -> FamilyRegistryLoader {
            FamilyRegistryLoader(directory: dir, bundled: nil, now: { start.addingTimeInterval(after) }, fetch: { _ in calls.add(); return data })
        }
        await loader(after: 0).refreshIfNeeded()
        let interval = loader(after: 0).interval()
        await loader(after: interval - 60).refreshIfNeeded()
        XCTAssertEqual(calls.value, 1)
        XCTAssertNotNil(loader(after: interval - 60).current())
        await loader(after: interval + 60).refreshIfNeeded()
        XCTAssertEqual(calls.value, 2)
    }

    /// 本机起一个只收两次请求的服务，看套件默认的取法实际发了什么。第一次回应里塞一个 Cookie，第二次不许带回来
    func testRequestCarriesOnlySystemHeaders() async throws {
        let server = try HeaderServer()
        defer { server.stop() }
        let port = try await server.start()
        let url = URL(string: "http://127.0.0.1:\(port)/family/v1.json")!
        _ = try await FamilyRegistryLoader.urlSessionFetch(url)
        _ = try await FamilyRegistryLoader.urlSessionFetch(url)
        let requests = server.requests
        XCTAssertEqual(requests.count, 2)
        let allowed: Set<String> = ["host", "user-agent", "accept", "accept-language", "accept-encoding", "connection", "cache-control", "pragma", "priority"]
        for r in requests {
            print("FAMILY-REQUEST\n" + r)
            XCTAssertTrue(r.hasPrefix("GET /family/v1.json HTTP/1.1"), r)
            let names = r.components(separatedBy: "\r\n").dropFirst().compactMap { $0.split(separator: ":").first.map { $0.lowercased() } }
            XCTAssertEqual(Set(names).subtracting(allowed), [], r)
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func add() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}

private final class HeaderServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "header-server")
    private var seen: [String] = []
    var requests: [String] { queue.sync { seen } }

    init() throws { listener = try NWListener(using: .tcp) }

    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            c.start(queue: self.queue)
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                self.seen.append(String(decoding: data ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
                let reply = "HTTP/1.1 200 OK\r\nSet-Cookie: id=abc; Path=/; Max-Age=3600\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
                c.send(content: Data(reply.utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
        return try await withCheckedThrowingContinuation { done in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: listener.stateUpdateHandler = nil; done.resume(returning: listener.port!.rawValue)
                case .failed(let e): listener.stateUpdateHandler = nil; done.resume(throwing: e)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }
    func stop() { listener.cancel() }
}
