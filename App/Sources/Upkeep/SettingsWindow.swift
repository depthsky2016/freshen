import SwiftUI
import AppKit
import ServiceManagement
import UpkeepCore
import GatheonFamily

// 设置窗口（⌘,）与关于窗口，按家族标准件：_playbook/设置页与关于页标准项.md、Mac产品标准件.md。
// 必选六项在 Mac 上的落点：反馈问题、诊断 ID、版本 → 通用页「关于与反馈」；隐私说明 + 匿名统计开关 → 隐私页；
// 官网 / 隐私政策 / 联系 → 关于窗口。评个分：直销产品没有商店评价页，不放。

enum SettingsTab: String, Hashable, CaseIterable {
    case general, rules, network, ai, privacy
    var height: CGFloat {
        switch self {
        case .general: return 710
        case .rules: return 660
        case .network: return 520
        case .ai: return 660
        case .privacy: return 470
        }
    }
}

struct SettingsRoot: View {
    @EnvironmentObject var model: Model

    var body: some View {
        TabView(selection: $model.settingsTab) {
            GeneralPane().tabItem { Label(L10n.t("通用", "General"), systemImage: "gearshape") }.tag(SettingsTab.general)
            RulesPane().tabItem { Label(L10n.t("更新规则", "Rules"), systemImage: "checklist") }.tag(SettingsTab.rules)
            NetworkPane().tabItem { Label(L10n.t("网络", "Network"), systemImage: "network") }.tag(SettingsTab.network)
            AIAccessPane().tabItem { Label(L10n.t("AI 访问", "AI Access"), systemImage: "sparkles") }.tag(SettingsTab.ai)
            PrivacyPane().tabItem { Label(L10n.t("隐私", "Privacy"), systemImage: "hand.raised") }.tag(SettingsTab.privacy)
        }
        .frame(width: 600, height: model.settingsTab.height)
        .background(UP.window)
        .tint(UP.accent)
    }
}

// MARK: - 通用

struct GeneralPane: View {
    @EnvironmentObject var model: Model
    @State private var language = InterfaceLanguage.stored()
    @ObservedObject private var login = LoginState.shared
    @State private var loginError: String?
    @State private var copied = false
    @State private var remindOn = Reminders.enabled
    @State private var remindBlocked = false

