import AppKit
import CoreAudio
import CoreImage
import IOKit.pwr_mgt

// 第二批小工具（第四十六轮，12-31 作者「页面要重构一下，再增加一些工具」）。
// 数据里用得最多的是网络那几样，所以先补「谁在用网」；其余是开会、离开、传东西时手边的小事。都不要额外的权限。

/// 现在是谁在用网：系统自带的 nettop，隔两秒量一次差
public enum NetUse {
    public struct User: Hashable, Sendable, Identifiable {
        /// App 的路径；不是 App 的写程序名；系统自己的归成一条
        public let id: String, app: Bool, system: Bool
        /// 每秒多少兆比特
        public var down: Double, up: Double
        public init(id: String, app: Bool, system: Bool, down: Double, up: Double) { self.id = id; self.app = app; self.system = system; self.down = down; self.up = up }
        public var total: Double { down + up }
    }
    public static let systemID = "macOS"
    /// 只看最后那一段：第一段是开机到现在的总数。每行「名字.进程号,收,发,」
    static func rows(_ s: String) -> [(name: String, pid: Int32, down: Double, up: Double)] {
        let l = s.split(separator: "\n")
        guard let head = l.lastIndex(where: { $0.contains("bytes_in") }), l.firstIndex(where: { $0.contains("bytes_in") }) != head else { return [] }
        return l[(head + 1)...].compactMap { r in
            let c = r.split(separator: ",", omittingEmptySubsequences: false)
            guard c.count >= 3, let dot = c[0].lastIndex(of: "."), let pid = Int32(c[0][c[0].index(after: dot)...]), let d = Double(c[1]), let u = Double(c[2]) else { return nil }
            return (String(c[0][..<dot]), pid, d, u)
        }
    }
    /// 助手进程算到它外面那个 App 头上
    static func owner(_ path: String?, name: String) -> (id: String, app: Bool, system: Bool) {
        guard let p = path else { return (name, false, false) }
        if let r = p.range(of: ".app/") {
            let a = String(p[..<r.lowerBound]) + ".app"
            // 系统里没有界面的那些小 App，用户不认得
            if !a.hasPrefix("/System/Library/") { return (a, true, false) }
        }
        if ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/Library/Apple/"].contains(where: p.hasPrefix) { return (systemID, false, true) }
        return ((p as NSString).lastPathComponent, false, false)
    }
    /// 不到 0.05 兆的是心跳，不列
    static func gather(_ rows: [(name: String, pid: Int32, down: Double, up: Double)], seconds: Double, path: (Int32) -> String?) -> [User] {
        var by: [String: User] = [:]
        for r in rows where r.down + r.up > 0 {
            let o = owner(path(r.pid), name: r.name)
            var u = by[o.id] ?? User(id: o.id, app: o.app, system: o.system, down: 0, up: 0)
            u.down += r.down * 8 / 1e6 / seconds; u.up += r.up * 8 / 1e6 / seconds
            by[o.id] = u
        }
        return by.values.filter { $0.total >= 0.05 }.sorted { $0.total != $1.total ? $0.total > $1.total : $0.id < $1.id }
    }
    static func path(_ pid: Int32) -> String? {
        var b = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &b, UInt32(b.count)) > 0 ? String(cString: b) : nil
    }
    /// 走本机代理时要连本机内部的流量一起看，不然只看得到代理软件。nil 是没读出来
    public static func look() -> [User]? {
        let mine = NetInfo.look().proxy.map { $0.hasPrefix("127.") || $0.hasPrefix("localhost") } ?? false
        guard let r = Shell.run("/usr/bin/nettop", ["-P", "-L", "2", "-s", "2", "-d", "-x"] + (mine ? [] : ["-t", "external"]) + ["-J", "bytes_in,bytes_out"], timeout: 12), r.status == 0, !r.stdout.isEmpty else { return nil }
        return gather(rows(r.stdout), seconds: 2, path: path)
    }
}

