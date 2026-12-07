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

    // 代理（issue #2）：有些 App 的下载地址走代理才快或才通，又不想开系统代理。
    // 填一个代理地址，选「全部 App」或「只有勾选的 App」走它；勾选在 App 的右键菜单里。
    public var proxyKind: ProxyConfig.Kind? {
        get { d.string(forKey: "proxyKind").flatMap(ProxyConfig.Kind.init(rawValue:)) }
        set { d.set(newValue?.rawValue, forKey: "proxyKind") }
    }
    public var proxyHost: String { get { d.string(forKey: "proxyHost") ?? "" } set { d.set(newValue, forKey: "proxyHost") } }
    public var proxyPort: Int { get { d.integer(forKey: "proxyPort") } set { d.set(newValue, forKey: "proxyPort") } }
    /// true：所有请求都走代理；false：只有勾选的 App 走
    public var proxyAllApps: Bool { get { d.object(forKey: "proxyAllApps") as? Bool ?? true } set { d.set(newValue, forKey: "proxyAllApps") } }
    public var proxyApps: Set<String> {
        get { Set(d.stringArray(forKey: "proxyApps") ?? []) }
        set { d.set(newValue.sorted(), forKey: "proxyApps") }
    }
    public func setProxy(_ bundleID: String, _ on: Bool) {
        var s = proxyApps
        if on { s.insert(bundleID) } else { s.remove(bundleID) }
        proxyApps = s
    }

    /// 填好了的代理（不管给谁用）
    public var proxyConfig: ProxyConfig? {
        guard let k = proxyKind else { return nil }
        let h = proxyHost.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty, (1...65535).contains(proxyPort) else { return nil }
        return ProxyConfig(kind: k, host: h, port: proxyPort)
    }

    /// 某个 App 的请求走不走代理；bundleID 为 nil 是常新自己的请求（Homebrew 目录、App Store 查询、严选目录），只在「全部 App」时走。
    public func proxy(for bundleID: String?) -> ProxyConfig? {
        guard let c = proxyConfig else { return nil }
        if proxyAllApps { return c }
        guard let id = bundleID else { return nil }
        return proxyApps.contains(id) ? c : nil
    }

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
