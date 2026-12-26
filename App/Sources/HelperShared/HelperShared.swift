import Foundation

// 免密更新小助手（12-05 作者「更新产品的时候会提示输入密码……做成用户确认一次就可以」）。
// 小助手是一个按需启动的系统守护进程（SMAppService.daemon），用户在系统设置里确认一次，
// 之后替换、还原、卸载「用管理员身份装的 App」都不再问密码。
// 它只认常新本身（代码签名核对），只做四件事：挪动 .app、把 .app 交还给当前用户、更新修改时间、
// 停用或恢复一个第三方开机启动项（12-24 加，启动页一次关掉用）。

public enum HelperIDs {
    public static let machService = "dev.local.freshen.helper"
    public static let plistName = "dev.local.freshen.helper.plist"
    public static let appIdentifier = "dev.local.freshen"
    public static let teamID = "295NB7L9NZ"
    public static let version = "2"
    /// 小助手只接受这个签名的连接：常新本体、同一个开发者账号、Apple 签发的证书链。
    public static let clientRequirement = "anchor apple generic and identifier \"\(appIdentifier)\" and certificate leaf[subject.OU] = \"\(teamID)\""
}

/// 小助手的 XPC 接口。ops 每项是 ["move", 从, 到] / ["chown", 路径] / ["touch", 路径] / ["startup-off" 或 "startup-on", 标签]。
@objc public protocol FreshenHelperProtocol {
    func run(_ ops: [[String]], reply: @escaping (Bool, String?) -> Void)
    func version(reply: @escaping (String) -> Void)
}

/// 要提权才能做的一步。
public enum PrivOp: Sendable, Equatable {
    case move(String, String)
    case chown(String)
    case touch(String)
    /// 系统级启动项开（true）关（false），只影响以后开机
    case startup(String, Bool)
    /// 系统插件（规则见 PluginOps，小助手不接）：收进盒子、放回原处、清掉过期的盒子、停下一个后台程序
    case stow(String, String), unstow(String, String), purge(String), stopJob(String)

    /// 能拼进 launchctl 命令的标签：非空、只有字母数字点横线下划线、不是苹果的
    public static func safeLabel(_ l: String) -> Bool {
        !l.isEmpty && l.count <= 200 && l.first != "-" && !l.lowercased().hasPrefix("com.apple.")
            && l.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
    }

    public var wire: [String] {
        switch self {
        case .move(let a, let b): return ["move", a, b]
        case .chown(let p): return ["chown", p]
        case .touch(let p): return ["touch", p]
        case .startup(let l, let on): return [on ? "startup-on" : "startup-off", l]
        case .stow(let p, let b): return ["stow", p, b]
        case .unstow(let b, let p): return ["unstow", b, p]
        case .purge(let b): return ["purge", b]
        case .stopJob(let l): return ["stop-job", l]
        }
    }

    public init?(wire w: [String]) {
        switch (w.first, w.count) {
        case ("move", 3): self = .move(w[1], w[2])
        case ("chown", 2): self = .chown(w[1])
        case ("touch", 2): self = .touch(w[1])
        case ("startup-on", 2): self = .startup(w[1], true)
        case ("startup-off", 2): self = .startup(w[1], false)
        case ("stow", 3): self = .stow(w[1], w[2])
        case ("unstow", 3): self = .unstow(w[1], w[2])
        case ("purge", 2): self = .purge(w[1])
        case ("stop-job", 2): self = .stopJob(w[1])
        default: return nil
        }
    }

    /// 没有小助手时退回「输一次密码」的老办法：拼成一条 shell 命令。
    public func shell(user: String) -> String {
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        switch self {
        case .move(let a, let b): return "/bin/mv \(q(a)) \(q(b))"
        case .chown(let p): return "/usr/sbin/chown -R \(q(user)) \(q(p))"
        case .touch(let p): return "/usr/bin/touch \(q(p))"
        case .startup(let l, let on): return "/bin/launchctl \(on ? "enable" : "disable") \(q("system/" + l))"
        // 盒子里按原来的位置摆，放回时照着搬；-n 不盖掉已经有的
        case .stow(let p, let b): return "/bin/mkdir -p \(q(b + (p as NSString).deletingLastPathComponent)) && /bin/mv -n \(q(p)) \(q(b + p))"
        case .unstow(let b, let p): return "/bin/mkdir -p \(q((p as NSString).deletingLastPathComponent)) && /bin/mv -n \(q(b + p)) \(q(p))"
        case .purge(let b): return "/bin/rm -rf \(q(b))"
        case .stopJob(let l): return "{ /bin/launchctl bootout \(q("system/" + l)) 2>/dev/null || true; }"
        }
    }
}

