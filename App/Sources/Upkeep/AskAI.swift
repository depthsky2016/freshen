import SwiftUI
import AppKit
import UpkeepCore

// 更新不了时一键交给 AI（12-05 作者「如果遇到更新不了或者解决不了的情况，能不能一键交给 AI 来解决」）。
// 常新把这个 App 的情况和报错写成一段话，连同常新命令行 upk 的用法交出去：
// 能跑命令的（Claude Code）直接在终端里接手，用 upk probe 查卡在哪、upk update 重装；
// 只能聊天的（Claude、ChatGPT）把这段话贴过去，按它说的手动做。
// 选过一次就记住，下次按钮直接用它。

enum AIHelper: String, CaseIterable, Identifiable {
    case claudeCode, claudeApp, chatGPTApp, claudeWeb, chatGPTWeb
    var id: String { rawValue }

    var title: String {
        switch self {
        case .claudeCode: return L10n.t("Claude Code（在终端里直接处理）", "Claude Code (fixes it in Terminal)")
        case .claudeApp: return "Claude"
        case .chatGPTApp: return "ChatGPT"
        case .claudeWeb: return L10n.t("Claude 网页版", "Claude on the web")
        case .chatGPTWeb: return L10n.t("ChatGPT 网页版", "ChatGPT on the web")
        }
    }

    var bundleID: String? {
        switch self {
        case .claudeApp: return "com.anthropic.claudefordesktop"
        case .chatGPTApp: return "com.openai.chat"
        default: return nil
        }
    }

