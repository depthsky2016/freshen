import SwiftUI
import AppKit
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
                Button(L10n.t("再看一遍开场", "Replay Intro")) { Telemetry.shared.track(.ui(.intro_replay)); delegate.showMain(); model.showIntro = true }
            }
            CommandGroup(replacing: .newItem) {
                Button(L10n.t("重新检查", "Check Again")) { Task { await model.check() } }.keyboardShortcut("r")
            }
        }

        Settings {
            SettingsRoot().environmentObject(model)
        }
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

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: Model?

    func applicationDidFinishLaunching(_ notification: Notification) {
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
    }

    /// 主窗口关掉或最小化后，再点 Dock 图标要把它叫回来（12-05 作者「点击 tab 栏图标弹不出来」）。
    /// SwiftUI 的 Window 场景会吞掉 applicationShouldHandleReopen，不转给这里，也不还原最小化的窗口，
    /// 所以直接接管「重新打开」这个 Apple 事件（Dock 点击、Finder 双击、open 命令发的都是它）。
    var openMain: (() -> Void)?

    @objc func handleReopen(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        let visible = NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.canBecomeMain }
        if !visible { showMain() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    func showMain() {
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

    /// 还有 App 在等退出时，关窗不退出，否则退出时就没人替换了。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Installer.shared.pendingIDs.isEmpty
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let n = Installer.shared.pendingIDs.count
        guard n > 0 else { return .terminateNow }
        let a = NSAlert()
        a.messageText = L10n.t("还有 \(n) 个 App 在等你退出后更新", "\(n) apps are waiting to update when you quit them")
        a.informativeText = L10n.t("现在退出常新，这些更新这次就不装了，下次检查会重新列出来。", "If you quit Freshen now, these updates won't be installed this time.")
        a.addButton(withTitle: L10n.t("仍然退出", "Quit Anyway"))
        a.addButton(withTitle: L10n.t("取消", "Cancel"))
        return a.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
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
