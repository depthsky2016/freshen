import Foundation
import CoreWLAN
import Network
import SystemConfiguration

// 网络和电池（第四十一轮续，12-26 作者「类型比如说 WiFi 测速，然后 IP 地址之类的，你可以沿着这个思路再延展一下」）。

/// 现在连着什么、地址是多少。公网地址要问一次外面，问的是常新自己的网站，不经过别人
public struct NetInfo: Hashable, Sendable {
    public var local: String?, router: String?, signal: Int?, rate: Int?, band: Int?
    /// 走了 VPN 或代理：公网地址是它们出口的
    public var tunnel = false, proxy: String?
    public var wide: String?, country: String?
    public init() {}

    public enum Signal: Sendable { case strong, fair, weak }
    public var strength: Signal? { signal.map { $0 >= -60 ? .strong : $0 >= -72 ? .fair : .weak } }

    public static func look() -> NetInfo {
        var n = NetInfo()
        let g = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        let main = g?["PrimaryInterface"] as? String
        n.tunnel = main.map { !$0.hasPrefix("en") && !$0.hasPrefix("bridge") } ?? false
        let l = addresses()
        // 走 VPN 时主接口是隧道，本机地址要看底下那张网卡
        let card = main.flatMap { m in l.first { $0.0 == m && m.hasPrefix("en") } } ?? l.first
        n.local = card?.1
        if !n.tunnel { n.router = g?["Router"] as? String }
        n.proxy = proxy((SCDynamicStoreCopyProxies(nil) as? [String: Any]) ?? [:]).map { "\($0.host):\($0.port)" }
        if let w = CWWiFiClient.shared().interface(), w.powerOn(), w.rssiValue() < 0, card?.0 == w.interfaceName {
            n.signal = w.rssiValue(); n.rate = Int(w.transmitRate())
            switch w.wlanChannel()?.channelBand { case .band2GHz: n.band = 2; case .band5GHz: n.band = 5; case .band6GHz: n.band = 6; default: break }
        }
        return n
    }
    /// 实体网卡上的 IPv4，en0 在前
    static func addresses() -> [(String, String)] {
        var p: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&p) == 0 else { return [] }
        defer { freeifaddrs(p) }
        var out: [(String, String)] = []
        for i in sequence(first: p, next: { $0?.pointee.ifa_next }) {
            guard let a = i?.pointee, let s = a.ifa_addr, s.pointee.sa_family == UInt8(AF_INET), a.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let name = String(cString: a.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var b = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(s, socklen_t(s.pointee.sa_len), &b, socklen_t(b.count), nil, 0, NI_NUMERICHOST) == 0 { out.append((name, String(cString: b))) }
        }
        return out.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }
    static func proxy(_ d: [String: Any]) -> (host: String, port: Int)? {
        for k in ["HTTPS", "HTTP", "SOCKS"] where (d[k + "Enable"] as? Int) == 1 { if let h = d[k + "Proxy"] as? String, let p = d[k + "Port"] as? Int, !h.isEmpty { return (h, p) } }
        return nil
    }
    /// ip 和国家代码
    static func trace(_ s: String) -> (ip: String, country: String?)? {
        let d = Dictionary(s.split(separator: "\n").compactMap { l -> (String, String)? in let p = l.split(separator: "=", maxSplits: 1); return p.count == 2 ? (String(p[0]), String(p[1])) : nil }, uniquingKeysWith: { a, _ in a })
        guard let ip = d["ip"], IPv4Address(ip) != nil || IPv6Address(ip) != nil else { return nil }
        return (ip, d["loc"].flatMap { $0.count == 2 && $0 != "XX" ? $0 : nil })
    }
    public static func outside() async -> (ip: String, country: String?)? {
        var r = URLRequest(url: URL(string: "https://freshen.gatheon.com/cdn-cgi/trace")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        r.setValue("Freshen", forHTTPHeaderField: "User-Agent")
        guard let (d, _) = try? await URLSession.shared.data(for: r) else { return nil }
        return trace(String(decoding: d, as: UTF8.self))
    }
}

/// 上不了网时，断在哪一段
public enum NetCheck {
    public enum Result: Equatable, Sendable { case fine(ms: Int), noLink, noAddress, deadProxy(String), signIn, noInternet, noNames, blocked }
    public struct Facts: Sendable {
        public var linked = true, local: String?, proxy: String?, proxyAlive = true, portal = false, direct = true, names = true, web: Int?
        public init() {}
    }
    /// 从近到远看，报最近的那一处
    public static func judge(_ f: Facts) -> Result {
        if let ms = f.web { return .fine(ms: ms) }
        if !f.linked { return .noLink }
        guard let l = f.local, !l.hasPrefix("169.254.") else { return .noAddress }
        if let p = f.proxy, !f.proxyAlive { return .deadProxy(p) }
        if f.portal { return .signIn }
        if !f.direct { return .noInternet }
        return f.names ? .blocked : .noNames
    }
    public static func run() async -> Result {
        var f = Facts()
        let px = NetInfo.proxy((SCDynamicStoreCopyProxies(nil) as? [String: Any]) ?? [:])
        f.local = NetInfo.look().local; f.linked = f.local != nil || SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) != nil
        f.proxy = px.map { "\($0.host):\($0.port)" }
        async let web = page(), portal = Task.detached { hijacked() }.value, names = Task.detached { resolves() }.value
        async let a = open("1.1.1.1", 443), b = open("223.5.5.5", 443)
        // 只看本机的代理开没开着；别处的代理不去碰
        async let alive = px.map { ["127.0.0.1", "localhost", "::1"].contains($0.host) } == true ? open(px!.host, UInt16(clamping: px!.port)) : true
        f.web = await web; f.portal = await portal; f.names = await names; f.proxyAlive = await alive
        let (x, y) = await (a, b); f.direct = x || y
        return judge(f)
    }
    /// 网页打得开就不往下查
    public static func quick() async -> Result {
        if let ms = await page() { return .fine(ms: ms) }
        return await run()
    }
    /// 照系统的走法打开一个网页，几毫秒
    static func page() async -> Int? {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 6; c.timeoutIntervalForResource = 6
        let s = URLSession(configuration: c), t = Date()
        defer { s.finishTasksAndInvalidate() }
        guard let (_, r) = try? await s.data(from: URL(string: "https://www.apple.com/library/test/success.html")!), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Int(Date().timeIntervalSince(t) * 1000)
    }
    /// 酒店、机场那种要先登录的网：苹果这个网址会被换成别的内容
    static func hijacked() -> Bool {
        guard let r = Shell.run("/usr/bin/curl", ["-s", "--noproxy", "*", "--max-time", "5", "http://captive.apple.com/hotspot-detect.html"], timeout: 8), r.status == 0, !r.stdout.isEmpty else { return false }
        return !r.stdout.contains("Success")
    }
    static func resolves() -> Bool {
        var p: UnsafeMutablePointer<addrinfo>?
        defer { if p != nil { freeaddrinfo(p) } }
        return getaddrinfo("www.apple.com", "443", nil, &p) == 0
    }
    static func open(_ host: String, _ port: UInt16) async -> Bool {
        let c = NWConnection(host: .init(host), port: .init(rawValue: port) ?? 443, using: .tcp)
        let once = Once()
        return await withCheckedContinuation { k in
            c.stateUpdateHandler = { s in
                switch s {
                case .ready: if once.first() { k.resume(returning: true); c.cancel() }
                case .failed, .cancelled: if once.first() { k.resume(returning: false) }
                case .waiting(let e): if case .posix(.ECONNREFUSED) = e, once.first() { k.resume(returning: false); c.cancel() }
                default: break
                }
            }
            c.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 4) { if once.first() { k.resume(returning: false); c.cancel() } }
        }
    }
    private final class Once: @unchecked Sendable {
        private let l = NSLock(); private var used = false
        func first() -> Bool { l.lock(); defer { l.unlock() }; if used { return false }; used = true; return true }
    }
}

