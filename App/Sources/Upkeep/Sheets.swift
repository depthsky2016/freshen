import SwiftUI
import AppKit
import UpkeepCore

/// 设置窗口的「更新规则」「AI 访问」两页，以及忽略、全部 App 两张表单。

/// 设置窗口里一页的外框：可滚动、左右留白和主窗口一致。
struct Pane<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) { content }.padding(24).frame(maxWidth: .infinity, alignment: .leading) }
    }
}

struct SheetFrame<C: View>: View {
    @Environment(\.dismiss) var dismiss
    let title: String
    var width: CGFloat = 560
    var embedded = false
    @ViewBuilder var content: C
    var body: some View {
        if embedded {
            PageFrame(title: title) { VStack(alignment: .leading, spacing: 18) { content } }
        } else {
            sheet
        }
    }
    var sheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(UP.title)
                Spacer()
                Button(L10n.t("完成", "Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
            Divider().overlay(UP.hairline)
            ScrollView { VStack(alignment: .leading, spacing: 18) { content }.padding(24) }
        }
        .frame(width: width, height: 640)
        .background(UP.window)
    }
}

extension Model {
    /// Settings 不是 ObservableObject；改完让界面刷新。
    func binding(_ kp: ReferenceWritableKeyPath<UpkeepCore.Settings, Bool>) -> Binding<Bool> {
        Binding(get: { self.settings[keyPath: kp] }, set: { self.settings[keyPath: kp] = $0; self.objectWillChange.send() })
    }
}

// MARK: - 设置

/// 设置窗口「更新规则」页
struct RulesPane: View {
    @EnvironmentObject var model: Model
    @State private var showIgnored = false
    @State private var askClear = false

    var body: some View {
        Pane {
            FormGroup(note: L10n.t("关掉后，所有更新都等你点安装。", "When off, every update waits for you.")) {
                SettingRow(label: L10n.t("自动安装修复版和小版本", "Install minor and patch updates automatically"),
                           detail: L10n.t("版本号第一位不变的更新。常新开着时每 6 小时检查一次。", "Updates where the first version number stays the same. Checks every 6 hours while open."),
                           first: true) {
                    Toggle("", isOn: model.binding(\.autoInstallSafe)).toggleStyle(.switch).labelsHidden()
                }
            }
            FormGroup(title: L10n.t("需要你确认的", "Always asks you")) {
                KV(k: L10n.t("大版本", "Major versions"), v: L10n.t("版本号第一位变了，可能要新的许可证", "First number changes; may need a new license"), first: true)
                KV(k: L10n.t("新发布", "New releases"), v: L10n.t("发布不满 3 天的先不装，满 3 天按上面的规则", "Held until 3 days after release"))
                KV(k: L10n.t("正在运行的 App", "Running apps"), v: L10n.t("备好新版本，你退出它之后再换", "Staged; replaced after you quit it"))
            }
            FormGroup(title: L10n.t("每次安装前核对", "Checked before every install"),
                      note: L10n.t("任何一项不通过就不安装，记录里写明原因。", "If any check fails, nothing is installed and the reason is recorded.")) {
                KV(k: L10n.t("开发者签名", "Developer signature"), v: L10n.t("和旧版本是同一个开发者", "Same developer as the old version"), first: true)
                KV(k: L10n.t("Apple 公证", "Apple notarization"), v: L10n.t("通过", "Passed"))
                KV(k: L10n.t("更新包签名", "Package signature"), v: L10n.t("来源提供时核对 EdDSA 或 SHA-512", "EdDSA or SHA-512 when the source provides one"))
                KV(k: L10n.t("版本", "Version"), v: L10n.t("比本机的新", "Newer than installed"))
            }
            FormGroup(title: L10n.t("还原", "Restore"),
                      note: L10n.t("应用数据备份包括偏好设置和 Application Support 里的文件夹；超过 2 GB 的文件夹和沙盒容器不备份。", "Data backup covers preferences and Application Support folders; folders over 2 GB and sandbox containers are skipped.")) {
                KV(k: L10n.t("旧版本和应用数据", "Old version and data"), v: L10n.t("保留 3 天，大版本 14 天", "Kept 3 days, major versions 14 days"), first: true)
                KV(k: L10n.t("总量上限", "Limit"), v: L10n.t("5 GB，磁盘快满时更少；超过时先删最旧的", "5 GB, less when the disk is nearly full; oldest removed first"))
                SettingRow(label: L10n.t("现在占用 \(Fmt.bytes(model.backupBytes))", "Using \(Fmt.bytes(model.backupBytes)) now")) {
                    Button(L10n.t("现在清掉…", "Clear Now…")) { askClear = true }.disabled(model.backupBytes < 1_000_000)
                }
                .confirmationDialog(L10n.t("清掉全部旧版本和数据备份？", "Clear all old versions and data backups?"), isPresented: $askClear) {
                    Button(L10n.t("清掉，腾出 \(Fmt.bytes(model.backupBytes))", "Clear and Free \(Fmt.bytes(model.backupBytes))"), role: .destructive) { model.clearBackups() }
                } message: {
                    Text(L10n.t("清掉之后，之前装的更新就不能还原了。不清的话，它们到期会自己删掉。", "After clearing, past updates can no longer be restored. If you leave them, they’re removed on their own when they expire."))
                }
            }
            FormGroup(title: L10n.t("忽略", "Ignored"),
                      note: L10n.t("被忽略的更新不会列出，也不会被自动安装或被 AI 安装。", "Ignored updates are not listed, installed automatically, or installed by AI.")) {
                SettingRow(label: model.ignoreRules.isEmpty ? L10n.t("没有忽略的 App", "Nothing ignored") : L10n.t("忽略了 \(model.ignoreRules.count) 个", "\(model.ignoreRules.count) ignored"), first: true) {
                    Button(L10n.t("管理…", "Manage…")) { showIgnored = true; model.ui(.open_ignored) }
                }
            }
        }
        .sheet(isPresented: $showIgnored) { IgnoreListView().environmentObject(model) }
    }
}

