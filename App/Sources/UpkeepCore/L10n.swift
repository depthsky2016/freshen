import Foundation

// 界面语言（2026-12-05 作者「软件的版本也要多语言」）：简中、繁中、英、日、韩、德、法、西，和 Zapthen 一致。
// 源码照旧写 L10n.t("中文", "English")：简中、英文直接用；其他语言查 Resources/Localization/<lang>.json
//   - zh-Hant.json 以简体为键，其余以英文为键（scripts/l10n_extract.py 从源码抽出全部模板）
//   - 带插值的句子在表里是模板（%@ 占位），运行时把已插好值的原文按模板反解出各个值，再填进译文
//   - 查不到：繁中用系统的简转繁，其他语言退回英文
// 严选介绍这类只有中英两份的内容用 L10n.content：繁中做简转繁，其他语言用英文。

public enum L10n {
    public enum Lang: String, CaseIterable, Sendable {
        case zhHans = "zh-Hans", zhHant = "zh-Hant", en, ja, ko, de, fr, es
    }

    public static let lang: Lang = resolve(Locale.preferredLanguages)

    public static func resolve(_ preferred: [String]) -> Lang {
        for p in preferred {
            let l = p.lowercased()
            if l.hasPrefix("zh") {
                let hant = l.contains("hant") || l.hasSuffix("-tw") || l.hasSuffix("-hk") || l.hasSuffix("-mo")
                return hant ? .zhHant : .zhHans
            }
            for c in [Lang.en, .ja, .ko, .de, .fr, .es] where l == c.rawValue || l.hasPrefix(c.rawValue + "-") { return c }
        }
        return .en
    }

    /// 内容只有中英两份时用中文那份（简中和繁中）
    public static var isChinese: Bool { lang == .zhHans || lang == .zhHant }

    /// 日期、数字格式跟界面语言走
    public static var locale: Locale { Locale(identifier: lang.rawValue) }

    public static func t(_ zh: String, _ en: String) -> String {
        switch lang {
        case .zhHans: return zh
        case .en: return en
        // 模板反解出来的值可能是简体（不在表里的片段），整句再过一遍简转繁；已是繁体的字不变
        case .zhHant: return hant(Catalog.shared.translate(zh) ?? zh)
        default: return Catalog.shared.translate(en) ?? en
        }
    }

    public static func content(_ zh: String, _ en: String) -> String {
        switch lang {
        case .zhHans: return zh
        case .zhHant: return hant(zh)
        default: return en
        }
    }
    public static func content(_ zh: String?, _ en: String?) -> String? {
        guard let zh, let en else { return isChinese ? zh.map(hantIfNeeded) : en }
        return content(zh, en)
    }
    public static func content(_ zh: [String]?, _ en: [String]?) -> [String]? {
        switch lang {
        case .zhHans: return zh
        case .zhHant: return zh?.map(hant)
        default: return en
        }
    }

    public static func hant(_ s: String) -> String {
        s.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? s
    }
    static func hantIfNeeded(_ s: String) -> String { lang == .zhHant ? hant(s) : s }
}

/// 一个语言的译文表。键是原文模板（%@ 表示插值），值是译文模板（%@ 按顺序，或 %1$@ %2$@ 指定第几个值）。
public final class Catalog: @unchecked Sendable {
    public static let shared: Catalog = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Localization/\(L10n.lang.rawValue).json"),
              let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode([String: String].self, from: data) else { return Catalog(table: [:]) }
        return Catalog(table: table)
    }()

    private let exact: [String: String]
    private let patterns: [(NSRegularExpression, String)]
    private var cache: [String: String?] = [:]
    private let lock = NSLock()

    public init(table: [String: String]) {
        exact = table
        var ps: [(NSRegularExpression, String, Int)] = []
        for (k, v) in table where k.contains("%@") {
            // 只有占位符、没有字面文字的模板会套中任何句子，不收
            guard k.replacingOccurrences(of: "%@", with: "").trimmingCharacters(in: .whitespaces).count >= 1 else { continue }
            let parts = k.components(separatedBy: "%@").map(NSRegularExpression.escapedPattern(for:))
            let pattern = "^" + parts.joined(separator: "(.+?)") + "$"
            if let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) {
                ps.append((re, v, parts.joined().count))   // 字面部分越长越具体，先试
            }
        }
        patterns = ps.sorted { $0.2 > $1.2 }.map { ($0.0, $0.1) }
    }

    public func translate(_ s: String) -> String? {
        if let v = exact[s] { return v }
        lock.lock(); defer { lock.unlock() }
        if let hit = cache[s] { return hit }
        var out: String? = nil
        let ns = s as NSString
        for (re, tpl) in patterns {
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { continue }
            let values = (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
            out = Catalog.fill(tpl, values)
            break
        }
        cache[s] = out
        return out
    }

    /// 把值填进译文模板：%1$@ 取第 1 个值，%@ 按出现顺序取下一个
    static func fill(_ tpl: String, _ values: [String]) -> String {
        var result = "", next = 0
        var i = tpl.startIndex
        while i < tpl.endIndex {
            if tpl[i] == "%" {
                let rest = tpl[tpl.index(after: i)...]
                if rest.hasPrefix("@") {
                    result += next < values.count ? values[next] : ""
                    next += 1
                    i = tpl.index(i, offsetBy: 2)
                    continue
                }
                let digits = rest.prefix { $0.isNumber }
                if !digits.isEmpty, rest.dropFirst(digits.count).hasPrefix("$@"), let n = Int(digits) {
                    result += (n >= 1 && n <= values.count) ? values[n - 1] : ""
                    i = tpl.index(i, offsetBy: 1 + digits.count + 2)
                    continue
                }
            }
            result.append(tpl[i])
            i = tpl.index(after: i)
        }
        return result
    }
}
