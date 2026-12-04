import Foundation

/// 给 AI 助手读的说明（upk guide、MCP instructions、App 里「拷贝说明」共用）。
public enum AIGuide {
    public static var text: String { """
    # 常新（Freshen）：给 AI 助手的说明

    这台 Mac 装了常新（Freshen，Mac App 更新工具）。用下面的命令查看和安装 App 更新，不要自己去网上下载安装包。

    命令（路径：\(upkPath)）：
    - `upk status --json`：有更新的 App。每条带 verdict：safe（修复版、小版本）、major（大版本）、new_release（发布不满 3 天）。
    - `upk update --safe --json`：安装全部 safe 的更新。
    - `upk update <App 名> --json`：安装指定 App。
    - `upk rollback <App 名> --json`：还原到上一版本（连同更新前的数据）。
    - `upk log --json`：查看记录，含发起方、下载地址、签名与公证结果。

    规则：
    - verdict 为 major 的更新，先把 reason 原样告诉用户，用户同意后再加 `--confirmed` 安装。
    - 正在运行的 App 不会被安装，结果里会写明；请用户退出后再装，或在常新里点更新。
    - `ignored_by_user` 里是用户忽略的更新（跳过某个版本、停在当前大版本、不更新）。不要安装，也不要劝用户安装；用户问起时说明是他自己设的，可以在 常新的「忽略」里恢复。
    - 你的每次操作都会以你的名字写进 常新的记录，用户可以在常新里看到并还原。
    - 用户可以在 常新的「AI 访问」里关掉你的权限；被拒绝时，把返回的原因告诉用户。

    也可以用 MCP 接入：`\(mcpCommand)`
    """ }

    /// App 包的位置：App 里取自身，命令行 upk 在 Contents/Resources 里，往上两级就是 .app
    static var appURL: URL {
        let main = Bundle.main.bundleURL
        if main.pathExtension == "app" { return main }
        let exe = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
        let app = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return app.pathExtension == "app" ? app : URL(fileURLWithPath: "/Applications/Freshen.app")
    }
    public static var version: String {
        let info = NSDictionary(contentsOf: appURL.appendingPathComponent("Contents/Info.plist"))
        return info?["CFBundleShortVersionString"] as? String ?? "dev"
    }
    public static var upkPath: String { appURL.appendingPathComponent("Contents/Resources/upk").path }
    public static var mcpCommand: String { "claude mcp add freshen -- \(upkPath) mcp" }
}
