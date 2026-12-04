import Foundation
import Combine

/// 标准卡的发送事件（宿主映射到自己的匿名遥测；关了统计由宿主的遥测层吞掉，卡照常显示）。
public enum FamilyTelemetry: Equatable, Sendable {
    case impression(host: String, target: String, slot: String, primary: Bool)
    case click(host: String, target: String, slot: String, primary: Bool)
}

/// iPhone 标准卡的逻辑层（不含界面：样子由各 App 的设置行自己画）。
/// 取表、挑选、轮换、「不再显示」、遥测、图标缓存都在这里；界面只读 `pick` 并调 `noteAppeared / noteExpanded / open / dismiss`。
/// 设计：_research/2026-11-29-家族导流系统设计-动态版.md 第二、三节。
@MainActor
public final class FamilyCardModel: ObservableObject {
    @Published public private(set) var pick: FamilyPick?
    public var currentPick: FamilyPick? { pick }

    public let host: String
    private let loader: FamilyRegistryLoader
    private let stateStore: FamilyStateStore
    public let iconDirectory: URL
    private let installed: FamilyInstallChecker
    private let uiLanguage: () -> String
    private let region: () -> String?
    private let remoteEnabled: Bool
    private let track: (FamilyTelemetry) -> Void
    private let openURL: (URL) -> Void
    private let fetch: FamilyRegistryLoader.Fetch

    public init(host: String, loader: FamilyRegistryLoader, stateStore: FamilyStateStore, iconDirectory: URL,
                installed: FamilyInstallChecker, uiLanguage: @escaping () -> String, region: @escaping () -> String? = { nil },
                remoteEnabled: Bool = true, track: @escaping (FamilyTelemetry) -> Void, openURL: @escaping (URL) -> Void,
                fetch: @escaping FamilyRegistryLoader.Fetch = FamilyRegistryLoader.urlSessionFetch) {
        self.host = host; self.loader = loader; self.stateStore = stateStore; self.iconDirectory = iconDirectory
        self.installed = installed; self.uiLanguage = uiLanguage; self.region = region; self.remoteEnabled = remoteEnabled
        self.track = track; self.openURL = openURL; self.fetch = fetch
        reload()
    }

    public func iconFile(_ key: String) -> URL { iconDirectory.appendingPathComponent("\(key).png") }

    // MARK: 挑选

    public func reload() {
        guard let registry = loader.current() else { pick = nil; return }
        let dir = iconDirectory
        let ctx = FamilyContext(host: host, uiLanguage: uiLanguage(), region: region(),
                                iconReady: { FileManager.default.fileExists(atPath: dir.appendingPathComponent("\($0).png").path) })
        pick = FamilyPicker.pick(registry: registry, context: ctx, installed: installed, state: stateStore.load())
    }

    /// 设置页出现一次：主卡未点次数 +1，并记一次展示
    public func noteAppeared() {
        guard let p = pick else { return }
        var st = stateStore.load()
        FamilyPicker.recordImpression(of: p, state: &st)
        stateStore.save(st)
        track(.impression(host: host, target: p.primary.key, slot: p.position, primary: true))
    }

    private var visitNoted = false
    /// 一次进入设置页只记一次展示：列表型界面里主卡行会随滚动反复出现，行的 onAppear 调这个；离开设置页时调 `endVisit()`。
    public func noteAppearedOncePerVisit() {
        guard !visitNoted, pick != nil else { return }
        visitNoted = true
        noteAppeared()
    }
    public func endVisit() { visitNoted = false }

    public func noteExpanded() {
        guard let p = pick else { return }
        for e in p.others { track(.impression(host: host, target: e.key, slot: p.position, primary: false)) }
    }

    public func open(_ entry: FamilyEntry) {
        guard let p = pick else { return }
        var st = stateStore.load()
        FamilyPicker.recordClick(key: entry.key, state: &st)
        stateStore.save(st)
        track(.click(host: host, target: entry.key, slot: p.position, primary: entry.isPrimary))
        openURL(entry.link)
    }

    public func dismiss(_ entry: FamilyEntry) {
        var st = stateStore.load()
        FamilyPicker.dismiss(key: entry.key, state: &st)
        stateStore.save(st)
        reload()
    }

    // MARK: 取表（每天至多一次）与图标

    public func refreshRemote() async {
        guard remoteEnabled else { return }
        let fetched = await loader.refreshIfNeeded()
        if let registry = loader.current() { await downloadIcons(registry, onlyMissing: !fetched) }
        reload()
    }

    private func downloadIcons(_ registry: FamilyRegistry, onlyMissing: Bool) async {
        guard let h = registry.hosts[host] else { return }
        try? FileManager.default.createDirectory(at: iconDirectory, withIntermediateDirectories: true)
        for c in h.candidates {
            guard let p = registry.products[c.key], let url = URL(string: p.icon), url.scheme == "https", url.host == "gatheon.com" else { continue }
            let file = iconFile(c.key)
            if onlyMissing && FileManager.default.fileExists(atPath: file.path) { continue }
            if let data = try? await fetch(url), Self.isPNG(data) { try? data.write(to: file, options: .atomic) }
        }
    }

    static func isPNG(_ d: Data) -> Bool { d.count > 8 && d.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) }
}

#if canImport(UIKit)
import UIKit

/// iPhone 上按 URL scheme 查是否已装。scheme 必须在宿主 Info.plist 的 `LSApplicationQueriesSchemes` 里，否则恒为 false（= 照常展示，不算坏）。
public struct URLSchemeInstallChecker: FamilyInstallChecker, @unchecked Sendable {
    public init() {}
    public func isInstalled(_ product: FamilyProduct) -> Bool {
        guard let s = product.urlScheme, !s.isEmpty, let url = URL(string: "\(s)://") else { return false }
        return MainActor.assumeIsolated { UIApplication.shared.canOpenURL(url) }
    }
}
#endif
