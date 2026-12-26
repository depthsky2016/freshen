import SwiftUI
import AppKit
import CoreImage
import UpkeepCore

// 第一次打开（第二十九轮，12-25；前身是 12-05 作者「安装之后的启动是不是可以有一个很酷炫的动画，让用户理解产品价值和提升惊喜感」）。
// 开场就在「这台 Mac」里发生，不另起一屏：
// 1. 正中亮起用户自己的 Mac 和壁纸，装着的 App 从屏幕里出来，散在四周，先是灰的；
// 2. 真的在查，查到一个亮一个，有新版本的带一圈绿；
// 3. 查完，要换新版本的落进侧栏的「更新」，跟着开机启动的落进「启动」，其余的收回电脑里；
// 4. 落定以后就是首页本身，正中一个「焕新这台 Mac」。
// 动画就是第一次检查的等待时间；随时可以跳过；只放一次，帮助菜单里能再看。

/// 开场要画的一个 App 图标：彩色和灰色两份，预先画好。
struct IntroIcon: Identifiable, @unchecked Sendable {
    let id: String          // 路径
    let color: CGImage
    let gray: CGImage
}

@MainActor
enum IntroData {
    static let seenKey = "introSeen.v1"

    static var isFirst: Bool { !UserDefaults.standard.bool(forKey: seenKey) && !Env.snapshot }
    /// 开了「减弱动态效果」的不放动画，其余和别人一样
    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func markSeen() { UserDefaults.standard.set(true, forKey: seenKey) }

    /// 「应用程序」里的第三方 App 的路径（不含 Apple 自带），顺序打散但每次一样
    nonisolated static func paths(limit: Int) -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        for dir in ["/Applications", NSHomeDirectory() + "/Applications"] {
            for n in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where n.hasSuffix(".app") {
                let p = dir + "/" + n
                let bid = NSDictionary(contentsOfFile: p + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String ?? ""
                if !bid.hasPrefix("com.apple.") { out.append(p) }
            }
        }
        // 按路径的简单哈希排，同一开发者的图标不挤在一起
        func h(_ s: String) -> UInt64 { s.utf8.reduce(1469598103934665603) { ($0 ^ UInt64($1)) &* 1099511628211 } }
        return Array(out.sorted { h($0) < h($1) }.prefix(limit))
    }

    nonisolated static let ci = CIContext(options: [.useSoftwareRenderer: false])

    static func icon(for path: String) -> IntroIcon? { source(path).flatMap { make(path, $0) } }

    /// 系统图标在主线程取，缩放和去色可以放后台
    static func source(_ path: String) -> CGImage? {
        var r = CGRect(x: 0, y: 0, width: 112, height: 112)
        return NSWorkspace.shared.icon(forFile: path).cgImage(forProposedRect: &r, context: nil, hints: nil)
    }

    nonisolated static func make(_ path: String, _ src: CGImage) -> IntroIcon? {
        let px = 112
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: px, height: px))
        guard let color = ctx.makeImage() else { return nil }
        let input = CIImage(cgImage: color), f = CIFilter(name: "CIColorControls")!
        f.setValue(input, forKey: kCIInputImageKey)
        f.setValue(0.0, forKey: kCIInputSaturationKey)
        f.setValue(-0.08, forKey: kCIInputBrightnessKey)
        guard let out = f.outputImage, let gray = ci.createCGImage(out, from: input.extent) else { return nil }
        return IntroIcon(id: path, color: color, gray: gray)
    }
}

func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }
func easeOut(_ x: Double) -> Double { let p = clamp01(x); return 1 - pow(1 - p, 3) }
func easeInOut(_ x: Double) -> Double { let p = clamp01(x); return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2 }
func easeOutBack(_ x: Double) -> Double {
    let p = clamp01(x), c1 = 1.4, c3 = c1 + 1
    return 1 + c3 * pow(p - 1, 3) + c1 * pow(p - 1, 2)
}
func lerp(_ a: Double, _ b: Double, _ p: Double) -> Double { a + (b - a) * p }

// MARK: - 开场的进度

@MainActor
final class FirstLook: ObservableObject {
    /// 至少放这么久再落定，太快了看不清；一直没查完的到这时候先放人进去，页面上照常显示进度
    static let minShow = 4.2, maxShow = 40.0
    /// 落定用多久
    nonisolated static let landFor = 1.45
    nonisolated static let iconLimit = 120
    /// 出图核对：停在哪一刻，第 5 秒开始落定
    static var fixedT: Double?

    @Published private(set) var icons: [IntroIcon] = []
    /// 落定时要用、但没散在外面的
    @Published private(set) var extra: [String: IntroIcon] = [:]
    @Published private(set) var landAt: Double?
    private(set) var start = Date()
    private(set) var born: [String: Double] = [:]
    var seenAt: [String: Double] = [:]