struct IgnoreListView: View {
    @EnvironmentObject var model: Model
    var embedded = false

    var body: some View {
        SheetFrame(title: L10n.t("已忽略", "Ignored"), width: 600, embedded: embedded) {
            if model.ignoreRules.isEmpty {
                Text(L10n.t("没有忽略的更新。在更新上点「暂不更新」，可以跳过这个版本、停在当前大版本或不再更新这个 App。", "Nothing ignored. Use \"Not Now\" on an update to skip a version, stay on the current major version, or never update an app."))
                    .font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(IgnoreRule.Kind.allCases, id: \.self) { kind in
                let list = model.ignoreRules.filter { $0.kind == kind }
                if !list.isEmpty {
                    FormGroup(title: title(kind), note: note(kind)) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, r in row(r, first: i == 0) }
                    }
                }
            }
        }
    }

    func title(_ k: IgnoreRule.Kind) -> String {
        switch k {
        case .version: return L10n.t("跳过的版本", "Skipped versions")
        case .majorHold: return L10n.t("停在当前大版本", "Staying on a major version")
        case .app: return L10n.t("不更新", "Never update")
        }
    }
    func note(_ k: IgnoreRule.Kind) -> String {
        switch k {
        case .version: return L10n.t("出了更新的版本会重新列出来。", "Newer versions will show again.")
        case .majorHold: return L10n.t("大版本更新不再列出；同一大版本里的修复版照常列出（更新来源提供旧版本线时）。", "Major updates are hidden; fixes within the same major version still show when the source lists them.")
        case .app: return L10n.t("这些 App 的任何更新都不列出，也不会被自动安装或被 AI 安装。", "No updates are listed, installed automatically, or installed by AI.")
        }
    }

    func row(_ r: IgnoreRule, first: Bool) -> some View {
        let res = model.result(for: r.bundleID)
        var facts: [String] = []
        if let v = res?.app.version { facts.append(L10n.t("本机 \(v)", "Installed \(v)")) }
        if let l = model.latestIgnored(r.bundleID) { facts.append(L10n.t("最新 \(l)", "Latest \(l)")) }
        facts.append(L10n.t("\(Fmt.day(r.date)) · \(r.by)", "\(Fmt.day(r.date)) · \(r.by)"))
        return VStack(spacing: 0) {
            if !first { RowDivider(inset: 44) }
            HStack(spacing: 10) {
                if let p = res?.app.path { AppIcon(path: p, size: 22) } else { Image(systemName: "app.dashed").frame(width: 22, height: 22).foregroundStyle(.secondary) }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(res?.app.title ?? r.appName).font(UP.body)
                        if r.kind != .app { Text(r.summary).font(UP.small).foregroundStyle(.secondary) }
                    }
                    Text(facts.joined(separator: " · ")).font(UP.tiny).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Button(L10n.t("恢复", "Restore")) { model.unignore(r) }
            }
            .padding(.horizontal, 12).frame(height: 46)
        }
    }
}

