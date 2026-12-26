import SwiftUI
import AppKit
import WebKit
import UniformTypeIdentifiers
import UpkeepCore

// 「到官网更新」在常新里做完（第三十一轮，12-26 作者「你思考一下怎么让用户或者怎么帮用户一起解决」）。
// 有些 App 只有官网下载页，没有能直接取的安装包：在这里打开它的官网，用户只点一下网页上的「下载」，
// 下好的包由常新接手：核对开发者签名和公证、换上、旧版留着。用浏览器下好的，把文件拖进来也一样。
// 网页是别人的：不带用户的登录信息，不自动放声音，只接 dmg / zip / pkg。

@MainActor
final class SiteFlow: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = SiteFlow()
    @Published private(set) var steps: [SiteStep] = []
    @Published var at = 0
    private var window: NSWindow?
    private weak var model: Model?

    var step: SiteStep? { steps.indices.contains(at) ? steps[at] : nil }

    func open(_ l: [(CheckResult, UpdateInfo)], model: Model) {
        let l = l.filter { $0.1.fallbackPage != nil }
        guard !l.isEmpty else { return }
        self.model = model
        // 正在下的、正在装的留着，只把还没动的换成这次点的
        let busy = steps.filter(\.busy)
        steps = busy + l.filter { x in !busy.contains { $0.r.id == x.0.id } }.map { SiteStep(r: $0.0, info: $0.1, model: model) }
        at = l.first.flatMap { f in steps.firstIndex { $0.r.id == f.0.id } } ?? 0
        guard !Env.snapshot else { return }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 760, height: 520)
            w.title = L10n.t("从官网更新", "Update from the Developer’s Site")
            w.delegate = self
            w.center()
            window = w
        }
        window?.contentView = NSHostingView(rootView: SiteFlowView().environmentObject(self).environmentObject(model))
        window?.makeKeyAndOrderFront(nil)
        step?.start()
    }

    func next() {
        guard let i = steps.indices.first(where: { $0 > at && steps[$0].untouched }) ?? steps.indices.first(where: { steps[$0].untouched && $0 != at }) else { window?.close(); return }
        at = i
        step?.start()
    }
    var more: Int { steps.indices.filter { $0 != at && steps[$0].untouched }.count }
    func changed() { objectWillChange.send() }

    func windowWillClose(_ n: Notification) {
        // 已经在下、在装的接着做完；没动的收掉，网页不留在后台
        steps = steps.filter(\.busy)
        for s in steps { s.quietWhenDone = true }
        at = 0
        window?.contentView = nil
        window = nil
    }
}

