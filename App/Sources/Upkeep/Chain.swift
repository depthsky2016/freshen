import SwiftUI
import AppKit
import GatheonFamily
import UpkeepCore

// 链路底座（Mac 四样）：主界面活动位、「关于」里的作者的其他作品、数据上报；照阿默 Mac 版的接法。
// 评分时机这款没有场景：官网直接下载的包没有系统评分弹窗。
//
// 联网（作者 12-31 放开）：打开和回到前台时从 gatheon.com 取一张公开的产品表（间隔由套件和表控制，对用户的说明里不写频率），本机缺哪个图标顺带取哪个；
// 取不到用上次的缓存，没有缓存用随包表。请求里不带任何标识（套件的 urlSessionFetch：临时会话、不带 cookie、不加请求头）。
// 这一项写在隐私政策、设置「隐私」页和开源说明里，改请求内容前先改那几处。
// 它不归「匿名使用统计」开关管：取的是公开文件，不上报任何东西。

/// 这台 Mac 上装了的不推。
struct ChainInstalled: FamilyInstallChecker {
    func isInstalled(_ p: FamilyProduct) -> Bool {
        #if DEBUG
        // 走查用：自家几款全装着时看不到推荐位。只在 Debug 包生效
        if CommandLine.arguments.contains("-FreshenNoFamilyInstalled") { return false }
        #endif
        return MacInstallChecker().isInstalled(p)
    }
}

@MainActor
final class Chain: ObservableObject {
    static let shared = Chain()
    /// 出图时不联网
    static let remoteEnabled = !Env.snapshot
    private var refreshing = false
    private static let key = "upkeep.chain.firstWin"

    @Published private(set) var win: FirstWin

    private init() {
        win = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(FirstWin.self, from: $0) } ?? FirstWin()
        guard Self.remoteEnabled else { return }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await Chain.shared.refresh() }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await Chain.shared.refresh() }
        }
        Task { @MainActor in await Chain.shared.refresh() }
    }

    /// 打开、回到前台、窗口重新激活时调。取表间隔由套件控制（默认 15 分钟）；图标只取本机没有的
    func refresh() async {
        guard Self.remoteEnabled, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        await spot.refresh()
        await works.refreshRemote()
    }

    func see(_ records: [Record]) {
        guard !Env.snapshot else { return }
        var w = win
        let kind = w.see(records)
        guard w != win else { return }
        win = w
        if let d = try? JSONEncoder().encode(w) { UserDefaults.standard.set(d, forKey: Self.key) }
        if let kind { Telemetry.shared.track(.firstWin(kind: kind.rawValue)) }
    }

    // MARK: 两处推荐位

    /// 出图用：换一张编的表。只在 Debug 包读得到
    private static var demoTable: Data? {
        #if DEBUG
        return ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_SPOT"].flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
        #else
        return nil
        #endif
    }

    private static var language: String { L10n.isChinese ? "zh" : "en" }
    /// 缓存的表和图标。出图时用临时目录，不碰本机的缓存
    private static let directory: URL = {
        let fm = FileManager.default
        let base = Env.snapshot ? fm.temporaryDirectory.appendingPathComponent("upkeep-snapshot-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            : fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen", isDirectory: true)
        return base.appendingPathComponent("family", isDirectory: true)
    }()
    /// 随包图标先放进缓存目录：挑选时只挑图标已就绪的
    private static let icons: URL = {
        let fm = FileManager.default
        let dir = directory.appendingPathComponent("icons", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let shipped = (try? fm.contentsOfDirectory(at: FamilyCard.resourceDir.appendingPathComponent("family-icons"), includingPropertiesForKeys: nil)) ?? []
        for f in shipped where !fm.fileExists(atPath: dir.appendingPathComponent(f.lastPathComponent).path) {
            try? fm.copyItem(at: f, to: dir.appendingPathComponent(f.lastPathComponent))
        }
        return dir
    }()
    private static let loader: FamilyRegistryLoader = {
        let bundled = demoTable ?? (try? Data(contentsOf: FamilyCard.resourceDir.appendingPathComponent("family-spot-v1.json")))
        return FamilyRegistryLoader(directory: directory, bundled: bundled)
    }()
    private static let cardStore: FamilyStateStore = Env.snapshot ? MemoryFamilyStateStore() : DefaultsFamilyStateStore(key: "upkeep.family.state.v1")

    lazy var spot = FamilySpotModel(host: FamilyCard.host, loader: Self.loader,
                                    store: Env.snapshot ? MemoryFamilySpotStore() : DefaultsFamilySpotStore(),
                                    cardStore: Self.cardStore, iconDirectory: Self.icons, installed: ChainInstalled(),
                                    uiLanguage: { Self.language }, region: { Locale.current.region?.identifier }, remoteEnabled: Self.remoteEnabled,
                                    // 免费软件，没有会员
                                    conditions: { [unowned self] in FamilySpotConditions(ready: Env.snapshot || self.win.won, isMember: false) },
                                    track: { e in
                                        switch e.action {
                                        case .impression: Telemetry.shared.track(.familyImpression(target: e.target, slot: e.slot, primary: true))
                                        case .click: Telemetry.shared.track(.familyClick(target: e.target, slot: e.slot, primary: true))
                                        case .close: Telemetry.shared.track(.familyClose(target: e.target, slot: e.slot))
                                        }
                                    },
                                    openURL: { NSWorkspace.shared.open($0) }, openOwn: { _ in })

    lazy var works = FamilyCardModel(host: FamilyCard.host, loader: Self.loader, stateStore: Self.cardStore, iconDirectory: Self.icons,
                                     installed: ChainInstalled(), uiLanguage: { Self.language }, region: { Locale.current.region?.identifier },
                                     remoteEnabled: Self.remoteEnabled,
                                     track: { e in
                                         switch e {
                                         case let .impression(_, t, _, p): Telemetry.shared.track(.familyImpression(target: t, slot: "about", primary: p))
                                         case let .click(_, t, _, p): Telemetry.shared.track(.familyClick(target: t, slot: "about", primary: p))
                                         }
                                     },
                                     openURL: { NSWorkspace.shared.open($0) })
}

/// 「这台 Mac」底部的活动位。没有活动时什么都不画，也不占地方。
struct SpotLine: View {
    @ObservedObject private var chain = Chain.shared
    @ObservedObject private var model = Chain.shared.spot
    var body: some View {
        if model.item(for: .home) != nil {
            FamilySpotView(model: model, place: .home, theme: .init(accent: UP.accent))
                .frame(maxWidth: 560).padding(.horizontal, 36).padding(.bottom, 12)
        }
    }
}

/// 「关于」最下面。没有可推的（都装着）就没有这一处。
struct MoreWorks: View {
    @ObservedObject private var model = Chain.shared.works
    var body: some View {
        if let p = model.pick {
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.t("作者的其他作品", "More by the same developer"))
                    .font(UP.tiny.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                ForEach(p.all, id: \.key) { app in
                    Button { model.open(app) } label: {
                        HStack(spacing: 10) {
                            if let i = NSImage(contentsOf: model.iconFile(app.key)) {
                                Image(nsImage: i).resizable().frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous)).accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.name).font(UP.small)
                                // 没网时用的是随包表，只用平时的那句，不用带日期的专用句
                                Text(app.tagline).font(UP.tiny).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 6)
                            Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 5).contentShape(Rectangle()).accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(.isLink)
                }
            }
            .padding(.horizontal, 24)
            .onAppear { model.reload(); model.noteAppearedOncePerVisit(); model.noteExpanded() }.onDisappear { model.endVisit() }
        }
    }
}
