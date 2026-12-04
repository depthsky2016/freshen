import Foundation

/// 规则与 AI 访问设置。App 与 upk 共用 dev.local.freshen 偏好域。
public final class Settings: @unchecked Sendable {
    public static let shared = Settings(defaults: Bundle.main.bundleIdentifier == "dev.local.freshen"
                                        ? .standard : (UserDefaults(suiteName: "dev.local.freshen") ?? .standard))
    let d: UserDefaults
    public init(defaults: UserDefaults) {
        d = defaults
        d.register(defaults: ["autoInstallSafe": false, "aiEnabled": true, "aiInstallSafe": true,
                              "aiRollback": true, "aiSkip": true, "aiMajor": "ask"])
    }

    public enum MajorPolicy: String, CaseIterable, Sendable { case ask, deny }

    // 规则
    public var autoInstallSafe: Bool { get { d.bool(forKey: "autoInstallSafe") } set { d.set(newValue, forKey: "autoInstallSafe") } }
    public static var autoRuleText: String { L10n.t("规则：自动安装修复版和小版本", "Rule: auto-install minor and patch updates") }

    // AI 访问
    public var aiEnabled: Bool { get { d.bool(forKey: "aiEnabled") } set { d.set(newValue, forKey: "aiEnabled") } }
    public var aiInstallSafe: Bool { get { d.bool(forKey: "aiInstallSafe") } set { d.set(newValue, forKey: "aiInstallSafe") } }
    public var aiRollback: Bool { get { d.bool(forKey: "aiRollback") } set { d.set(newValue, forKey: "aiRollback") } }
    public var aiSkip: Bool { get { d.bool(forKey: "aiSkip") } set { d.set(newValue, forKey: "aiSkip") } }
    public var aiMajor: MajorPolicy {
        get { MajorPolicy(rawValue: d.string(forKey: "aiMajor") ?? "ask") ?? .ask }
        set { d.set(newValue.rawValue, forKey: "aiMajor") }
    }
    public static var aiSafeRuleText: String { L10n.t("AI 访问：安装修复版和小版本", "AI access: install minor and patch updates") }
    public static var aiMajorRuleText: String { L10n.t("AI 访问：大版本每次询问，用户已确认", "AI access: major updates ask first, user confirmed") }
    public static var aiRollbackRuleText: String { L10n.t("AI 访问：还原到上一版本", "AI access: roll back") }

    /// 连过的 AI 客户端：名字 → (最近一次时间, 最近一次操作)
    public struct Client: Sendable { public let name: String; public let lastSeen: Date; public let lastAction: String; public let blocked: Bool }

    public var clients: [Client] {
        let raw = d.dictionary(forKey: "aiClients") as? [String: [String: Any]] ?? [:]
        let blocked = Set(d.stringArray(forKey: "aiBlocked") ?? [])
        return raw.map { k, v in
            Client(name: k, lastSeen: v["lastSeen"] as? Date ?? .distantPast, lastAction: v["lastAction"] as? String ?? "", blocked: blocked.contains(k))
        }.sorted { $0.lastSeen > $1.lastSeen }
    }

    public func touchClient(_ name: String, action: String? = nil) {
        var raw = d.dictionary(forKey: "aiClients") as? [String: [String: Any]] ?? [:]
        var v = raw[name] ?? [:]
        v["lastSeen"] = Date()
        if let a = action { v["lastAction"] = a }
        raw[name] = v
        d.set(raw, forKey: "aiClients")
    }

    public func isBlocked(_ name: String) -> Bool { Set(d.stringArray(forKey: "aiBlocked") ?? []).contains(name) }
    public func setBlocked(_ name: String, _ on: Bool) {
        var s = Set(d.stringArray(forKey: "aiBlocked") ?? [])
        if on { s.insert(name) } else { s.remove(name) }
        d.set(Array(s), forKey: "aiBlocked")
    }
}
