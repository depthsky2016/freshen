import Foundation

/// 一次更新该不该直接装：可直接装 / 大版本要人确认 / 新发布先等几天。
/// 只用能核对的事实判断（版本号、发布时间），不猜。
public struct Verdict: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Codable { case safe, major, newRelease, unsigned }
    public let kind: Kind
    /// 新发布：最早自动安装的时间
    public let holdUntil: Date?
    /// 界面上的类别名（可直接装时为空）
    public let label: String
    /// 一句事实
    public let fact: String

    public var needsPerson: Bool { kind == .major || kind == .unsigned }

    public static let holdDays: Double = 3

    public static func of(_ app: InstalledApp, _ info: UpdateInfo, now: Date = Date()) -> Verdict {
        let iv = Version.components(app.version), rv = Version.components(info.version)
        // 没有开发者签名的，新旧没法比是不是同一个人做的：说清楚从哪取，用户勾了才装
        if let t = info.trace {
            return Verdict(kind: .unsigned, holdUntil: nil, label: L10n.t("没有签名", "Unsigned"),
                           fact: L10n.t("开发者没有给它签名，常新核对不了是谁做的。新版本取自 \(t)，这个地址写在它自己的程序里。", "Its developer doesn’t sign it, so Freshen can’t check who made it. The new version comes from \(t), an address written in the app itself."))
        }
        if let a = iv.first, let b = rv.first, b > a, !Version.looksLikeDate(iv), !Version.looksLikeDate(rv),
           !(a >= 2000 && b >= 2000) {    // 2025.x → 2026.x 这类按年份编号的不算大版本
            return Verdict(kind: .major, holdUntil: nil, label: L10n.t("大版本", "Major"),
                           fact: L10n.t("主版本号 \(a) → \(b)。可能需要新的许可证，用法可能有变化。", "Major version \(a) → \(b). May need a new license; usage may change."))
        }
        if let d = info.releaseDate, d <= now.addingTimeInterval(3600) {
            let until = d.addingTimeInterval(holdDays * 86400)
            if until > now {
                let days = Int(now.timeIntervalSince(d) / 86400)
                let when = days == 0 ? L10n.t("今天", "Today") : L10n.t("\(days) 天前", "\(days) days ago")
                return Verdict(kind: .newRelease, holdUntil: until, label: L10n.t("新发布", "New"),
                               fact: L10n.t("\(when)发布。按规则在发布满 3 天后安装。", "Released \(when.lowercased()). Installs 3 days after release."))
            }
        }
        return Verdict(kind: .safe, holdUntil: nil, label: "", fact: "")
    }

    /// 展示用版本变化。展示版本相同、只差构建号时把构建号带上（1.22.0（416 → 418））。
    public static func versions(_ app: InstalledApp, _ info: UpdateInfo) -> String {
        if Version.compare(app.version, info.version) == .orderedSame, let b = info.build, !b.isEmpty, b != app.build {
            return "\(app.version)（\(app.build) → \(b)）"
        }
        return "\(app.version) → \(info.version)"
    }
}
