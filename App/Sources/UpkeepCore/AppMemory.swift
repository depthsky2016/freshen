import Foundation
import Darwin

/// 一批 App 现在占着多少内存（App 本身加它带着的后台程序）。口径和「活动监视器」的「内存」一栏一样
public enum AppMemory {
    public struct Proc: Hashable, Sendable { public let pid: Int32; public let path: String; public let bytes: Int64 }

    public static func processes(in apps: [String]) -> [Proc] {
        let roots = apps.filter { $0.hasSuffix(".app") }.map { $0 + "/" }
        guard !roots.isEmpty else { return [] }
        var pids = [Int32](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 64)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        var buf = [CChar](repeating: 0, count: 4096)
        return pids.prefix(Int(max(0, n))).compactMap { pid in
            guard pid > 0, proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
            let p = String(cString: buf)
            guard roots.contains(where: { p.hasPrefix($0) }) else { return nil }
            var u = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &u) { q in q.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
            return Proc(pid: pid, path: p, bytes: ok == 0 ? Int64(u.ri_phys_footprint) : 0)
        }
    }
    public static func alive(_ p: Proc) -> Bool {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(p.pid, &buf, UInt32(buf.count)) > 0 && String(cString: buf) == p.path
    }
}
