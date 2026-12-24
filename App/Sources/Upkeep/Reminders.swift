import SwiftUI
import AppKit
import UserNotifications
import UpkeepCore

// 一周来一次（2026-12-24 作者「我们不会把它做成一个用户每天都要打开的产品，但是目前好像没有通知机制定时把它打开……
// 可能每周才能打开一次，且根据使用频率帮他做一些产品上的优化」）。
// 原来的通知只在常新开着、定时查到更新时当场发，只有答应过开机照看的人有权限；常新一退出，就没有任何东西把人带回来。
// 近 20 天 72 人里 37 人只出现过一天，点通知回来的是 0 次。
// 现在：每次检查完，把通知预先交给系统排好（上次打开之后大约第 7、14、28、56 天，落在他平时打开的星期和钟点），
// 常新退出了系统也照发；他一打开就全部重排，所以常来的人一条也收不到，不来的人间隔越拉越长、四条发完就停。
// 开机照看那一问答了「好」的人当时就给了正式的通知许可；答「不用」的人走系统的「静默送达」：不弹授权框，通知只进通知中心、不出横幅，上面有保留和关闭两个按钮。
// 还没答的先不碰通知。

/// 这一次到访：隔了几天回来、平时多久来一次
@MainActor
enum Visit {
    private(set) static var awayDays: Int?
    private(set) static var rhythm: Cadence.Rhythm = .unknown
    /// 隔了 3 天以上才回来
    static var returning: Bool { (awayDays ?? 0) >= 3 }

    /// 用户把窗口叫到面前时记一次（开机自己拉起的不算）
    static func note() {
        guard !Env.snapshot else { return }
        var c = Cadence.load(.standard)
        if let d = c.record() { awayDays = d }
        c.save(.standard)
        rhythm = c.rhythm
        // 通知中心里还留着的提醒已经用不上了
        if Reminders.available { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: Reminders.ids) }
        // 提醒是从「上次来」往后数的，来过就重排
        Reminders.touch(Model.current)
    }

    /// 隔了几天回来、又有攒下的更新：窗口先开在「更新」
    static func landOnUpdates(pending: Int) -> Bool { returning && pending > 0 }
}

@MainActor
enum Reminders {
    static let enabledKey = "weeklyReminder"
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
    /// 含 0.8.16 起当场发的那一条的标识，一并清掉
    nonisolated static let ids = Cadence.steps.map { "weekly-\($0)" } + ["updates"]
    private static var reported = false

    /// 没装成 App、直接跑可执行文件（出图、量切页）时系统不给通知中心，一碰就崩
    nonisolated static let available = Bundle.main.bundleIdentifier != nil

    private static var generation = 0
    private static var touched = false

