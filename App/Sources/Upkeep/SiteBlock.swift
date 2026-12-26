import SwiftUI
import AppKit
import UpkeepCore

// 第四十轮起：App 自己写的更新地址、GitHub 发布页、官网下载页都试过了还拿不到的，才到这里。
// 官网出了新版本、但常新拿不到能核对的安装包的 App（12-24 作者「所有 App 我们都能找到它的来源」）。
// 版本号来自开放目录或开发者公开的发布页。发布页上有安装包、本机这份有开发者签名的，常新直接取来装（Checker）；
// 剩下的在这里：常新里打开它的官网，点一下下载，后面由常新接手（SiteWindow，第三十一轮）。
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
                UpdateGroupHeader(title: L10n.t("手动更新", "Update by Hand"), count: items.count,
                                  note: L10n.t("常新拿不到它们的安装包。自己会更新的，打开它让它自己来；其余的在常新里打开官网，你点下载，核对和替换由常新来。", "Freshen can’t get these installers. Apps that update themselves can be opened to do it. For the rest, Freshen opens the site, you click the download, and Freshen checks it and swaps it in.")) {
                    EmptyView()
                }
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
                .help(model.handHint(r, info))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(r.app.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    if let l = model.location(r.app) { Text(l).font(UP.tiny).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle) }
                }
                Text(meta).monospacedDigit().font(UP.small).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            PillButton(title: model.handHint(r, info)) { open() }
                .contextMenu {
                    if info.selfUpdates == true { Button(L10n.t("从官网装…", "Install from Its Site…")) { model.openSite([(r, info)]) }; Divider() }
                    Button(L10n.t("跳过这一版", "Skip This Version")) { model.ignoreManual(r, info, .version) }
                    Button(L10n.t("不再更新这个 App", "Never Update This App")) { model.ignoreManual(r, info, .app) }
                }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    var meta: String {
        var p = ["\(r.app.version) → \(info.version)"]
        if let d = info.releaseDate { p.append(Fmt.day(d)) }
        if model.openedToUpdate.contains(r.id) { p.append(L10n.t("已打开，在它里面点更新", "Opened, update it there")) }
        return p.joined(separator: " · ")
    }

    func open() { model.handSite(r, info) }
}

extension CheckResult {
    func isStorePage(_ i: UpdateInfo) -> Bool { i.fallbackPage?.host == "apps.apple.com" }
}