    var body: some View {
        Pane {
            FormGroup(note: language != InterfaceLanguage.launched ? L10n.t("重新打开常新后生效。", "Takes effect after Freshen restarts.") : nil) {
                SettingRow(label: L10n.t("界面语言", "Language"), first: true) {
                    Picker("", selection: $language) {
                        ForEach(InterfaceLanguage.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .onChange(of: language) { _, now in
                        InterfaceLanguage.apply(now)
                        Telemetry.shared.track(.settingChanged(key: "language_\(now.rawValue)", on: true))
                        if now != InterfaceLanguage.launched { InterfaceLanguage.promptRestart() }
                    }
                }
            }
            FormGroup(note: loginError ?? L10n.t("自动更新只在常新开着时进行；登录时打开，它会在后台照看，不弹窗口。", "Automatic updates only run while Freshen is open.")) {
                SettingRow(label: L10n.t("登录时打开常新", "Open Freshen at login"), first: true) {
                    if loginError != nil, LoginItem.waiting { Button(L10n.t("带我去开", "Show Me How")) { SystemGuide.shared.start(.loginItem { if LoginItem.isOn { loginError = nil } }) } }
                    Toggle("", isOn: Binding(get: { login.on }, set: { on in
                        loginError = LoginItem.set(on)
                        Telemetry.shared.track(.settingChanged(key: "open_at_login", on: LoginItem.isOn))
                    })).toggleStyle(.switch).labelsHidden()
                }
            }
            FormGroup(note: remindBlocked ? L10n.t("系统里关着常新的通知，要你自己打开。", "Notifications for Freshen are off. Only you can turn them on.") : nil) {
                SettingRow(label: L10n.t("攒了更新时提醒我", "Remind me when updates pile up"),
                           detail: L10n.t("大约一周一次，按你平时打开常新的时间；常打开就不会收到", "About once a week, around when you usually open Freshen. Never if you open it often."), first: true) {
                    if remindBlocked { Button(L10n.t("带我去开", "Show Me How")) { SystemGuide.shared.start(.notifications { Task { remindBlocked = await Reminders.blocked(); Reminders.reschedule(model) } }) } }
                    Toggle("", isOn: Binding(get: { remindOn }, set: { on in
                        remindOn = on
                        model.ui(on ? .reminder_on : .reminder_off)
                        if on {
                            Task { remindBlocked = !(await Reminders.turnOn()); Reminders.reschedule(model) }
                        } else {
                            Reminders.enabled = false; remindBlocked = false; Reminders.reschedule(model)
                        }
                    })).toggleStyle(.switch).labelsHidden()
                }
            }
            .task { if remindOn { remindBlocked = await Reminders.blocked() } }
            if PasswordFree.bundled { PasswordFreeGroup() }
            FormGroup(title: L10n.t("关于与反馈", "About & Feedback")) {
                SettingRow(label: L10n.t("反馈问题", "Report a problem"),
                           detail: L10n.t("邮件会带上版本号和诊断 ID", "The email includes the version and diagnostic ID"), first: true) {
                    Button(L10n.t("发邮件给我们…", "Email Us…")) { model.ui(.send_feedback); AboutPanel.mailFeedback() }
                }
                SettingRow(label: L10n.t("诊断 ID", "Diagnostic ID")) {
                    HStack(spacing: 8) {
                        Text(PostHogSink.diagnosticID).font(UP.small.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        Button(copied ? L10n.t("已拷贝", "Copied") : L10n.t("拷贝", "Copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(PostHogSink.diagnosticID, forType: .string)
                            copied = true; model.ui(.copy_diagnostic)
                        }
                    }
                }
                SettingRow(label: L10n.t("版本", "Version")) {
                    HStack(spacing: 8) {
                        Text(AboutPanel.version).font(UP.small.monospacedDigit()).foregroundStyle(.secondary).textSelection(.enabled)
                        Button(L10n.t("关于常新", "About Freshen")) { model.ui(.open_about); AboutWindow.show() }
                    }
                }
            }
            PhoneAppsGroup()
        }
    }
}

// MARK: - 隐私

struct PrivacyPane: View {
    @EnvironmentObject var model: Model
    @State private var analytics = Telemetry.shared.enabled

    var body: some View {
        Pane {
            FormGroup(title: L10n.t("在这台 Mac 上", "On this Mac")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t("常新读取应用程序文件夹里每个 App 的名称、版本和开发者签名，在本机比较新旧。检查更新时，它直接向各 App 自己的更新地址、Homebrew 公开目录、GitHub 和 App Store 查询，每次请求只带要查的那个 App 的标识，不带你的 App 列表。打开「严选」时，每天最多一次从常新官网取一份推荐目录，请求里不带本机信息。打开常新或回到它时，它还会从 gatheon.com 取一张公开的产品表，本机缺哪个图标就顺带取哪个，用来显示作者的其他作品和活动；请求里不带任何标识。安装记录、旧版本和数据备份只存在这台 Mac 上。", "Freshen reads each app's name, version and developer signature and compares them on this Mac. To check for updates it asks each app's own update address, the public Homebrew catalog, GitHub and the App Store directly; each request carries only the identifier of the app being checked, never your list of apps. Opening Picks fetches the catalog from Freshen’s website at most once a day, without any information about your Mac. When you open or return to Freshen, it also fetches a public product table from gatheon.com, plus any icons it doesn’t have yet, to show the developer’s other apps and offers; these requests carry no identifier. History, old versions and data backups stay on this Mac."))
                    Text(L10n.t("「隐私权限」页列出哪些 App 能看屏幕、控制电脑、读所有文件、记录键盘。这份清单由系统保管，你在系统设置的「\(Capability.allFiles.systemName)」里把常新打开之后才读得到；只在这台 Mac 上读，不上传。", "The Permissions page lists which apps can see the screen, control this Mac, read all files or record keystrokes. macOS keeps that list, and Freshen can read it only after you turn Freshen on under \(Capability.allFiles.systemName) in System Settings. It is read on this Mac only and never uploaded."))
                    Text(L10n.t("「开机启动」页读取这台 Mac 上开机会自己启动的项目和它们的开关，只在本机读，不上传。", "The Startup page reads which items start by themselves on this Mac and whether they are on. It is read on this Mac only and never uploaded."))
                    Text(L10n.t("打开「常用工具」页时，常新会连一下 Apple 的网页，看网络通不通；连不上，再试你的路由器和 Apple、Cloudflare、阿里的公共服务，找出断在哪。其他要联网的，都是你点了才查。公网 IP 问的是常新官网。「IP 纯净度」把你要查的那个 IP 发给 proxycheck.io，别的都不带。「AI 服务」从这台 Mac 直接访问各家的网站和官方状态页，「查网站」直接访问你填的那个网站，和你用浏览器打开一样，它们会看到你的 IP。「换算」里看汇率时，向 api.frankfurter.dev 取一张当天的汇率表，不带你填的金额和币种。文件、文字和输入法都只在本机处理。常新不上传查的是哪个 IP、哪个网站。",
                                "Opening the Quick Tools page loads one Apple page to see if your network works. If that fails, Freshen tries your router and public services from Apple, Cloudflare and Alibaba to find where the connection breaks. Everything else that needs the internet runs only when you click it. Your public IP comes from Freshen’s own site. IP Reputation sends the IP you look up to proxycheck.io and nothing else. AI Services connects from this Mac straight to each service’s site and official status page, and Check a Site connects straight to the site you enter. As with a browser, they see your IP. Converter downloads the day’s rate table from api.frankfurter.dev without the amount or currency you enter. Files, text and input sources are handled only on this Mac. Freshen never uploads which IP or site you checked."))
                }
                .font(UP.small).fixedSize(horizontal: false, vertical: true)
                .padding(14)
            }
            FormGroup(note: !Telemetry.configured
                      ? L10n.t("这个版本没有配置统计地址，不会发送任何统计，也不会上报任何数据。", "This build has no statistics address configured. It sends no statistics and reports no data.")
                      : L10n.t("匿名使用统计（PostHog）：上报一个随机安装标识符和功能使用事件，例如检查、安装、还原的结果和大致耗时；不含你的名字、文件路径和 App 列表。安装和还原时会带上那个 App 的 Bundle ID 和版本号（例如 com.google.Chrome 131.0），用来算每一版的失败率和还原率。可随时关闭。", "Anonymous usage statistics (PostHog): a random install identifier and feature events such as the result and rough duration of checks, installs and rollbacks. No name, file paths or app list. Installs and rollbacks include that app's bundle ID and version (e.g. com.google.Chrome 131.0) to measure failure and rollback rates per version. You can turn this off at any time.")) {
                if Telemetry.configured {
                    SettingRow(label: L10n.t("匿名使用统计", "Anonymous usage statistics"), first: true) {
                        Toggle("", isOn: Binding(get: { analytics }, set: { on in
                            if !on { Telemetry.shared.track(.settingChanged(key: "analytics", on: false)) }
                            Telemetry.shared.enabled = on; analytics = on
                            if on { Telemetry.shared.track(.settingChanged(key: "analytics", on: true)) }
                        })).toggleStyle(.switch).labelsHidden()
                    }
                }
                SettingRow(label: L10n.t("隐私政策", "Privacy policy"), first: !Telemetry.configured) {
                    Button(L10n.t("在浏览器中打开", "Open in Browser")) { model.ui(.open_privacy_policy); AboutPanel.open(AboutPanel.privacyURL) }
                }
            }
        }
    }
}

// MARK: - 界面语言（写 App 自己域的 AppleLanguages，重新打开后生效；跟随系统 = 删掉这个键）

enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case system, zhHans = "zh-Hans", zhHant = "zh-Hant", en, ja, ko, de, fr, es
    var id: String { rawValue }
    /// 语言名用它自己的写法，换到哪种语言都认得出
    var label: String {
        switch self {
        case .system: return L10n.t("跟随系统", "System")
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        }
    }

    static let launched = stored()

    static func stored() -> InterfaceLanguage {
        let d = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "dev.local.freshen")
        guard let list = d?["AppleLanguages"] as? [String], let first = list.first else { return .system }
        return InterfaceLanguage(rawValue: L10n.resolve([first]).rawValue) ?? .system
    }

