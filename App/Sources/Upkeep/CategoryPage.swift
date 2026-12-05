import SwiftUI
import AppKit
import UpkeepCore

// 分类页（2026-12-05 作者「分类页面没有呈现……要做一个分类页面，让用户能在分类页面里去点每个产品」）：
// 严选页顶上一块「按分类看」，12 个分类各一张卡（名字、共几款、装得最多的几个图标）；每组那一排标题旁「全部 N 款」。
// 点进去是占满主窗口的分类页：返回严选、能只看免费或开源、严选在前软件库在后，每一行点开是介绍页。原来弹出的列表窗不再用。

/// 一个分类里能看到的全部：严选（含我们的 App）在前，软件库里其余的按安装量
@MainActor
struct CategoryContents {
    let picks: [ShelfApp]
    let library: [ShelfApp]
    var all: [ShelfApp] { picks + library }

    init(groupID: String, picks: [ShelfApp]) {
        let lib = PickLibrary.shared
        let ids = Set(picks.map(\.id))
        self.picks = picks
        library = (lib.library?.apps(in: groupID) ?? []).filter { !ids.contains($0.id) && !$0.pick }.map(ShelfApp.lib)
    }
}

/// 严选页上的分类卡
struct CategoryGrid: View {
    let groups: [(PickGroup, CategoryContents)]
    let open: (PickGroup) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("按分类看", "Browse by Category")).font(.system(size: 17, weight: .bold)).padding(.top, 32)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) {
                ForEach(groups, id: \.0.id) { g, c in CategoryTile(title: g.displayTitle, contents: c) { open(g) } }
            }
        }
    }
}

private struct CategoryTile: View {
    let title: String
    let contents: CategoryContents
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(L10n.t("\(contents.all.count) 款", "\(contents.all.count) apps")).font(UP.small).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.tertiary)
                }
                // 这一类里最常见的几个，一眼认出是哪一类
                HStack(spacing: 5) {
                    ForEach(Array(contents.all.prefix(6))) { a in ShelfIcon(app: a, size: 30) }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(hover ? 0.075 : 0.045)))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// 占满主窗口的分类页
struct CategoryPage: View {
    let group: PickGroup
    let contents: CategoryContents
    let back: () -> Void
    let open: (ShelfApp) -> Void
    @State private var filter = Filter.all

    enum Filter: Hashable { case all, free, open }

    var body: some View {
        let picks = contents.picks.filter(keep)
        let rest = contents.library.filter(keep)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: back) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text(L10n.t("严选", "Picks"))
                    }
                }
                .buttonStyle(UPLink()).font(UP.small)
                .keyboardShortcut("[", modifiers: .command)
                .help(L10n.t("回到严选（⌘[）", "Back to Picks (⌘[)"))

                HStack(alignment: .firstTextBaseline) {
                    Text(group.displayTitle).font(UP.pageTitle)
                    Spacer(minLength: 16)
                    Picker("", selection: $filter) {
                        Text(L10n.t("全部", "All")).tag(Filter.all)
                        Text(L10n.t("免费", "Free")).tag(Filter.free)
                        Text(L10n.t("开源", "Open Source")).tag(Filter.open)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                .padding(.top, 10)
                Text(L10n.t("严选 \(contents.picks.count) 款，软件库 \(contents.library.count) 款",
                            "\(contents.picks.count) in Picks, \(contents.library.count) in the Library"))
                    .font(UP.small).foregroundStyle(.secondary).padding(.top, 4)

                if picks.isEmpty && rest.isEmpty {
                    Text(filter == .open ? L10n.t("这一类里还没有核实过开源的 App。", "No verified open-source apps in this category yet.")
                                         : L10n.t("这一类里没有免费的 App。", "No free apps in this category."))
                        .font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 28)
                }
                if !picks.isEmpty {
                    section(L10n.t("严选", "Picks"), picks.count,
                            L10n.t("我们挑过、核对过开发者的。", "Chosen by us, with the developer verified."))
                    rows(picks)
                }
                if !rest.isEmpty {
                    section(L10n.t("软件库", "Library"), rest.count,
                            L10n.t("Homebrew 上装得多的，按安装量排。没有逐个核对：装之前确认有开发者签名、通过苹果公证、文件和 Homebrew 记录的校验值一致，有一项不对就不装。",
                                   "Popular on Homebrew, ordered by installs. Not reviewed one by one: before installing, Freshen checks for a developer signature, Apple notarization and a checksum matching Homebrew's record, and stops if any fails."))
                    rows(rest)
                }
                MarksNotice().padding(.top, 28).padding(.horizontal, 10)
                Text(L10n.t("软件库的清单、安装量和英文说明整理自 Homebrew 公开目录（BSD 2-Clause，© Homebrew contributors）；开源标记逐个核对过 GitHub 上的许可证。",
                            "The Library list, install counts and English descriptions are compiled from Homebrew's public catalog (BSD 2-Clause, © Homebrew contributors). Open-source marks are checked against each project's license on GitHub."))
                    .font(UP.tiny).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6).padding(.horizontal, 10)
            }
            .padding(.horizontal, 36).padding(.top, 22).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onExitCommand(perform: back)
    }

    func keep(_ a: ShelfApp) -> Bool {
        switch filter {
        case .all: return true
        case .free: return a.isFree
        case .open: return a.openSource != nil
        }
    }

    func section(_ title: String, _ n: Int, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 17, weight: .bold))
                Text(L10n.t("\(n) 款", "\(n) apps")).font(UP.small).foregroundStyle(.secondary)
            }
            Text(note).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 30).padding(.bottom, 10)
    }

    /// 两列；窄窗口一列
    func rows(_ list: [ShelfApp]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 16, alignment: .top)], alignment: .leading, spacing: 2) {
            ForEach(list) { a in LibraryRow(app: a) { open(a) } }
        }
    }
}