/// 声音从哪里出来
public enum SoundOut {
    /// made：录屏、会议软件装的虚拟声卡，排到后面
    public struct Device: Hashable, Sendable, Identifiable { public let id: String, name: String, made: Bool; public init(id: String, name: String, made: Bool = false) { self.id = id; self.name = name; self.made = made } }
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static func addr(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain) }
    private static func text(_ d: AudioObjectID, _ s: AudioObjectPropertySelector) -> String? {
        var a = addr(s), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr ? v?.takeRetainedValue() as String? : nil
    }
    private static func u32(_ d: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
        var a = addr(s, scope), v: UInt32 = 0, n = UInt32(4)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr ? v : nil
    }
    private static func all() -> [(AudioObjectID, Device)] {
        var a = addr(kAudioHardwarePropertyDevices), n: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(n) / 4)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &n, &ids) == noErr else { return [] }
        return ids.compactMap { d in
            // 和系统的声音菜单一样：能当默认输出、没有藏起来的才算
            guard u32(d, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput) == 1, u32(d, kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal) != 1,
                  let id = text(d, kAudioDevicePropertyDeviceUID), let name = text(d, kAudioObjectPropertyName) else { return nil }
            let t = u32(d, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal)
            return (d, Device(id: id, name: name, made: t == nil || [kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate, kAudioDeviceTransportTypeUnknown].contains(t!)))
        }
    }
    public static func list() -> [Device] { all().map(\.1) }
    public static var current: String? { u32(system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal).flatMap { text($0, kAudioDevicePropertyDeviceUID) } }
    @discardableResult public static func use(_ id: String) -> Bool {
        guard var d = all().first(where: { $0.1.id == id })?.0 else { return false }
        var a = addr(kAudioHardwarePropertyDefaultOutputDevice)
        return AudioObjectSetPropertyData(system, &a, 0, nil, 4, &d) == noErr
    }
    /// 在别处换了也跟着变。回话在 q 这一条线上
    public static func watch(on q: DispatchQueue = .main, _ f: @escaping @Sendable () -> Void) {
        var a = addr(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(system, &a, q) { _, _ in f() }
    }
}

/// 藏起桌面上的图标，文件都还在。用的是系统设置「桌面与程序坞」里的同一个开关
public enum DeskIcons {
    static let domain = "com.apple.WindowManager" as CFString, oursKey = "deskHiddenHere"
    /// 开着台前调度时系统看的是另一个开关
    static func key(stage: Bool) -> String { stage ? "HideDesktop" : "StandardHideDesktopIcons" }
    private static func read(_ k: String) -> Bool { CFPreferencesAppSynchronize(domain); return (CFPreferencesCopyAppValue(k as CFString, domain) as? NSNumber)?.boolValue ?? false }
    private static var now: String { key(stage: read("GloballyEnabled")) }
    private static func write(_ k: String, _ on: Bool) { CFPreferencesSetAppValue(k as CFString, on as CFBoolean, domain); CFPreferencesAppSynchronize(domain) }
    public static var hidden: Bool { read(now) }
    /// 访达本来就不画桌面（自己关掉的，或者换了别的文件管理器代管）：这个开关不起作用，就不摆出来
    public static func works(createDesktop: Any?) -> Bool {
        if let n = createDesktop as? NSNumber { return n.boolValue }
        if let s = createDesktop as? String { return !["0", "false", "no"].contains(s.lowercased()) }
        return true
    }
    public static var works: Bool { works(createDesktop: CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString)) }
    /// 返回现在是不是照做了
    @discardableResult public static func hide(_ on: Bool) -> Bool {
        let k = now
        write(k, on)
        UserDefaults.standard.set(on ? k : nil, forKey: oursKey)
        return read(k) == on
    }
    /// 常新退出时：只放回自己藏的
    public static func release() {
        guard let k = UserDefaults.standard.string(forKey: oursKey) else { return }
        write(k, false); UserDefaults.standard.removeObject(forKey: oursKey)
    }
}

/// 马上关屏幕，接着电源时 Mac 不睡，下载和任务接着跑；屏幕再亮起来就放开
public final class ScreenOff: @unchecked Sendable {
    public static let shared = ScreenOff()
    private var id: IOPMAssertionID = 0
    public private(set) var holding = false
    /// 最多拦十二小时，常新卡住也不会一直拦着
    @discardableResult public func hold() -> Bool {
        release()
        let p: [String: Any] = [kIOPMAssertionTypeKey: kIOPMAssertPreventUserIdleSystemSleep, kIOPMAssertionNameKey: "Freshen screen off", kIOPMAssertionLevelKey: kIOPMAssertionLevelOn,
                                kIOPMAssertionTimeoutKey: 12 * 3600.0, kIOPMAssertionTimeoutActionKey: kIOPMAssertionTimeoutActionRelease]
        holding = IOPMAssertionCreateWithProperties(p as CFDictionary, &id) == kIOReturnSuccess
        return holding
    }
    public func release() { if holding { IOPMAssertionRelease(id) }; holding = false }
    public static func dark() { Shell.run("/usr/bin/pmset", ["displaysleepnow"], timeout: 10) }
}

/// 一段字变成二维码，只在本机画
public enum QRCode {
    /// 再长手机就不好扫了
    public static let limit = 1000
    public static func make(_ s: String) -> CGImage? {
        let d = Data(s.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard !d.isEmpty, d.count <= limit, let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(d, forKey: "inputMessage"); f.setValue("M", forKey: "inputCorrectionLevel")
        guard let o = f.outputImage?.transformed(by: .init(scaleX: 10, y: 10)) else { return nil }
        return CIContext().createCGImage(o, from: o.extent)
    }
}