// MARK: - AI 访问

/// 设置窗口「AI 访问」页
struct AIAccessPane: View {
    @EnvironmentObject var model: Model
    @State private var copied: String?

    var s: UpkeepCore.Settings { model.settings }

    var body: some View {
        Pane {
            FormGroup(note: L10n.t("AI 通过 upk 命令或 MCP 读取更新、按下面的权限操作。每次操作都写进记录，标明是哪个 AI。", "AIs use the upk command or MCP. Every action is recorded with the AI's name.")) {
                SettingRow(label: L10n.t("允许 AI 访问", "Allow AI access"),
                           detail: L10n.t("关掉后 AI 只能查看，不能安装、还原或跳过。", "When off, AIs can only read."), first: true) {
                    Toggle("", isOn: model.binding(\.aiEnabled)).toggleStyle(.switch).labelsHidden()
                }
            }
            clients
            FormGroup(title: L10n.t("AI 可直接执行", "AI can do without asking")) {
                SettingRow(label: L10n.t("查看更新和记录", "Read updates and history"), first: true) {
                    Text(L10n.t("始终允许", "Always")).font(UP.small).foregroundStyle(.secondary)
                }
                SettingRow(label: L10n.t("安装修复版和小版本", "Install minor and patch updates")) {
                    Toggle("", isOn: model.binding(\.aiInstallSafe)).toggleStyle(.switch).labelsHidden()
                }
                SettingRow(label: L10n.t("还原到上一版本", "Roll back to the previous version")) {
                    Toggle("", isOn: model.binding(\.aiRollback)).toggleStyle(.switch).labelsHidden()
                }
                SettingRow(label: L10n.t("跳过某个版本", "Skip a version")) {
                    Toggle("", isOn: model.binding(\.aiSkip)).toggleStyle(.switch).labelsHidden()
                }
            }
            .disabled(!s.aiEnabled)
            FormGroup(title: L10n.t("需要确认", "Needs confirmation"),
                      note: L10n.t("「每次询问」：AI 必须先问你，拿到你的同意后带上确认再装；记录里写「用户已确认」。", "\"Ask every time\": the AI must ask you first and pass your confirmation; the record says so.")) {
                SettingRow(label: L10n.t("大版本、付费升级", "Major and paid upgrades"), first: true) {
                    Picker("", selection: Binding(get: { s.aiMajor }, set: { s.aiMajor = $0; model.objectWillChange.send() })) {
                        Text(L10n.t("每次询问", "Ask every time")).tag(UpkeepCore.Settings.MajorPolicy.ask)
                        Text(L10n.t("不允许", "Not allowed")).tag(UpkeepCore.Settings.MajorPolicy.deny)
                    }
                    .labelsHidden().fixedSize()
                }
                SettingRow(label: L10n.t("开发者签名变更", "Developer signature changed")) {
                    Text(L10n.t("始终拒绝", "Always refused")).font(UP.small).foregroundStyle(.secondary)
                }
            }
            .disabled(!s.aiEnabled)
            FormGroup(title: L10n.t("接入", "Connect"),
                      note: L10n.t("说明是一段给 AI 读的文字：有哪些命令、上面的权限、出错时怎么办。", "The guide is text for your AI: commands, the permissions above, what to do on errors.")) {
                SettingRow(label: L10n.t("给 AI 的说明", "Guide for your AI"), detail: L10n.t("贴进对话或项目说明里", "Paste into a chat or project instructions"), first: true) {
                    Button(copied == "guide" ? L10n.t("已拷贝", "Copied") : L10n.t("拷贝说明", "Copy Guide")) { copy(AIGuide.text, "guide") }
                }
                SettingRow(label: "MCP", detail: AIGuide.mcpCommand) {
                    Button(copied == "mcp" ? L10n.t("已拷贝", "Copied") : L10n.t("拷贝命令", "Copy Command")) { copy(AIGuide.mcpCommand, "mcp") }
                }
                SettingRow(label: L10n.t("命令行", "Command line"), detail: AIGuide.upkPath + " status") {
                    Button(copied == "cli" ? L10n.t("已拷贝", "Copied") : L10n.t("拷贝路径", "Copy Path")) { copy(AIGuide.upkPath, "cli") }
                }
            }
        }
    }

