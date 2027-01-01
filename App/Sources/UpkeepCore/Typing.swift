import AppKit
import Carbon

// 固定输入法（2027-01-01 作者「增加一个默认输入法自动切换的功能。就是总是切换为自己需要的输入法」）。
// 切到哪个 App，先换成他要的那个；个别 App 可以另外指定，或者不管。在同一个 App 里他自己换了，就听他的，直到下次切换 App。

/// 规矩：平时用哪个，哪些 App 例外
public struct TypingRules: Codable, Equatable, Sendable {
    public var on = false
    public var main: String?
    /// App 标识 → 输入法；空字符串是「不管它」
    public var apps: [String: String] = [:]
    /// 输入法一变，鼠标旁边显示一下
    public var show = true
    public init() {}
    /// 切到这个 App 时该是哪个；nil 是不动
    public func target(_ app: String?) -> String? {
        guard on else { return nil }
        if let a = app, let s = apps[a] { return s.isEmpty ? nil : s }
        return main
    }
    static let key = "toolTyping"
    public static var saved: TypingRules { get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(TypingRules.self, from: $0) } ?? .init() } set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) } }
}

/// 系统的输入法。都要在主线程上问
@MainActor public enum InputSources {
    public struct Source: Identifiable, Equatable, Sendable { public let id: String, name: String, method: Bool, icon: URL?; public init(id: String, name: String, method: Bool, icon: URL? = nil) { self.id = id; self.name = name; self.method = method; self.icon = icon } }
    private static func get(_ s: TISInputSource, _ k: CFString) -> AnyObject? { TISGetInputSourceProperty(s, k).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() } }
    private static func raw() -> [TISInputSource] {
        let q = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!, kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary
        return TISCreateInputSourceList(q, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    }
    private static func make(_ s: TISInputSource) -> Source? {
        guard let id = get(s, kTISPropertyInputSourceID) as? String else { return nil }
        return Source(id: id, name: get(s, kTISPropertyLocalizedName) as? String ?? id, method: (get(s, kTISPropertyInputSourceType) as? String) != (kTISTypeKeyboardLayout as String), icon: get(s, kTISPropertyIconImageURL) as? URL)
    }
    /// 系统设置里加好的那些
    public static func list() -> [Source] { raw().compactMap(make) }
    public static var now: Source? { TISCopyCurrentKeyboardInputSource().map { $0.takeRetainedValue() }.flatMap(make) }
    public static var current: String? { now?.id }
    /// 系统发的「输入法变了」
    public static let changed = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)

    /// 换过去。先像输入法菜单那样请正在打字的 App 自己换；只调系统接口的话，中文输入法常常图标变了、打出来还是英文。
    /// 做法来自 macism（MIT，github.com/laishulu/macism）。那几个符号是系统私有的，运行时才找，找不到就退回系统接口
    public static func select(_ id: String, in pid: pid_t, done: (@MainActor (Bool) -> Void)? = nil) {
        guard let s = raw().first(where: { get($0, kTISPropertyInputSourceID) as? String == id }) else { done?(false); return }
        guard make(s)?.method == true, let d = request(s) else { let ok = TISSelectInputSource(s) == noErr; done?(ok); return }
        // 对方没反应最多等 0.6 秒，不能堵在主线程
        line.async {
            let asked = send(d, to: pid)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if asked { done?(true); return }
                let again = raw().first { get($0, kTISPropertyInputSourceID) as? String == id }
                done?(again.map { TISSelectInputSource($0) == noErr } ?? false)
            } }
        }
    }
    private static let line = DispatchQueue(label: "dev.local.freshen.typing", qos: .userInteractive)
    private typealias Flatten = @convention(c) (TISInputSource, UnsafeMutablePointer<Unmanaged<AnyObject>?>) -> DarwinBoolean
    private typealias Remote = @convention(c) (CFAllocator?, CFString, pid_t) -> Unmanaged<CFMessagePort>?
    nonisolated private static func find<T>(_ n: String, _: T.Type) -> T? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), n).map { unsafeBitCast($0, to: T.self) } }
    private static func request(_ s: TISInputSource) -> Data? {
        guard let f = find("_CreateFlattenedInputSource", Flatten.self) else { return nil }
        var o: Unmanaged<AnyObject>?
        guard f(s, &o).boolValue, let flat = o?.takeRetainedValue() else { return nil }
        return CFPropertyListCreateData(nil, ["tsmInputSourceSelectedInpSrcKey": flat] as CFDictionary, .xmlFormat_v1_0, 0, nil)?.takeRetainedValue() as Data?
    }
    nonisolated private static func send(_ d: Data, to pid: pid_t) -> Bool {
        guard pid > 0, let r = find("CFMessagePortCreatePerProcessRemote", Remote.self), let port = r(nil, "com.apple.tsm.portname" as CFString, pid)?.takeRetainedValue() else { return false }
        var back: Unmanaged<CFData>?
        guard CFMessagePortSendRequest(port, 7, d as CFData, 0.3, 0.3, CFRunLoopMode.defaultMode.rawValue, &back) == kCFMessagePortSuccess else { return false }
        if let b = back?.takeRetainedValue(), let r = (try? PropertyListSerialization.propertyList(from: b as Data, format: nil)) as? [String: Any], let e = r["tsmInputModeReplyToServerErrorKey"] as? Int, e != 0 { return false }
        return true
    }
}
