import XCTest
import Network
@testable import UpkeepCore

/// 代理（issue #2）：设置决定谁走代理；走代理的请求真的经过代理。
final class ProxyTests: XCTestCase {
    func settings() -> Settings {
        let name = "proxy-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return Settings(defaults: d)
    }

    func testScope() {
        let s = settings()
        XCTAssertNil(s.proxy(for: "a"), "没设代理")
        s.proxyKind = .http; s.proxyHost = " 127.0.0.1 "; s.proxyPort = 7890
        let c = ProxyConfig(kind: .http, host: "127.0.0.1", port: 7890)
        XCTAssertEqual(s.proxy(for: "a"), c, "默认全部 App")
        XCTAssertEqual(s.proxy(for: nil), c, "全部 App 时常新自己的请求也走")
        s.proxyAllApps = false
        XCTAssertNil(s.proxy(for: "a"))
        XCTAssertNil(s.proxy(for: nil), "只有勾选的 App 时常新自己的请求不走")
        s.setProxy("a", true)
        XCTAssertEqual(s.proxy(for: "a"), c)
        XCTAssertNil(s.proxy(for: "b"))
        s.setProxy("a", false)
        XCTAssertNil(s.proxy(for: "a"))
        s.proxyPort = 0
        s.proxyAllApps = true
        XCTAssertNil(s.proxy(for: "a"), "端口没填不生效")
        s.proxyPort = 1080; s.proxyKind = nil
        XCTAssertNil(s.proxy(for: "a"), "选了「不用」")
    }

    func testEnvironment() {
        XCTAssertEqual(ProxyConfig(kind: .socks5, host: "h", port: 1).environment["ALL_PROXY"], "socks5h://h:1")
        XCTAssertEqual(ProxyConfig(kind: .http, host: "h", port: 2).environment["HTTPS_PROXY"], "http://h:2")
    }

    /// 起一个本地假代理：记下收到的第一行（CONNECT host:443 或 SOCKS 握手），回一个错误后断开。
    final class FakeProxy: @unchecked Sendable {
        let listener: NWListener
        var firstBytes: Data?
        let got = XCTestExpectation(description: "proxy hit")
        init() throws {
            listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { [weak self] c in
                c.start(queue: .global())
                c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { d, _, _, _ in
                    if self?.firstBytes == nil { self?.firstBytes = d; self?.got.fulfill() }
                    c.cancel()
                }
            }
            let ready = XCTestExpectation(description: "ready")
            listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
            listener.start(queue: .global())
            _ = XCTWaiter.wait(for: [ready], timeout: 5)
        }
        var port: Int { Int(listener.port!.rawValue) }
    }

    func testRequestsGoThroughProxy() async throws {
        for kind in ProxyConfig.Kind.allCases {
            let fake = try FakeProxy()
            let s = HTTP.make(.download, ProxyConfig(kind: kind, host: "127.0.0.1", port: fake.port))
            _ = try? await s.data(from: URL(string: "https://github.com/depthsky2016/freshen")!)
            await fulfillment(of: [fake.got], timeout: 10)
            let d = try XCTUnwrap(fake.firstBytes)
            switch kind {
            case .http: XCTAssertTrue(String(decoding: d, as: UTF8.self).hasPrefix("CONNECT github.com:443"), String(decoding: d, as: UTF8.self))
            case .socks5: XCTAssertEqual(d.first, 0x05, "SOCKS5 握手")
            }
            fake.listener.cancel()
        }
    }

    /// 本机开着代理（Stash 7895）时，真走一趟
    func testRealProxyIfPresent() async throws {
        let p = ProxyConfig(kind: .http, host: "127.0.0.1", port: 7895)
        guard case .success(let t) = await HTTP.testProxy(p) else { throw XCTSkip("本机 7895 没有代理") }
        XCTAssertLessThan(t, 10)
    }
}
