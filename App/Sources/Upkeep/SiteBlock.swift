import SwiftUI
import AppKit
import UpkeepCore

// 官网出了新版本、但常新拿不到能核对的安装包的 App（12-24 作者「所有 App 我们都能找到它的来源」）。
// 版本号来自开放目录或开发者公开的发布页；常新不替它装，在「更新」页单独列出来，一个按钮带去它的下载页。
// 装好回到常新时会重新对一遍本机版本，装好的从这里消失。不计入标签上的数字和每周提醒。

struct SiteBlock: View {
    @EnvironmentObject var model: Model
    let query: String

    var items: [(CheckResult, UpdateInfo)] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.siteUpdates
            .filter { q.isEmpty || $0.0.app.matches(q) }
            .sorted { ($0.1.releaseDate ?? .distantPast) > ($1.1.releaseDate ?? .distantPast) }
    }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                UpdateGroupHeader(title: L10n.t("到官网更新", "Update from the Developer’s Site"), count: items.count,
                                  note: L10n.t("官网出了新版本。常新拿不到能核对的安装包，所以不替你装，带你去它的下载页。", "The developer’s site has a newer version. Freshen can’t get a package it can verify, so it takes you to the download page instead."))
                TwoColumnPanel(items: items.map { AppStoreItem(r: $0.0, info: $0.1) }, id: \.id) { SiteRow(r: $0.r, info: $0.info) }
            }
        }
    }
}

struct SiteRow: View {
    @EnvironmentObject var model: Model
    let r: CheckResult
    let info: UpdateInfo

    var body: some View {
        HStack(spacing: 12) {
            AppIcon(path: r.app.path, size: 34)
                .onTapGesture { open() }
                .help(L10n.t("点一下到官网下载 \(info.version)", "Click to get \(info.version) from the developer’s site"))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(r.app.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    if let l = model.location(r.app) { Text(l).font(UP.tiny).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle) }
                }
                Text(meta).monospacedDigit().font(UP.small).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            PillButton(title: L10n.t("打开官网", "Open Its Site")) { open() }
                .contextMenu {
                    Button(L10n.t("跳过这一版", "Skip This Version")) { model.ignoreManual(r, info, .version) }
                    Button(L10n.t("不再更新这个 App", "Never Update This App")) { model.ignoreManual(r, info, .app) }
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
        guard let u = info.homepage else { return }
        model.ui(.open_site)
        NSWorkspace.shared.open(u)
    }
}
