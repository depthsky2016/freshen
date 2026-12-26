import Foundation

/// 拿掉和放回系统插件的规则。只走「输一次密码」，免密小助手一律不接：
/// 小助手常驻、权限大，范围不为这件偶尔才做的事放宽。
public enum PluginOps {
    public static let box = "/Library/Application Support/dev.local.freshen.removed"
    static let system = ["Audio/Plug-Ins/HAL", "CoreMediaIO/Plug-Ins/DAL", "PrivilegedHelperTools", "Extensions", "QuickLook", "Spotlight", "PreferencePanes", "Internet Plug-Ins", "ScriptingAdditions", "Screen Savers", "LaunchDaemons", "LaunchAgents"]
    static let user = ["QuickLook", "Spotlight", "PreferencePanes", "Internet Plug-Ins", "Screen Savers"]
    /// 只动这几个文件夹里的东西
    public static func folders(home: String) -> [String] { system.map { "/Library/" + $0 } + user.map { home + "/Library/" + $0 } }

    static func inBox(_ p: String) -> Bool {
        p.hasPrefix(box + "/") && UUID(uuidString: String(p.dropFirst(box.count + 1))) != nil
    }
    static func file(_ p: String, _ home: String) -> Bool {
        let n = (p as NSString).lastPathComponent
        return folders(home: home).contains((p as NSString).deletingLastPathComponent) && !n.isEmpty && n != "." && n != ".."
            && !n.lowercased().hasPrefix("com.apple.") && !n.hasPrefix(HelperIDs.machService) && !p.contains("\n") && !p.contains("\0")
    }
    /// 返回 nil 才能做
    public static func check(_ op: PrivOp, home: String) -> String? {
        switch op {
        case .stow(let p, let b), .unstow(let b, let p): return file(p, home) && inBox(b) ? nil : "不碰：\(p)"
        case .purge(let b): return inBox(b) ? nil : "不清：\(b)"
        case .stopJob(let l): return PrivOp.safeLabel(l) && l != HelperIDs.machService && !HelperPolicy.builtInLabels().contains(l) ? nil : "不停：\(l)"
        default: return nil
        }
    }
}
