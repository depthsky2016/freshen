import Foundation

// 匿名使用统计（照 Twinsub 自写 Telemetry）：
// - 事件只来自 TelemetryEvent 枚举，没有自由字符串入口；属性键受 allowedKeys 白名单约束（单测断言）。
// - 数量、时长一律分桶。不发路径、文件名、App 名称、下载地址。
// - 例外：安装与还原事件带 Bundle ID 和版本号（公开 App 的标识），用来算「每一版的还原率 / 失败率」，隐私说明里写明。
// - DEBUG 构建和单测不装 sink，不发任何事件；设置里可关。

public enum TelemetryEvent {
    public enum Initiator: String { case manual, auto, cli, ai }
    /// blocked：安全检查查出真问题（签名坏、没公证、开发者换了、改了名），有意没装，不算「没装上」
    public enum InstallResult: String { case installed, waiting, failed, blocked, app_store, installer, already_current }
    public enum Reason: String {
        case none, extract, download, http_404, timeout, signature, notarization, notarization_unchecked, team_changed, bundle_changed, checksum
        case not_newer, permission, brew, running, no_download, unsupported, other
    }
    public enum UIAction: String {
        case tab_updates, tab_history, tab_uninstall, allow_unnotarized, toggle_select, select_all, select_none, install_selected, stop
        case confirm_major, keep_major, open_detail, open_release_notes, open_rules, open_ignored, open_ai, open_all_apps
        case copy_guide, copy_mcp, copy_cli, retry, open_download_page, allow_team_change, quit_and_install, open_app_store
        case search_history, dismiss_result
        case open_site, search_site, open_group, ask_source, clear_backups
        case tab_picks, open_uninstall, cancel_uninstall, open_pick, open_pick_detail, open_library_get, open_similar
        case open_settings, open_about, send_feedback, copy_diagnostic, open_website, open_privacy_policy
        case enter_select, uninstall_many, ask_ai, get_group, hero_page
        case tab_permissions, permission_filter, permission_grant_access, permission_open_settings, permission_overview, permission_table, permission_relaunch, permission_grant_drag, permission_grant_reopen
        case tab_mac, fresh_all, mac_idle_apps, mac_permissions
        case open_to_update
        case tab_speed, speed_quit, speed_startup_off, speed_boost, speed_reopen, speed_eject, speed_awake_quit, speed_intel_site, speed_autoquit_on, speed_autoquit_off, space_big, space_shots, space_twice, space_trash_empty, space_twins, space_mac_installer, select_group, site_window, site_browser, site_install, site_skip, tab_space, space_clear, space_sort, space_downloads, tab_system, system_fix, tab_addons, addon_clear, addon_settings, addon_browser, addon_keep, guide_start, guide_done
        case tab_startup, startup_open_settings, startup_show_scripts, startup_grant, startup_clean, startup_quit_now, startup_undo_all
        case menubar_open_main, menubar_update_all, menubar_check, menubar_quit, open_from_notification, login_prompt_yes, login_prompt_no
        case tab_tools, menubar_show, tool_awake, tool_mic, tool_wrap, tool_wrap_reopen, tool_drives, tool_wipe, tool_net, tool_ip, tool_check, tool_battery, tool_color, tool_copy, tool_recent, tool_recent_open, tool_traffic, tool_traffic_quit, tool_sound, tool_off, tool_desk, tool_qr, tool_more, tool_translate, tool_timer, tool_password, tool_shrink, tool_read_text, tool_popular, tool_ai, tool_pure, tool_site, tool_tip, tool_tip_close, tool_convert, tool_zones, tool_days, tool_words, tool_opens, tool_opens_set, tool_fix, tool_fix_run, tool_about, tool_pixels, tool_file, tool_video, tool_audio, tool_pdf, tool_zip, tool_holder, tool_qr_read, tool_find, tool_typing, tool_typing_app
        case auto_prompt_yes, auto_prompt_no, reminder_on, reminder_off
        case password_free_on, password_free_off, intro_start, intro_skip, intro_done, intro_replay, steps_grant, steps_stay, steps_done, steps_close, app_store_all, app_store_one
    }
    public enum AIClient: String { case claude_code, claude_desktop, codex, cursor, other }