    /// 待更新的数变了、他来过了：过几秒重排一次（装一批会连着变很多次，攒一攒）
    static func touch(_ model: Model?) {
        guard let model, !touched, !Env.snapshot, available else { return }
        touched = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak model] in
            touched = false
            if let model { reschedule(model) }
        }
    }

    static func reschedule(_ model: Model) {
        guard !Env.snapshot, available else { return }
        generation += 1
        let gen = generation
        let center = UNUserNotificationCenter.current()
        guard enabled else { center.removePendingNotificationRequests(withIdentifiers: ids); return }
        let pending = model.pendingCount
        let checked = model.lastChecked ?? Date()
        let plan: [(id: String, date: Date, title: String, body: String)] = Cadence.load(.standard).reminderDates().compactMap { step, date in
            guard let c = ReminderText.content(fire: date, pending: pending, checked: checked) else { return nil }
            return ("weekly-\(step)", date, c.title, c.body)
        }
        // 开机照看那一问答过了（或者已经开着）才碰通知：答「好」的那一刻会弹系统的授权框，在那之前要了静默许可，框可能就不弹了
        let answered = UserDefaults.standard.bool(forKey: LoginPrompt.askedKey) || LoginItem.isOn
        let first = !reported
        reported = true
        center.getNotificationSettings { s in
            let status = s.authorizationStatus
            Task { @MainActor in
                // 等系统回话的工夫又重排过、或者开关关了：这一次作废，免得把旧的加回去
                guard gen == generation, enabled else { return }
                let put: @MainActor () -> Void = {
                    guard gen == generation, enabled else { return }
                    let center = UNUserNotificationCenter.current()
                    center.removePendingNotificationRequests(withIdentifiers: ids)
                    // 系统日历设成佛历、和历的机器上，年份要按公历交给系统
                    let cal = Calendar(identifier: .gregorian)
                    for p in plan {
                        let c = UNMutableNotificationContent()
                        c.title = p.title; c.body = p.body
                        var when = cal.dateComponents([.year, .month, .day, .hour, .minute], from: p.date)
                        when.calendar = cal
                        center.add(UNNotificationRequest(identifier: p.id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
                    }
                    HangWatch.log.notice("mark reminders \(plan.count, privacy: .public) first \(plan.first.map { Fmt.dateTime($0.date) } ?? "-", privacy: .public)")
                }
                var auth = "none"
                switch status {
                case .authorized: auth = "allowed"; put()
                case .provisional: auth = "quiet"; put()
                case .notDetermined where answered:
                    // 答了「不用」的人（那一问问的是开机照看，不是通知）：要一个静默送达的许可，不弹框，通知只进通知中心
                    auth = "quiet"
                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .provisional]) { ok, _ in
                        if ok { Task { @MainActor in put() } }
                    }
                default: UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
                }
                if first { Telemetry.shared.track(.reminderPlan(count: auth == "none" ? 0 : plan.count, pending: pending, auth: auth)) }
            }
        }
    }

    /// 系统里是不是把常新的通知关了（设置页打开时看一眼）
    static func blocked() async -> Bool {
        guard available else { return false }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    /// 设置里打开开关：要正式的通知许可。返回 false 是系统里关着，要去系统设置开
    static func turnOn() async -> Bool {
        enabled = true
        guard available else { return true }
        let center = UNUserNotificationCenter.current()
        let s = await center.notificationSettings()
        if s.authorizationStatus == .denied { return false }
        if s.authorizationStatus != .authorized {
            _ = try? await center.requestAuthorization(options: [.alert, .badge])
        }
        return await center.notificationSettings().authorizationStatus != .denied
    }
}

/// 隔很久才来一次的人，这次手动装完一批、一个都没失败：问一次以后要不要直接装（只问一次；设置里随时能改）
struct AutoPrompt: View {
    @EnvironmentObject var model: Model
    static let askedKey = "autoPromptAsked"
    @AppStorage(AutoPrompt.askedKey) private var asked = false
    /// 离屏出图核对用
    var force = false

    var due: Bool {
        guard !asked, !Env.snapshot, !model.settings.autoInstallSafe, !model.installingAll, !model.showIntro,
              UserDefaults.standard.bool(forKey: LoginPrompt.askedKey) || LoginItem.isOn,   // 一次只问一件事，开机照看先问
              let run = model.lastRun, run.installed > 0, run.failed == 0 else { return false }
        return Visit.returning || Visit.rhythm == .weekly || Visit.rhythm == .rarely
    }

    var body: some View {
        if force || due {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 18)).foregroundStyle(UP.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("以后这类更新，常新直接装上？", "Install updates like these automatically from now on?")).font(UP.strong)
                    Text(L10n.t("只装修复版和小版本，旧版本照样留 3 天；大版本还是先问你。",
                                "Only minor and patch releases. Old versions are still kept for 3 days, and major versions still ask first."))
                        .font(UP.small).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.t("不用", "No Thanks")) { model.ui(.auto_prompt_no); asked = true }
                Button(L10n.t("好", "Turn On")) {
                    model.ui(.auto_prompt_yes)
                    asked = true
                    model.settings.autoInstallSafe = true
                    Telemetry.shared.track(.settingChanged(key: "auto_install_safe", on: true))
                    model.objectWillChange.send()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .padding(.horizontal, 24).padding(.bottom, 16)
            .frame(maxWidth: 640)
        }
    }
}
