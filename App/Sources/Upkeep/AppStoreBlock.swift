import SwiftUI
import AppKit
import UpkeepCore

// App Store 的更新（12-05 作者「用户本地的 App Store 更新的产品，是不是可以帮他提示一键更新」）。
// App Store 装的 App 只能由 App Store 自己装（Apple 不开放接口；mas 这类工具靠私有框架、要 root，macOS 26.1 起又改过一次），
// 所以常新做到：在「更新」页单独列出来，和别的更新一样有图标、版本、更新说明；一个按钮打开 App Store 的更新页，
// 在那边点「全部更新」；回到常新时自己重新看一遍版本，装好的从这里消失，并告诉用户刚更新了几个。

struct AppStoreBlock: View {
    @EnvironmentObject var model: Model
    let query: String

    var items: [(CheckResult, UpdateInfo)] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.appStoreUpdates
            .filter { q.isEmpty || $0.0.app.name.lowercased().contains(q) }
            .sorted { ($0.1.releaseDate ?? .distantPast) > ($1.1.releaseDate ?? .distantPast) }
    }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                UpdateGroupHeader(title: L10n.t("App Store 的更新", "App Store Updates"), count: items.count,
                                  note: L10n.t("这些是从 App Store 装的，由 App Store 来装新版；装好回到常新，这里会自己消失",
                                               "These came from the App Store, which installs their updates. Come back when done and they'll clear here")) {
                    Button(items.count > 1 ? L10n.t("在 App Store 全部更新", "Update All in App Store") : L10n.t("在 App Store 更新", "Update in App Store")) {
                        model.ui(.app_store_all)
                        model.openAppStore(nil)
                    }
                    .buttonStyle(PillStyle())
                }
                TwoColumnPanel(items: items.map { AppStoreItem(r: $0.0, info: $0.1) }, id: \.id) { AppStoreRow(r: $0.r, info: $0.info) }
            }
        }
    }
}

struct AppStoreItem { let r: CheckResult; let info: UpdateInfo; var id: String { r.id } }

/// 和 UpdateLine 同一个样子：图标、名字、版本 · 日期 · App Store，右边「打开」
struct AppStoreRow: View {
    @EnvironmentObject var model: Model
    let r: CheckResult
    let info: UpdateInfo
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                AppIcon(path: r.app.path, size: 34)
                    .onTapGesture { open() }
                    .help(L10n.t("在 App Store 里打开 \(r.app.name)", "Open \(r.app.name) in the App Store"))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(r.app.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        if let l = model.location(r.app) { Text(l).font(UP.tiny).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle) }
                    }
                    HStack(spacing: 6) {
                        Text(meta).monospacedDigit()
                        if let t = info.notes, !t.isEmpty {
                            Text("·")
                            Button(expanded ? L10n.t("收起说明", "Hide Notes") : L10n.t("更新说明", "Release Notes")) { expanded.toggle() }.buttonStyle(UPLink())
                        }
                    }
                    .font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                PillButton(title: L10n.t("打开", "Open")) { open() }
            }
            if expanded, let t = info.notes {
                Text(t).font(.system(size: 12.5)).foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).padding(.leading, 46).padding(.top, 6)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    var meta: String {
        var p = ["\(r.app.version) → \(info.version)"]
        if let d = info.releaseDate { p.append(Fmt.day(d)) }
        return p.joined(separator: " · ")
    }

    func open() {
        model.ui(.app_store_one)
        model.openAppStore(info.storeURL)
    }
}
