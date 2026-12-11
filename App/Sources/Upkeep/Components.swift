import SwiftUI
import AppKit
import UpkeepCore

// 界面零件：只用系统颜色加一个强调色，文案按 product-thinking.md 第四轮「文案规范」写。

extension UP {
    static let panel = Color(nsColor: .controlBackgroundColor)
    static let window = Color(nsColor: .windowBackgroundColor)
    static let hairline = Color.primary.opacity(0.08)
    static let attention = UP.dynamic(light: 0xB25E09, dark: 0xF0A04B)
    static let headline = Font.system(size: 22, weight: .semibold)
    static let pageTitle = Font.system(size: 26, weight: .bold)
    static let rowTitle = Font.system(size: 14, weight: .semibold)
    static let section = Font.system(size: 13, weight: .semibold)
    static let strong = Font.system(size: 13, weight: .semibold)
    static let small = Font.system(size: 12)
    static let tiny = Font.system(size: 11)
}

struct AppIcon: View {
    let path: String
    var size: CGFloat = 28
    var body: some View {
        Image(nsImage: IconCache.shared.icon(path)).resizable().interpolation(.high).frame(width: size, height: size)
    }
}

final class IconCache {
    static let shared = IconCache()
    private var cache: [String: NSImage] = [:]
    func icon(_ path: String) -> NSImage {
        if let i = cache[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        cache[path] = i
        return i
    }
}

struct SectionTitle: View {
    let title: String
    var count: Int? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(UP.section)
            if let c = count { Text("\(c)").font(UP.small).foregroundStyle(.secondary) }
        }
    }
}

/// 圆角面板 + 细线
struct Panel<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        VStack(spacing: 0) { content }
            .background(UP.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(UP.hairline))
    }
}

/// 设置页式分组
struct FormGroup<C: View>: View {
    var title: String? = nil
    var note: String? = nil
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let t = title { Text(t).font(UP.section).padding(.leading, 2) }
            Panel { content }
            if let n = note { Text(n).font(UP.tiny).foregroundStyle(.secondary).padding(.leading, 2).padding(.top, 2).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct RowDivider: View {
    var inset: CGFloat = 12
    var body: some View { Divider().overlay(UP.hairline).padding(.leading, inset) }
}

/// 名称 — 值
struct KV: View {
    let k: String
    let v: String
    var first = false
    var valueColor: Color = .primary
    var body: some View {
        VStack(spacing: 0) {
            if !first { RowDivider() }
            HStack(alignment: .firstTextBaseline) {
                Text(k).font(UP.small).foregroundStyle(.secondary)
                Spacer(minLength: 12)
                Text(v).font(UP.small).foregroundStyle(valueColor).multilineTextAlignment(.trailing).textSelection(.enabled)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }
}

struct SettingRow<T: View>: View {
    let label: String
    var detail: String? = nil
    var first = false
    @ViewBuilder var trailing: T
    var body: some View {
        VStack(spacing: 0) {
            if !first { RowDivider(inset: 14) }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(UP.body).textSelection(.enabled)
                    if let d = detail { Text(d).font(UP.tiny).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 16)
                trailing
            }
            .padding(.horizontal, 14).frame(minHeight: detail == nil ? 38 : 50)
        }
    }
}

enum Fmt {
    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    static func dateTime(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = L10n.t("M 月 d 日 HH:mm", "MMM d, HH:mm"); return f.string(from: d)
    }
    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = L10n.t("M 月 d 日", "MMM d"); return f.string(from: d)
    }
    /// 「刚才」「3 小时前」「昨天」这类（中文后面直接接「查过」）
    static func relative(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 120 { return L10n.t("刚才", "just now") }
        if s < 3600 { return L10n.t("\(Int(s / 60)) 分钟前", "\(Int(s / 60)) min ago") }
        if s < 86400 { return L10n.t("\(Int(s / 3600)) 小时前", "\(Int(s / 3600)) h ago") }
        return L10n.t("\(Int(s / 86400)) 天前", "\(Int(s / 86400)) d ago")
    }
}
