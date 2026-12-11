import SwiftUI
import AppKit
import CoreImage
import UpkeepCore

// 开场（12-05 作者「安装之后的启动是不是可以有一个很酷炫的动画，让用户理解产品价值和提升惊喜感」）。
// 立意：用户第一次打开，看到的是自己 Mac 上真实的 App，而不是一段宣传片。
// 1. 常新的图标亮起，绿环转一圈；
// 2. 这台 Mac 上的 App 一个个从中心飞出，排成一朵向日葵（黄金角排布），先是灰的，代表「还不知道新旧」；
// 3. 绿色的波一圈圈扫过去，同时真的在查新版本，底下数字跟着走；
// 4. 查完：已是最新的变回彩色、退到背景，有新版本的被拉到中间一排，标题写「N 个 App 有新版本」，一个按钮直接去更新。
// 动画本身就是第一次检查的等待时间，不额外占用户的时间；随时可以跳过；只放一次，帮助菜单里能再看。
// 三个方向的对比和取舍见 docs/research/2026-12-05-免密-AppStore-开场.md。

/// 开场要画的一个 App 图标：彩色和灰色两份，预先画好。
struct IntroIcon: Identifiable {
    let id: String          // 路径
    let color: CGImage
    let gray: CGImage
}

@MainActor
enum IntroData {
    static let seenKey = "introSeen.v1"

    static var shouldShow: Bool {
        !UserDefaults.standard.bool(forKey: seenKey)
            && ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT"] == nil
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func markSeen() { UserDefaults.standard.set(true, forKey: seenKey) }

    /// 「应用程序」里的第三方 App（不含 Apple 自带），最多 limit 个，顺序打散但每次一样。
    static func loadIcons(limit: Int = 180) -> [IntroIcon] {
        let fm = FileManager.default
        var urls: [URL] = []
        for dir in ["/Applications", NSHomeDirectory() + "/Applications"] {
            guard let items = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil) else { continue }
            for u in items where u.pathExtension == "app" {
                let plist = NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist"))
                let bid = plist?["CFBundleIdentifier"] as? String ?? ""
                if bid.hasPrefix("com.apple.") { continue }
                urls.append(u)
            }
        }
        // 稳定打散：按路径的简单哈希排序，避免同一开发者的图标挤在一起
        func h(_ s: String) -> UInt64 { s.utf8.reduce(1469598103934665603) { ($0 ^ UInt64($1)) &* 1099511628211 } }
        urls.sort { h($0.path) < h($1.path) }
        return urls.prefix(limit).compactMap { icon(for: $0.path) }
    }

    /// 揭晓时聚到中间的一排（最多 10 个）：先用已经在画面上的，不够再补没排进向日葵的
    static func gatherIcons(icons: [IntroIcon], updates: [String]) -> [IntroIcon] {
        let have = Dictionary(uniqueKeysWithValues: icons.map { ($0.id, $0) })
        let inView = updates.filter { have[$0] != nil }.compactMap { have[$0] }
        let rest = updates.filter { have[$0] == nil }.prefix(max(0, 10 - inView.count)).compactMap { icon(for: $0) }
        return Array((inView + rest).prefix(10))
    }

    static let ci = CIContext(options: [.useSoftwareRenderer: false])

    static func icon(for path: String) -> IntroIcon? {
        let px = 112
        let img = NSWorkspace.shared.icon(forFile: path)
        guard let color = render(img, px: px) else { return nil }
        let input = CIImage(cgImage: color)
        let f = CIFilter(name: "CIColorControls")!
        f.setValue(input, forKey: kCIInputImageKey)
        f.setValue(0.0, forKey: kCIInputSaturationKey)
        f.setValue(-0.08, forKey: kCIInputBrightnessKey)
        guard let out = f.outputImage, let gray = ci.createCGImage(out, from: input.extent) else { return nil }
        return IntroIcon(id: path, color: color, gray: gray)
    }

