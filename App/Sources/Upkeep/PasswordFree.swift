import SwiftUI
import AppKit
import ServiceManagement
import UpkeepCore

// 免密更新（12-05 作者「更新产品的时候会提示输入密码，这个可以做成用户确认一次就可以吗」）。
// 有些 App 是用管理员身份装的（装包器装的、别的电脑拷来的），换新版、还原、卸载都要管理员权限。
// 以前每次弹一次密码框；现在第一次碰到时问一句，用户在系统设置里确认一次，常新带的小助手就替它挪，以后不再问。
// 小助手只认常新本体的签名，只做「挪 .app、交还给当前用户、更新修改时间」和「开关一个系统级启动项」，规则见 HelperShared。

enum PasswordFree {
    static let service = SMAppService.daemon(plistName: HelperIDs.plistName)
    private static let offeredKey = "passwordFreeOffered"

    /// 这个包里带了小助手（自行构建的开源版不带，退回输密码）
    static var bundled: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LaunchDaemons/\(HelperIDs.plistName)").path)
    }
    static var isOn: Bool { bundled && service.status == .enabled }
    static var waitingApproval: Bool { bundled && service.status == .requiresApproval }

    /// 打开：登记小助手；系统要用户在「登录项与扩展」里点一下，就把那一页打开。
    @discardableResult
    static func turnOn() -> Bool {
        guard bundled else { return false }
        Telemetry.shared.track(.ui(.password_free_on))
        if service.status != .enabled { try? service.register() }
        if service.status == .requiresApproval { Task { @MainActor in SystemGuide.shared.start(.helper { NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp) }) } }
        return service.status == .enabled
    }

    static func turnOff() {
        Telemetry.shared.track(.ui(.password_free_off))
        try? service.unregister()
    }

    // MARK: 执行

    /// 一次只处理一个提权请求（同时装三个时不叠三个密码框；以前靠主线程排队）
    private static let serial = NSLock()

    /// 在后台线程调用。先走小助手；没开就在第一次时问一句要不要开，再不行退回输密码。
    nonisolated static func run(_ ops: [PrivOp]) -> Bool {
        let locked = !Thread.isMainThread
        if locked { serial.lock() }
        defer { if locked { serial.unlock() } }
        if isOn, viaHelper(ops) == true { return true }
        if bundled && !UserDefaults.standard.bool(forKey: offeredKey) {
            UserDefaults.standard.set(true, forKey: offeredKey)
            if askToTurnOn(), waitForApproval(), viaHelper(ops) == true { return true }
        }
        return viaPassword(ops)
    }

    /// 启动页用：小助手开着就走小助手，没开就输一次密码，不顺带问要不要打开免密更新（那一问说的是换 App）。
    /// 刚更新完常新时，跑着的可能还是旧小助手，听不懂新请求，也落到输密码
    nonisolated static func quiet(_ ops: [PrivOp]) -> Bool {
        serial.lock(); defer { serial.unlock() }
        if isOn, viaHelper(ops) == true { return true }
        return viaPassword(ops)
    }

    /// 系统插件只走这一条：每次都由用户自己输密码
    nonisolated static func password(_ ops: [PrivOp]) -> Bool {
        serial.lock(); defer { serial.unlock() }
        return viaPassword(ops)
    }

    /// 系统设置里点了「允许」就继续；最多等 2 分钟，等不到就这次输密码。
    nonisolated static func waitForApproval() -> Bool {
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            switch service.status {
            case .enabled: return true
            case .notRegistered, .notFound: return false
            default: Thread.sleep(forTimeInterval: 1)
            }
        }
        return false
    }

    nonisolated static func askToTurnOn() -> Bool {
        var yes = false
        let work = { MainActor.assumeIsolated {
            let a = NSAlert()
            a.messageText = L10n.t("这个 App 要管理员密码才能换", "This app needs your admin password to replace")
            a.informativeText = L10n.t("它是用管理员身份装的。可以打开「免密更新」：在系统设置里允许一次，以后更新、还原、卸载这类 App 都不用再输密码。设置里随时能关。",
                                       "It was installed by an administrator. Turn on Password-Free Updates: allow it once in System Settings, and Freshen won't ask for your password again when it updates, restores or uninstalls apps like this. You can turn it off in Settings.")
            a.addButton(withTitle: L10n.t("打开免密更新", "Turn On"))
            a.addButton(withTitle: L10n.t("这次输入密码", "Enter Password This Time"))
            if a.runModalInFront() == .alertFirstButtonReturn {
                yes = true
                _ = turnOn()
                NotificationCenter.default.post(name: PasswordFree.didAsk, object: nil)
            }
        } }
        // 不能用 main.sync：弹框停在主队列的一个块里时，主队列排着的界面更新全被堵住。
        // 交给 RunLoop 执行，弹框开着时主队列照常处理。
        if Thread.isMainThread { work() } else {
            let done = DispatchSemaphore(value: 0)
            RunLoop.main.perform(inModes: [.common]) { work(); done.signal() }
            CFRunLoopWakeUp(CFRunLoopGetMain())
            done.wait()
        }
        return yes
    }
    static let didAsk = Notification.Name("PasswordFreeDidAsk")

    /// 返回 nil 表示没连上小助手（交给输密码兜底），true/false 是小助手的结果。
    nonisolated static func viaHelper(_ ops: [PrivOp]) -> Bool? {
        let c = NSXPCConnection(machServiceName: HelperIDs.machService, options: .privileged)
        c.remoteObjectInterface = NSXPCInterface(with: FreshenHelperProtocol.self)
        c.resume()
        defer { c.invalidate() }
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var v: Bool?; var why: String? }
        let box = Box()
        let proxy = c.remoteObjectProxyWithErrorHandler { _ in sem.signal() } as? FreshenHelperProtocol
        guard let proxy else { return nil }
        proxy.run(ops.map(\.wire)) { ok, why in box.v = ok; box.why = why; sem.signal() }
        guard sem.wait(timeout: .now() + 60) == .success else { return nil }
        if let why = box.why { NSLog("Freshen helper: %@", why) }
        return box.v
    }

    nonisolated static func viaPassword(_ ops: [PrivOp]) -> Bool {
        guard let me = Bundle.main.executableURL else { return false }
        return PasswordRun.viaChild(ops, executable: me)
    }
}

extension NSAlert {
    /// 常新只在菜单栏时，系统不一定肯把它切到前台，弹框会藏在别的窗口后面，用户只看到菜单全灰（0.8.18）。
    /// 弹之前把框提到最上层，保证看得见。
    func runModalInFront() -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        window.level = .floating
        window.center()
        window.orderFrontRegardless()
        return runModal()
    }
}
