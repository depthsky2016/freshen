import SwiftUI
import AppKit
import UserNotifications
import UpkeepCore

struct UpkeepApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = Model()

    var body: some Scene {
        Window(L10n.t("常新", "Freshen"), id: "main") {
            MainHost(delegate: delegate)
                .environmentObject(model)
                .onAppear { delegate.model = model }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L10n.t("关于常新", "About Freshen")) { Telemetry.shared.track(.ui(.open_about)); AboutWindow.show() }
            }
            CommandGroup(after: .help) {
                Button(L10n.t("反馈问题…", "Send Feedback…")) { AboutPanel.mailFeedback() }
                Button(L10n.t("再看一遍开场", "Replay Intro")) { Telemetry.shared.track(.ui(.intro_replay)); delegate.showMain(); model.replayIntro() }
            }
            CommandGroup(replacing: .newItem) {
                Button(L10n.t("重新检查", "Check Again")) { Task { await model.check() } }.keyboardShortcut("r")
            }
        }

        Settings {
            SettingsRoot().environmentObject(model)
        }

        // 关窗后留在菜单栏继续照看（0.8.16）
        MenuBarExtra {
            MenuBarPanel(delegate: delegate).environmentObject(model)
        } label: {
            MenuBarLabel().environmentObject(model)
        }
        .menuBarExtraStyle(.window)
    }
}

