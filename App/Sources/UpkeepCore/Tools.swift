import AppKit
import CoreAudio
import IOKit.pwr_mgt

// 小工具（第四十一轮，12-26 作者「争取让他从周活变日活」）。
// 更新和清理本来就该一周来一次，每天会用的是手边的小事：开会前静音、走之前全退出、拿走电脑前推出磁盘、找刚下载的文件。
// 都用系统公开的接口，不要额外的权限；开着的东西，常新退出时都还原。

/// 不让 Mac 睡
public final class KeepAwake: @unchecked Sendable {
    public static let shared = KeepAwake()
    private var id: IOPMAssertionID = 0
    public private(set) var on = false
    /// 到点由系统自己放开，常新卡住也不会一直拦着。nil 是一直开着
    @discardableResult public func start(hours: Double?) -> Bool {
        stop()
        var p: [String: Any] = [kIOPMAssertionTypeKey: kIOPMAssertPreventUserIdleDisplaySleep, kIOPMAssertionNameKey: "Freshen keep awake", kIOPMAssertionLevelKey: kIOPMAssertionLevelOn]
        if let hours { p[kIOPMAssertionTimeoutKey] = hours * 3600; p[kIOPMAssertionTimeoutActionKey] = kIOPMAssertionTimeoutActionRelease }
        on = IOPMAssertionCreateWithProperties(p as CFDictionary, &id) == kIOReturnSuccess
        return on
    }
    public func stop() { if on { IOPMAssertionRelease(id) }; on = false }
}

/// 整台 Mac 的麦克风
public enum Mic {
    static func addr(_ s: AudioObjectPropertySelector, input: Bool = true) -> AudioObjectPropertyAddress {
        .init(mSelector: s, mScope: input ? kAudioDevicePropertyScopeInput : kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    static func u32(_ d: AudioObjectID, _ s: AudioObjectPropertySelector, input: Bool = true) -> UInt32? {
        var a = addr(s, input: input), v: UInt32 = 0, n = UInt32(4)
        return AudioObjectHasProperty(d, &a) && AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr ? v : nil
    }
    /// 有声音输入的设备
    static func inputs() -> [AudioObjectID] {
        var a = addr(kAudioHardwarePropertyDevices, input: false), n: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &n) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(n) / 4)
        guard AudioObjectGetPropertyData(sys, &a, 0, nil, &n, &ids) == noErr else { return [] }
        return ids.filter { d in var s = addr(kAudioDevicePropertyStreams), z: UInt32 = 0; return AudioObjectGetPropertyDataSize(d, &s, 0, nil, &z) == noErr && z > 0 }
    }
    static func current() -> AudioObjectID? { u32(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, input: false).flatMap { $0 == 0 ? nil : $0 } }
    static func canMute(_ d: AudioObjectID) -> Bool {
        var a = addr(kAudioDevicePropertyMute), ok: DarwinBoolean = false
        return AudioObjectHasProperty(d, &a) && AudioObjectIsPropertySettable(d, &a, &ok) == noErr && ok.boolValue
    }
    static func uid(_ d: AudioObjectID) -> String? {
        var a = addr(kAudioDevicePropertyDeviceUID, input: false), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr ? v?.takeRetainedValue() as String? : nil
    }
    /// 正在用的那只是不是静音；这只不让静音时是 nil
    public static var muted: Bool? { current().flatMap { canMute($0) ? u32($0, kAudioDevicePropertyMute).map { $0 != 0 } : nil } }
    /// 有 App 正在用麦克风
    public static var inUse: Bool { current().flatMap { u32($0, kAudioDevicePropertyDeviceIsRunningSomewhere, input: false) } == 1 }