    case appOpen(first: Bool)
    case checkDone(apps: Int, updates: Int, safe: Int, major: Int, fresh: Int, ignored: Int, appStore: Int, unknown: Int, failed: Int, timeouts: Int, seconds: Double, trigger: String = "cli", manual: Int = 0, catalog: Int = 0, sited: Int = 0)
    case installResult(bundleID: String, toVersion: String, source: String, initiator: Initiator, verdict: String, result: InstallResult, reason: Reason, seconds: Double)
    case installBatch(count: Int, selected: Int, initiator: Initiator)
    case rollback(bundleID: String, badVersion: String, initiator: Initiator, ok: Bool, hoursSinceInstall: Double)
    case ignoreSet(kind: String, initiator: Initiator)
    case ignoreRemoved(kind: String)
    case ui(UIAction)
    case settingChanged(key: String, on: Bool)
    case aiCall(tool: String, client: AIClient, allowed: Bool)
    /// 家族卡（作者的其他作品）：target 是登记表里的产品 key（公开的产品代号），slot 是卡的位置
    case familyImpression(target: String, slot: String, primary: Bool)
    case familyClick(target: String, slot: String, primary: Bool)
    case familyClose(target: String, slot: String)
    /// 做成第一件事（记录里第一次出现成功的）：kind 是哪一种操作
    case firstWin(kind: String)
    /// 卸载：残留项数、残留清单是否来自 Homebrew
    case uninstall(leftovers: Int, fromCatalog: Bool, initiator: Initiator)
    case uninstallRestored(hoursSince: Double)
    /// 严选：target 是严选目录里的 key（公开的 cask 名），result 成功 / 失败原因
    case pickInstall(target: String, ok: Bool, reason: Reason)
    /// 软件库：打开某个分类的完整列表或搜索（group 是分类 key，搜索记 search），装了哪一个（公开的 cask 名）
    case libraryOpen(group: String)
    case libraryInstall(target: String, ok: Bool, reason: Reason)
    /// 界面卡住（主线程超过 0.5 秒没响应）：卡了多久（分桶）、当时在检查 / 在装没有（2026-12-11 起）、在哪一页、是不是刚切回常新 3 秒内（2026-12-31 起）
    case uiHang(seconds: Double, checking: Bool, installing: Bool, page: HangPage, back: Bool)
    /// 权限页读到的现状：有那四项之一的 App 数、其中超过 1 个月没打开的、删了还列在系统设置里的。只报分桶后的数量，不报是哪些 App。
    case permissionsSeen(access: String, holding: Int, idle: Int, gone: Int)
    /// 一次收回：几个 App、收回了几项、系统没让收回的几项、收回后还剩几个很久没打开的
    case permissionRevoke(apps: Int, caps: Int, refused: Int, idleLeft: Int)
    /// 启动页读到的现状（0.10.0 起）：开机会自己启动的 App 数、其中超过 1 个月没打开的、App 已经不在的、关过又自己开了的；list 是「登录时打开」那张名单读到没有。只报分桶后的数量
    case startupSeen(list: Bool, atLogin: Int, idle: Int, gone: Int, back: Int)
    /// 一次关掉 / 开回 / 清掉：几个 App、几项、没做成几项、做完还剩几个开机启动的
    case startupChange(action: String, apps: Int, items: Int, refused: Int, atLoginLeft: Int)

    /// 打开窗口时第一屏内容从哪来：cached 上次的结果直接摆出来 / fresh 没有可用的上次结果、等整轮查完；
    /// age 是上次检查离现在多久，away 是离上次打开隔了几天，rhythm 是常来 / 每周 / 隔很久（2026-12-24 起）
    case openReady(cached: Bool, ageHours: Double, awayDays: Int, rhythm: String)
    /// 从点开常新到第一屏画出来用了多久（0.15.0 起，分桶）；开机拉起、过后才开窗口的不算
    case launchReady(ms: Int)
    /// 排好的提醒：几条、当时有几个待更新、通知是允许 / 静默送达 / 没有权限
    case reminderPlan(count: Int, pending: Int, auth: String)
    /// 第一次打开的开场（0.11.0 起，重看的不报）：end 是 landed 看完 / skipped 跳过 / slow 太久没等到 / offline 没连上网；seconds 从打开到落定；updates、startup 是摆出来能一下做掉的各几个
    case firstLook(end: String, seconds: Double, updates: Int, startup: Int)
    /// 用户点了「请常新补上来源」：这个 App 的名字、标识、版本、签名里的开发者。只在用户点了才发，一个 App 一条
    case sourceRequest(bundleID: String, name: String, version: String, developer: String)