/// 主窗口的外壳：把 openWindow 交给 AppDelegate，窗口被关掉、已释放时 Dock 点击也能重新开。
struct MainHost: View {
    let delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        ContentView().onAppear { delegate.openMain = { openWindow(id: "main") } }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    weak var model: Model?
    /// 授权小窗收尾时要把主窗口带到前面，从它那里找得到这里
    private(set) static weak var shared: AppDelegate?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        LaunchClock.mark("app_begin"); defer { LaunchClock.mark("app_ready") }
        // 先看安装 ID 在不在，才知道是不是第一次打开；装 sink 会生成它
        let d = UserDefaults.standard
        let first = d.string(forKey: "installId") == nil
        Telemetry.installReleaseSink(lib: "upkeep-macos")
        HangWatch.shared.start()
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleReopen(_:reply:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEReopenApplication))
        if ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT"] == nil {
            DispatchQueue.global(qos: .utility).async { Telemetry.shared.track(.appOpen(first: first)) }
        }
        UNUserNotificationCenter.current().delegate = self
        // 一键加速时让了路的 App：上次没来得及放回去的先放回去；切到谁，谁就恢复全速（窗口关着也要管）
        if ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT"] == nil {
            let left = AppAside.saved
            if !left.isEmpty { AppAside.saved = []; DispatchQueue.global(qos: .userInitiated).async { _ = AppAside.move(left, aside: false) } }
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
                guard let p = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleURL?.path else { return }
                MainActor.assumeIsolated { if let m = Model.current { m.touched[p] = Date(); if m.aside.contains(p) { m.restoreAside([p]) } } }
            }
        }
        if !Env.snapshot { ToolBox.shared.begin() }
        // 窗口都关了就从 Dock 里退下去，只留菜单栏；再打开窗口时回来
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            DispatchQueue.main.async {
                let others = NSApp.windows.contains { $0 !== closing && $0.isVisible && $0.canBecomeMain }
                if !others {
                    NSApp.setActivationPolicy(.accessory)
                    // 下次打开窗口是平时的样子，不摆上回的结果
                    MainActor.assumeIsolated { Model.current?.closeFresh(); Model.current?.macPart = nil }
                }
            }
        }
        // 登录时被拉起的：不弹窗口，在菜单栏里查一遍
        if LaunchKind.asLoginItem {
            LaunchKind.atLogin = true
            DispatchQueue.main.async {
                for w in NSApp.windows where w.canBecomeMain { w.close() }
                NSApp.setActivationPolicy(.accessory)
                // 走和开窗口同一条路：上次查过不久就只对照现状，久了才整轮查（原来这里和窗口那次抢，开机检查从没记上过）
                Task { @MainActor in Model.current?.openCheck() }
            }
        } else if LaunchKind.selfUpdatedFrom == nil {
            // 常新给自己换版本后的重开不算他来过（窗口真到了面前，下面 applicationDidBecomeActive 会记）
            Visit.note()
        }
    }

    /// 常驻的人窗口一直开着，点程序坞、切回来都不经过 showMain：到了面前且有窗口就算来过一次（4 小时内的算同一次）
    func applicationDidBecomeActive(_ notification: Notification) {
        guard NSApp.activationPolicy() == .regular, NSApp.windows.contains(where: { w in
            guard w.isVisible, let id = w.identifier?.rawValue else { return false }
            return id == "main" || id.hasPrefix("main-")
        }) else { return }
        Visit.note()
    }

    /// 点了通知：打开窗口到「这台 Mac」页，按一下就能全装上
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        Task { @MainActor [self] in
            Telemetry.shared.track(.ui(.open_from_notification))
            showMain(page: .mac)
        }
        done()
    }

    /// 主窗口关掉或最小化后，再点 Dock 图标要把它叫回来（12-05 作者「点击 tab 栏图标弹不出来」）。
    /// SwiftUI 的 Window 场景会吞掉 applicationShouldHandleReopen，不转给这里，也不还原最小化的窗口，
    /// 所以直接接管「重新打开」这个 Apple 事件（Dock 点击、Finder 双击、open 命令发的都是它）。
    var openMain: (() -> Void)?

    @objc func handleReopen(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        let visible = NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.canBecomeMain }
        if !visible { showMain() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    /// 点通知冷启动时，窗口可能还没建好、没人接这一页：先放这里，窗口出现时取走
    private static var pendingPage: HomePage?
    static func takePendingPage() -> HomePage? { defer { pendingPage = nil }; return pendingPage }

    func showMain(page: HomePage? = nil) {
        NSApp.setActivationPolicy(.regular)
        Visit.note()
        if let page {
            if let m = model ?? Model.current { m.goToPage = page } else { AppDelegate.pendingPage = page }
        }
        let main = NSApp.windows.first { w in
            guard let id = w.identifier?.rawValue else { return false }
            return id == "main" || id.hasPrefix("main-")
        }
        if let w = main {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        } else {
            openMain?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 常新退出后没人再放它们回来，走之前先放
    func applicationWillTerminate(_ notification: Notification) {
        KeepAwake.shared.stop(); ScreenOff.shared.release(); DeskIcons.release(); AudioWork.queue.sync { Mic.leave() }
        let left = AppAside.saved
        if !left.isEmpty { _ = AppAside.move(left, aside: false); AppAside.saved = [] }
    }

    /// 关窗不退出：留在菜单栏继续照看（0.8.16 起；之前只有还有 App 在等退出时才不退）
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// 退出就是退出（0.8.18）。原来有 App 在等退出时会弹一个确认框，常新只在菜单栏时这个框不会到前面，
    /// 藏在别的窗口后面，菜单跟着全灰，用户退不掉（12-22 作者 截图；12-04「quit 不响应」是同一个框）。
    /// 那个框也早就不成立：等退出的新版落在 pending.json，下次打开接着换，退出不丢东西。
    /// 下载和校验直接丢；只有正在把某个 App 换成新版的那一小段等它做完，最多 20 秒。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // 27.3 起给常新授权的最后一步是系统设置让它退出，系统不再替它重新打开：只在这一种情况下自己重开一次。
        // 用户自己退出（菜单、⌘Q、Dock）不走这里。
        if GrantHelper.grantRecentlyStarted, GrantHelper.shared.quitCameFromSystemSettings() {
            Telemetry.shared.track(.ui(.permission_grant_reopen))
            GrantHelper.shared.reopenAfterExit()
        }
        let installer = Installer.shared
        guard installer.isSwapping else { return .terminateNow }
        DispatchQueue.global(qos: .userInitiated).async {
            installer.waitForSwaps(timeout: 20)
            DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }
}

enum AboutPanel {
    static var short: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? AIGuide.version }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }
    static var version: String { "\(short) (\(build))" }
    static let siteURL = L10n.t("https://freshen.gatheon.com/", "https://freshen.gatheon.com/en/")
    static let privacyURL = L10n.t("https://freshen.gatheon.com/privacy", "https://freshen.gatheon.com/en/privacy")

    static func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }

    /// mailto：主题「Upkeep v0.4.0 (4) 反馈 · ID a1b2c3d4」，正文末尾附诊断 ID 和系统版本。
    static func mailFeedback() {
        let subject = L10n.t("常新", "Freshen") + " v\(version) " + L10n.t("反馈", "feedback") + " · ID \(PostHogSink.diagnosticID)"
        var c = URLComponents(string: "mailto:freshen@gatheon.com")!
        let body = L10n.t("\n\n—\n诊断 ID：\(PostHogSink.diagnosticID)\nmacOS \(ProcessInfo.processInfo.operatingSystemVersionString)", "\n\n—\nDiagnostic ID: \(PostHogSink.diagnosticID)\nmacOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        c.queryItems = [.init(name: "subject", value: subject), .init(name: "body", value: body)]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }
}