    static func render(_ image: NSImage, px: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let g = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = g
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    static var appIcon: CGImage? {
        let img = NSImage(named: "AppIcon") ?? NSApp.applicationIconImage ?? NSImage()
        return render(img, px: 256)
    }
}

// MARK: - 时间轴（全部是 t 的函数，离屏出片和上屏是同一套画法）

struct IntroTimeline {
    /// 结果出来的时刻（秒）；nil 表示还在查
    var doneAt: Double?
    /// 至少扫这么久再揭晓，太快了看不清
    static let minReveal = 3.6
    var reveal: Double? { doneAt.map { max($0, IntroTimeline.minReveal) } }

    static let logoIn = 0.0
    static let iconsStart = 0.9
    static let iconsSpan = 1.4
    static let scanStart = 2.2
    static let wavePeriod = 1.7
    static let waveLife = 1.5
    /// 揭晓之后：已是最新的变彩色（0–1.0）、有新版本的聚到中间（1.0–2.0）、文字和按钮（1.7–2.4）
    static let gatherAt = 1.0
    static let textAt = 1.7
    static let endAfter = 2.6

    func finished(_ t: Double) -> Bool { reveal.map { t > $0 + IntroTimeline.endAfter } ?? false }
}

func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }
func easeOut(_ x: Double) -> Double { let p = clamp01(x); return 1 - pow(1 - p, 3) }
func easeInOut(_ x: Double) -> Double { let p = clamp01(x); return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2 }
func easeOutBack(_ x: Double) -> Double {
    let p = clamp01(x), c1 = 1.4, c3 = c1 + 1
    return 1 + c3 * pow(p - 1, 3) + c1 * pow(p - 1, 2)
}
func lerp(_ a: Double, _ b: Double, _ p: Double) -> Double { a + (b - a) * p }

enum IntroPalette {
    static let bgTop = Color(red: 0.035, green: 0.075, blue: 0.060)
    static let bgBottom = Color(red: 0.015, green: 0.030, blue: 0.025)
    static let accent = Color(red: 0.247, green: 0.749, blue: 0.624)       // 常新绿（深色版）
    static let accentDeep = Color(red: 0.055, green: 0.486, blue: 0.400)
    static let ink = Color.white
    static let ink2 = Color.white.opacity(0.62)
}

/// 画面本体：背景、图标、波纹、中心图标。
struct IntroCanvas: View {
    let t: Double
    let icons: [IntroIcon]
    let logo: CGImage?
    let timeline: IntroTimeline
    /// 有新版本的图标路径
    let updates: Set<String>
    /// 查到某个 App 的时刻（秒）：查到就变彩色，有新版本的再亮一圈绿边
    var seenAt: [String: Double] = [:]
    /// 揭晓时聚到中间的那一排
    var gather: [IntroIcon] = []

    var body: some View {
        Canvas { ctx, size in
            draw(&ctx, size)
        }
        .background(
            ZStack {
                LinearGradient(colors: [IntroPalette.bgTop, IntroPalette.bgBottom], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [IntroPalette.accentDeep.opacity(0.32 * clamp01(t / 1.2)), .clear],
                               center: UnitPoint(x: 0.5, y: 0.44), startRadius: 0, endRadius: 520)
            }
        )
    }

    struct Slot { let p: CGPoint; let r: Double; let delay: Double }

    func layout(_ size: CGSize) -> (center: CGPoint, slots: [Slot], icon: Double, maxR: Double) {
        let n = max(icons.count, 1)
        let center = CGPoint(x: size.width / 2, y: size.height * 0.44)
        let maxR = min(size.height * 0.40, size.width * 0.30)
        let inner = 78.0
        let golden = Double.pi * (3 - sqrt(5))
        let stretch = min(1.55, max(1.0, Double(size.width / size.height) * 0.95))
        let spacing = (maxR - inner) / sqrt(Double(n))
        let icon = min(40, max(22, spacing * 1.35))
        let slots = (0..<n).map { i -> Slot in
            let r = inner + spacing * sqrt(Double(i) + 0.5)
            let a = Double(i) * golden
            let p = CGPoint(x: center.x + r * cos(a) * stretch, y: center.y + r * sin(a))
            let delay = IntroTimeline.iconsStart + IntroTimeline.iconsSpan * Double(i) / Double(n)
            return Slot(p: p, r: r, delay: delay)
        }
        return (center, slots, icon, inner + spacing * sqrt(Double(n)))
    }