@MainActor
final class SiteStep: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    enum Stage: Equatable { case page, downloading(Double?), checking, waiting, done(String), handed, failed(String, Installer.InstallError.Override?), unreachable }
    let r: CheckResult, info: UpdateInfo
    unowned let model: Model
    @Published var stage = Stage.page { didSet { SiteFlow.shared.changed() } }
    @Published var loading = false
    /// 刚点到的不是安装包（发布说明的 pdf、Windows 版）：说一句，网页留着接着点
    @Published var hint: String?
    var quietWhenDone = false
    private(set) var web: WKWebView?
    private var file: URL?, from: URL?
    private var watch: NSKeyValueObservation?
    private var download: WKDownload?
    var id: String { r.id }
    var page: URL? { info.fallbackPage }
    var busy: Bool { switch stage { case .downloading, .checking: return true; default: return false } }
    var untouched: Bool { switch stage { case .page, .unreachable: return true; default: return false } }

    init(r: CheckResult, info: UpdateInfo, model: Model) { self.r = r; self.info = info; self.model = model }

    func start() {
        guard web == nil, let page, !Env.snapshot else { return }
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.mediaTypesRequiringUserActionForPlayback = .all
        c.applicationNameForUserAgent = "Version/18.5 Safari/605.1.15"   // 有的官网按浏览器决定给哪个包
        let w = WKWebView(frame: .zero, configuration: c)
        w.navigationDelegate = self; w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        web = w
        loading = true
        w.load(URLRequest(url: page))
        SiteFlow.shared.changed()
    }

    // MARK: 网页

    nonisolated static let packages: Set<String> = ["dmg", "zip", "pkg"]
    static func isPackage(_ u: URL?) -> Bool { u.map { packages.contains($0.pathExtension.lowercased()) } ?? false }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url, let s = u.scheme?.lowercased() else { return decisionHandler(.cancel) }
        // 去 App Store 的交给 App Store；别的 App 的链接（微信、Steam 之类）不替用户打开
        if s == "macappstore" || s == "itms-apps" || s == "itms-appss" { NSWorkspace.shared.open(u); return decisionHandler(.cancel) }
        guard ["https", "http", "about", "blob", "data"].contains(s) else { return decisionHandler(.cancel) }
        decisionHandler(a.shouldPerformDownload || Self.isPackage(u) ? .download : .allow)
    }
    func webView(_ w: WKWebView, decidePolicyFor res: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let attached = (res.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false
        decisionHandler(!res.canShowMIMEType || attached ? .download : .allow)
    }
    /// 开新窗口的链接就在这一页里打开
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if a.request.url != nil { w.load(a.request) }
        return nil
    }
    func webView(_ w: WKWebView, navigationAction: WKNavigationAction, didBecome d: WKDownload) { take(d) }
    func webView(_ w: WKWebView, navigationResponse: WKNavigationResponse, didBecome d: WKDownload) { take(d) }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { loading = false }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { loading = false }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        loading = false
        // 转成下载、点了别的链接时也会走到这里，不算打不开
        let x = e as NSError
        guard x.code != NSURLErrorCancelled, !(x.domain == "WebKitErrorDomain" && x.code == 102), stage == .page, w.backForwardList.currentItem == nil else { return }
        stage = .unreachable
    }

    // MARK: 下载

    private func take(_ d: WKDownload) {
        // 一次只接一个：网页自动下又点了一下、同时给两种芯片的包，后来的不要
        guard stage == .page, download == nil else { d.cancel { _ in }; return }
        d.delegate = self
        download = d
        loading = false
    }
    func download(_ d: WKDownload, decideDestinationUsing res: URLResponse, suggestedFilename: String, completionHandler: @escaping @MainActor (URL?) -> Void) {
        guard d === download, stage == .page else { return completionHandler(nil) }
        let name = (suggestedFilename as NSString).lastPathComponent
        guard Self.packages.contains((name as NSString).pathExtension.lowercased()) else {
            hint = L10n.t("「\(name)」不是 Mac 的安装包，找一下写着 Mac 或 macOS 的那个。", "“\(name)” isn’t a Mac installer. Look for the one labeled Mac or macOS.")
            download = nil
            return completionHandler(nil)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("freshen-site-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent(name); from = d.originalRequest?.url ?? res.url
        hint = nil
        stage = .downloading(res.expectedContentLength > 0 ? 0 : nil)
        let sized = res.expectedContentLength > 0
        watch = d.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            let f = p.fractionCompleted
            Task { @MainActor in if let self, case .downloading = self.stage { self.stage = .downloading(sized ? f : nil) } }
        }
        completionHandler(file)
    }
    func downloadDidFinish(_ d: WKDownload) {
        guard d === download else { return }
        watch = nil; download = nil
        guard let file else { return }
        Task { await install(file, from: from, mine: true) }
    }
    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) {
        guard d === download else { return }
        watch = nil; download = nil
        guard case .downloading = stage else { return }
        clean()
        stage = .page
        hint = L10n.t("没下完，再点一次网页上的下载。", "The download didn’t finish. Click the download on the page again.")
    }
    func cancel() {
        let d = download, dir = file?.deletingLastPathComponent()
        download = nil; watch = nil; file = nil
        stage = .page
        d?.cancel { _ in if let dir { try? FileManager.default.removeItem(at: dir) } }
    }
    private func clean() { if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }; file = nil }

    // MARK: 接手

    private var last: (URL, Bool)?
    /// 这个包用户已经点过头的几件事：换了开发者又查不到公证时要问两次，第二次不能把第一次忘了
    @Published private(set) var allowed: Set<Installer.InstallError.Override> = []
    /// 开发者对不上、是用户点头装的
    var vouched: Bool { allowed.contains(.unsigned) || allowed.contains(.teamChange) }
    /// mine：常新自己下的，装完清掉；用户拖进来的不动
    func install(_ f: URL, from: URL? = nil, mine: Bool = false, allow: Set<Installer.InstallError.Override> = []) async {
        guard Self.isPackage(f) else { hint = L10n.t("只认 dmg、zip 和 pkg。", "Only dmg, zip and pkg files work here."); return }
        last = (f, mine); allowed = allow
        hint = nil
        stage = .checking
        model.ui(.site_install)
        let end = await model.installFromSite(r, info, file: f, from: from, allow: allow)
        switch end {
        case .done(let v): stage = .done(v)
        case .waiting: stage = .waiting
        case .handed: stage = .handed
        case .failed(let m, let o): stage = .failed(m, o)
        }
        if case .failed(_, .some) = stage {} else if mine { clean() }
        if quietWhenDone {
            let name = model.displayName(r.app)
            if case .failed(let m, _) = stage { model.notice = "\(name)：\(m)" }
            else if case .done(let v) = stage { model.notice = L10n.t("\(name) 已更新到 \(v)。", "\(name) is now \(v).") }
        }
    }
    func confirm(_ o: Installer.InstallError.Override) { if let (f, mine) = last { Task { await install(f, from: from, mine: mine, allow: allowed.union([o])) } } }
    /// 换一个包：回到网页
    func again() { clean(); stage = .page; start() }
}