    public var name: String {
        switch self {
        case .appOpen: return "app_open"
        case .checkDone: return "check_done"
        case .installResult: return "install_result"
        case .installBatch: return "install_batch"
        case .rollback: return "rollback"
        case .ignoreSet: return "ignore_set"
        case .ignoreRemoved: return "ignore_removed"
        case .ui: return "ui_action"
        case .settingChanged: return "setting_changed"
        case .aiCall: return "ai_call"
        case .familyImpression: return "family_impression"
        case .familyClick: return "family_click"
        case .familyClose: return "family_close"
        case .firstWin: return "first_win"
        case .uninstall: return "uninstall"
        case .uninstallRestored: return "uninstall_restored"
        case .pickInstall: return "pick_install"
        case .libraryOpen: return "library_open"
        case .libraryInstall: return "library_install"
        case .uiHang: return "ui_hang"
        case .permissionsSeen: return "permissions_seen"
        case .permissionRevoke: return "permission_revoke"
        case .startupSeen: return "startup_seen"
        case .startupChange: return "startup_change"
        case .openReady: return "open_ready"
        case .launchReady: return "launch_ready"
        case .reminderPlan: return "reminder_plan"
        case .firstLook: return "first_look"
        case .sourceRequest: return "source_request"
        }
    }

    public static let allowedKeys: [String: Set<String>] = [
        "app_open": ["first"],
        "check_done": ["apps", "updates", "safe", "major", "fresh", "ignored", "app_store", "unknown", "failed", "timeouts", "seconds", "trigger", "manual", "catalog", "sited"],
        "source_request": ["bundle_id", "name", "version", "developer"],
        "install_result": ["bundle_id", "to_version", "source", "initiator", "verdict", "result", "reason", "seconds"],
        "install_batch": ["count", "selected", "initiator"],
        "rollback": ["bundle_id", "bad_version", "initiator", "ok", "hours_since_install"],
        "ignore_set": ["kind", "initiator"],
        "ignore_removed": ["kind"],
        "ui_action": ["action"],
        "setting_changed": ["key", "on"],
        "ai_call": ["tool", "client", "allowed"],
        "family_impression": ["target", "slot", "primary"],
        "family_click": ["target", "slot", "primary"],
        "family_close": ["target", "slot"],
        "first_win": ["kind"],
        "uninstall": ["leftovers", "from_catalog", "initiator"],
        "uninstall_restored": ["hours_since"],
        "pick_install": ["target", "ok", "reason"],
        "library_open": ["group"],
        "library_install": ["target", "ok", "reason"],
        "ui_hang": ["ms", "checking", "installing", "page", "back"],
        "permissions_seen": ["access", "holding", "idle", "gone"],
        "permission_revoke": ["apps", "caps", "refused", "idle_left"],
        "startup_seen": ["list", "at_login", "idle", "gone", "back"],
        "startup_change": ["action", "apps", "items", "refused", "at_login_left"],
        "open_ready": ["cached", "age", "away", "rhythm"],
        "launch_ready": ["ms"],
        "reminder_plan": ["count", "pending", "auth"],
        "first_look": ["end", "seconds", "updates", "startup"],
    ]

