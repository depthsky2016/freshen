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
        Image(nsImage: IconCache.shared.icon(path, size: size)).resizable().interpolation(.high).frame(width: size, height: size)
    }
}

/// App 图标。原来第一次用到时在主线程向系统要（每个约 1 毫秒），拿到的是带 1024 像素大图的整套图标，
/// 画的时候再缩，几百行的页面第一次出现时主线程要顶好几秒（12-24 切标签卡）。
/// 现在检查结果一到就在后台把所有 App 的图标取好、缩成 128 像素存着；界面上 64 点以内的都用这张小图，
/// 更大的（简介、介绍页，一次一两个）才用原图。还没预热到的照旧现取。
final class IconCache: @unchecked Sendable {
    static let shared = IconCache()
    static let smallPoints: CGFloat = 64
    private let lock = NSLock()
    private var full: [String: NSImage] = [:]
    private var small: [String: NSImage] = [:]
    private var queued = Set<String>()
    private let queue = DispatchQueue(label: "freshen.icons", qos: .utility)

    /// /Applications/Safari.app 在系统里是个替身，直接取图标左下角会带小箭头：先找到真身再取
    static func system(_ path: String) -> NSImage { NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path) }

    func icon(_ path: String, size: CGFloat = 28) -> NSImage {
        lock.lock()
        if size <= IconCache.smallPoints, let s = small[path] { lock.unlock(); return s }
        if let f = full[path] { lock.unlock(); return f }
        lock.unlock()
        let i = IconCache.system(path)
        lock.lock(); full[path] = i; lock.unlock()
        return i
    }

    func prewarm(_ paths: [String]) {
        lock.lock()
        let todo = paths.filter { queued.insert($0).inserted }
        lock.unlock()
        guard !todo.isEmpty, !Env.snapshot else { return }
        queue.async {
            for p in todo {
                // 一个一放：系统给的原图有好几兆，几百个攒到最后一起放内存会冲很高
                autoreleasepool {
                    let big = IconCache.system(p)
                    guard let s = IconCache.shrink(big) else { return }
                    self.lock.lock()
                    if self.queued.contains(p) { self.small[p] = s }   // 取的过程中被 forget 了（换了版本）就不写回旧图
                    self.lock.unlock()
                }
            }
        }
    }

    /// App 换了版本、图标可能变了：忘掉重取
    func forget(_ path: String) {
        lock.lock(); full[path] = nil; small[path] = nil; queued.remove(path); lock.unlock()
    }

    static func shrink(_ image: NSImage) -> NSImage? {
        let px = Int(smallPoints * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: NSSize(width: smallPoints, height: smallPoints))
        out.addRepresentation(rep)
        return out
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
    /// 页头那句「上次检查…」。打开时摆出来的可能是几天前的结果：今天查的写钟点，更早的写几天前；正在后台重查时说一声
    static func checked(_ d: Date?, checking: Bool) -> String? {
        if checking, d != nil { return L10n.t("正在查最新的…", "Checking for the latest…") }
        guard let d else { return nil }
        if Calendar.current.isDateInToday(d) { return L10n.t("上次检查 \(time(d))", "Checked \(time(d))") }
        return L10n.t("上次检查是 \(relative(d))", "Checked \(relative(d))")
    }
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