    @ViewBuilder var clients: some View {
        let list = s.clients
        FormGroup(title: L10n.t("已连接", "Connected"),
                  note: list.isEmpty ? L10n.t("还没有 AI 连过。接入方法在下面。", "No AI has connected yet. See below.") : nil) {
            if list.isEmpty {
                SettingRow(label: L10n.t("无", "None"), first: true) { EmptyView() }
            }
            ForEach(Array(list.enumerated()), id: \.element.name) { i, c in
                SettingRow(label: c.name,
                           detail: L10n.t("最近 \(Fmt.dateTime(c.lastSeen))", "Last \(Fmt.dateTime(c.lastSeen))") + (c.lastAction.isEmpty ? "" : " · \(c.lastAction)"),
                           first: i == 0) {
                    if c.blocked {
                        HStack(spacing: 8) {
                            Text(L10n.t("已断开", "Disconnected")).font(UP.small).foregroundStyle(.secondary)
                            Button(L10n.t("恢复", "Reconnect")) { s.setBlocked(c.name, false); model.objectWillChange.send() }
                        }
                    } else {
                        Button(L10n.t("断开", "Disconnect")) { s.setBlocked(c.name, true); model.objectWillChange.send() }
                    }
                }
            }
        }
    }

    func copy(_ text: String, _ tag: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = tag
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if copied == tag { copied = nil } }
    }
}

// MARK: - 全部 App

struct AllAppsView: View {
    @EnvironmentObject var model: Model
    var embedded = false
    @State private var query = ""

    func status(_ s: AppStatus) -> (String, Int) {
        switch s {
        case .updateAvailable(let i): return (L10n.t("有更新 \(i.version)", "Update available: \(i.version)"), 0)
        case .managedByAppStore(let i?): return (L10n.t("App Store 有更新 \(i.version)", "App Store update \(i.version)"), 1)
        case .failed(let m): return (L10n.t("检查失败：\(m)", "Check failed: \(m)"), 2)
        case .manual(let i): return (L10n.t("官网有新版本 \(i.version)", "New on the site: \(i.version)"), 1)
        case .unknown, .external: return (SourceText.label(s), 3)
        case .upToDate(let src): return (L10n.t("已是最新 · \(src.label)", "Up to date · \(src.label)"), 4)
        case .managedByAppStore(nil): return (L10n.t("已是最新 · App Store", "Up to date · App Store"), 4)
        case .managedBySetapp: return ("Setapp", 5)
        case .system: return (L10n.t("系统自带", "Built in"), 6)
        case .ignored(let i): return (L10n.t("已忽略 · 最新 \(i.version)", "Ignored · latest \(i.version)"), 4)
        }
    }

    var rows: [CheckResult] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return model.results
            .filter { q.isEmpty || $0.app.matches(q) || $0.app.bundleID.lowercased().contains(q) }
            .sorted { (status($0.status).1, $0.app.title.lowercased()) < (status($1.status).1, $1.app.title.lowercased()) }
    }

    var body: some View {
        SheetFrame(title: L10n.t("全部 App", "All Apps"), width: 640, embedded: embedded) {
            TextField(L10n.t("搜索名称或 Bundle ID", "Search name or bundle ID"), text: $query).textFieldStyle(.roundedBorder)
            Panel {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                    if i > 0 { RowDivider(inset: 44) }
                    HStack(spacing: 10) {
                        AppIcon(path: r.app.path, size: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.displayName(r.app)).font(UP.body).lineLimit(1)
                            Text(r.app.version).font(UP.tiny).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Text(status(r.status).0).font(UP.small).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: 260, alignment: .trailing).help(status(r.status).0)
                    }
                    .padding(.horizontal, 12).frame(height: 40)
                    .contextMenu {
                        Button(L10n.t("在访达中显示", "Show in Finder")) { model.reveal(r.app.path) }
                        Button(L10n.t("不再更新这个 App", "Never Update This App")) { model.ignoreApp(r) }
                        ProxyMenuItem(bundleID: r.app.bundleID)
                    }
                }
            }
        }
    }
}