    public var properties: [String: Any] {
        switch self {
        case .appOpen(let f): return ["first": f]
        case let .checkDone(apps, updates, safe, major, fresh, ignored, appStore, unknown, failed, timeouts, seconds, trigger, manual, catalog, sited):
            return ["apps": Bucket.count(apps), "updates": Bucket.count(updates), "safe": Bucket.count(safe), "major": Bucket.count(major),
                    "fresh": Bucket.count(fresh), "ignored": Bucket.count(ignored), "app_store": Bucket.count(appStore),
                    "unknown": Bucket.count(unknown), "failed": Bucket.count(failed), "timeouts": Bucket.count(timeouts), "seconds": Bucket.seconds(seconds), "trigger": trigger,
                    "manual": Bucket.count(manual), "catalog": Bucket.count(catalog), "sited": Bucket.count(sited)]
        case let .sourceRequest(b, n, v, d):
            return ["bundle_id": Self.safeID(b), "name": String(n.prefix(60)), "version": Self.safeVersion(v), "developer": String(d.prefix(80))]
        case let .installResult(b, v, src, ini, verdict, result, reason, seconds):
            return ["bundle_id": Self.safeID(b), "to_version": Self.safeVersion(v), "source": src, "initiator": ini.rawValue,
                    "verdict": verdict, "result": result.rawValue, "reason": reason.rawValue, "seconds": Bucket.seconds(seconds)]
        case let .installBatch(c, sel, ini): return ["count": Bucket.count(c), "selected": Bucket.count(sel), "initiator": ini.rawValue]
        case let .rollback(b, v, ini, ok, h):
            return ["bundle_id": Self.safeID(b), "bad_version": Self.safeVersion(v), "initiator": ini.rawValue, "ok": ok, "hours_since_install": Bucket.hours(h)]
        case let .ignoreSet(k, ini): return ["kind": k, "initiator": ini.rawValue]
        case let .ignoreRemoved(k): return ["kind": k]
        case let .ui(a): return ["action": a.rawValue]
        case let .settingChanged(k, on): return ["key": k, "on": on]
        case let .aiCall(t, c, a): return ["tool": t, "client": c.rawValue, "allowed": a]
        case let .familyImpression(t, slot, p): return ["target": Self.safeKey(t), "slot": Self.safeKey(slot), "primary": p]
        case let .familyClick(t, slot, p): return ["target": Self.safeKey(t), "slot": Self.safeKey(slot), "primary": p]
        case let .familyClose(t, slot): return ["target": Self.safeKey(t), "slot": Self.safeKey(slot)]
        case let .firstWin(k): return ["kind": Self.safeKey(k)]
        case let .uninstall(n, c, ini): return ["leftovers": Bucket.count(n), "from_catalog": c, "initiator": ini.rawValue]
        case let .uninstallRestored(h): return ["hours_since": Bucket.hours(h)]
        case let .pickInstall(t, ok, r): return ["target": Self.safeKey(t), "ok": ok, "reason": r.rawValue]
        case let .libraryOpen(g): return ["group": Self.safeKey(g)]
        case let .libraryInstall(t, ok, r): return ["target": Self.safeKey(t), "ok": ok, "reason": r.rawValue]
        case let .uiHang(sec, c, i, p, b): return ["ms": Bucket.hang(sec), "checking": c, "installing": i, "page": p.rawValue, "back": b]
        case let .permissionsSeen(a, h, i, g): return ["access": Self.safeKey(a), "holding": Bucket.count(h), "idle": Bucket.count(i), "gone": Bucket.count(g)]
        case let .permissionRevoke(a, c, r, l): return ["apps": Bucket.count(a), "caps": Bucket.count(c), "refused": Bucket.count(r), "idle_left": Bucket.count(l)]
        case let .startupSeen(l, a, i, g, b): return ["list": l, "at_login": Bucket.count(a), "idle": Bucket.count(i), "gone": Bucket.count(g), "back": Bucket.count(b)]
        case let .startupChange(act, a, n, r, l): return ["action": Self.safeKey(act), "apps": Bucket.count(a), "items": Bucket.count(n), "refused": Bucket.count(r), "at_login_left": Bucket.count(l)]
        case let .openReady(c, age, away, rhythm): return ["cached": c, "age": Bucket.hours(age), "away": Bucket.count(away), "rhythm": Self.safeKey(rhythm)]
        case let .launchReady(ms): return ["ms": ms < 500 ? "0-499" : Bucket.hang(Double(ms) / 1000)]
        case let .firstLook(end, s, u, st): return ["end": Self.safeKey(end), "seconds": Bucket.seconds(s), "updates": Bucket.count(u), "startup": Bucket.count(st)]
        case let .reminderPlan(n, p, auth): return ["count": Bucket.count(n), "pending": Bucket.count(p), "auth": Self.safeKey(auth)]
        }
    }