    static let key = "micMutedHere"
    /// 常新静音的那几只，退出或再按一下时只开回这几只；用户自己在别处静音的不动
    static var ours: [String] { get { UserDefaults.standard.stringArray(forKey: key) ?? [] } set { UserDefaults.standard.set(newValue, forKey: key) } }
    /// 能静音的都静音：中途换成耳机，说话也传不出去。返回正在用的那只有没有静下来
    public static func mute() -> Bool {
        var mine = Set(ours)
        for d in inputs() where canMute(d) && u32(d, kAudioDevicePropertyMute) == 0 { if set(d, true), let u = uid(d) { mine.insert(u) } }
        ours = Array(mine)
        return muted == true
    }
    public static func unmute() {
        let mine = Set(ours)
        for d in inputs() where uid(d).map(mine.contains) == true { _ = set(d, false) }
        // 他是来开麦克风的：正在用的这只不管谁关的都打开
        if muted == true, let c = current() { _ = set(c, false) }
        ours = []
    }
    /// 常新退出时：只放开自己关的
    public static func release() { let m = Set(ours); guard !m.isEmpty else { return }; for d in inputs() where uid(d).map(m.contains) == true { _ = set(d, false) }; ours = [] }
    static func set(_ d: AudioObjectID, _ on: Bool) -> Bool {
        var a = addr(kAudioDevicePropertyMute), v: UInt32 = on ? 1 : 0
        return AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v) == noErr && u32(d, kAudioDevicePropertyMute) == v
    }
    /// 常新退出时：正在开会就别突然把声音放出去，留着静音，下次打开还能从面板里开回；没人在用才放开
    public static func leave() { if !inUse { release() } }
    public static var held: Bool { !ours.isEmpty }
    nonisolated(unsafe) private static var heard = Set<AudioObjectID>()
    /// 换了麦克风、别的 App 改了静音：告诉一声。面板上说静音就得是真的静音。调用和回话都在 q 这一条线上
    public static func watch(on q: DispatchQueue = .main, _ f: @escaping @Sendable () -> Void) {
        for s in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] {
            var a = addr(s, input: false)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, q) { _, _ in hear(q, f); f() }
        }
        hear(q, f)
    }
    private static func hear(_ q: DispatchQueue, _ f: @escaping @Sendable () -> Void) {
        let now = inputs()
        for d in now where canMute(d) && !heard.contains(d) {
            var a = addr(kAudioDevicePropertyMute)
            AudioObjectAddPropertyListenerBlock(d, &a, q) { _, _ in f() }
        }
        heard = Set(now)
    }
}

/// 蓝牙配件还有多少电
public struct Accessory: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case headphones, mouse, trackpad, keyboard, other }
    public let id: String, name: String, kind: Kind, percent: Int
    public var low: Bool { percent <= 15 }
    public init(id: String, name: String, kind: Kind, percent: Int) { self.id = id; self.name = name; self.kind = kind; self.percent = percent }

    static func plain(_ s: String) -> String { s.lowercased().filter(\.isHexDigit) }
    /// 名字和耳机电量在系统信息里，键盘、鼠标、触控板的电量在输入设备里，按地址对上
    public static func read(bluetooth: Data, input: [String: Int]) -> [Accessory] {
        guard let r = try? JSONSerialization.jsonObject(with: bluetooth) as? [String: Any], let l = r["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        let by = Dictionary(input.map { (plain($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        return l.flatMap { ($0["device_connected"] as? [[String: Any]]) ?? [] }.flatMap { $0 }.compactMap { name, v in
            guard let d = v as? [String: Any] else { return nil }
            let a = d["device_address"] as? String ?? name
            func pct(_ k: String) -> Int? { (d["device_batteryLevel" + k] as? String).flatMap { Int($0.filter(\.isNumber)) } }
            // 两只耳机取低的：先没电的是它
            guard let p = [pct("Left"), pct("Right")].compactMap({ $0 }).min() ?? pct("Main") ?? by[plain(a)], (0...100).contains(p) else { return nil }
            return Accessory(id: a, name: name, kind: kind(d["device_minorType"] as? String ?? ""), percent: p)
        }.sorted { ($0.percent, $0.name) < ($1.percent, $1.name) }
    }
    static func kind(_ s: String) -> Kind {
        let l = s.lowercased()
        return l.contains("head") || l.contains("speaker") ? .headphones : l.contains("mouse") ? .mouse : l.contains("trackpad") ? .trackpad : l.contains("keyboard") ? .keyboard : .other
    }
    public static func look() -> [Accessory] {
        guard let r = Shell.run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"], timeout: 20), r.status == 0 else { return [] }
        var it: io_iterator_t = 0, input: [String: Int] = [:]
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it) == KERN_SUCCESS {
            while case let s = IOIteratorNext(it), s != 0 {
                func p(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
                if let b = p("BatteryPercent") as? Int, let a = p("DeviceAddress") as? String ?? p("SerialNumber") as? String { input[a] = b }
                IOObjectRelease(s)
            }
            IOObjectRelease(it)
        }
        return read(bluetooth: Data(r.stdout.utf8), input: input)
    }
}

/// 网速：用系统自带的 networkQuality，连的是苹果的服务器
public struct NetSpeed: Hashable, Codable, Sendable {
    /// 每秒多少兆比特
    public let down: Double, up: Double, delay: Int?, proxied: Bool
    public enum Verdict: Sendable { case fast, fine, slow }
    public init(down: Double, up: Double, delay: Int?, proxied: Bool) { self.down = down; self.up = up; self.delay = delay; self.proxied = proxied }
    /// 4K 视频要 25 兆上下，多人视频会议上传要 4 兆上下
    public var verdict: Verdict { down >= 50 && up >= 8 ? .fast : down >= 10 && up >= 2 ? .fine : .slow }
    public static func parse(_ d: Data) -> NetSpeed? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let dl = j["dl_throughput"] as? Double, let ul = j["ul_throughput"] as? Double, dl > 0 else { return nil }
        let px = ((j["other"] as? [String: Any])?["proxy_state"] as? [String: Any])?["proxied"] != nil
        return .init(down: dl / 1e6, up: ul / 1e6, delay: (j["base_rtt"] as? Double).map { Int($0.rounded()) }, proxied: px)
    }
    /// 上次测的，下回打开还看得到
    public struct Last: Codable, Sendable { public var speed: NetSpeed, at: Date; public init(speed: NetSpeed, at: Date) { self.speed = speed; self.at = at } }
    public static var last: Last? {
        get { UserDefaults.standard.data(forKey: "netSpeedLast").flatMap { try? JSONDecoder().decode(Last.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "netSpeedLast") }
    }
    public static func measure() -> NetSpeed? { Shell.run("/usr/bin/networkQuality", ["-c", "-M", "10"], timeout: 40).flatMap { parse(Data($0.stdout.utf8)) } }
}

