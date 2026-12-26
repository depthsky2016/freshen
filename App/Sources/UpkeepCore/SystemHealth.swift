import Foundation

// macOS 自己的状态（第三十二轮）：只挑要留意的说，都好就不出现。只读，不改任何设置；读不到的当没有这一条，不猜。

public enum SystemHealth {
    public enum Issue: Hashable, Sendable {
        case macUpdate(String)
        case securityUpdatesOff
        case diskNotEncrypted
        case gatekeeperOff
        case sipOff
        case noBackup
        case backupOld(days: Int)
        case battery(percent: Int?)
        case diskFailing
        case restart(days: Int)
    }

    /// 各条命令和设置文件的原样结果；nil 是没读到
    public struct Raw: Sendable {
        public var update: Data?, timeMachine: Data?, power: Data?, disk: Data?
        public var fileVault: String?, gatekeeper: String?, sip: String?
        public var bootDays = 0
        /// 现在的系统版本：装完以后那份清单会晚一点才更新，不高于现在的不提
        public var os = "0"
        public init() {}
    }

    static func dict(_ d: Data?) -> [String: Any]? { d.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any] }

    public static func issues(_ r: Raw, now: Date = Date()) -> [Issue] {
        var out: [Issue] = []
        if let u = dict(r.update) {
            let l = (u["RecommendedUpdates"] as? [[String: Any]] ?? []).filter { ($0["Display Name"] as? String ?? "").contains("macOS") && (($0["Display Version"] as? String).map { $0.compare(r.os, options: .numeric) == .orderedDescending } ?? true) }
            if let m = l.first { out.append(.macUpdate([m["Display Name"] as? String, m["Display Version"] as? String].compactMap { $0 }.reduce("") { $0.contains($1) ? $0 : $0.isEmpty ? $1 : $0 + " " + $1 })) }
            // 没写过就是出厂的样子：开着
            let on = { (k: String) in (u[k] as? NSNumber)?.boolValue ?? true }
            if !on("CriticalUpdateInstall") || !on("ConfigDataInstall") { out.append(.securityUpdatesOff) }
        }
        if let s = r.fileVault, s.contains("FileVault is Off") { out.append(.diskNotEncrypted) }
        if let s = r.gatekeeper, s.contains("assessments disabled") { out.append(.gatekeeperOff) }
        if let s = r.sip, s.contains("status: disabled") { out.append(.sipOff) }
        if let t = dict(r.timeMachine) {
            let d = t["Destinations"] as? [[String: Any]] ?? []
            if d.isEmpty { out.append(.noBackup) }
            else if let last = d.flatMap({ $0["SnapshotDates"] as? [Date] ?? [] }).max() {
                let days = Int(now.timeIntervalSince(last) / 86400)
                if days >= 30 { out.append(.backupOld(days: days)) }
            }
        }
        if let b = battery(r.power), b.bad || (b.percent ?? 100) < 80 { out.append(.battery(percent: b.percent.flatMap { $0 < 80 ? $0 : nil })) }
        if let s = dict(r.disk)?["SMARTStatus"] as? String, s == "Failing" { out.append(.diskFailing) }
        if r.bootDays >= 30 { out.append(.restart(days: r.bootDays)) }
        return out
    }

    static func battery(_ d: Data?) -> (bad: Bool, percent: Int?)? {
        guard let d, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let l = j["SPPowerDataType"] as? [[String: Any]],
              let h = l.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first else { return nil }
        let p = (h["sppower_battery_health_maximum_capacity"] as? String).flatMap { Int($0.filter(\.isNumber)) }
        return ((h["sppower_battery_health"] as? String).map { $0 != "Good" } ?? false, p)
    }

    /// 查到了、确实正常的几项。没读到的不算正常，也不出现
    public enum Fine: Hashable, Sendable { case upToDate, securityUpdates, diskEncrypted, gatekeeper, sip, backup, battery(percent: Int?), disk }

    public static func fine(_ r: Raw, now: Date = Date()) -> [Fine] {
        var out: [Fine] = []
        let bad = issues(r, now: now)
        if let u = dict(r.update) {
            // 系统最近两周真查过更新，又没有要装的，才说是最新的
            if let d = u["LastFullSuccessfulDate"] as? Date ?? u["LastSuccessfulDate"] as? Date, now.timeIntervalSince(d) < 14 * 86400,
               !bad.contains(where: { if case .macUpdate = $0 { return true }; return false }) { out.append(.upToDate) }
            if !bad.contains(.securityUpdatesOff) { out.append(.securityUpdates) }
        }
        if let s = r.fileVault, s.contains("FileVault is On") { out.append(.diskEncrypted) }
        if let s = r.gatekeeper, s.contains("assessments enabled") { out.append(.gatekeeper) }
        if let s = r.sip, s.contains("status: enabled") { out.append(.sip) }
        if let t = dict(r.timeMachine), let l = (t["Destinations"] as? [[String: Any]])?.flatMap({ $0["SnapshotDates"] as? [Date] ?? [] }).max(), now.timeIntervalSince(l) < 30 * 86400 { out.append(.backup) }
        if let b = battery(r.power), !b.bad, (b.percent ?? 100) >= 80 { out.append(.battery(percent: b.percent)) }
        if let s = dict(r.disk)?["SMARTStatus"] as? String, s == "Verified" { out.append(.disk) }
        return out
    }

    /// 一次读完，几条命令同时跑，都不要管理员密码
    public static func read() async -> Raw {
        @Sendable func out(_ exe: String, _ a: [String]) async -> String? { await Task.detached(priority: .utility) { Shell.run(exe, a, timeout: 15).map { $0.stdout + $0.stderr } }.value }
        @Sendable func data(_ exe: String, _ a: [String]) async -> Data? { await Task.detached(priority: .utility) { Shell.run(exe, a, timeout: 20).map { Data($0.stdout.utf8) } }.value }
        async let fv = out("/usr/bin/fdesetup", ["status"])
        async let gk = out("/usr/sbin/spctl", ["--status"])
        async let sip = out("/usr/bin/csrutil", ["status"])
        async let power = data("/usr/sbin/system_profiler", ["-json", "SPPowerDataType"])
        async let disk = data("/usr/sbin/diskutil", ["info", "-plist", "/"])
        var r = Raw()
        r.update = try? Data(contentsOf: URL(fileURLWithPath: "/Library/Preferences/com.apple.SoftwareUpdate.plist"))
        r.timeMachine = try? Data(contentsOf: URL(fileURLWithPath: "/Library/Preferences/com.apple.TimeMachine.plist"))
        let v = ProcessInfo.processInfo.operatingSystemVersion
        r.os = v.patchVersion == 0 ? "\(v.majorVersion).\(v.minorVersion)" : "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        r.bootDays = AppLoad.machine().days
        (r.fileVault, r.gatekeeper, r.sip, r.power, r.disk) = await (fv, gk, sip, power, disk)
        return r
    }
}