    /// 反向域名只放行字母数字和 . - _，长度 ≤ 120；不像 Bundle ID 的记 other。
    static func safeID(_ s: String) -> String {
        let ok = s.count <= 120 && s.contains(".") && s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || ".-_".unicodeScalars.contains($0) }
        return ok ? s : "other"
    }
    /// 登记表 key 只放行小写字母、数字和 -，≤ 32
    static func safeKey(_ s: String) -> String {
        let ok = !s.isEmpty && s.count <= 32 && s.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
        return ok ? s : "other"
    }
    static func safeVersion(_ s: String) -> String {
        let ok = s.count <= 40 && s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || ".-_ ()".unicodeScalars.contains($0) }
        return ok ? s : "other"
    }

    public static func initiator(_ i: Initiator_) -> Initiator {
        if i.isAI { return .ai }
        if i.via == "upk" { return .cli }
        if i.rule != nil { return .auto }
        return .manual
    }
    public typealias Initiator_ = UpkeepCore.Initiator

    /// 安全检查查出真问题、有意没装的记 blocked，其余记 failed
    public static func result(_ e: Error) -> InstallResult {
        guard let i = e as? Installer.InstallError else { return .failed }
        switch i {
        // 和更新页「要你决定」一组同口径：常新有意拦下的（含 Apple 那边没核对上公证、安装包里换成了别的 App）
        case .signatureInvalid, .notNotarized, .notarizationUnchecked, .teamMismatch, .renamed, .bundleMismatch, .unsigned: return .blocked
        default: return .failed
        }
    }

    public static func reason(_ e: Error) -> Reason {
        if let i = e as? Installer.InstallError {
            switch i {
            case .noDownload: return .no_download
            case .unsupportedArchive, .appNotFoundInArchive: return .unsupported
            case .bundleMismatch, .renamed: return .bundle_changed
            case .pkgInside, .needsInstaller, .handedToInstaller: return .unsupported
            case .signatureInvalid, .unsigned: return .signature
            case .notNotarized: return .notarization
            case .notarizationUnchecked: return .notarization_unchecked
            case .teamMismatch: return .team_changed
            case .notNewer: return .not_newer
            case .checksumMismatch, .edSignatureInvalid: return .checksum
            case .permissionDenied: return .permission
            case .brewFailed: return .brew
            case .appRunning: return .running
            case .extractFailed: return .extract
            case .download(let m): return m.contains("404") ? .http_404 : (m.lowercased().contains("timed out") || m.contains("超时") ? .timeout : .download)
            case .network(_, let why): return why == .timedOut ? .timeout : .download
            case .alreadyCurrent: return .none
            case .shell: return .other
            }
        }
        return .other
    }

    public static func client(_ name: String) -> AIClient {
        let n = name.lowercased()
        if n.contains("claude") && n.contains("code") { return .claude_code }
        if n.contains("claude") { return .claude_desktop }
        if n.contains("codex") { return .codex }
        if n.contains("cursor") { return .cursor }
        return .other
    }
}

public enum Bucket {
    public static func count(_ n: Int) -> String {
        switch n {
        case ..<1: return "0"
        case 1: return "1"
        case 2...4: return "2-4"
        case 5...9: return "5-9"
        case 10...19: return "10-19"
        case 20...49: return "20-49"
        case 50...99: return "50-99"
        case 100...299: return "100-299"
        case 300...599: return "300-599"
        default: return "600+"
        }
    }
    /// 卡顿时长
    public static func hang(_ s: Double) -> String {
        switch s {
        case ..<1: return "500-999"
        case ..<2: return "1000-1999"
        case ..<5: return "2000-4999"
        default: return "5000+"
        }
    }

    public static func seconds(_ s: Double) -> String {
        switch s {
        case ..<5: return "<5s"
        case ..<15: return "5-15s"
        case ..<30: return "15-30s"
        case ..<60: return "30-60s"
        case ..<180: return "1-3m"
        case ..<600: return "3-10m"
        default: return "10m+"
        }
    }
    public static func hours(_ h: Double) -> String {
        switch h {
        case ..<1: return "<1h"
        case ..<6: return "1-6h"
        case ..<24: return "6-24h"
        case ..<72: return "1-3d"
        default: return "3d+"
        }
    }
}

public protocol TelemetrySink: AnyObject, Sendable {
    func send(event: String, properties: [String: Any])
    func deliver(event: String, properties: [String: Any]) async -> Bool
}
public extension TelemetrySink {
    func deliver(event: String, properties: [String: Any]) async -> Bool { send(event: event, properties: properties); return true }
}

public final class Telemetry: @unchecked Sendable {
    public static let shared = Telemetry()
    public static let enabledKey = "analyticsEnabled"
    public var sink: TelemetrySink?
    let defaults = Bundle.main.bundleIdentifier == "dev.local.freshen" ? UserDefaults.standard : (UserDefaults(suiteName: "dev.local.freshen") ?? .standard)

    public var enabled: Bool {
        get { defaults.object(forKey: Telemetry.enabledKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Telemetry.enabledKey) }
    }

