import Foundation

/// 这个人多久打开一次常新（2026-12-24 作者「我们不会把它做成一个用户每天都要打开的产品……可能每周才能打开一次，
/// 且根据使用频率帮他做一些产品上的优化」）。
/// 只在本机记最近十几次打开窗口的时刻，不上传。用它定三件事：
/// 提醒排在一周里哪天几点（按他平时打开的星期和钟点）、隔了几天回来（回来时先给他看攒下的更新）、
/// 是常来的还是隔很久才来一次的（隔很久才来的，装完问一句要不要以后直接装）。
public struct Cadence: Sendable, Equatable {
    public static let key = "openHistory"
    public static let keep = 12
    /// 这么久以内再开窗口算同一次（关了又开、从菜单栏叫回来）
    public static let sameVisit: TimeInterval = 4 * 3600

    public var opens: [Date]
    public init(opens: [Date] = []) { self.opens = opens.sorted() }

    public static func load(_ d: UserDefaults) -> Cadence {
        Cadence(opens: (d.array(forKey: key) as? [Date]) ?? [])
    }
    public func save(_ d: UserDefaults) { d.set(opens, forKey: Cadence.key) }

    /// 记一次打开。返回离上一次打开隔了几天（第一次打开、或同一次到访返回 nil）。
    @discardableResult
    public mutating func record(_ now: Date = Date()) -> Int? {
        guard let last = opens.last else { opens = [now]; return nil }
        guard now.timeIntervalSince(last) >= Cadence.sameVisit else { return nil }
        opens.append(now)
        if opens.count > Cadence.keep { opens.removeFirst(opens.count - Cadence.keep) }
        return Int(now.timeIntervalSince(last) / 86400)
    }

    public var lastOpen: Date? { opens.last }

    /// 相邻两次打开隔的天数，取中间那个
    public var medianGapDays: Double? {
        guard opens.count >= 3 else { return nil }
        let gaps = zip(opens.dropFirst(), opens).map { $0.timeIntervalSince($1) / 86400 }.sorted()
        return gaps[gaps.count / 2]
    }

    public enum Rhythm: String, Sendable { case unknown, often, weekly, rarely }
    /// 常来（两三天一次以内）、大约每周、隔很久；打开不到 3 次看不出来
    public var rhythm: Rhythm {
        guard let g = medianGapDays else { return .unknown }
        return g <= 2.5 ? .often : g <= 10 ? .weekly : .rarely
    }

    /// 他平时在一周里哪天、几点打开：最近 8 次里出现最多的星期和钟点（并列取最近的）。
    /// 不到 5 次时用上一次打开的星期和钟点。钟点收在 9～21 点之间，不在半夜和清早提醒。
    public func slot(calendar: Calendar = .current) -> (weekday: Int, hour: Int)? {
        guard let last = opens.last else { return nil }
        let recent = Array(opens.suffix(8))
        func mode(_ c: Calendar.Component) -> Int {
            guard recent.count >= 5 else { return calendar.component(c, from: last) }
            var n: [Int: Int] = [:]
            for d in recent { n[calendar.component(c, from: d), default: 0] += 1 }
            let best = n.values.max() ?? 0
            return recent.reversed().map { calendar.component(c, from: $0) }.first { n[$0] == best } ?? calendar.component(c, from: last)
        }
        return (mode(.weekday), min(21, max(9, mode(.hour))))
    }

    /// 上一次打开之后大约第 7、14、28、56 天各一个提醒时刻，落在他平时打开的星期和钟点上。
    /// 每次打开都从头重排，所以常来的人一条也收不到；不来的人间隔越拉越长，四条发完就不再发。
    public static let steps = [7, 14, 28, 56]
    public func reminderDates(now: Date = Date(), calendar: Calendar = .current) -> [(step: Int, date: Date)] {
        guard let base = opens.last, let s = slot(calendar: calendar) else { return [] }
        var want = DateComponents()
        want.weekday = s.weekday; want.hour = s.hour; want.minute = 0
        var out: [(Int, Date)] = []
        for step in Cadence.steps {
            // 从第 step-1 天的同一时刻往后找第一个「那个星期几的那个钟点」：最早第 step-1 天，最晚第 step+6 天
            let from = base.addingTimeInterval(Double(step - 1) * 86400)
            guard let d = calendar.nextDate(after: from, matching: want, matchingPolicy: .nextTime),
                  d > now.addingTimeInterval(600), out.last.map({ d > $0.1 }) ?? true else { continue }
            out.append((step, d))
        }
        return out
    }
}

/// 提醒上写什么。内容在排的时候就定死，到点时常新多半没在运行、没法重新数，所以数字是哪天查到的要写明白。
public enum ReminderText {
    /// 常新还开着的话每 6 小时会重排一次。离到点不到这么久、手上又没有待更新的，这一条就不排（没事不打扰）
    public static let quietWindow: TimeInterval = 7 * 3600
    /// 到点时离查到这个数超过这么久，就写上是哪天查到的
    public static let staleAfter: TimeInterval = 12 * 3600

    public static func content(fire: Date, pending: Int, checked: Date, now: Date = Date()) -> (title: String, body: String)? {
        if pending > 0 {
            let title = pending == 1 ? L10n.t("1 个 App 有新版本", "1 app has an update") : L10n.t("\(pending) 个 App 有新版本", "\(pending) apps have updates")
            if fire.timeIntervalSince(checked) > staleAfter {
                let f = DateFormatter(); f.locale = L10n.locale; f.setLocalizedDateFormatFromTemplate("MMMd")
                let day = f.string(from: checked)
                return (title, L10n.t("这是 \(day) 查到的，现在可能更多。点开常新，一次装完。", "Found on \(day); there may be more now. Open Freshen to install them in one go."))
            }
            return (title, L10n.t("点开常新，一次装完。旧版本留 3 天，可以还原。", "Open Freshen to install them in one go. Old versions are kept for 3 days."))
        }
        guard fire.timeIntervalSince(now) >= quietWindow else { return nil }
        let days = max(1, Int((fire.timeIntervalSince(checked) / 86400).rounded()))
        return (days == 1 ? L10n.t("昨天到现在出了哪些新版本", "See what updated since yesterday") : L10n.t("这 \(days) 天出了哪些新版本", "See what updated in the last \(days) days"),
                L10n.t("点开常新查一遍，放心的可以一次装完。", "Open Freshen to check. The safe ones install in one click."))
    }
}
