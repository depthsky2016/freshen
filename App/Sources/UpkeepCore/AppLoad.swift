import Foundation
import Darwin

// 「运行」（第三十一轮，12-26 作者「有没有一个选项也是可以优化电脑的……运行速度之类的」）。
// 只在用户打开那一页时看：隔两秒取两次样，算出这两秒里哪个 App 占着处理器、现在占多少内存。不常驻，不打分。
// 一个 App 的后台进程都算在它头上；网页内容这类跑在系统程序里的，按系统记的「替谁跑」归回去。

public enum AppLoad {
    public struct Proc: Hashable, Sendable {
        public let pid: Int32, app: String
        public let cpu: UInt64, bytes: Int64
    }
    public struct Load: Hashable, Sendable {
        public let app: String
        /// 占满了几个核心（1 = 一个核心从头忙到尾）
        public var cores: Double
        public var bytes: Int64
        public var pids: [Int32]
        public init(app: String, cores: Double, bytes: Int64, pids: [Int32]) { self.app = app; self.cores = cores; self.bytes = bytes; self.pids = pids }
    }

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: Responsible.self) }
    private static let tick: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) }()

    static func path(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
    }

    /// 这个程序属于哪个装在 Mac 上的 App。模拟器里的（SpringBoard、正在调试的 iPhone App）不是，按系统记的「替谁跑」归到模拟器头上，归不到就不列
    static func owner(_ path: String) -> String? {
        if path.hasPrefix("/System/Library/") || path.hasPrefix("/usr/") || path.contains("/CoreSimulator/") || path.contains(".simruntime/") { return nil }
        return PermissionStore.topApp(path)
    }

    /// 现在跑着的、认得出是哪个 App 的进程。别的用户（系统）的进程读不到用量，不在这里
    public static func processes() -> [Proc] {
        var pids = [Int32](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 64)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        var owners: [Int32: String?] = [:]
        func top(_ pid: Int32) -> String? {
            if let k = owners[pid] { return k }
            let a = path(pid).flatMap(owner)
            owners[pid] = a
            return a
        }
        return pids.prefix(Int(max(0, n))).compactMap { pid in
            guard pid > 0 else { return nil }
            var app = top(pid)
            if app == nil, let r = responsible?(pid), r > 0, r != pid { app = top(r) }
            guard let app else { return nil }
            var u = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &u) { q in q.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
            guard ok == 0 else { return nil }
            return Proc(pid: pid, app: app, cpu: UInt64(Double(u.ri_user_time + u.ri_system_time) * tick), bytes: Int64(u.ri_phys_footprint))
        }
    }

    /// 两次取样之间每个 App 用了多少。中途才起来的进程没有前一次可比，只算内存
    public static func loads(_ a: [Proc], _ b: [Proc], seconds: Double) -> [Load] {
        let before = Dictionary(a.map { ($0.pid, $0) }, uniquingKeysWith: { x, _ in x })
        var out: [String: Load] = [:]
        for p in b {
            var l = out[p.app] ?? Load(app: p.app, cores: 0, bytes: 0, pids: [])
            if let o = before[p.pid], o.app == p.app, p.cpu >= o.cpu, seconds > 0 { l.cores += Double(p.cpu - o.cpu) / 1e9 / seconds }
            l.bytes += p.bytes; l.pids.append(p.pid)
            out[p.app] = l
        }
        return out.values.sorted { $0.bytes > $1.bytes }
    }

    public static func alive(_ p: Proc) -> Bool { path(p.pid) != nil && processApp(p.pid) == p.app }
    static func app(of pid: Int32) -> String? { processApp(pid) }
    private static func processApp(_ pid: Int32) -> String? {
        if let a = path(pid).flatMap(owner) { return a }
        guard let r = responsible?(pid), r > 0, r != pid else { return nil }
        return path(r).flatMap(owner)
    }

    // MARK: 系统自己在忙什么

    public enum SystemJob: String, Sendable, CaseIterable { case spotlight, backup, photos, icloud, heat, malware, update }
    static func job(_ command: String) -> SystemJob? {
        let c = command.lowercased()
        if c.hasPrefix("mds") || c.hasPrefix("mdworker") || c.hasPrefix("corespotlight") || c.hasPrefix("spotlightknowle") { return .spotlight }
        if c.hasPrefix("backupd") { return .backup }
        if c.hasPrefix("photoanalysisd") || c.hasPrefix("photolibraryd") || c.hasPrefix("mediaanalysisd") { return .photos }
        if c == "bird" || c.hasPrefix("cloudd") || c.hasPrefix("fileproviderd") { return .icloud }
        if c.hasPrefix("kernel_task") { return .heat }
        if c.hasPrefix("xprotect") { return .malware }
        if c.hasPrefix("softwareupdate") || c.hasPrefix("installd") || c.hasPrefix("mobileassetd") { return .update }
        return nil
    }
    /// `top -l 2 -stats pid,cpu,command` 的第二次取样里，忙着的系统活。同一件事几个进程的加在一起，够半个核心才算
    public static func systemJobs(top text: String, floor: Double = 50) -> [SystemJob] {
        guard let r = text.range(of: "PID ", options: .backwards) else { return [] }
        var sum: [SystemJob: Double] = [:]
        for line in text[r.lowerBound...].split(separator: "\n").dropFirst() {
            let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard f.count == 3, let cpu = Double(f[1]), let j = job(f[2].trimmingCharacters(in: .whitespaces)) else { continue }
            sum[j, default: 0] += cpu
        }
        // 机器热了，系统用 kernel_task 占住处理器来降温；平时它也有一点，门槛放高
        return sum.filter { $0.value >= ($0.key == .heat ? 150 : floor) }.sorted { $0.value > $1.value }.map(\.key)
    }

    // MARK: 这台 Mac 现在怎么样

    public struct Machine: Hashable, Sendable {
        public enum Pressure: Int, Sendable { case normal = 1, tight = 2, critical = 4 }
        public var memory: Int64 = 0
        public var pressure = Pressure.normal
        public var days = 0
        public var free: Int64?, disk: Int64?
        public init() {}
        /// 剩得不到一成，或者不到 15 GB：系统没地方放临时文件，会变慢
        public var diskTight: Bool { guard let f = free, let d = disk, d > 0 else { return false }; return f < 15_000_000_000 || f * 10 < d }
    }
    public static func machine() -> Machine {
        var m = Machine()
        m.memory = Int64(ProcessInfo.processInfo.physicalMemory)
        var v: Int32 = 1, n = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &v, &n, nil, 0) == 0 { m.pressure = .init(rawValue: Int(v)) ?? .normal }
        m.days = Int(Date().timeIntervalSince(StartupStore.bootDate()) / 86400)
        let k: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        if let r = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: k) { m.free = r.volumeAvailableCapacityForImportantUsage; m.disk = r.volumeTotalCapacity.map(Int64.init) }
        return m
    }

    /// 只看一眼：各占多少内存。处理器要隔几秒比一次才知道，这里都是 0
    public static func glance() -> [Load] { let a = processes(); return loads(a, a, seconds: 1) }

    /// 看两秒。返回每个 App 的用量和系统自己在忙的事
    public static func sample(seconds: Double = 2) async -> (loads: [Load], jobs: [SystemJob], machine: Machine) {
        async let sys: [SystemJob] = Task.detached { systemJobs(top: Shell.run("/usr/bin/top", ["-l", "2", "-s", "\(max(1, Int(seconds)))", "-n", "40", "-o", "cpu", "-stats", "pid,cpu,command"], timeout: 15)?.stdout ?? "") }.value
        let a = processes(), t0 = DispatchTime.now().uptimeNanoseconds
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        let b = processes(), dt = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
        return (loads(a, b, seconds: dt), await sys, machine())
    }
}