    static func apply(_ l: InterfaceLanguage) {
        if l == .system { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        else { UserDefaults.standard.set([l.rawValue], forKey: "AppleLanguages") }
    }

    @MainActor
    static func promptRestart() {
        let a = NSAlert()
        a.messageText = L10n.t("重新打开常新后换成新的界面语言", "Restart Freshen to change the language")
        a.addButton(withTitle: L10n.t("现在重新打开", "Restart Now"))
        a.addButton(withTitle: L10n.t("稍后", "Later"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

// MARK: - 登录时打开

/// 系统说的「开机启动开了没有」要隔着进程问，系统忙或那个服务睡着时能等上一两秒。
/// 原来界面每次重画、每次切回常新都在主线程当场问，窗口就跟着停住（12-31 遥测）。现在界面只读这里存的，切回来时在后台问一次，变了才重画。
@MainActor final class LoginState: ObservableObject {
    static let shared = LoginState()
    private static let key = "loginItemLast"
    @Published private(set) var on: Bool
    @Published private(set) var waiting = false
    /// 问到过没有：没问到之前不拿它去决定要不要弹那一问
    @Published private(set) var known = false
    private init() {
        on = UserDefaults.standard.bool(forKey: Self.key)
        if Env.snapshot { put(SMAppService.mainApp.status) } else { refresh() }
    }
    func refresh() { Task { await look() } }
    @discardableResult func look() async -> Bool {
        put(await Task.detached(priority: .userInitiated) { SMAppService.mainApp.status }.value)
        return on
    }
    func put(_ s: SMAppService.Status) {
        let o = s == .enabled, w = s == .requiresApproval
        if on != o { on = o; if !Env.snapshot { UserDefaults.standard.set(o, forKey: Self.key) } }
        if waiting != w { waiting = w }
        if !known { known = true }
    }
}

@MainActor enum LoginItem {
    static var isOn: Bool { LoginState.shared.on }
    static var waiting: Bool { LoginState.shared.waiting }
    /// 返回错误说明；成功返回 nil
    static func set(_ on: Bool) -> String? {
        defer { LoginState.shared.put(SMAppService.mainApp.status) }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if on && SMAppService.mainApp.status == .requiresApproval {
                return L10n.t("还需要在「系统设置 → 通用 → 登录项」里允许常新。", "Allow Freshen in System Settings → General → Login Items.")
            }
            return nil
        } catch {
            return L10n.t("没设成：\(error.localizedDescription)", "Could not change: \(error.localizedDescription)")
        }
    }
}

// MARK: - 家族卡（作者的其他作品）

struct MacInstallChecker: FamilyInstallChecker {
    /// 预览开关：作者本机几款全装着，卡会被「已装」整块过滤掉。
    /// `defaults write dev.local.freshen FamilyPreviewIgnoreInstalled -bool YES` 后当作都没装；删掉这个键恢复。不做界面入口。
    static let previewKey = "FamilyPreviewIgnoreInstalled"
    func isInstalled(_ product: FamilyProduct) -> Bool {
        if UserDefaults.standard.bool(forKey: Self.previewKey) || Env.familyPreview { return false }
        return product.bundleIds.contains { InstalledLookup.shared.url(bundleID: $0) != nil }
    }
}

enum FamilyCard {
    static let host = "upkeep"
    /// 12-05 起 gatheon.com/family/v1.json 已有 upkeep 宿主，取线上表（取不到或解析不过仍用随包表）。
    static let remoteEnabled = true

    static var resourceDir: URL {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("Family"), FileManager.default.fileExists(atPath: r.path) { return r }
        // swift run / 离屏出图：从源码目录取
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Family")
    }

    @MainActor
    static func live() -> FamilyCardModel {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen/family", isDirectory: true)
        let icons = dir.appendingPathComponent("icons", isDirectory: true)
        try? fm.createDirectory(at: icons, withIntermediateDirectories: true)
        // 随包图标先放进缓存目录：挑选时只挑图标已就绪的
        if let files = try? fm.contentsOfDirectory(at: resourceDir.appendingPathComponent("family-icons"), includingPropertiesForKeys: nil) {
            for f in files where !fm.fileExists(atPath: icons.appendingPathComponent(f.lastPathComponent).path) {
                try? fm.copyItem(at: f, to: icons.appendingPathComponent(f.lastPathComponent))
            }
        }
        let bundled = try? Data(contentsOf: resourceDir.appendingPathComponent("family-v1.json"))
        let model = FamilyCardModel(host: host, loader: FamilyRegistryLoader(directory: dir, bundled: bundled),
                                    stateStore: DefaultsFamilyStateStore(key: "upkeep.family.state.v1"), iconDirectory: icons,
                                    installed: MacInstallChecker(), uiLanguage: { L10n.isChinese ? "zh" : "en" },
                                    region: { Locale.current.region?.identifier }, remoteEnabled: remoteEnabled,
                                    track: { e in
                                        switch e {
                                        case let .impression(_, t, slot, p): Telemetry.shared.track(.familyImpression(target: t, slot: slot, primary: p))
                                        case let .click(_, t, slot, p): Telemetry.shared.track(.familyClick(target: t, slot: slot, primary: p))
                                        }
                                    },
                                    openURL: { NSWorkspace.shared.open($0) })
        Task { @MainActor in await model.refreshRemote() }
        return model
    }
}

/// 我们做的 iPhone App（12-04 23:4x 作者「iOS 那个模块可以放在设置里，不用单独列出来」）。
/// 原来这里是家族标准卡；Mac App 已经分进严选，这里只放 iPhone 的：先露三个，其余点「全部」展开。不写「推荐」，不加角标。
struct PhoneAppsGroup: View {
    @State private var items = DiscoverCatalog.load().filter { $0.product.platform == .ios }
    @State private var expanded = false
    @State private var reported = false

    var body: some View {
        if !items.isEmpty {
            FormGroup(title: L10n.t("我们做的 iPhone App", "Our iPhone apps")) {
                ForEach(Array((expanded ? items : Array(items.prefix(3))).enumerated()), id: \.element.id) { i, e in row(e, first: i == 0) }
                if items.count > 3 {
                    RowDivider(inset: 14)
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
                    } label: {
                        HStack {
                            Text(expanded ? L10n.t("收起", "Show Less") : L10n.t("全部 \(items.count) 个", "All \(items.count)")).font(UP.body)
                            Spacer()
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14).frame(height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .onAppear {
                guard !reported else { return }
                reported = true
                for e in items.prefix(3) { Telemetry.shared.track(.familyImpression(target: e.id, slot: "settings", primary: false)) }
            }
        }
    }

    func row(_ e: DiscoverItem, first: Bool) -> some View {
        VStack(spacing: 0) {
            if !first { RowDivider(inset: 50) }
            Button {
                Telemetry.shared.track(.familyClick(target: e.id, slot: "settings", primary: false))
                if let l = e.link { NSWorkspace.shared.open(l) }
            } label: {
                HStack(spacing: 12) {
                    ProductIcon(item: e, size: 28, phone: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.name).font(UP.body)
                        Text(e.tagline).font(UP.tiny).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text("App Store").font(UP.tiny).foregroundStyle(.tertiary)
                    Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14).padding(.vertical, 9).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - 关于窗口（六要素：图标、名称、版本、许可声明、三链接、版权）

struct AboutView: View {
    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text(L10n.t("常新 Freshen", "Freshen")).font(UP.title).padding(.top, 6)
            Text(L10n.t("版本 \(AboutPanel.short)（\(AboutPanel.build)）", "Version \(AboutPanel.short) (\(AboutPanel.build))"))
                .font(UP.small.monospacedDigit()).foregroundStyle(.secondary)
            Text(L10n.t("免费，开源（MIT）。更新信息来自各 App 公开的更新地址、Homebrew 公开目录（BSD 2-Clause）和 GitHub。", "Free and open source (MIT). Update information comes from each app's public update address, the Homebrew catalog (BSD 2-Clause) and GitHub."))
                .font(UP.tiny).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28).padding(.top, 6)
            HStack(spacing: 14) {
                Button(L10n.t("官网", "Website")) { Telemetry.shared.track(.ui(.open_website)); AboutPanel.open(AboutPanel.siteURL) }
                Button(L10n.t("隐私政策", "Privacy")) { Telemetry.shared.track(.ui(.open_privacy_policy)); AboutPanel.open(AboutPanel.privacyURL) }
                Button(L10n.t("联系我们", "Contact")) { Telemetry.shared.track(.ui(.send_feedback)); AboutPanel.mailFeedback() }
            }
            .buttonStyle(UPLink()).font(UP.small).padding(.top, 8)
            MoreWorks().padding(.top, 14)
            Spacer(minLength: 0)
            Text("© 2026 Gatheon").font(UP.tiny).foregroundStyle(.secondary).padding(.bottom, 16)
        }
        .frame(width: 320)
        .frame(minHeight: 380)
        .fixedSize(horizontal: false, vertical: true)
        .background(UP.window)
        .tint(UP.accent)
    }
}

/// 关于窗口：宽 320、高随内容、只有关闭按钮。
@MainActor
enum AboutWindow {
    private static var window: NSWindow?

    static func show() {
        if let w = window { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let w = make()
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 窗口本身（不上屏）；出图也用它，高度和真窗口一样按内容定
    static func make() -> NSWindow {
        let w = NSWindow(contentViewController: NSHostingController(rootView: AboutView()))
        w.styleMask = [.titled, .closable]
        w.title = ""
        w.isReleasedWhenClosed = false
        return w
    }
}

// MARK: - 免密更新

struct PasswordFreeGroup: View {
    @State private var on = false
    @State private var waiting = false
    let tick = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)

    var note: String {
        if waiting { return L10n.t("还差一步：在系统设置「登录项与扩展」里，把「常新」的开关打开。", "One more step: in System Settings › Login Items & Extensions, switch on Freshen.") }
        return L10n.t("有些 App 是用管理员身份装的，换新版、还原、卸载都要密码。打开后在系统设置里允许一次，以后不再问。常新会用一个只负责挪动「应用程序」里 App 的小助手。",
                      "Some apps were installed by an administrator, so updating, restoring or uninstalling them needs a password. Allow once in System Settings and Freshen won't ask again. It uses a small helper that only moves apps in Applications.")
    }

    var body: some View {
        FormGroup(note: note) {
            SettingRow(label: L10n.t("免密更新", "Password-free updates"), first: true) {
                HStack(spacing: 8) {
                    if waiting {
                        Button(L10n.t("带我去开", "Show Me How")) { SystemGuide.shared.start(.helper { refresh() }) }
                    }
                    Toggle("", isOn: Binding(get: { on || waiting }, set: { want in
                        if want { _ = PasswordFree.turnOn() } else { PasswordFree.turnOff() }
                        refresh()
                    })).toggleStyle(.switch).labelsHidden()
                }
            }
        }
        .onReceive(tick) { _ in refresh() }
        .task {
            // 用户在系统设置里点完回来，开关跟着变（最多看 3 分钟）
            for _ in 0..<180 where !Task.isCancelled { await look(); try? await Task.sleep(nanoseconds: 1_000_000_000) }
        }
    }

    func refresh() { Task { await look() } }
    /// 要隔着进程问系统，放后台
    func look() async {
        let (o, w) = await Task.detached(priority: .userInitiated) { (PasswordFree.isOn, PasswordFree.waitingApproval) }.value
        if on != o { on = o }
        if waiting != w { waiting = w }
    }
}