    public func track(_ e: TelemetryEvent) {
        guard enabled, let s = sink else { return }
        s.send(event: e.name, properties: e.properties)
    }
    /// 用户自己点了要发的（请常新补上来源）：不看匿名统计开关，等到对方收下才算数
    public func deliver(_ e: TelemetryEvent) async -> Bool {
        guard let s = sink else { return false }
        return await s.deliver(event: e.name, properties: e.properties)
    }

    /// 统计地址和写入 key 由构建时写进 Info.plist（FreshenTelemetryHost / FreshenTelemetryKey）。
    /// 缺一个、为空、地址不是 https 都当没配置；自行构建默认不配（见 build.sh）。
    static var config: (host: String, key: String)? {
        func value(_ k: String) -> String? {
            let s = (Bundle.main.object(forInfoDictionaryKey: k) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return s.isEmpty || s.hasPrefix("$(") ? nil : s
        }
        guard let h = value("FreshenTelemetryHost"), h.hasPrefix("https://"), let k = value("FreshenTelemetryKey") else { return nil }
        return (h.hasSuffix("/") ? String(h.dropLast()) : h, k)
    }
    public static var configured: Bool { config != nil }

    /// 发布构建才装：App 与 upk 各自在入口调一次。
    public static func installReleaseSink(lib: String) {
        #if DEBUG
        #else
        // 本机拿发布版走流程时不混进真实数据
        if ProcessInfo.processInfo.environment["UPKEEP_NO_TELEMETRY"] != nil { return }
        guard let c = config else { return }      // 没配统计地址或 key：不装 sink，什么都不发
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? AIGuide.version
        shared.sink = PostHogSink(host: c.host, apiKey: c.key, lib: lib, appVersion: v, buildKind: "release")
        #endif
    }
}

/// 直接打 PostHog 的 /batch/（不引 SDK）。distinct_id 是本机随机 UUID；不建人员档案、关闭 GeoIP。
public final class PostHogSink: TelemetrySink, @unchecked Sendable {
    let host: String, apiKey: String, lib: String, appVersion: String, buildKind: String
    let distinctId: String

    public init(host: String, apiKey: String, lib: String, appVersion: String, buildKind: String) {
        self.host = host; self.apiKey = apiKey; self.lib = lib; self.appVersion = appVersion; self.buildKind = buildKind
        distinctId = PostHogSink.installID()
    }

    public static func installID() -> String {
        let d = Bundle.main.bundleIdentifier == "dev.local.freshen" ? UserDefaults.standard : (UserDefaults(suiteName: "dev.local.freshen") ?? .standard)
        if let id = d.string(forKey: "installId") { return id }
        let id = UUID().uuidString.lowercased()
        d.set(id, forKey: "installId")
        return id
    }
    /// 诊断 ID：安装 ID 前 8 位，反馈时对得上遥测。
    public static var diagnosticID: String { String(installID().prefix(8)) }

    public func deliver(event: String, properties: [String: Any]) async -> Bool {
        guard let req = request(event: event, properties: properties), let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return ((resp as? HTTPURLResponse)?.statusCode).map { (200..<300).contains($0) } ?? false
    }
    func request(event: String, properties: [String: Any]) -> URLRequest? {
        var p = properties
        p["$lib"] = lib; p["$lib_version"] = appVersion; p["app_version"] = appVersion; p["app_build"] = buildKind
        p["$app_namespace"] = "dev.local.freshen"
        p["$process_person_profile"] = false; p["$geoip_disable"] = true
        let body: [String: Any] = ["api_key": apiKey,
                                   "batch": [["event": event, "distinct_id": distinctId, "properties": p,
                                              "timestamp": ISO8601DateFormatter().string(from: Date())] as [String: Any]]]
        guard let url = URL(string: host + "/batch/"), let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        return req
    }
    public func send(event: String, properties: [String: Any]) {
        guard let req = request(event: event, properties: properties) else { return }
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { _, _, _ in sem.signal() }.resume()
        // 命令行进程很快退出：最多等 2 秒让请求发出去；App 里在后台线程调用，不卡界面
        if !Thread.isMainThread { _ = sem.wait(timeout: .now() + 2) }
    }
}

/// 卡住时用户在常新的哪一处。只有这几个固定的词，不带任何内容
public enum HangPage: String, CaseIterable, Sendable {
    case mac, discover, home, updates, permissions, startup, uninstall, history, speed, space, system, tools, addons, settings, menubar, other
}