extension Model {
    enum SiteEnd { case done(String), waiting, handed, failed(String, Installer.InstallError.Override?) }

    /// 点一个「到官网更新」：App Store 的去 App Store，其余在常新里打开它的官网
    func openSite(_ l: [(CheckResult, UpdateInfo)]) {
        if l.count == 1, let p = l[0].1.fallbackPage, p.host == "apps.apple.com" { ui(.app_store_one); openAppStore(p); return }
        ui(.site_window)
        SiteFlow.shared.open(l.filter { $0.1.fallbackPage?.host != "apps.apple.com" }, model: self)
    }

    func installFromSite(_ r: CheckResult, _ info: UpdateInfo, file: URL, from: URL?, allow: Set<Installer.InstallError.Override>) async -> SiteEnd {
        let id = r.id, was = rowStates[id]
        if case .working = was { return .failed(L10n.t("它正在更新，等这一次做完。", "It’s already updating. Wait for that to finish."), nil) }
        rowStates[id] = .working(.verifying, 0)
        defer { reloadRecords(); Reminders.touch(self) }
        do {
            let out = try await installer.install(r.app, info, initiator: .manual, allowTeamChange: allow.contains(.teamChange), allowUnnotarized: allow.contains(.unnotarized) || allow.contains(.unchecked),
                                                  local: .init(file: file, from: from, allowUnsigned: allow.contains(.unsigned))) { p in
                Task { @MainActor in if case .working = self.rowStates[id] { self.rowStates[id] = .working(p.stage, p.fraction) } }
            }
            IconCache.shared.forget(r.app.path)
            failKinds[id] = nil; safetyStops.remove(id)
            switch out {
            case .waitingForQuit:
                rowStates[id] = .waitingForQuit
                if Installer.isBackgroundOnly(r.app.bundleID) { _ = await installer.quitAndUpdate(r.app.bundleID) }
                return .waiting
            case .handedToInstaller:
                rowStates[id] = nil
                return .handed
            default:
                rowStates[id] = .done(out.description)
                if case .installed(let v) = out { return .done(v) }
                return .done(info.version)
            }
        } catch Installer.InstallError.alreadyCurrent {
            rowStates[id] = was
            return .failed(L10n.t("下到的就是你现在这一版，官网可能还没换上新包。", "That’s the version you already have. The site may not have the new one yet."), nil)
        } catch {
            rowStates[id] = was
            return .failed("\(error)", (error as? Installer.InstallError)?.override)
        }
    }
}