    /// 一共会出来几个：位子按总数一次排好，图标一批批到的时候不挪窝
    private var total = 0
    private var laid: (n: Int, size: CGSize, mac: CGRect, at: [CGPoint], icon: CGFloat)?
    func slots(_ size: CGSize, _ mac: CGRect) -> (at: [CGPoint], icon: CGFloat) {
        if landing, let l = laid { return (l.at, l.icon) }   // 落定时电脑让位给侧栏，散着的图标不跟着跳
        let n = max(total, icons.count)
        if let l = laid, l.n == n, l.size == size, l.mac == mac { return (l.at, l.icon) }
        let s = FirstLookCanvas.slots(n, size: size, mac: mac)
        laid = (n, size, mac, s.at, s.icon)
        return s
    }

    var landing: Bool { landAt != nil }
    func t(_ now: Date) -> Double { FirstLook.fixedT ?? now.timeIntervalSince(start) }

    func begin() {
        start = Date(); landAt = nil; seenAt = [:]; born = [:]; icons = []; extra = [:]; laid = nil
        HangWatch.log.notice("mark intro_begin")
        guard FirstLook.fixedT != nil else { return }
        let l = IntroData.paths(limit: FirstLook.iconLimit)
        icons = l.compactMap(IntroData.icon)
        total = l.count
        for (i, p) in l.enumerated() { born[p] = 0.9 + Double(i) * 0.012; seenAt[p] = 2.2 + Double((i * 37) % 100) / 100 * 2.6 }
    }

    /// 图标一个个取，取一批放出来一批，不把主线程占住
    func loadIcons() async {
        let l = await Task.detached(priority: .userInitiated) { IntroData.paths(limit: FirstLook.iconLimit) }.value
        total = l.count
        try? await Task.sleep(nanoseconds: 500_000_000)   // 先让电脑亮起来
        for from in stride(from: 0, to: l.count, by: 5) {
            if Task.isCancelled { return }
            var raw: [(String, CGImage)] = []
            // 从磁盘读一个要十来毫秒，读一个让一下，动画不掉帧
            for p in l[from..<min(from + 5, l.count)] { if let g = IntroData.source(p) { raw.append((p, g)) }; try? await Task.sleep(nanoseconds: 6_000_000) }
            let made = await Task.detached(priority: .userInitiated) { raw.compactMap { IntroData.make($0.0, $0.1) } }.value
            let now = t(Date())
            for (i, ic) in made.enumerated() { born[ic.id] = now + 0.02 + Double(i) * 0.012 }
            icons += made
        }
    }

    func saw(_ live: [String: Bool]) {
        let now = t(Date())
        for p in live.keys where seenAt[p] == nil { seenAt[p] = now }
    }

    func land(_ paths: [String]) {
        let have = Set(icons.map(\.id))
        for p in paths where !have.contains(p) { extra[p] = IntroData.icon(for: p) }
        landAt = FirstLook.fixedT == nil ? t(Date()) : 5
        HangWatch.log.notice("mark intro_land")
    }
}

extension Model {
    /// 帮助菜单「再看一遍开场」
    func replayIntro() {
        guard !showIntro else { return }
        macPart = nil; goToPage = .mac; replaying = true
        withAnimation(.easeOut(duration: 0.25)) { showIntro = true }
    }
}

// MARK: - 落点：正中那台电脑、侧栏里的每一行

struct LandingKey: PreferenceKey {
    static let mac = "mac"
    static func dock(_ p: HomePage) -> String { "dock.\(p)" }
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue()) { a, _ in a } }
}

extension View {
    func landing(_ id: String, _ on: Bool) -> some View { anchorPreference(key: LandingKey.self, value: .bounds) { on ? [id: $0] : [:] } }
}

// MARK: - 画面

/// 铺满整个窗口的那一层：图标散在四周，落定时飞进侧栏
struct IntroLayer: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var tick = CheckTick.shared
    @ObservedObject var look: FirstLook
    let at: [String: CGRect]
    var body: some View {
        if let mac = at[LandingKey.mac] {
            FirstLookCanvas(look: look, updates: Set(model.sortedUpdates.map(\.result.app.path)).union(tick.live.filter(\.value).map(\.key)), mac: mac, targets: targets)
        }
    }
    var targets: [String: CGRect] {
        var out: [String: CGRect] = [:]
        if let r = at[LandingKey.dock(.startup)] { for w in model.startupToOffer.prefix(24) { if let p = w.path { out[p] = r } } }
        if let r = at[LandingKey.dock(.updates)] { for u in model.sortedUpdates.prefix(24) { out[u.result.app.path] = r } }
        return out
    }
}

struct FirstLookCanvas: View {
    @ObservedObject var look: FirstLook
    /// 有新版本的
    let updates: Set<String>
    let mac: CGRect
    let targets: [String: CGRect]