/// 笔记本的电池
public struct Battery: Hashable, Sendable {
    public var percent: Int, plugged: Bool, charging: Bool
    /// 正在进出电池的瓦数；充电器是多少瓦
    public var watts: Double, adapter: Int?
    public var minutes: Int?, health: Int?, cycles: Int?
    public init(percent: Int, plugged: Bool, charging: Bool, watts: Double, adapter: Int?, minutes: Int?, health: Int?, cycles: Int?) {
        self.percent = percent; self.plugged = plugged; self.charging = charging; self.watts = watts; self.adapter = adapter; self.minutes = minutes; self.health = health; self.cycles = cycles
    }
    static func read(_ d: [String: Any], health: Int?) -> Battery? {
        guard d["BatteryInstalled"] as? Bool != false, let p = d["CurrentCapacity"] as? Int else { return nil }
        let v = Double(d["Voltage"] as? Int ?? 0), a = Double((d["InstantAmperage"] as? NSNumber)?.int64Value ?? (d["Amperage"] as? NSNumber)?.int64Value ?? 0)
        let t = d["TimeRemaining"] as? Int, on = d["ExternalConnected"] as? Bool ?? false
        return .init(percent: min(100, p), plugged: on, charging: d["IsCharging"] as? Bool ?? false, watts: abs(v * a) / 1e6,
                     adapter: on ? (d["AdapterDetails"] as? [String: Any])?["Watts"] as? Int : nil, minutes: t.flatMap { $0 > 0 && $0 < 6000 ? $0 : nil }, health: health, cycles: d["CycleCount"] as? Int)
    }
    /// 系统设置里显示的那个最大容量
    static func health(_ d: Data) -> Int? {
        String(decoding: d, as: UTF8.self).range(of: #"maximum_capacity"\s*:\s*"\d+"#, options: .regularExpression).flatMap { Int(String(decoding: d, as: UTF8.self)[$0].split(separator: "\"").last ?? "") }
    }
    private static func raw() -> [String: Any]? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        var p: Unmanaged<CFMutableDictionary>?
        return IORegistryEntryCreateCFProperties(s, &p, kCFAllocatorDefault, 0) == KERN_SUCCESS ? p?.takeRetainedValue() as? [String: Any] : nil
    }
    public static let exists: Bool = raw().map { $0["BatteryInstalled"] as? Bool != false } ?? false
    public static func look(health known: Int? = nil) -> Battery? {
        guard let d = raw() else { return nil }
        return read(d, health: known ?? Shell.run("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"], timeout: 15).flatMap { health(Data($0.stdout.utf8)) })
    }
}
