import SwiftUI
import AppKit
import UserNotifications
import UpkeepCore

// 0.8.16：照看这条链接上（12-11 首周留存分析，docs/research/2026-12-11-首周留存分析.md）。
// 原来关窗就退出、没有菜单栏、开机启动没人开，常新在两次打开之间不存在，用户装完一次就再没理由想起它。
// 现在：关窗后留在菜单栏继续查（Dock 里不占位）；有新版本时图标旁出数字；第一次查完问一句要不要开机时在菜单栏照看；
// 答应的同时请求通知。通知怎么发 0.9.1 起改了，见 Reminders.swift。

/// 菜单栏图标旁的菜单
struct MenuBarMenu: View {
    @EnvironmentObject var model: Model
    let delegate: AppDelegate

    var body: some View {
        Text(status)
        // 正在装的是谁、到哪一步：一个包下得慢时，光看「26 / 27」分不清是卡住了还是还在下（0.8.18）
        if let w = model.workingLine { Text(w) }
        if model.safeUpdates.count > 0 && !model.installingAll {
            Button(L10n.t("全部更新（\(model.selectedUpdates.count) 个）", "Update All (\(model.selectedUpdates.count))")) {
                model.ui(.menubar_update_all)
                Task { await model.installSafe() }
            }
            .disabled(model.selectedUpdates.isEmpty)
        }
        Button(L10n.t("打开常新", "Open Freshen")) {
            model.ui(.menubar_open_main)
            delegate.showMain(page: model.pendingCount > 0 ? .updates : nil)
        }
        Button(model.checking ? L10n.t("正在检查…", "Checking…") : L10n.t("现在检查", "Check Now")) {
            model.ui(.menubar_check)
            Task { await model.check() }
        }
        .disabled(model.checking)
        Divider()
        // 退出随时能点、点了就退：不弹确认框（等退出的新版已落盘，下次打开接着换）。见 AppDelegate.applicationShouldTerminate
        Button(L10n.t("退出常新", "Quit Freshen")) { model.ui(.menubar_quit); NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    var status: String {
        if model.installingAll, let b = model.batch { return L10n.t("正在更新 \(b.done) / \(b.total)", "Updating \(b.done) of \(b.total)") }
        if model.checking { return L10n.t("正在检查…", "Checking…") }
        let n = model.pendingCount
        if n > 0 { return L10n.t("\(n) 个 App 有新版本", "\(n) apps have updates") }
        guard let d = model.lastChecked else { return L10n.t("还没检查过", "Not checked yet") }
        return L10n.t("都是最新的 · \(Fmt.relative(d))查过", "All up to date · checked \(Fmt.relative(d))")
    }
}

/// 菜单栏图标：有要处理的就带数字
struct MenuBarLabel: View {
    @EnvironmentObject var model: Model
    var body: some View {
        let n = model.pendingCount
        if n > 0 {
            HStack(spacing: 2) {
                Image(systemName: "arrow.triangle.2.circlepath")
                Text("\(n)")
            }
        } else {
            Image(systemName: "arrow.triangle.2.circlepath")
        }
    }
}

/// 通知许可。提醒怎么排、写什么见 Reminders（0.9.1 起不再是查到就当场发，改成大约一周一条）
enum Notify {
    static func request() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge]) { _, _ in
            Task { @MainActor in if let m = Model.current { Reminders.reschedule(m) } }
        }
    }
}

/// 第一次查完问一次：要不要开机时在菜单栏照看（一次性；不要也行，设置里随时能开）
struct LoginPrompt: View {
    @EnvironmentObject var model: Model
    static let askedKey = "loginPromptAsked"
    @AppStorage(LoginPrompt.askedKey) private var asked = false
    @State private var error: String?
    /// 离屏出图核对用：不看条件直接出
    var force = false

    static var shouldAsk: Bool { !UserDefaults.standard.bool(forKey: askedKey) && !LoginItem.isOn && !Env.snapshot }

    var body: some View {
        if force || (!asked && !LoginItem.isOn && !Env.snapshot && model.lastChecked != nil && !model.showIntro) {
            HStack(spacing: 12) {
                Image(systemName: "menubar.arrow.up.rectangle").font(.system(size: 18)).foregroundStyle(UP.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("让常新开机时在菜单栏里照看着？", "Let Freshen look after your apps from the menu bar?")).font(UP.strong)
                    Text(error ?? L10n.t("关掉窗口后它也会定时检查，有新版本时告诉你，不用每次想起来再打开。",
                                         "It keeps checking after you close the window and tells you when updates arrive."))
                        .font(UP.small).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.t("不用", "No Thanks")) { model.ui(.login_prompt_no); asked = true; Reminders.touch(model) }
                Button(L10n.t("好", "Turn On")) {
                    model.ui(.login_prompt_yes)
                    if let e = LoginItem.set(true) { error = e } else { asked = true }
                    Telemetry.shared.track(.settingChanged(key: "open_at_login", on: LoginItem.isOn))
                    Notify.request()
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

enum LaunchKind {
    /// 是不是被「登录时打开」拉起来的（这时只待在菜单栏，不弹窗口）
    /// 这次是不是开机拉起的（启动时定下来，之后的检查用它标 trigger）
    @MainActor static var atLogin = false
    /// 这次是常新给自己换了新版后重开的（值是换之前的版本）。启动时读一次，Model 读完才清掉那个键
    @MainActor static let selfUpdatedFrom = UserDefaults.standard.string(forKey: Model.justUpdatedKey)
    static var asLoginItem: Bool {
        guard let e = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return e.eventID == kAEOpenApplication && e.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
