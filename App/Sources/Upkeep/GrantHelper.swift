import SwiftUI
import AppKit
import Darwin
import OSLog
import UpkeepCore

// 点「去允许」以后，跟在系统设置旁边的小窗。
//
// 前两稿错在照着旧系统的流程写，没有先在 27.3 上走一遍（12-22 作者 两次打回：「那个地方不直观」「这个迷惑性太强了」）：
// 第一稿是常新页面上的三行字，系统设置一打开就把它盖住；第二稿是这个小窗，但让用户「把图标拖进列表」。
// macOS 27.3 实际是：链接只能到「隐私与安全」这一层；拖图标的做法被去掉了，App 也不再自己出现在列表里，只能点 + 加；
// 选了 App 以后还有一串确认，默认按钮是「选取文件夹」，要点的是「绕过系统保护」；最后系统让常新退出，但不再替它重新打开。
// 现在小窗里写的就是系统真实要点的那几步，按钮名取系统自己的原文（SystemNames.grant）；老系统仍是打开开关或拖图标。

private let grantLog = Logger(subsystem: "dev.local.freshen", category: "grant")

struct GrantStep: Identifiable {
    let id: Int
    /// 带 ** 的一句话：系统界面上的原文加粗
    let text: String
    var note: String? = nil
}

@MainActor
enum GrantGuide {
    static var flow: GrantFlow { Env.snapshotGrantFlow.flatMap(GrantFlow.init(rawValue:)) ?? SystemNames.grant.flow }

    /// 访达和系统选择窗口里显示的名字（中文系统是「常新」）
    static var appName: String {
        if let n = AppDisplayName.localized(appPath: GrantHelper.appPath) { return n }
        let n = FileManager.default.displayName(atPath: GrantHelper.appPath)
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }

    static var steps: [GrantStep] {
        let g = SystemNames.grant
        let row = Capability.allFiles.systemName
        let app = appName
        switch flow {
        case .review:
            let bypass = g.bypass ?? L10n.t("绕过系统保护", "Bypass System Protections")
            let folders = g.chooseFolders ?? L10n.t("选取文件夹", "Choose Folders")
            let ok = g.ok ?? L10n.t("好", "OK")
            let on = g.turnOn ?? L10n.t("打开完全磁盘访问", "Turn On Full Disk Access")
            let quit = g.quitNow ?? L10n.t("现在退出", "Quit Now")
            return [
                GrantStep(id: 1, text: L10n.t("点「**\(row)**」这一行", "Click the **\(row)** row")),
                GrantStep(id: 2, text: L10n.t("点列表下面的 **+**，选「**\(app)**」", "Click **+** below the list and choose **\(app)**"),
                          note: L10n.t("列表里已经有它，就直接打开开关", "If it’s already in the list, just turn its switch on")),
                GrantStep(id: 3, text: L10n.t("点「**\(bypass)**」", "Click **\(bypass)**"),
                          note: L10n.t("默认选中的是「\(folders)」，别直接按回车", "The default button is \(folders), so don’t just press Return")),
                GrantStep(id: 4, text: L10n.t("每项提醒各点一次「**\(ok)**」，再点「**\(on)**」，输入密码",
                                              "Click **\(ok)** on each warning, then **\(on)**, and enter your password"),
                          note: L10n.t("提醒里列的邮件、照片、信息和浏览记录，常新都不读", "Freshen reads none of the mail, photos, messages or browsing history listed there")),
                GrantStep(id: 5, text: L10n.t("点「**\(quit)**」，常新会重新打开，回到权限清单", "Click **\(quit)**. Freshen reopens on the permission list"),
                          note: L10n.t("它没有自己回来，就再打开一次常新", "If it doesn’t come back by itself, open Freshen again")),
            ]
        case .toggle:
            return [
                GrantStep(id: 1, text: L10n.t("在列表里打开「**\(app)**」的开关", "Turn on **\(app)** in the list"),
                          note: L10n.t("列表里没有：把上面的图标拖进去，或点列表下面的 + 选它", "Not listed? Drag the icon above into the list, or click + below it and choose it")),
                GrantStep(id: 2, text: L10n.t("系统提示时点「**退出并重新打开**」", "When macOS asks, click **Quit & Reopen**")),
            ]
        }
    }
}

/// 一步一行：序号、带加粗的那句话、下面一行小字
struct GrantStepsView: View {
    let steps: [GrantStep]
    var size: CGFloat = 13