/// 插着的外接盘和没推出的安装盘。网络上的盘、系统自己的盘不算
public enum Drives {
    public struct Drive: Hashable, Sendable { public let name: String, path: String; public init(name: String, path: String) { self.name = name; self.path = path } }
    static func counts(root: Bool, local: Bool, browsable: Bool, inside: Bool?, ejectable: Bool) -> Bool { !root && local && browsable && inside != true && ejectable }
    public static func look() -> [Drive] {
        let k: [URLResourceKey] = [.volumeNameKey, .volumeIsLocalKey, .volumeIsBrowsableKey, .volumeIsInternalKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsRootFileSystemKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: k, options: [.skipHiddenVolumes]) ?? []).compactMap { u in
            guard let v = try? u.resourceValues(forKeys: Set(k)), counts(root: v.volumeIsRootFileSystem ?? false, local: v.volumeIsLocal ?? false, browsable: v.volumeIsBrowsable ?? false, inside: v.volumeIsInternal,
                                                                          ejectable: v.volumeIsEjectable == true || v.volumeIsRemovable == true || v.volumeIsInternal == false) else { return nil }
            return Drive(name: v.volumeName ?? u.lastPathComponent, path: u.path)
        }
    }
    /// 不强推，有东西在用的留着。返回没推掉的
    public static func eject(_ l: [Drive]) -> [Drive] {
        for d in l where FileManager.default.fileExists(atPath: d.path) { try? NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: d.path)) }
        let still = Set(look().map(\.path))
        return l.filter { still.contains($0.path) }
    }
}

/// 刚下载的
public enum Recent {
    public struct File: Hashable, Sendable, Identifiable { public let path: String, added: Date; public init(path: String, added: Date) { self.path = path; self.added = added }; public var id: String { path }; public var name: String { (path as NSString).lastPathComponent } }
    /// 还没下完的
    static let partial: Set<String> = ["crdownload", "download", "part", "partial", "opdownload", "aria2", "tmp"]
    public static func look(_ dir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads"), days: Double = 7, limit: Int = 4, now: Date = Date()) -> [File] {
        let k: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey]
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(k), options: [.skipsHiddenFiles])) ?? []).compactMap { u -> File? in
            guard !partial.contains(u.pathExtension.lowercased()), let v = try? u.resourceValues(forKeys: k), let t = v.addedToDirectoryDate ?? v.creationDate, now.timeIntervalSince(t) < days * 86400 else { return nil }
            return File(path: u.path, added: t)
        }.sorted { $0.added > $1.added }.prefix(limit).map { $0 }
    }
}

/// 收工：开着的 App 一次退完，下次一起开回来
public enum WrapUp {
    public struct Last: Codable, Equatable, Sendable { public var paths: [String], at: Date; public init(paths: [String], at: Date) { self.paths = paths; self.at = at } }
    static let lastKey = "wrapLast", keepKey = "wrapKeep"
    public static var last: Last? {
        get { UserDefaults.standard.data(forKey: lastKey).flatMap { try? JSONDecoder().decode(Last.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: lastKey) }
    }
    /// 他说过留着的，下次也留着
    public static var keep: Set<String> { get { Set(UserDefaults.standard.stringArray(forKey: keepKey) ?? []) } set { UserDefaults.standard.set(newValue.sorted(), forKey: keepKey) } }
    /// 过了三天就不提了；已经开着的、删掉的不算
    public static func toReopen(_ l: Last?, running: Set<String>, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }, now: Date = Date()) -> [String] {
        guard let l, now.timeIntervalSince(l.at) < 3 * 86400 else { return [] }
        return l.paths.filter { !running.contains($0) && exists($0) }
    }
    /// 程序坞里开着的，除了访达和常新。busy：正在播放、下载、导出，默认留着
    @MainActor public static func open() -> [(path: String, busy: Bool)] {
        let held = IdleApps.held()
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.compactMap { a in
            guard a.activationPolicy == .regular, !a.isTerminated, a.bundleIdentifier != "com.apple.finder", a.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let p = a.bundleURL?.path, seen.insert(p).inserted else { return nil }
            return (p, held.contains(a.processIdentifier))
        }
    }
}
