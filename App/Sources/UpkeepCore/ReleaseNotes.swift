import Foundation

/// 更新说明：把 appcast 里的 HTML / 网页里的说明转成几行纯文本，给「有新版本」时间线显示。
public enum ReleaseNotes {
    /// HTML 或纯文本 → 纯文本：去掉 script / style，段落和列表项换行，去标签，解常见实体，合并空行。空的返回 nil。
    public static func plainText(_ raw: String) -> String? {
        var s = raw
        for tag in ["script", "style", "head", "nav", "header", "footer"] {
            s = s.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive])
        }
        s = s.replacingOccurrences(of: "<li[^>]*>", with: "\n• ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<(br|/p|/div|/h[1-6]|/li|/ul|/ol|p|h[1-6])[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…", "&rsquo;": "’", "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        let lines = s.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) }
            .filter { !$0.isEmpty && $0 != "•" }
        let out = lines.joined(separator: "\n")
        return out.isEmpty ? nil : out
    }

    /// 从 releaseNotesLink 取说明。整页网站（导航、页脚一大堆）不要：转出来超过 6000 字就当不是说明页。
    public static func fetch(_ url: URL) async -> String? {
        guard let data = try? await HTTP.get(url, timeout: 12), data.count < 600_000 else { return nil }
        let html = String(decoding: data, as: UTF8.self)
        // 只取 <body>（有的话）
        var body = html
        if let r = html.range(of: "<body[^>]*>", options: [.regularExpression, .caseInsensitive]) { body = String(html[r.upperBound...]) }
        guard let text = plainText(body), text.count < 6000 else { return nil }
        return text
    }
}