    static func rich(_ s: String) -> Text {
        if let a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) { return Text(a) }
        return Text(s.replacingOccurrences(of: "**", with: ""))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(steps) { s in
                HStack(alignment: .top, spacing: 9) {
                    Text("\(s.id)").font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 19, height: 19).background(Circle().fill(Color.primary.opacity(0.08)))
                    VStack(alignment: .leading, spacing: 2) {
                        Self.rich(s.text).font(.system(size: size)).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                        if let note = s.note {
                            Text(note).font(.system(size: size - 2)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 1)
                }
            }
        }
    }
}

@MainActor
final class GrantHelper {
    static let shared = GrantHelper()

    /// 常新自己在哪。出图时程序不在 App 包里，借本机装着的那份取图标
    static var appPath: String {
        if Env.snapshot, FileManager.default.fileExists(atPath: "/Applications/Freshen.app") { return "/Applications/Freshen.app" }
        return Bundle.main.bundlePath
    }

    private var panel: NSPanel?
    private var timer: Timer?
    private var started = Date.distantPast
    private var ticks = 0
    /// 上一次由我们摆的位置。之后发现位置变了，就是用户自己挪过，不再跟着系统设置走
    private var placed: CGPoint?
    private weak var model: Model?
    let state = GrantPanelState()

    func start(model: Model) {
        self.model = model
        started = Date()
        ticks = 0
        NSWorkspace.shared.open(Capability.allFiles.settingsURL)
        if panel == nil { panel = makePanel() }
        placed = nil
        place()
        panel?.orderFrontRegardless()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        grantLog.notice("grant started flow=\(GrantGuide.flow.rawValue, privacy: .public)")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
        model?.granting = false
    }

    private func tick() {
        ticks += 1
        // 两秒看一次读不读得到（27.3 上要等常新重开才读得到，这里主要管老系统和不用重开的情况）
        if model?.permissionAccess == .ready { finish(); return }
        if ticks % 4 == 0, PermissionStore.systemReadable() { finish(); return }
        // 十分钟没动静，或者系统设置已经关了：收起，页面回到原来的样子
        let age = Date().timeIntervalSince(started)
        if age > 600 || (age > 6 && settingsApp == nil) { stop(); return }
        place()
    }

    /// 读得到了：收起小窗，把常新的权限页带到前面
    private func finish() {
        let m = model
        stop()
        m?.loadPermissions()
        AppDelegate.shared?.showMain(page: .permissions)
    }

    // MARK: 系统设置让常新退出时，自己重开一次

    /// 十分钟内点过「去允许」（小窗被关掉也算，授权是在系统设置里接着做的）
    static var grantRecentlyStarted: Bool {
        let t = UserDefaults.standard.double(forKey: PermissionsPage.grantKey)
        return t > 0 && Date().timeIntervalSince1970 - t < 600
    }

    /// 这次退出是不是系统设置发起的（27.3 授权完成后的「现在退出」）。用户自己退出的（菜单、⌘Q、Dock）不算。
    func quitCameFromSystemSettings() -> Bool {
        guard let e = NSAppleEventManager.shared().currentAppleEvent, e.eventID == AEEventID(kAEQuitApplication) else { return false }
        let pid = e.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? 0
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return false }
        var buf = [CChar](repeating: 0, count: 4096)
        let path = proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf)
            : (NSRunningApplication(processIdentifier: pid)?.executableURL?.path ?? "")
        grantLog.notice("quit asked by \(path, privacy: .public)")
        return GrantRelaunch.isSystemSettings(path: path)
    }

    /// 等这个进程退干净再打开一次（最多等 20 秒）；回到权限页靠 PermissionsPage.resumeGrant
    func reopenAfterExit() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "n=0; while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null && [ $n -lt 100 ]; do sleep 0.2; n=$((n+1)); done; /usr/bin/open \"$0\"",
                       Bundle.main.bundlePath]
        try? p.run()
        grantLog.notice("reopen scheduled")
    }

    // MARK: 小窗

    private func makePanel() -> NSPanel {
        let p = GrantPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: GrantPanelView(state: state, dropped: { [weak self] in self?.model?.ui(.permission_grant_drag) },
                                                          close: { [weak self] in self?.stop() }))
        p.contentView = host
        p.setContentSize(host.fittingSize)
        return p
    }

    private var settingsApp: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first
    }

    /// 系统设置那个窗口现在在哪（AppKit 坐标）。只取位置和大小，不需要录屏权限，也不读窗口里的内容。
    private func settingsFrame() -> CGRect? {
        guard let pid = settingsApp?.processIdentifier, let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let frames = list.compactMap { w -> CGRect? in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid, (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b as CFDictionary),
                  r.width > 300, r.height > 200 else { return nil }
            return r
        }
        guard let top = frames.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        return GrantPanelLayout.flipped(top, primaryHeight: primary.frame.height)
    }

    private func place() {
        guard let panel else { return }
        if let last = placed, panel.frame.origin != last { return }
        let s = settingsFrame()
        let screen = s.flatMap { f in NSScreen.screens.first { $0.frame.contains(CGPoint(x: f.midX, y: f.midY)) } } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let r = GrantPanelLayout.place(settings: s, screen: visible, size: panel.frame.size)
        if state.side != r.side { state.side = r.side }
        if panel.frame.origin != r.origin { panel.setFrameOrigin(r.origin) }
        placed = panel.frame.origin
    }
}

