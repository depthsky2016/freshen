import SwiftUI
import AppKit
import UpkeepCore

// 严选的介绍页（12-04 23:4x 作者「这个似乎点击不开，没有详情页」「是不是有必要给严选的产品一个介绍页」）。
// 参照 Mac App Store 的 App 页：顶上图标、名字、获取；正文先说它是什么、为什么选它，再列能用来做什么和装之前要知道的；
// 最后是信息格和常新怎么装。截图先不放：目录里没有，等线上目录能带图再加。

struct AppDetailView: View {
    /// 正在看的 App；点「同类 App」里的一个就换成它，左下角能返回（12-05 作者「用户打开一个 App 时，旁边有没有同类推荐」）
    @State private var app: ShelfApp
    @State private var trail: [ShelfApp] = []
    private let firstGroupTitle: String
    init(app: ShelfApp, groupTitle: String) {
        _app = State(initialValue: app)
        firstGroupTitle = groupTitle
    }
    var groupTitle: String {
        PickLibrary.shared.catalog?.groups.first { $0.id == app.groupID }?.displayTitle ?? firstGroupTitle
    }
    @EnvironmentObject var model: Model
    @ObservedObject private var jobs = AppJobs.shared
    @Environment(\.dismiss) private var dismiss
    @State private var latest: String?
    @State private var source: String?
    /// 软件库的 App 装好后，签名里读到的开发者
    private var signedBy: String? {
        guard app.isLibrary, let u = jobs.installed(app) else { return nil }
        let t = Installer.teamInfo(u)
        guard let id = t.id else { return nil }
        return t.name.map { "\($0)（\(id)）" } ?? id
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    top.id("top")
                    // 软件库的 App 只有一句说明，标题下已经写了，正文不重复
                    if app.about != app.tagline {
                        Text(app.about)
                            .font(.system(size: 14.5)).lineSpacing(5)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 26)
                    }
                    if !app.uses.isEmpty { block(L10n.t("可以用来", "What it's for"), app.uses) }
                    if !app.notes.isEmpty { block(L10n.t("装之前知道", "Good to know"), app.notes) }
                    info.padding(.top, 28)
                    block(L10n.t("常新怎么装", "How Freshen installs it"), howWeInstall)
                    similarSection
                    if case .ours = app {} else { MarksNotice().padding(.top, 26) }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 32).padding(.top, 30).padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: app.id) { _, _ in proxy.scrollTo("top", anchor: .top) }
            .onAppear {   // 出图自检：看页底的同类 App
                if ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_SCROLL"] == "bottom" { DispatchQueue.main.async { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
            }
            Divider().overlay(UP.hairline)
            HStack {
                if let prev = trail.last {
                    Button {
                        trail.removeLast(); app = prev; latest = nil; source = nil
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                            Text(L10n.t("返回 \(prev.name)", "Back to \(prev.name)")).lineLimit(1)
                        }
                    }
                    .buttonStyle(UPLink()).font(UP.small).padding(.trailing, 14)
                }
                if let u = app.homepage {
                    Button(L10n.t("打开官网", "Open Website")) { app.trackFamilyClick("detail-site"); NSWorkspace.shared.open(u) }.buttonStyle(UPLink()).font(UP.small)
                }
                Spacer()
                Button(L10n.t("完成", "Done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .controlSize(.large)
            .padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 640, height: 680)
        .background(UP.panel)
        .task(id: app.id) { await loadFacts() }
    }

    var top: some View {
        HStack(alignment: .top, spacing: 22) {
            ShelfIcon(app: app, size: 104)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.system(size: 26, weight: .bold)).lineLimit(1)
                Text(app.tagline).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    GetButton(app: app, prominent: true)
                    if !app.developer.isEmpty { Text(app.developer).font(UP.small).foregroundStyle(.secondary).lineLimit(1) }
                    AppMarks(app: app, large: true)
                }
                .padding(.top, 12)
                if let o = app.openSource {
                    Button {
                        NSWorkspace.shared.open(o.url)
                    } label: {
                        Text(o.license.isEmpty ? L10n.t("源代码在 GitHub", "Source code on GitHub")
                                               : L10n.t("\(o.license) 许可，源代码在 GitHub", "\(o.license) license, source code on GitHub"))
                    }
                    .buttonStyle(UPLink()).font(UP.small).padding(.top, 6).help(o.url.absoluteString)
                }
                if let msg = jobMessage(jobs.of(app)) {
                    Text(msg.0).font(UP.small).foregroundStyle(msg.1 ? UP.attention : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// 同类 App：两行三列的小卡，点一下看它的介绍
    @ViewBuilder var similarSection: some View {
        let list = PickLibrary.shared.similar(to: app)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("同类 App", "Similar Apps")).font(.system(size: 13, weight: .semibold))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .topLeading), count: 3), alignment: .leading, spacing: 10) {
                    ForEach(list) { a in
                        Button {
                            model.ui(.open_similar)
                            trail.append(app); app = a; latest = nil; source = nil
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                ShelfIcon(app: a, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                    Text(a.tagline).font(UP.tiny).foregroundStyle(.secondary).lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    // 卡片窄：标记放不下时先省掉价格，不把卡片撑宽
                                    ViewThatFits(in: .horizontal) {
                                        AppMarks(app: a)
                                        AppMarks(app: a, showPrice: false)
                                    }
                                    .padding(.top, 2)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.top, 28)
        }
    }

    func block(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            ForEach(lines, id: \.self) { l in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(Color.secondary.opacity(0.55)).frame(width: 4, height: 4).offset(y: -2.5)
                    Text(l).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.85)).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.top, 24)
    }

    /// 信息格：六格，参照 App Store「信息」；不套底色卡，上下两条细线（12-05 去 AI 感）
    var info: some View {
        let cells: [(String, String)] = [
            (L10n.t("开发者", "Developer"), app.isLibrary ? (signedBy ?? L10n.t("装时读签名", "Read at install")) : app.developer),
            (L10n.t("价格", "Price"), app.priceLabel),
            (L10n.t("分类", "Category"), groupTitle.isEmpty ? "—" : groupTitle),
            (L10n.t("最新版本", "Latest version"), latest ?? "—"),
            (L10n.t("下载自", "Downloads from"), app.viaStore ? "Mac App Store" : (source ?? "—")),
            (L10n.t("这台 Mac", "This Mac"), localState),
        ]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .topLeading), count: 3), alignment: .leading, spacing: 14) {
            ForEach(cells, id: \.0) { k, v in
                VStack(alignment: .leading, spacing: 3) {
                    Text(k).font(UP.tiny).foregroundStyle(.secondary)
                    Text(v).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle).help(v)
                }
            }
        }
        .padding(.vertical, 16)
        .overlay(alignment: .top) { Divider().overlay(UP.hairline) }
        .overlay(alignment: .bottom) { Divider().overlay(UP.hairline) }
    }

    var localState: String {
        guard let u = jobs.installed(app) else { return L10n.t("没装", "Not installed") }
        let v = Bundle(url: u)?.infoDictionary?["CFBundleShortVersionString"] as? String
        return v.map { L10n.t("已装 \($0)", "Installed \($0)") } ?? L10n.t("已装", "Installed")
    }

    var howWeInstall: [String] {
        if app.viaStore {
            return [L10n.t("在 Mac App Store 里获取和更新，常新只负责带你过去。", "Get and update it in the Mac App Store; Freshen just takes you there.")]
        }
        let host = source ?? L10n.t("开发者官网", "the developer's site")
        if app.isLibrary {
            return [
                L10n.t("这款在软件库里，收录自 Homebrew 上装得多的 App，没有经过我们逐个核对。",
                       "This app is in the Library, which lists popular apps from Homebrew. We have not reviewed it one by one."),
                L10n.t("只从开发者自己的地址下载（\(host)），常新不存安装包。", "Downloaded only from the developer (\(host)); Freshen keeps no copies."),
                L10n.t("装之前核对三样：有开发者签名、通过苹果公证、下载的文件和 Homebrew 公开记录的校验值一致。有一样不对就不装。",
                       "Before installing, three checks: a developer signature, Apple notarization, and a file checksum that matches Homebrew's public record. If any fails, nothing is installed."),
                L10n.t("这台 Mac 上已经有 \(app.name) 时不会覆盖，你现有的版本原样不动。", "If \(app.name) is already on this Mac, nothing is replaced."),
                L10n.t("装好后和别的 App 一样，常新替你检查更新。", "After that, Freshen keeps it up to date like any other app."),
            ]
        }
        return [
            L10n.t("只从开发者自己的地址下载（\(host)），常新不存安装包。", "Downloaded only from the developer (\(host)); Freshen keeps no copies."),
            L10n.t("装之前核对开发者签名和苹果公证，签名必须是 \(app.developer)（\(app.team)）。", "Before installing, the signature and Apple notarization are checked; it must be signed by \(app.developer) (\(app.team))."),
            L10n.t("这台 Mac 上已经有 \(app.name) 时不会覆盖，你现有的版本原样不动。", "If \(app.name) is already on this Mac, nothing is replaced."),
            L10n.t("装好后和别的 App 一样，常新替你检查更新。", "After that, Freshen keeps it up to date like any other app."),
        ]
    }

    func loadFacts() async {
        switch app {
        case .pick(let p):
            let c = await model.catalog()
            guard let cask = c.byToken[p.id] else { return }
            latest = cask.version.split(separator: ",").first.map(String.init)
            source = (HomebrewCatalog.downloadFix(token: cask.token, version: cask.version) ?? cask.url)?.host
        case .ours(let i, _):
            source = DiscoverSources.table[i.id].flatMap { URL(string: $0.feed)?.host }
        case .lib(let a):
            let c = await model.catalog()
            guard let cask = c.byToken[a.id] else { return }
            latest = cask.version.split(separator: ",").first.map(String.init)
            source = (HomebrewCatalog.downloadFix(token: cask.token, version: cask.version) ?? cask.url)?.host
        }
    }
}
