import Foundation

/// 「这台 Mac」页（第二十五轮）：这台 Mac 像不像刚买来那天。只有做完能还原、不用用户逐个判断的两件事
/// （换上新版本、开机不再启动）算进「焕新」；要用户自己定的（卸载、大版本、权限）另列，不影响「清爽如新」。
public enum MacFresh {
    public enum Phase: Equatable, Sendable { case looking, ready, working, done, fresh }

    /// loaded：App 和启动项都读到了；updates / startup：按一下就能做掉的各有几个；hasResult：刚做完、结果还没看过
    public static func phase(loaded: Bool, working: Bool, updates: Int, startup: Int, hasResult: Bool) -> Phase {
        if working { return .working }
        if hasResult { return .done }
        guard loaded else { return .looking }
        return updates + startup > 0 ? .ready : .fresh
    }

    /// 最近 30 天做成的事
    public struct Month: Equatable, Sendable {
        public var updated = 0, startupOff = 0, removed = 0, revoked = 0
        public var isEmpty: Bool { updated + startupOff + removed + revoked == 0 }
        public init(updated: Int = 0, startupOff: Int = 0, removed: Int = 0, revoked: Int = 0) {
            self.updated = updated; self.startupOff = startupOff; self.removed = removed; self.revoked = revoked
        }
    }

    /// 还原过的不算。启动项按 App 数：同一个 App 关了几项、关过几次都算一个
    public static func month(records: [(kind: Record.Kind, outcome: Record.Outcome, date: Date)], startup: [StartupEntry], revokes: [Date], now: Date = Date()) -> Month {
        let from = now.addingTimeInterval(-30 * 86400)
        let r = records.filter { $0.date >= from && $0.outcome == .installed }
        return Month(updated: r.filter { $0.kind == .update }.count,
                     startupOff: Set(startup.filter { $0.date >= from && $0.action != .on && !$0.undone }.map { $0.path.isEmpty ? $0.appName : $0.path }).count,
                     removed: r.filter { $0.kind == .uninstall }.count,
                     revoked: revokes.filter { $0 >= from }.count)
    }
}