/// 没有标题栏的小窗默认收不到键盘焦点，按钮也点不动；放开它
final class GrantPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class GrantPanelState: ObservableObject {
    @Published var side: GrantPanelLayout.Side = .free
}

struct GrantPanelView: View {
    @ObservedObject var state: GrantPanelState
    var dropped: () -> Void = {}
    var close: () -> Void = {}

    var arrow: String? {
        switch state.side {
        case .right: return "arrow.left"
        case .left: return "arrow.right"
        case .below: return "arrow.up"
        case .above: return "arrow.down"
        case .free: return nil
        }
    }

    var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 20, height: 20).background(Circle().fill(Color.primary.opacity(0.08))).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(L10n.t("关闭", "Close"))
    }

    var body: some View {
        let flow = GrantGuide.flow
        let steps = GrantGuide.steps
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                if flow == .toggle { chip } else { heading(steps.count) }
                Spacer(minLength: 12)
                closeButton
            }
            GrantStepsView(steps: steps).padding(.top, 14)
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
    }

    /// 27.3 起没有可拖的东西了：开头只说这几步是在给谁开什么
    func heading(_ count: Int) -> some View {
        HStack(spacing: 10) {
            AppIcon(path: GrantHelper.appPath, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.t("给常新打开这项权限", "Turn this on for Freshen")).font(.system(size: 14, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(L10n.t("在系统设置里做这 \(count) 步", "\(count) steps in System Settings")).font(UP.tiny).foregroundStyle(.secondary)
            }
        }
    }

    /// 老系统：能拖的就是这一块，常新的图标和名字，样子和系统设置列表里的一行一样
    var chip: some View {
        HStack(spacing: 10) {
            if let arrow, state.side != .left {
                Image(systemName: arrow).font(.system(size: 13, weight: .semibold)).foregroundStyle(UP.accent)
            }
            AppIcon(path: GrantHelper.appPath, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.t("常新", "Freshen")).font(.system(size: 14, weight: .semibold))
                Text(L10n.t("按住拖进列表", "Drag into the list")).font(UP.tiny).foregroundStyle(.secondary)
            }
            if let arrow, state.side == .left {
                Image(systemName: arrow).font(.system(size: 13, weight: .semibold)).foregroundStyle(UP.accent).padding(.leading, 4)
            }
        }
        .padding(.leading, 10).padding(.trailing, 14).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
        .overlay(AppDragSource(url: Bundle.main.bundleURL, dropped: dropped))
    }
}

/// 盖在图标那一块上面的拖动源：拖出去的是常新这个 App 本身（一个文件地址），老系统的列表收的就是它
struct AppDragSource: NSViewRepresentable {
    let url: URL
    var dropped: () -> Void = {}
    func makeNSView(context: Context) -> AppDragView { AppDragView(url: url, dropped: dropped) }
    func updateNSView(_ view: AppDragView, context: Context) {}
}

final class AppDragView: NSView, NSDraggingSource {
    private let url: URL
    private let dropped: () -> Void
    private var down: NSEvent?

    init(url: URL, dropped: @escaping () -> Void) {
        self.url = url
        self.dropped = dropped
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { down = event }
    override func mouseUp(with event: NSEvent) { down = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let start = down else { return }
        down = nil
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 56, height: 56)
        let p = convert(start.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - 28, y: p.y - 28, width: 56, height: 56), contents: icon)
        beginDraggingSession(with: [item], event: start, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { [.copy, .link, .generic] }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        // 有地方收下了才算（只报一个动作名，不带任何内容）
        if operation != [] { dropped() }
    }
}
