import Foundation

/// 浏览器扩展：装了哪些、哪些能看到用户打开的每个网页。只读浏览器自己放在磁盘上的清单，不读历史和网页内容
public struct BrowserAddons: Sendable, Equatable, Identifiable {
    public struct Item: Sendable, Equatable, Identifiable {
        public let id: String, name: String, icon: String?
        /// 能读、能改每一个网页
        public let everywhere: Bool
    }
    public var id: String { bundleID }
    public let bundleID: String
    /// 管理扩展的那一页
    public let page: String
    public let items: [Item]
    public var watching: Int { items.filter(\.everywhere).count }

    static let browsers: [(id: String, dir: String, page: String)] = [
        ("com.google.Chrome", "Google/Chrome", "chrome://extensions"), ("com.microsoft.edgemac", "Microsoft Edge", "edge://extensions"),
        ("com.brave.Browser", "BraveSoftware/Brave-Browser", "brave://extensions"), ("company.thebrowser.Browser", "Arc/User Data", "arc://extensions"),
        ("company.thebrowser.dia", "Dia/User Data", "chrome://extensions"), ("com.vivaldi.Vivaldi", "Vivaldi", "vivaldi://extensions"), ("com.operasoftware.Opera", "com.operasoftware.Opera", "opera://extensions")]

    /// 只看还装着的浏览器
    public static func read(installed: Set<String>, support: String = NSHomeDirectory() + "/Library/Application Support", languages: [String] = Locale.preferredLanguages) -> [BrowserAddons] {
        browsers.filter { installed.contains($0.id) }.compactMap { b in
            var seen: [String: Item] = [:]
            let root = support + "/" + b.dir, fm = FileManager.default
            for profile in [""] + ((try? fm.contentsOfDirectory(atPath: root)) ?? []).filter({ $0 == "Default" || $0.hasPrefix("Profile ") }) {
                let dir = profile.isEmpty ? root : root + "/" + profile, state = states(dir)
                for id in (try? fm.contentsOfDirectory(atPath: dir + "/Extensions")) ?? [] where id.count == 32 && seen[id] == nil {
                    // 关着的、浏览器自带的不算
                    if let s = state[id], !s { continue }
                    let at = dir + "/Extensions/" + id
                    guard let v = ((try? fm.contentsOfDirectory(atPath: at)) ?? []).filter({ !$0.hasPrefix(".") }).max(by: { $0.compare($1, options: .numeric) == .orderedAscending }),
                          let i = item(id, at + "/" + v, languages) else { continue }
                    seen[id] = i
                }
            }
            guard !seen.isEmpty else { return nil }
            return BrowserAddons(bundleID: b.id, page: b.page, items: seen.values.sorted { $0.everywhere == $1.everywhere ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.everywhere })
        }
    }

    static func json(_ path: String) -> [String: Any]? { (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }

    /// 扩展 → 开着没有
    static func states(_ dir: String) -> [String: Bool] {
        var out: [String: Bool] = [:]
        for f in ["Preferences", "Secure Preferences"] {
            guard let l = (json(dir + "/" + f)?["extensions"] as? [String: Any])?["settings"] as? [String: [String: Any]] else { continue }
            for (id, s) in l {
                let why = s["disable_reasons"], off = (why as? Int).map { $0 != 0 } ?? (why as? [Any]).map { !$0.isEmpty } ?? false
                out[id] = !off && s["state"] as? Int != 0 && ![5, 10].contains(s["location"] as? Int ?? 0)
            }
        }
        return out
    }

    static func item(_ id: String, _ dir: String, _ languages: [String]) -> Item? {
        guard let m = json(dir + "/manifest.json"), m["theme"] == nil, let raw = m["name"] as? String else { return nil }
        let own = m["permissions"] as? [Any] ?? [], hosts = m["host_permissions"] as? [Any] ?? []
        let scripts = (m["content_scripts"] as? [[String: Any]] ?? []).flatMap { $0["matches"] as? [String] ?? [] }
        let icons = (m["icons"] as? [String: Any] ?? [:]).compactMap { k, v in Int(k).flatMap { n in (v as? String).map { (n, $0) } } }
        let icon = icons.max { $0.0 < $1.0 }.map { dir + "/" + ($0.1.hasPrefix("/") ? String($0.1.dropFirst()) : $0.1) }
        return Item(id: id, name: name(raw, dir, m["default_locale"] as? String, languages), icon: icon, everywhere: (own + hosts).compactMap { $0 as? String }.contains(where: every) || scripts.contains(where: every))
    }
    static func every(_ p: String) -> Bool { ["<all_urls>", "*://*/*", "http://*/*", "https://*/*", "https://*/", "http://*/", "*://*/"].contains(p) }

    /// __MSG_appName__ 要到语言文件里查；键不分大小写
    static func name(_ raw: String, _ dir: String, _ fallback: String?, _ languages: [String]) -> String {
        var name = raw
        if raw.hasPrefix("__MSG_"), raw.hasSuffix("__") {
            let key = raw.dropFirst(6).dropLast(2).lowercased()
            let l = languages.first ?? "en", tries = [l.hasPrefix("zh-Hant") ? "zh_TW" : l.hasPrefix("zh") ? "zh_CN" : l.replacingOccurrences(of: "-", with: "_"), String(l.prefix(2)), fallback ?? "en", "en"]
            name = tries.lazy.compactMap { t in (json(dir + "/_locales/" + t + "/messages.json"))?.first { $0.key.lowercased() == key }.flatMap { ($0.value as? [String: Any])?["message"] as? String } }.first ?? raw
        }
        // 商店名常带一长串广告：在第一个分隔处截住
        for s in [" - ", " – ", " — ", ": ", "：", " | ", "｜", "|"] { if let r = name.range(of: s), name.distance(from: name.startIndex, to: r.lowerBound) >= 2 { name = String(name[..<r.lowerBound]) } }
        return name.trimmingCharacters(in: .whitespaces)
    }
}
