import XCTest
@testable import UpkeepCore

final class CadenceTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()
    func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    func app(_ name: String, _ v: String = "1.0", build: String = "1", id: String? = nil) -> InstalledApp {
        InstalledApp(path: "/Applications/\(name).app", name: name, bundleID: id ?? "com.test.\(name)", version: v, build: build, minimumSystem: nil, hints: .init())
    }

    // MARK: 上次结果落盘

    func testSnapshotRoundTripKeepsEveryStatus() throws {
        let info = UpdateInfo(source: .sparkle, version: "2.0", build: "200", downloadURL: URL(string: "https://example.com/a.dmg"),
                              releaseDate: at(2026, 12, 1, 9), notes: "修了几个问题")
        let all: [CheckResult] = [
            .init(app: app("A"), status: .updateAvailable(info)), .init(app: app("B"), status: .upToDate(.homebrew)),
            .init(app: app("C"), status: .managedBySetapp), .init(app: app("D"), status: .managedByAppStore(info)),
            .init(app: app("E"), status: .managedByAppStore(nil)), .init(app: app("F"), status: .system),
            .init(app: app("G"), status: .unknown), .init(app: app("H"), status: .failed("Sparkle: timeout")),
            .init(app: app("I"), status: .ignored(info)),
        ]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("freshen-test-\(UUID().uuidString)/last-check.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let when = at(2026, 12, 24, 7)
        CheckCache.save(all, date: when, file: file)
        let back = try XCTUnwrap(CheckCache.load(file: file, now: when.addingTimeInterval(3600)))
        XCTAssertEqual(back.results, all)
        XCTAssertEqual(back.date, when)
    }

    func testSnapshotTooOldOrEmptyOrBrokenIsNotShown() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("freshen-test-\(UUID().uuidString)/last-check.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        XCTAssertNil(CheckCache.load(file: file))
        let when = at(2026, 11, 1, 7)
        CheckCache.save([.init(app: app("A"), status: .unknown)], date: when, file: file)
        XCTAssertNotNil(CheckCache.load(file: file, now: when.addingTimeInterval(29 * 86400)))
        XCTAssertNil(CheckCache.load(file: file, now: when.addingTimeInterval(31 * 86400)), "一个多月前的结果不拿出来")
        XCTAssertNil(CheckCache.load(file: file, now: when.addingTimeInterval(-3600)), "日期在将来的不认")
        CheckCache.save([], date: when, file: file)
        XCTAssertNotNil(CheckCache.load(file: file, now: when), "空结果不覆盖上一份")
        try? Data("{not json".utf8).write(to: file)
        XCTAssertNil(CheckCache.load(file: file, now: when))
    }

    func testDiffKeepsUnchangedAndRechecksChanged() {
        let cached: [CheckResult] = [
            .init(app: app("Same"), status: .upToDate(.sparkle)),
            .init(app: app("Bumped", "1.0"), status: .updateAvailable(UpdateInfo(source: .sparkle, version: "1.1"))),
            .init(app: app("Rebuilt", "1.0", build: "1"), status: .upToDate(.sparkle)),
            .init(app: app("Gone"), status: .unknown),
            .init(app: app("Swapped", id: "com.old"), status: .unknown),
        ]
        let now = [app("Same"), app("Bumped", "1.1"), app("Rebuilt", "1.0", build: "2"), app("New"), app("Swapped", id: "com.new")]
        let d = CheckCache.diff(cached: cached, now: now)
        XCTAssertEqual(d.keep.map(\.app.name), ["Same"])
        XCTAssertEqual(Set(d.recheck.map(\.name)), ["Bumped", "Rebuilt", "New", "Swapped"])
        XCTAssertEqual(d.removed, 1)
        XCTAssertEqual(d.gone.count, 1)
        XCTAssertTrue(d.changed)
        XCTAssertFalse(CheckCache.diff(cached: cached, now: cached.map(\.app)).changed, "什么都没变就不用查")
    }

    // MARK: 多久来一次

    func testRecordMergesSameVisitAndReportsGap() {
        var c = Cadence()
        XCTAssertNil(c.record(at(2026, 12, 1, 10)))
        XCTAssertNil(c.record(at(2026, 12, 1, 12)), "4 小时内再开算同一次")
        XCTAssertEqual(c.opens.count, 1)
        XCTAssertEqual(c.record(at(2026, 12, 8, 10)), 7)
        XCTAssertEqual(c.record(at(2026, 12, 8, 20)), 0)
        for i in 0..<20 { c.record(at(2027, 1, 1 + i, 10)) }
        XCTAssertEqual(c.opens.count, Cadence.keep)
    }

    func testRhythm() {
        XCTAssertEqual(Cadence(opens: [at(2026, 12, 1, 10), at(2026, 12, 2, 10)]).rhythm, .unknown)
        XCTAssertEqual(Cadence(opens: (1...6).map { at(2026, 12, $0, 10) }).rhythm, .often)
        XCTAssertEqual(Cadence(opens: [1, 8, 15, 22].map { at(2026, 12, $0, 10) }).rhythm, .weekly)
        XCTAssertEqual(Cadence(opens: [at(2026, 9, 1, 10), at(2026, 10, 1, 10), at(2026, 11, 5, 10), at(2026, 12, 9, 10)]).rhythm, .rarely)
    }

    func testSlotFollowsHabitAndStaysInDaytime() {
        // 不到 5 次：跟上一次；半夜打开的收到 9 点
        let few = Cadence(opens: [at(2026, 12, 22, 2)])   // 周二凌晨 2 点
        XCTAssertEqual(few.slot(calendar: cal)?.weekday, 3)
        XCTAssertEqual(few.slot(calendar: cal)?.hour, 9)
        // 多数在周六晚上 10 点多：取周六，钟点收到 21
        let habit = Cadence(opens: [at(2026, 11, 21, 22), at(2026, 11, 28, 22), at(2026, 12, 5, 22), at(2026, 12, 12, 22), at(2026, 12, 16, 11), at(2026, 12, 19, 22)])
        XCTAssertEqual(habit.slot(calendar: cal)?.weekday, 7)
        XCTAssertEqual(habit.slot(calendar: cal)?.hour, 21)
    }

    func testReminderDatesSpreadOutAndStop() {
        let last = at(2026, 12, 24, 15)   // 周四 15 点
        let c = Cadence(opens: [last])
        let plan = c.reminderDates(now: last.addingTimeInterval(60), calendar: cal)
        XCTAssertEqual(plan.map(\.step), [7, 14, 28, 56])
        XCTAssertEqual(plan.map(\.date), [at(2026, 12, 31, 15), at(2027, 1, 7, 15), at(2027, 1, 21, 15), at(2027, 2, 18, 15)])
        // 过了第一条的时刻：只剩后面的，且都在将来
        let later = c.reminderDates(now: at(2027, 1, 2, 9), calendar: cal)
        XCTAssertEqual(later.map(\.step), [14, 28, 56])
        // 两个月都没来：一条不剩，不再打扰
        XCTAssertTrue(c.reminderDates(now: at(2027, 3, 1, 9), calendar: cal).isEmpty)
        XCTAssertTrue(Cadence().reminderDates(calendar: cal).isEmpty)
    }

    func testReminderTextSaysWhenTheNumberIsFrom() {
        let checked = at(2026, 12, 24, 15)
        // 刚查到的数
        let fresh = ReminderText.content(fire: checked.addingTimeInterval(3 * 3600), pending: 5, checked: checked, now: checked)
        XCTAssertNotNil(fresh)
        XCTAssertTrue(fresh!.title.contains("5"))
        // 一周前查到的数：正文要带日期
        let stale = ReminderText.content(fire: at(2026, 12, 31, 15), pending: 5, checked: checked, now: checked)!
        XCTAssertNotEqual(stale.body, fresh!.body)
        XCTAssertTrue(stale.body.contains("24"), stale.body)
        // 没有待更新、马上到点、常新还开着：不发
        XCTAssertNil(ReminderText.content(fire: checked.addingTimeInterval(3600), pending: 0, checked: checked, now: checked))
        // 没有待更新、一周后：请他回来查一遍，写隔了几天
        let none = ReminderText.content(fire: at(2026, 12, 31, 15), pending: 0, checked: checked, now: checked)!
        XCTAssertTrue(none.title.contains("7"), none.title)
    }
}