    var body: some View {
        SwiftUI.TimelineView(.animation(minimumInterval: 1 / 60, paused: FirstLook.fixedT != nil)) { c in
            Canvas { ctx, size in draw(&ctx, size, look.t(c.date)) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// 电脑四周的位子：黄金角往外排，避开电脑、上面两行字和窗口边
    static func slots(_ n: Int, size: CGSize, mac: CGRect) -> (at: [CGPoint], icon: CGFloat) {
        guard n > 0 else { return ([], 0) }
        let c = CGPoint(x: mac.midX, y: mac.midY)
        let words = CGRect(x: mac.midX - 330, y: 0, width: 660, height: mac.minY - 6)
        let below = CGRect(x: mac.midX - 190, y: mac.maxY, width: 380, height: 78)   // 进度条
        var gap = 64.0
        while true {
            let icon = min(54, gap * 0.78), edge = icon / 2 + 10
            let room = CGRect(origin: .zero, size: size).insetBy(dx: edge, dy: edge)
            let away = icon / 2 + 8
            var out: [CGPoint] = []
            var i = 0
            while out.count < n, i < 4000 {
                let r = gap / 1.77 * sqrt(Double(i) + 0.5), a = Double(i) * .pi * (3 - sqrt(5))
                let p = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
                if room.contains(p), !mac.insetBy(dx: -away, dy: -away).contains(p), !words.insetBy(dx: -away, dy: -away).contains(p),
                   !below.insetBy(dx: -away, dy: -away).contains(p) { out.append(p) }
                i += 1
            }
            if out.count == n || gap < 34 { return (out, icon) }
            gap -= 2
        }
    }

    func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let (at, side) = look.slots(size, mac)
        // 屏幕中间，图标从这里出来、也收回这里
        let home = CGPoint(x: mac.midX, y: mac.minY + mac.height * 0.44)
        let land = look.landAt.map { t - $0 } ?? -1
        var order = 0
        for (i, ic) in look.icons.enumerated() where i < at.count {
            let b = look.born[ic.id] ?? 0
            guard t >= b else { continue }
            let out = easeOutBack((t - b) / 0.8)
            var p = CGPoint(x: lerp(home.x, at[i].x, out), y: lerp(home.y, at[i].y, out) + sin(t * 1.1 + Double(i) * 0.7) * 2.5 * clamp01(t - b - 0.8))
            var s = Double(side) * lerp(0.2, 1, easeOut((t - b) / 0.6))
            var alpha = clamp01((t - b) / 0.25)
            var lit = look.seenAt[ic.id].map { easeOut((t - $0) / 0.4) } ?? 0
            var ring = updates.contains(ic.id) ? lit : 0
            if land >= 0 {
                lit = max(lit, easeOut(land / 0.25))
                if let to = targets[ic.id] {
                    let k = easeInOut((land - 0.2 - Double(order % 16) * 0.025) / 0.8); order += 1
                    p = CGPoint(x: lerp(p.x, to.midX, k), y: lerp(p.y, to.midY, k) - sin(k * .pi) * 26)
                    s = lerp(s, to.width * 0.5, k); ring *= 1 - k; alpha *= 1 - clamp01((k - 0.86) / 0.14)
                } else {
                    let k = easeInOut((land - Double((i * 37) % 100) / 100 * 0.3) / 0.75)
                    p = CGPoint(x: lerp(p.x, home.x, k), y: lerp(p.y, home.y, k))
                    s *= lerp(1, 0.16, k); alpha *= 1 - clamp01((k - 0.72) / 0.28); ring *= 1 - k
                }
            }
            paint(&ctx, ic, p, s, alpha, lit, ring)
        }
        // 没散在外面的，落定时从屏幕里直接飞过去
        if land >= 0 {
            for (n, id) in look.extra.keys.sorted().enumerated() {
                guard let ic = look.extra[id], let to = targets[id] else { continue }
                let k = easeInOut((land - 0.2 - Double(n % 16) * 0.025) / 0.8)
                paint(&ctx, ic, CGPoint(x: lerp(home.x, to.midX, k), y: lerp(home.y, to.midY, k) - sin(k * .pi) * 26), lerp(10, to.width * 0.5, k), clamp01(k * 5) * (1 - clamp01((k - 0.86) / 0.14)), 1, 0)
            }
        }
    }

    func paint(_ ctx: inout GraphicsContext, _ ic: IntroIcon, _ p: CGPoint, _ s: Double, _ alpha: Double, _ lit: Double, _ ring: Double) {
        guard alpha > 0.01 else { return }
        let r = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
        if ring > 0.01 {
            let path = Path(roundedRect: r.insetBy(dx: -s * 0.03, dy: -s * 0.03), cornerRadius: s * 0.27, style: .continuous)
            ctx.opacity = alpha * ring
            ctx.fill(path, with: .color(UP.accent.opacity(0.18))); ctx.stroke(path, with: .color(UP.accent), lineWidth: 2)
        }
        if lit < 1 { ctx.opacity = alpha * 0.42 * (1 - lit); ctx.draw(Image(decorative: ic.gray, scale: 2), in: r) }
        ctx.opacity = alpha * lit
        ctx.draw(Image(decorative: ic.color, scale: 2), in: r)
        ctx.opacity = 1
    }
}
