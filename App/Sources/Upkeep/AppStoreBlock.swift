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
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.t("App Store 的更新", "App Store Updates")).font(.system(size: 20, weight: .bold))
                        Text(L10n.t("这些是从 App Store 装的，由 App Store 来装新版；装好回到常新，这里会自己消失",
                                    "These came from the App Store, which installs their updates. Come back when done and they'll clear here"))
                            .font(UP.small).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Button {
                        model.ui(.app_store_all)
                        model.openAppStore(nil)
                    } label: {
                        Text(items.count > 1 ? L10n.t("在 App Store 全部更新", "Update All in App Store") : L10n.t("在 App Store 更新", "Update in App Store"))
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(PillStyle(prominent: true))
                }
                .padding(.top, 30).padding(.bottom, 4)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 36, alignment: .top)], alignment: .leading, spacing: 0) {
                    ForEach(items, id: \.0.id) { AppStoreRow(r: $0.0, info: $0.1) }
                }
            }
        }
    }
}

struct AppStoreRow: View {
    @EnvironmentObject var model: Model
    let r: CheckResult
    let info: UpdateInfo
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                AppIcon(path: r.app.path, size: 52)
                    .onTapGesture { open() }
                    .help(L10n.t("在 App Store 里打开 \(r.app.name)", "Open \(r.app.name) in the App Store"))
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.displayName(r.app)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(meta).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 10)
                Button(L10n.t("打开", "Open")) { open() }.controlSize(.regular)
            }
            if let t = info.notes, !t.isEmpty {
                Text(t).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.82))
                    .lineLimit(expanded ? nil : 3).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                if !expanded && (t.count > 120 || t.filter({ $0 == "\n" }).count > 2) {
                    Button(L10n.t("更多", "More")) { expanded = true }.buttonStyle(UPLink()).font(UP.small).padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) { Divider().overlay(UP.hairline) }
    }

    var meta: String {
        var p: [String] = []
        if let d = info.releaseDate { p.append(Fmt.day(d)) }
        p.append("\(r.app.version) → \(info.version)")
        p.append("App Store")
        return p.joined(separator: " · ")
    }

    func open() {
        model.ui(.app_store_one)
        model.openAppStore(info.storeURL)
    }
}