/// 小助手收到请求后逐条核对的规则（单独拿出来，方便测试）。
public struct HelperPolicy {
    public let home: String
    public let uid: uid_t
    /// 测试时换成临时目录
    public var applicationsRoots: [String]
    public var ownerOf: (String) -> uid_t?
    /// 系统自带的服务标签。有些不以 com.apple. 开头（远程登录 com.openssh.sshd），光看名字拦不住
    public var builtIn: () -> Set<String> = HelperPolicy.builtInLabels
    public static func builtInLabels() -> Set<String> {
        let dir = "/System/Library/LaunchDaemons"
        return Set(((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).compactMap { NSDictionary(contentsOfFile: dir + "/" + $0)?["Label"] as? String })
    }

    public init(home: String, uid: uid_t, applicationsRoots: [String] = ["/Applications"],
                ownerOf: @escaping (String) -> uid_t? = HelperPolicy.owner) {
        self.home = home; self.uid = uid; self.applicationsRoots = applicationsRoots; self.ownerOf = ownerOf
    }

    public static func owner(_ path: String) -> uid_t? {
        var st = stat()
        return lstat(path, &st) == 0 ? st.st_uid : nil
    }

    public static func isSymlink(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    /// 绝对路径、不含 . 和 ..、最后一段是 .app
    func cleanApp(_ p: String) -> Bool {
        guard p.hasPrefix("/"), p.hasSuffix(".app") else { return false }
        let parts = p.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        return !parts.contains { $0 == "." || $0 == ".." || $0.isEmpty }
    }

    /// 放 .app 的地方：「应用程序」（含子文件夹），或者这个用户自己的文件夹。
    func allowedParent(_ dir: String) -> Bool {
        if applicationsRoots.contains(where: { dir == $0 || dir.hasPrefix($0 + "/") }) { return true }
        if dir == home || dir.hasPrefix(home + "/") { return ownerOf(dir) == uid }
        // 下载、解包用的临时目录在 /private/var/folders 下，归这个用户
        if dir.hasPrefix("/private/var/folders/") || dir.hasPrefix("/var/folders/") { return ownerOf(dir) == uid }
        return false
    }

    public func check(_ op: PrivOp, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String? {
        func parent(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
        switch op {
        case .move(let a, let b):
            guard cleanApp(a), cleanApp(b) else { return "只能挪 .app：\(a) → \(b)" }
            guard !HelperPolicy.isSymlink(a) else { return "不挪符号链接：\(a)" }
            guard allowedParent(parent(a)), allowedParent(parent(b)) else { return "位置不在允许范围：\(a) → \(b)" }
            guard !exists(b) else { return "目标已存在：\(b)" }
            // 两头至少有一头在用户自己的地方：不能在「应用程序」里随意搬来搬去
            let inApps = { (p: String) in self.applicationsRoots.contains { parent(p) == $0 || parent(p).hasPrefix($0 + "/") } }
            guard !(inApps(a) && inApps(b)) else { return "不在「应用程序」内部搬动：\(a) → \(b)" }
            return nil
        case .chown(let p), .touch(let p):
            guard cleanApp(p), !HelperPolicy.isSymlink(p), allowedParent(parent(p)) else { return "位置不在允许范围：\(p)" }
            return nil
        case .startup(let l, _):
            return PrivOp.safeLabel(l) && l != HelperIDs.machService && !builtIn().contains(l) ? nil : "不碰这个启动项：\(l)"
        case .stow, .unstow, .purge, .stopJob: return "系统插件要用户输密码，小助手不做"
        }
    }
}
