import Foundation

/// B3 版本比较。原则：拿不准就不判「有更新」，宁可漏报不误报。
public enum Version {
    /// 把版本串拆成数字段："v1.2.3-beta (456)" → [1,2,3]。没有数字返回空。
    public static func components(_ raw: String) -> [Int] {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if let i = s.firstIndex(where: { $0 == " " || $0 == "(" || $0 == "-" || $0 == "+" || $0 == "_" }) { s = String(s[..<i]) }
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        var out: [Int] = []
        for part in s.split(separator: ".", omittingEmptySubsequences: false) {
            let digits = part.prefix(while: { $0.isNumber })
            guard !digits.isEmpty, let n = Int(digits.prefix(18)) else { break }
            out.append(n)
        }
        return out
    }

    /// 数字段比较，末尾补零：1.2 == 1.2.0。
    public static func compare(_ a: [Int], _ b: [Int]) -> ComparisonResult {
        let n = max(a.count, b.count)
        for i in 0..<n {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    public static func compare(_ a: String, _ b: String) -> ComparisonResult? {
        let ca = components(a), cb = components(b)
        guard !ca.isEmpty, !cb.isEmpty else { return nil }
        return compare(ca, cb)
    }

    /// 已装版本相对远端是否落后。
    /// - 先比展示版本；相同再比 build（两边都有且都是纯数字段时）。
    /// - 远端版本明显是日期型（20251203）而本地不是，或段数差异离谱时，不判更新。
    public static func isOutdated(installedVersion: String, installedBuild: String,
                                  remoteVersion: String, remoteBuild: String?) -> Bool {
        let iv = components(installedVersion), rv = components(remoteVersion)
        guard !iv.isEmpty, !rv.isEmpty else {
            // 展示版本解析不了，退回 build 比较
            if let rb = remoteBuild, let r = compare(installedBuild, rb) { return r == .orderedAscending }
            return false
        }
        if looksLikeDate(rv) != looksLikeDate(iv) { return false }
        switch compare(iv, rv) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame:
            guard let rb = remoteBuild, rb != remoteVersion, installedBuild != installedVersion else { return false }
            let ib = components(installedBuild), rbc = components(rb)
            guard !ib.isEmpty, !rbc.isEmpty, ib.count == rbc.count || (ib.count == 1 && rbc.count == 1) else { return false }
            return compare(ib, rbc) == .orderedAscending
        }
    }

    /// 远端比本机多出尾段且前面完全相同（5.11.3 vs 5.11.3.43806934）：尾段多半是 build 或哈希。
    /// 本机 build 是单个数字时拿它和尾段比，否则判不更新。
    public static func newerIgnoringTrailingBuild(installed iv: [Int], installedBuild ib: [Int], remote rv: [Int]) -> Bool {
        if rv.count > iv.count, Array(rv.prefix(iv.count)) == iv {
            guard let tail = rv.dropFirst(iv.count).first else { return false }
            if tail == 0 { return false }                // 7.50 vs 7.50.0
            if tail < 1000 { return true }               // 7.50 → 7.50.3：小号是补丁版本
            if ib.count == 1 { return ib[0] < tail && tail < ib[0] * 100 + 100_000 }
            return false                                 // 大号且无法对照：多半是 build 或哈希
        }
        return compare(iv, rv) == .orderedAscending
    }

    public static func looksLikeDate(_ c: [Int]) -> Bool {
        guard let f = c.first else { return false }
        // 只把 19000101 以上的单段大数当日期型（20251203）；2025.12.3 这类年份开头的版本照常比较
        return f >= 19000101
    }
}