    /// 聚到中间那一排的位置
    func gatherSlot(_ k: Int, count: Int, size: CGSize) -> CGPoint {
        let shown = min(count, 10)
        let gap = 86.0
        let x0 = size.width / 2 - gap * Double(shown - 1) / 2
        return CGPoint(x: x0 + gap * Double(k), y: size.height * 0.40)
    }

    func waveRadius(_ t: Double, maxR: Double) -> [Double] {
        guard t >= IntroTimeline.scanStart else { return [] }
        var out: [Double] = []
        let end = timeline.reveal ?? .infinity
        var start = IntroTimeline.scanStart
        while start <= t {
            let age = t - start
            if age <= IntroTimeline.waveLife && start < end { out.append(easeOut(age / IntroTimeline.waveLife) * (maxR + 120)) }
            start += IntroTimeline.wavePeriod
        }
        // 揭晓时的最后一圈
        if let rv = timeline.reveal, t >= rv, t - rv <= IntroTimeline.waveLife {
            out.append(easeOut((t - rv) / IntroTimeline.waveLife) * (maxR + 120))
        }
        return out
    }

    func draw(_ ctx: inout GraphicsContext, _ canvas: CGSize) {
        let L = layout(canvas)
        let waves = waveRadius(t, maxR: L.maxR)
        let rv = timeline.reveal
        let since = rv.map { t - $0 } ?? -1           // 揭晓后过了多久
        let gatherPos = Dictionary(uniqueKeysWithValues: gather.enumerated().map { ($1.id, $0) })
        let iconIDs = Set(icons.map(\.id))
        let gatherP = easeInOut((since - IntroTimeline.gatherAt) / 1.0)
        let noUpdates = rv != nil && updates.isEmpty

        // 波纹
        for r in waves {
            let fade = 1 - clamp01(r / (L.maxR + 120))
            let rect = CGRect(x: L.center.x - r * 1.3, y: L.center.y - r, width: r * 2.6, height: r * 2)
            ctx.stroke(Path(ellipseIn: rect), with: .color(IntroPalette.accent.opacity(0.55 * fade)), lineWidth: 2)
            ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -6, dy: -6)), with: .color(IntroPalette.accent.opacity(0.14 * fade)), lineWidth: 10)
        }

        // 图标
        for (i, icon) in icons.enumerated() {
            let s = L.slots[i]
            let fly = easeOutBack((t - s.delay) / 0.7)
            guard t >= s.delay else { continue }
            let home = CGPoint(x: lerp(L.center.x, s.p.x, fly), y: lerp(L.center.y, s.p.y, fly))
            var size = L.icon * lerp(0.2, 1, clamp01((t - s.delay) / 0.5))
            var opacity = clamp01((t - s.delay) / 0.3)
            // 彩色程度：扫过时闪一下；揭晓后已是最新的变彩色
            var colorness = 0.0
            let ellR = hypot((home.x - L.center.x) / 1.3, home.y - L.center.y)
            for r in waves { colorness = max(colorness, 1 - clamp01(abs(r - ellR) / 46)) }
            var p = home
            var glow = 0.0
            if let at = seenAt[icon.id], t >= at {
                let k = easeOut((t - at) / 0.45)
                colorness = max(colorness, k)
                if updates.contains(icon.id) { glow = k }
            }
            if since >= 0 {
                let isUpdate = updates.contains(icon.id)
                let hit = clamp01((since * (L.maxR + 120) / IntroTimeline.waveLife - ellR) / 60)   // 最后一圈经过之后
                if noUpdates {
                    colorness = max(colorness, hit)
                    glow = hit * (0.5 + 0.5 * sin((since - 1.2) * 2.2)) * clamp01(since - 1.0)
                } else if isUpdate {
                    colorness = max(colorness, hit)
                    glow = max(glow, hit)
                    if gatherPos[icon.id] != nil && gatherP > 0 { continue }
                    if let k = gatherPos[icon.id] {
                        let target = gatherSlot(k, count: gather.count, size: canvas)
                        p = CGPoint(x: lerp(home.x, target.x, gatherP), y: lerp(home.y, target.y, gatherP))
                        size = lerp(size, 60, gatherP)
                        glow = max(glow, gatherP)
                    } else {
                        opacity *= 1 - gatherP * 0.8
                    }
                } else {
                    colorness = max(colorness, hit)
                    glow *= 1 - gatherP
                    opacity *= lerp(1, 0.22, gatherP)
                    size *= lerp(1, 0.86, gatherP)
                }
            }
            let rect = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
            if glow > 0.01 {
                let g = rect.insetBy(dx: -7, dy: -7)
                ctx.fill(Path(roundedRect: g, cornerRadius: size * 0.3), with: .color(IntroPalette.accent.opacity(0.20 * glow)))
                ctx.stroke(Path(roundedRect: g, cornerRadius: size * 0.3), with: .color(IntroPalette.accent.opacity(0.85 * glow)), lineWidth: 1.5)
            }
            let base = since >= 0 ? 1.0 : 0.62
            ctx.opacity = opacity * base * (1 - colorness)
            ctx.draw(Image(decorative: icon.gray, scale: 2), in: rect)
            ctx.opacity = opacity * lerp(base, 1, colorness) * colorness
            ctx.draw(Image(decorative: icon.color, scale: 2), in: rect)
            ctx.opacity = 1
        }

        // 揭晓：文字后面压暗一块，让字和中间那一排站出来
        if since >= 0 && gatherP > 0 {
            let c = CGPoint(x: canvas.width / 2, y: canvas.height * 0.52)
            ctx.fill(Path(CGRect(origin: .zero, size: canvas)),
                     with: .radialGradient(Gradient(colors: [Color.black.opacity(0.66 * gatherP), Color.black.opacity(0.30 * gatherP), .clear]),
                                           center: c, startRadius: 0, endRadius: 520))
        }
        // 那一排画在压暗层上面：在向日葵里的从原位飞过来，不在的直接浮现
        for (k, icon) in gather.enumerated() {
            let flying = iconIDs.contains(icon.id)
            if flying, let i = icons.firstIndex(where: { $0.id == icon.id }) {
                let s0 = L.slots[i]
                let target = gatherSlot(k, count: gather.count, size: canvas)
                let p = CGPoint(x: lerp(s0.p.x, target.x, gatherP), y: lerp(s0.p.y, target.y, gatherP))
                let s = lerp(L.icon, 60, gatherP)
                let rect = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
                guard gatherP > 0 else { continue }
                let g = rect.insetBy(dx: -7, dy: -7)
                ctx.fill(Path(roundedRect: g, cornerRadius: s * 0.3), with: .color(IntroPalette.accent.opacity(0.20)))
                ctx.stroke(Path(roundedRect: g, cornerRadius: s * 0.3), with: .color(IntroPalette.accent.opacity(0.85)), lineWidth: 1.5)
                ctx.draw(Image(decorative: icon.color, scale: 2), in: rect)
                continue
            }
            guard gatherP > 0 else { break }
            let target = gatherSlot(k, count: gather.count, size: canvas)
            let s = 60 * lerp(0.6, 1, gatherP)
            let rect = CGRect(x: target.x - s / 2, y: target.y - s / 2, width: s, height: s)
            let g = rect.insetBy(dx: -7, dy: -7)
            ctx.fill(Path(roundedRect: g, cornerRadius: s * 0.3), with: .color(IntroPalette.accent.opacity(0.20 * gatherP)))
            ctx.stroke(Path(roundedRect: g, cornerRadius: s * 0.3), with: .color(IntroPalette.accent.opacity(0.85 * gatherP)), lineWidth: 1.5)
            ctx.opacity = gatherP
            ctx.draw(Image(decorative: icon.color, scale: 2), in: rect)
            ctx.opacity = 1
        }

        // 中心：常新图标 + 一圈绿环
        let logoFade = 1 - clamp01((since - 0.6) / 0.6)
        if logoFade > 0, let logo {
            let pop = easeOutBack(t / 0.6)
            let s = 96 * lerp(0.6, 1, pop)
            let rect = CGRect(x: L.center.x - s / 2, y: L.center.y - s / 2, width: s, height: s)
            ctx.opacity = clamp01(t / 0.4) * logoFade
            ctx.draw(Image(decorative: logo, scale: 2), in: rect)
            // 绿环：开场画满一圈，之后跟着查新版本慢慢转
            let ring = Path(ellipseIn: rect.insetBy(dx: -14, dy: -14))
            let draw = easeInOut((t - 0.25) / 0.9)
            let spin = t > 1.15 ? (t - 1.15) * 0.35 : 0
            ctx.opacity = clamp01(t / 0.4) * logoFade
            ctx.stroke(ring.trimmedPath(from: 0, to: draw), with: .color(IntroPalette.accent.opacity(0.9)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            if t > 1.15 && rv == nil {
                let a = spin.truncatingRemainder(dividingBy: 1)
                ctx.stroke(ring.trimmedPath(from: a, to: min(1, a + 0.18)), with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            ctx.opacity = 1
        }
    }

}

/// 文字层：随时间淡入淡出。按钮只在揭晓后出现。
struct IntroText: View {
    let t: Double
    let timeline: IntroTimeline
    let found: Int
    let progress: (done: Int, total: Int)
    let updates: Int
    let total: Int
    let primary: () -> Void
    let secondary: () -> Void

    var body: some View {
        GeometryReader { geo in
            let since = timeline.reveal.map { t - $0 } ?? -1
            let textP = easeOut((since - IntroTimeline.textAt) / 0.6)
            let early = 1 - clamp01((since - 0.2) / 0.4)
            ZStack {
                // 前半段：底部一行说明
                VStack(spacing: 6) {
                    Text(caption).font(.system(size: 17, weight: .medium)).foregroundStyle(IntroPalette.ink)
                        .contentTransition(.numericText())
                    if let sub { Text(sub).font(.system(size: 13)).foregroundStyle(IntroPalette.ink2).monospacedDigit() }
                }
                .opacity(clamp01((t - 0.4) / 0.5) * early)
                .position(x: geo.size.width / 2, y: geo.size.height - 92)

                // 揭晓
                VStack(spacing: 10) {
                    Text(headline).font(.system(size: 34, weight: .semibold)).foregroundStyle(IntroPalette.ink)
                    Text(subline).font(.system(size: 15)).foregroundStyle(IntroPalette.ink2)
                    HStack(spacing: 14) {
                        Button(action: primary) {
                            Text(updates > 0 ? L10n.t("去更新", "See Updates") : L10n.t("去严选看看", "Browse Picks"))
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(red: 0.02, green: 0.13, blue: 0.10))
                                .padding(.horizontal, 26).padding(.vertical, 10)
                                .background(IntroPalette.accent, in: Capsule())
                        }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
                        if updates > 0 {
                            Button(action: secondary) {
                                Text(L10n.t("先逛逛严选", "Browse Picks First")).font(.system(size: 14)).foregroundStyle(IntroPalette.ink2)
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.top, 14)
                }
                .opacity(textP)
                .offset(y: 12 * (1 - textP))
                .position(x: geo.size.width / 2, y: geo.size.height * (updates > 0 ? 0.40 : 0.44) + (updates > 0 ? 150 : 0))
                .allowsHitTesting(textP > 0.5)
            }
        }
    }

    var caption: String {
        if t < IntroTimeline.scanStart { return L10n.t("看看这台 Mac 上都装了什么", "Looking at what's on this Mac") }
        return L10n.t("正在查新版本", "Checking for new versions")
    }
    var sub: String? {
        if t < IntroTimeline.iconsStart { return nil }
        if t < IntroTimeline.scanStart || progress.total == 0 {
            let n = Int(Double(found) * clamp01((t - IntroTimeline.iconsStart) / IntroTimeline.iconsSpan))
            return L10n.t("找到 \(n) 个 App", "Found \(n) apps")
        }
        return "\(progress.done) / \(progress.total)"
    }
    var headline: String {
        updates > 0 ? L10n.t("\(updates) 个 App 有新版本", "\(updates) apps have updates")
                    : L10n.t("\(total) 个 App 都是最新的", "All \(total) apps are up to date")
    }
    var subline: String {
        updates > 0 ? L10n.t("点一下就装好；装出问题，3 天内能退回旧版。", "One click to install. If something breaks, roll back within 3 days.")
                    : L10n.t("常新会接着照看，有新版本再告诉你。", "Freshen keeps watch and tells you when something new arrives.")
    }
}

// MARK: - 上屏

struct IntroView: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var tick = CheckTick.shared
    let finish: (HomePage) -> Void
    @State private var icons: [IntroIcon] = []
    @State private var logo: CGImage?
    @State private var start = Date()
    @State private var doneAt: Double?
    /// 帮助菜单里重看时，结果早就有了：照样扫一遍再揭晓
    @State private var replay = false
    @State private var seenAt: [String: Double] = [:]
    @State private var gather: [IntroIcon] = []

    /// 查的过程中已经知道有新版本的，加上最后结果里的
    var livePaths: Set<String> { updatePaths.union(tick.live.filter(\.value).map(\.key)) }

    var updateList: [String] {
        let base = model.allUpdates.map(\.result.app.path) + model.appStoreUpdates.map(\.0.app.path)
        let seen = Set(base)
        return base + tick.live.filter { $0.value && !seen.contains($0.key) }.map(\.key).sorted()
    }

    var updatePaths: Set<String> {
        Set(model.allUpdates.map(\.result.app.path) + model.appStoreUpdates.map(\.0.app.path))
    }

    var body: some View {
        let tl = IntroTimeline(doneAt: doneAt)
        SwiftUI.TimelineView(.animation(minimumInterval: 1 / 60, paused: tl.finished(Date().timeIntervalSince(start)))) { ctx in
            let t = ctx.date.timeIntervalSince(start)
            ZStack {
                IntroCanvas(t: t, icons: icons, logo: logo, timeline: tl, updates: livePaths, seenAt: seenAt, gather: gather)
                IntroText(t: t, timeline: tl, found: icons.count, progress: tick.progress,
                          updates: livePaths.count, total: max(model.results.count, tick.progress.total, icons.count),
                          primary: { close(livePaths.isEmpty ? .discover : .updates, done: true) },
                          secondary: { close(.discover, done: true) })
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { close(nil, done: false) } label: {
                Text(L10n.t("跳过", "Skip")).font(.system(size: 13)).foregroundStyle(IntroPalette.ink2)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            .padding(.top, 14).padding(.trailing, 18)
        }
        .ignoresSafeArea()
        .onAppear {
            start = Date()
            logo = IntroData.appIcon
            icons = IntroData.loadIcons()
            replay = !model.results.isEmpty && !model.checking
            if replay { doneAt = IntroTimeline.minReveal; gather = IntroData.gatherIcons(icons: icons, updates: updateList) }
        }
        .onChange(of: tick.live.count) { _, _ in
            let now = max(Date().timeIntervalSince(start), IntroTimeline.scanStart)
            for (p, _) in tick.live where seenAt[p] == nil { seenAt[p] = now }
        }
        .task {
            // 揭晓的时机：查完；或者查了 95% 以上又过了 3 秒（最后几个常常卡在慢的服务器上，不让人干等）；最多等 30 秒
            var nearly: Date?
            for _ in 0..<240 {
                if doneAt != nil || Task.isCancelled { return }
                let p = tick.progress
                let elapsed = Date().timeIntervalSince(start)
                let finished = !model.checking && !model.results.isEmpty
                if p.total > 0 && Double(p.done) >= Double(p.total) * 0.95 { nearly = nearly ?? Date() }
                let tail = nearly.map { Date().timeIntervalSince($0) > 3 } ?? false
                if finished || tail || (elapsed > 30 && p.total > 0) {
                    gather = IntroData.gatherIcons(icons: icons, updates: updateList)
                    doneAt = elapsed
                    return
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    func close(_ page: HomePage?, done: Bool) {
        model.ui(done ? .intro_done : .intro_skip)
        IntroData.markSeen()
        withAnimation(.easeOut(duration: 0.35)) { model.showIntro = false }
        if let page { finish(page) }
    }
}

// MARK: - 离屏出片（核对和给人看用）：Upkeep --intro-selftest <目录>

enum IntroFrames {
    @MainActor
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--intro-selftest"), i + 1 < args.count else { return false }
        let dir = URL(fileURLWithPath: args[i + 1])
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            let model = Model()
            model.allowAuto = false
            let started = Date()
            await model.check(trigger: "selftest")
            let checkSeconds = Date().timeIntervalSince(started)
            let icons = IntroData.loadIcons()
            let logo = IntroData.appIcon
            let updateList = model.allUpdates.map(\.result.app.path) + model.appStoreUpdates.map(\.0.app.path)
            let updates = Set(updateList)
            let gather = IntroData.gatherIcons(icons: icons, updates: updateList)
            let env = ProcessInfo.processInfo.environment
            let doneAt = Double(env["INTRO_DONE_AT"] ?? "") ?? 4.6
            let tl = IntroTimeline(doneAt: doneAt)
            let size = CGSize(width: Double(env["INTRO_W"] ?? "") ?? 1200, height: Double(env["INTRO_H"] ?? "") ?? 760)
            let fps = Double(env["INTRO_FPS"] ?? "") ?? 30
            let end = tl.reveal! + IntroTimeline.endAfter + 0.8
            let total = model.results.count
            // 模拟边查边出：每个图标在扫描期间某个时刻被查到
            func h(_ s: String) -> Double { Double(s.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 } % 10000) / 10000 }
            let seen = Dictionary(uniqueKeysWithValues: icons.map { ($0.id, IntroTimeline.scanStart + 0.3 + (doneAt - IntroTimeline.scanStart - 0.3) * h($0.id)) })
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var n = 0
            var t = 0.0
            while t <= end {
                let prog = (done: Int(Double(total) * clamp01((t - IntroTimeline.scanStart) / max(0.1, doneAt - IntroTimeline.scanStart))), total: total)
                let view = ZStack {
                    IntroCanvas(t: t, icons: icons, logo: logo, timeline: tl, updates: updates, seenAt: seen, gather: gather)
                    IntroText(t: t, timeline: tl, found: icons.count, progress: prog, updates: updates.count,
                              total: max(total, icons.count), primary: {}, secondary: {})
                }
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark)
                let r = ImageRenderer(content: view)
                r.scale = 2
                if let cg = r.cgImage {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(String(format: "f%04d.png", n)))
                }
                n += 1
                t += 1 / fps
            }
            print("frames \(n) icons \(icons.count) updates \(updates.count) apps \(total) check \(String(format: "%.1f", checkSeconds))s")
            exit(0)
        }
        NSApplication.shared.run()
        return true
    }
}