    var available: Bool {
        switch self {
        case .claudeCode: return AIHelper.claudeCLI != nil
        case .claudeApp, .chatGPTApp: return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID!) != nil
        case .claudeWeb, .chatGPTWeb: return true
        }
    }

    /// 网页版只在没装 App 时列出来
    static var choices: [AIHelper] {
        var out = allCases.filter { $0.available }
        if AIHelper.claudeApp.available { out.removeAll { $0 == .claudeWeb } }
        if AIHelper.chatGPTApp.available { out.removeAll { $0 == .chatGPTWeb } }
        return out
    }

    static var preferred: AIHelper {
        if let raw = UserDefaults.standard.string(forKey: "upkeep.aiHelper"), let h = AIHelper(rawValue: raw), h.available { return h }
        return choices.first ?? .claudeWeb
    }

    /// claude 命令行常见的几个位置（App 从访达打开时拿不到用户 shell 的 PATH）
    static var claudeCLI: String? {
        let home = NSHomeDirectory()
        return [home + "/.local/bin/claude", home + "/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// 交给 AI 的那段话
struct AIHelpRequest {
    let result: CheckResult
    var info: UpdateInfo? = nil
    var error: String? = nil

    var app: InstalledApp { result.app }

    var prompt: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let chip = L10n.t("Apple 芯片", "Apple silicon")
        #else
        let chip = "Intel"
        #endif
        let upk = AIGuide.upkPath
        let name = app.title
        var facts = [
            "App：\(name)（\(app.bundleID)）",
            L10n.t("位置：\(app.path)", "Location: \(app.path)"),
            L10n.t("本机版本：\(app.version)（build \(app.build)）", "Installed: \(app.version) (build \(app.build))"),
        ]
        if let i = info {
            facts.append(L10n.t("新版本：\(i.version)，来源 \(i.source.label)", "Available: \(i.version), from \(i.source.label)"))
            if let d = i.downloadURL { facts.append(L10n.t("下载地址：\(d.absoluteString)", "Download: \(d.absoluteString)")) }
            if let h = i.fallbackPage { facts.append(L10n.t("开发者页面：\(h.absoluteString)", "Developer page: \(h.absoluteString)")) }
        }
        if let e = error, !e.isEmpty { facts.append(L10n.t("常新报的错：\(e)", "Freshen’s error: \(e)")) }
        facts.append("macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)，\(chip)")

        let ask: String
        if info != nil {
            ask = L10n.t("我在用 Mac 上的常新（Freshen）更新 App，下面这个没更新成功，请帮我解决。",
                         "I use Freshen to update apps on my Mac. This one failed to update; please help me fix it.")
        } else {
            ask = L10n.t("我在用 Mac 上的常新（Freshen）管理 App 更新，下面这个常新查不到更新，请帮我弄清楚它现在该怎么更新、最新版是多少。",
                         "I use Freshen to keep apps updated on my Mac. Freshen can’t find updates for this one; please find out how it updates now and what the latest version is.")
        }
        let tools = L10n.t("""
        如果你能在终端运行命令，可以用常新的命令行：
        - "\(upk)" probe "\(name)" --json：试装一遍（下载、核对、解包、验签，不替换），看卡在哪一步
        - "\(upk)" update "\(name)" --confirmed --json：让常新再装一次（旧版本会保留 3 天，可以还原）
        - "\(upk)" status --json：所有 App 的更新状态
        - "\(upk)" guide：常新写给 AI 的完整说明
        """, """
        If you can run commands in Terminal, use Freshen’s command line:
        - "\(upk)" probe "\(name)" --json: a dry run (download, verify, unpack, check signature, no replacing) to see where it fails
        - "\(upk)" update "\(name)" --confirmed --json: let Freshen install it again (the old version is kept 3 days)
        - "\(upk)" status --json: update status of all apps
        - "\(upk)" guide: Freshen’s full notes for AI assistants
        """)
        let rules = L10n.t("请先找出原因，再告诉我怎么做。删除文件、替换 App 或要输入管理员密码之前先问我；不要动我的文稿和 App 的数据。如果最后只能手动装，告诉我去哪里下载官方安装包、怎么装。",
                           "Find the cause first, then tell me what to do. Ask me before deleting files, replacing the app or entering an admin password; don’t touch my documents or the app’s data. If it can only be installed by hand, tell me where to get the official installer and how.")
        return ([ask, ""] + facts + ["", tools, "", rules]).joined(separator: "\n")
    }

    @MainActor
    func send(to h: AIHelper, model: Model) {
        UserDefaults.standard.set(h.rawValue, forKey: "upkeep.aiHelper")
        model.ui(.ask_ai)
        let text = prompt
        switch h {
        case .claudeCode:
            guard let cli = AIHelper.claudeCLI, openInTerminal(cli: cli, prompt: text) else { fallbackCopy(text, model: model); return }
            model.notice = L10n.t("已在终端里交给 Claude Code，它要动文件时会先问你。", "Handed to Claude Code in Terminal; it asks before changing files.")
        case .claudeApp, .chatGPTApp:
            copy(text)
            if let id = h.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
            model.notice = L10n.t("说明已拷贝，在 \(h.title) 里按 ⌘V 粘贴发送。", "Copied. Paste it into \(h.title) with ⌘V.")
        case .claudeWeb, .chatGPTWeb:
            copy(text)
            let base = h == .claudeWeb ? "https://claude.ai/new" : "https://chatgpt.com/"
            var c = URLComponents(string: base)!
            c.queryItems = [.init(name: "q", value: String(text.prefix(6000)))]
            if let u = c.url { NSWorkspace.shared.open(u) }
            model.notice = L10n.t("已在浏览器打开，说明也拷贝好了，没带进去就按 ⌘V。", "Opened in your browser; the text is also on the clipboard.")
        }
    }

    func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    @MainActor
    func fallbackCopy(_ s: String, model: Model) {
        copy(s)
        model.notice = L10n.t("没能打开终端，说明已拷贝，可以贴给任何 AI。", "Couldn’t open Terminal; the text is copied for any AI.")
    }

    /// 写一个 .command 脚本让终端打开：进主目录，把这段话交给 claude
    func openInTerminal(cli: String, prompt: String) -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("freshen-ai", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let promptFile = dir.appendingPathComponent("ask-\(stamp).txt")
        let script = dir.appendingPathComponent("ask-\(stamp).command")
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let body = """
        #!/bin/zsh -l
        cd ~
        exec \(q(cli)) "$(cat \(q(promptFile.path)))"
        """
        do {
            try prompt.write(to: promptFile, atomically: true, encoding: .utf8)
            try body.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch { return false }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return false }
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}

/// 「交给 AI」按钮：点一下用上次选的（没选过用排第一个能用的），旁边小箭头换一个或只拷贝
struct AskAIButton: View {
    @EnvironmentObject var model: Model
    let request: AIHelpRequest
    var title = L10n.t("交给 AI", "Ask AI")

    var body: some View {
        HStack(spacing: 2) {
            PillButton(title: title) { request.send(to: AIHelper.preferred, model: model) }
                .help(L10n.t("把这个 App 的情况和报错交给 \(AIHelper.preferred.title)", "Send this app’s details and error to \(AIHelper.preferred.title)"))
            Menu {
                ForEach(AIHelper.choices) { h in
                    Button(h.title + (h == AIHelper.preferred ? L10n.t("（默认）", " (default)") : "")) { request.send(to: h, model: model) }
                }
                Divider()
                Button(L10n.t("只拷贝说明", "Copy Description Only")) {
                    request.copy(request.prompt); model.ui(.ask_ai)
                    model.notice = L10n.t("说明已拷贝，可以贴给任何 AI。", "Copied; paste it into any AI.")
                }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 26).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(.secondary)
            .help(L10n.t("换一个 AI，或只拷贝说明", "Pick another AI, or just copy the text"))
        }
    }
}