struct SiteFlowView: View {
    @EnvironmentObject var flow: SiteFlow
    @EnvironmentObject var model: Model
    var body: some View {
        Group { if let s = flow.step { SiteStepView(s: s).id(s.id) } else { Color.clear } }
            .frame(minWidth: 760, minHeight: 520).background(UP.panel).tint(UP.accent)
    }
}

struct SiteStepView: View {
    @EnvironmentObject var flow: SiteFlow
    @EnvironmentObject var model: Model
    @ObservedObject var s: SiteStep
    @State private var over = false

    var name: String { model.displayName(s.r.app) }

    var body: some View {
        VStack(spacing: 0) {
            top
            Divider()
            ZStack {
                if let w = s.web { WebBox(web: w).opacity(covered ? 0 : 1) }
                if covered { panel.frame(maxWidth: .infinity, maxHeight: .infinity).background(UP.panel) }
                if over {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(UP.panel.opacity(0.94))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(UP.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
                        .overlay(Text(L10n.t("松手，常新来装", "Drop it and Freshen installs it")).font(.system(size: 22, weight: .semibold)))
                        .padding(24).allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDrop(of: [.fileURL], isTargeted: $over) { ps in
            guard !s.busy, let p = ps.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in await s.install(u) } } }
            return true
        }
    }

    var covered: Bool { s.stage != .page }

    var top: some View {
        HStack(spacing: 14) {
            AppIcon(path: s.r.app.path, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text("\(s.r.app.version) → \(s.info.version)").font(UP.small).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Text(s.hint ?? L10n.t("点网页上的下载，剩下的常新来：核对开发者签名、换上新版、旧版本留着。", "Click the download on the page. Freshen does the rest: checks the signature, swaps in the new version and keeps the old one."))
                    .font(UP.small).foregroundStyle(s.hint == nil ? Color.secondary : UP.warning).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if s.loading { ProgressView().controlSize(.small) }
            MoreMenu {
                Button(L10n.t("选一个下好的文件…", "Choose a Downloaded File…")) { choose() }.disabled(s.busy)
                Button(L10n.t("用浏览器打开这一页", "Open This Page in Browser")) { inBrowser() }
                Divider()
                Button(L10n.t("跳过这一版", "Skip This Version")) { model.skipSite(s.r, s.info); flow.next() }.disabled(s.busy)
            }
            if flow.more > 0 {
                Button(L10n.t("下一个（还有 \(flow.more) 个）", "Next (\(flow.more) left)")) { model.ui(.site_skip); flow.next() }.buttonStyle(PillStyle(prominent: s.stage != .page)).fixedSize()
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    @ViewBuilder var panel: some View {
        VStack(spacing: 14) {
            AppIcon(path: s.r.app.path, size: 88)
            switch s.stage {
            case .page: EmptyView()
            case .downloading(let f):
                big(L10n.t("正在下载 \(name)", "Downloading \(name)"))
                ProgressView(value: f).frame(width: 260)
                Button(L10n.t("停止", "Stop")) { s.cancel() }.buttonStyle(UPLink()).font(UP.small)
            case .checking:
                big(L10n.t("正在核对开发者签名和公证", "Checking the signature and notarization"))
                ProgressView().controlSize(.small)
            case .waiting:
                big(L10n.t("\(name) 退出后就换上", "\(name) updates when you quit it"))
                PillButton(title: L10n.t("退出并更新", "Quit & Update")) { model.ui(.quit_and_install); model.quitAndInstall(s.r) }
            case .done(let v):
                big(L10n.t("\(name) 已经是 \(v)", "\(name) is now \(v)"))
                sub(s.vouched ? L10n.t("旧版本留着，在「记录」里能还原。", "The old version is kept and can be restored from History.") : L10n.t("核对过是同一个开发者。旧版本留着，在「记录」里能还原。", "Checked against your copy’s developer. The old version is kept and can be restored from History."))
                close
            case .handed:
                big(L10n.t("在系统的安装器里点完就好", "Finish in the macOS installer"))
                sub(L10n.t("这个 App 要用安装器装，常新核对过安装包的签名，已经替你打开了。", "This app needs the macOS installer. Freshen checked the package’s signature and opened it for you."))
                close
            case .failed(let m, let o):
                big(L10n.t("这个包没有换上", "This one wasn’t installed"))
                sub(m)
                if let o { sub(risk(o)) }
                HStack(spacing: 12) {
                    Button(L10n.t("换一个包", "Try Another Download")) { s.again() }.buttonStyle(PillStyle(prominent: true)).fixedSize()
                    if let o { Button(L10n.t("确认是从官网下的，照装", "It’s From Their Site, Install It")) { model.ui(o == .teamChange ? .allow_team_change : .allow_unnotarized); s.confirm(o) }.buttonStyle(PillStyle()).fixedSize() }
                }
                .padding(.top, 6)
            case .unreachable:
                big(L10n.t("官网打不开", "Couldn’t open the site"))
                sub(L10n.t("用浏览器打开试试，下好的文件拖到这里，常新接着装。", "Try it in your browser, then drag the file here and Freshen takes over."))
                Button(L10n.t("用浏览器打开", "Open in Browser")) { inBrowser() }.buttonStyle(PillStyle(prominent: true)).fixedSize().padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center).padding(40)
    }

    @ViewBuilder var close: some View {
        if flow.more == 0 { Button(L10n.t("好", "OK")) { flow.next() }.buttonStyle(PillStyle(prominent: true)).fixedSize().padding(.top, 6) }
    }
    func big(_ t: String) -> some View { Text(t).font(.system(size: 22, weight: .semibold)).fixedSize(horizontal: false, vertical: true) }
    func sub(_ t: String) -> some View { Text(t).font(UP.body).foregroundStyle(.secondary).frame(maxWidth: 460).fixedSize(horizontal: false, vertical: true) }

    func risk(_ o: Installer.InstallError.Override) -> String {
        switch o {
        case .unsigned: return L10n.t("确定是从它的官网下的，可以照装，旧版本留着能退回。", "If you’re sure it came from their site, you can install it; the old version is kept.")
        case .teamChange: return L10n.t("开发者换签名账号时会这样，包被人换过也会这样。", "This happens when a developer changes accounts, and also when a package was swapped.")
        case .unnotarized where s.vouched, .unchecked where s.vouched: return L10n.t("开发者对不上，也没能确认 Apple 公证过。确定是从它的官网下的再照装，旧版本留着能退回。", "The developer doesn’t match and notarization couldn’t be confirmed. Install only if you’re sure it came from their site; the old version is kept.")
        case .unnotarized, .unchecked: return L10n.t("签名和你现在用的是同一个开发者，旧版本留着能退回。", "It’s signed by the same developer as your copy, and the old version is kept.")
        }
    }

    func inBrowser() { if let u = s.web?.url ?? s.page { model.ui(.site_browser); NSWorkspace.shared.open(u) } }
    func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = SiteStep.packages.compactMap { UTType(filenameExtension: $0) }
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { Task { await s.install(u) } }
    }
}

struct WebBox: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
