import SwiftUI
import AppKit
import UpkeepCore

// 主窗口的外壳：第十一轮起是悬浮标签 + 内容（Home.swift）。这里留共用的行、菜单、结果卡。

struct ContentView: View {
    var page: HomePage = .discover
    var selected: String? = nil
    var body: some View { HomeView(page: page, selected: selected) }
}

struct SectionHeader: View {
    let title: String
    var count: Int? = nil
    var note: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionTitle(title: title, count: count)
            if let n = note { Text(n).font(UP.tiny).foregroundStyle(.secondary) }
        }
    }
}

func stageText(_ s: Installer.Stage) -> String {
    switch s {
    case .downloading: return L10n.t("下载中", "Downloading")
    case .verifying: return L10n.t("核对中", "Checking")
    case .installing: return L10n.t("安装中", "Installing")
    case .waiting: return L10n.t("等退出", "Waiting")
    }
}

func ago(_ d: Date?) -> String? {
    guard let d else { return nil }
    let days = Int(Date().timeIntervalSince(d) / 86400)
    if days <= 0 { return L10n.t("今天发布", "released today") }
    if days < 60 { return L10n.t("\(days) 天前发布", "released \(days)d ago") }
    return L10n.t("\(Fmt.day(d)) 发布", "released \(Fmt.day(d))")
}

// MARK: - 结果卡（时刻 5）

struct ResultCard: View {
    @EnvironmentObject var model: Model
    let run: Model.RunSummary
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: run.failed == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 20)).foregroundStyle(run.failed == 0 ? UP.accent : UP.attention)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(UP.strong)
                ForEach(lines, id: \.self) { Text($0).font(UP.small).foregroundStyle(.secondary) }
            }
            Spacer()
            if run.waiting > 0 {
                Button(L10n.t("退出并更新 \(run.waiting) 个", "Quit & Update \(run.waiting)")) { model.ui(.quit_and_install); model.quitPendingAndInstall() }
            }
            Button(L10n.t("好", "OK")) { model.lastRun = nil; model.ui(.dismiss_result) }
        }
        .padding(16)
        .background(UP.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    var title: String {
        if run.installed > 0 { return L10n.t("已更新 \(run.installed) 个 App", "Updated \(run.installed) apps") }
        if run.waiting > 0 { return L10n.t("\(run.waiting) 个等你退出后更新", "\(run.waiting) waiting for you to quit") }
        return L10n.t("这次没有装上新版本", "Nothing was installed")
    }
    var lines: [String] {
        var l: [String] = []
        if run.installed > 0 { l.append(L10n.t("旧版本都留着，3 天内在下面「最近 3 天」里可以还原。", "Old versions are kept; restore from History within 3 days.")) }
        if run.waiting > 0 && run.installed > 0 { l.append(L10n.t("\(run.waiting) 个正在运行，退出后自动换上。", "\(run.waiting) are running and update when you quit them.")) }
        if run.failed > 0 { l.append(L10n.t("\(run.failed) 个没装上，原因和办法在下方。", "\(run.failed) not installed; see below.")) }
        if run.already > 0 { l.append(L10n.t("\(run.already) 个其实已是最新，之后不再列出。", "\(run.already) were already current.")) }
        return l
    }
}

/// 「先不更新」的三种：跳过这个版本 / 停在当前大版本 / 不再更新。
struct IgnoreItems: View {
    @EnvironmentObject var model: Model
    let u: Update
    var body: some View {
        let app = u.result.app
        let mine = Version.components(app.version).first ?? 0
        let theirs = Version.components(u.info.version).first ?? 0
        Button(L10n.t("跳过 \(u.info.version)，等下一版", "Skip \(u.info.version)")) { model.ignore(u, .version) }
        if theirs > mine {
            Button(L10n.t("停在 \(mine).x，只装 \(mine).x 的更新", "Stay on \(mine).x")) { model.ignore(u, .majorHold) }
        }
        Button(L10n.t("不再更新 \(app.title)", "Never Update \(app.title)")) { model.ignore(u, .app) }
    }
}

struct UpdateMenu: View {
    @EnvironmentObject var model: Model
    let u: Update
    var body: some View {
        if let notes = u.info.releaseNotesURL {
            Button(L10n.t("更新说明", "Release Notes")) { model.ui(.open_release_notes); NSWorkspace.shared.open(notes) }
            Divider()
        }
        IgnoreItems(u: u)
        ProxyMenuItem(bundleID: u.result.app.bundleID, offerSetup: model.failKind(u) == .retry)
        Divider()
        Button(L10n.t("在访达中显示", "Show in Finder")) { model.reveal(u.result.app.path) }
    }
}

extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}
