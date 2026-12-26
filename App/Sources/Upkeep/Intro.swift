import SwiftUI
import AppKit
import CoreImage
import UpkeepCore

// 第一次打开（第四十五轮，12-26 作者「做好新用户的启动引导和那个酷炫的特效」；最早是 12-05「安装之后的启动是不是可以有一个很酷炫的动画，让用户理解产品价值和提升惊喜感」）。
// 开场就在「这台 Mac」里发生，不另起一屏：
// 1. 窗口先暗下来，正中亮起用户自己的 Mac，他壁纸的颜色照在四周；
// 2. 装着的 App 从屏幕里出来，绕着电脑转，有的从后面过，有的从前面过。真的在查，查到一个亮一个，有新版本的带一圈绿；
// 3. 查完，要换新版本的飞进侧栏的「更新」，跟着开机启动的飞进「开机启动」，其余的卷回屏幕里；
// 4. 屏幕里推开一圈光，光过的地方就是首页本身，正中一个「焕新这台 Mac」。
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
        f.setValue(0.12, forKey: kCIInputSaturationKey)
        f.setValue(-0.3, forKey: kCIInputBrightnessKey)   // 台上是暗的，没查到的像没通电
        f.setValue(0.75, forKey: kCIInputContrastKey)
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
    static let minShow = 4.8, maxShow = 40.0
    /// 落定用多久
    nonisolated static let landFor = 1.9
    nonisolated static let iconLimit = 60
    /// 出图核对：停在哪一刻，第 5 秒开始落定
    static var fixedT: Double?

    @Published private(set) var icons: [IntroIcon] = []
    /// 落定时要用、但没散在外面的
    @Published private(set) var extra: [String: IntroIcon] = [:]
    @Published private(set) var landAt: Double?
    /// 屏幕亮了
    @Published private(set) var up = false
    private(set) var start = Date()
    private(set) var born: [String: Double] = [:]
    var seenAt: [String: Double] = [:]

    /// 一共会出来几个：位子按总数一次排好，图标一批批到的时候不挪窝
    private var total = 0
    /// 每个图标在哪一圈、那一圈的什么位置
    func seats() -> [Orbit.Seat] {
        let n = max(total, icons.count)
        if seated.count != n { seated = Orbit.seats(n) }
        return seated
    }
    private var seated: [Orbit.Seat] = []

    var landing: Bool { landAt != nil }
    func t(_ now: Date) -> Double { FirstLook.fixedT ?? now.timeIntervalSince(start) }

    func begin() {
        start = Date(); landAt = nil; seenAt = [:]; born = [:]; icons = []; extra = [:]; seated = []
        HangWatch.log.notice("mark intro_begin")
        up = FirstLook.fixedT.map { $0 > 0.5 } ?? false
        if FirstLook.fixedT == nil { withAnimation(.easeOut(duration: 1.0).delay(0.25)) { up = true } }
        guard FirstLook.fixedT != nil else { return }
        let l = IntroData.paths(limit: FirstLook.iconLimit)
        icons = l.compactMap(IntroData.icon)
        total = l.count
        for (i, p) in l.enumerated() { born[p] = 0.9 + Double(i) * 0.02; seenAt[p] = 2.2 + Double((i * 37) % 100) / 100 * 2.6 }
    }

    /// 图标一个个取，取一批放出来一批，不把主线程占住
    func loadIcons() async {
        let l = await Task.detached(priority: .userInitiated) { IntroData.paths(limit: FirstLook.iconLimit) }.value
        total = l.count
        try? await Task.sleep(nanoseconds: 900_000_000)   // 先让电脑亮起来
        for from in stride(from: 0, to: l.count, by: 5) {
            if Task.isCancelled { return }
            var raw: [(String, CGImage)] = []
            // 从磁盘读一个要十来毫秒，读一个让一下，动画不掉帧
            for p in l[from..<min(from + 5, l.count)] { if let g = IntroData.source(p) { raw.append((p, g)) }; try? await Task.sleep(nanoseconds: 6_000_000) }
            let made = await Task.detached(priority: .userInitiated) { raw.compactMap { IntroData.make($0.0, $0.1) } }.value
            let now = t(Date())
            for (i, ic) in made.enumerated() { born[ic.id] = now + 0.02 + Double(i) * 0.02 }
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
    /// 第一次打开：放开场；开了「减弱动态效果」的直接摆上手三步
    func greet() {
        guard IntroData.isFirst else { return }
        firstVisit = true
        if IntroData.still { IntroData.markSeen(); FirstSteps.shared.begin() } else { replaying = false; showIntro = true }
    }
    /// 有新版本的都进「更新」：能直接换的在前，要他挑的也算
    func landUpdates(_ live: [String: Bool]) -> [String] {
        let ready = sortedUpdates.map(\.result.app.path), have = Set(ready)
        return Array((ready + live.filter(\.value).keys.sorted().filter { !have.contains($0) }).prefix(30))
    }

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

/// 图标绕着电脑转的几圈
enum Orbit {
    struct Seat { let ring: Int, angle: Double, lift: Double }
    static let rings = 3
    /// 外圈长，多坐几个
    static func seats(_ n: Int) -> [Seat] {
        guard n > 0 else { return [] }
        let share = [0.26, 0.33, 0.41], use = n < 12 ? 1 : n < 30 ? 2 : 3
        let sum = share.prefix(use).reduce(0, +)
        var count = share.prefix(use).map { Int(Double(n) * $0 / sum) }
        count[use - 1] += n - count.reduce(0, +)
        // 三圈轮着发，先出来的不会全在里圈
        var next = [Int](repeating: 0, count: use), out: [Seat] = []
        while out.count < n {
            for r in 0..<use where next[r] < count[r] && out.count < n {
                let k = next[r]; next[r] += 1
                // 黄金分割跳着坐：头几个就铺满一圈
                let spot = (k * 7) % max(1, count[r]), at = count[r] % 7 == 0 ? k : spot
                out.append(Seat(ring: r + (rings - use), angle: Double(at) / Double(count[r]) * 2 * .pi + Double(r) * 0.9, lift: Double((k * 53 + r * 31) % 100) / 100 - 0.5))
            }
        }
        return out
    }
    /// 圈的半宽、半高和中心
    static func radius(_ ring: Int, _ size: CGSize, _ mac: CGRect) -> CGSize {
        let far = max(mac.width * 0.72, min(size.width / 2 - 44, mac.width * 1.02)), near = mac.width * 0.6
        let w = near + (far - near) * Double(ring) / Double(rings - 1)
        return CGSize(width: w, height: w * (0.2 + Double(ring) * 0.075))   // 外圈张得开，三圈错开，图标不叠成堆
    }
    static func center(_ mac: CGRect) -> CGPoint { CGPoint(x: mac.midX, y: mac.midY + mac.height * 0.14) }
    /// 屏幕中间，图标从这里出来、也收回这里
    static func home(_ mac: CGRect) -> CGPoint { CGPoint(x: mac.midX, y: mac.minY + mac.height * 0.44) }
}

/// 暗下来的窗口：他壁纸的颜色从电脑后面照出来。落定时从屏幕中间被一圈光推开，底下就是首页
struct IntroStage: View {
    @ObservedObject var look: FirstLook
    @ObservedObject private var scene = MacScene.shared
    let mac: CGRect
    @State private var up = FirstLook.fixedT != nil

    var body: some View {
        GeometryReader { g in
            let home = Orbit.home(mac)
            ZStack {
                LinearGradient(colors: [Color(red: 0.045, green: 0.075, blue: 0.08), Color(red: 0.02, green: 0.035, blue: 0.04)], startPoint: .top, endPoint: .bottom)
                if let w = scene.glow {
                    Image(nsImage: w).resizable().frame(width: mac.width * 2.3, height: mac.height * 2.3).opacity(up ? 0.85 : 0).position(x: mac.midX, y: mac.midY - mac.height * 0.04)
                    // 桌面上映着的那一片
                    Image(nsImage: w).resizable().frame(width: mac.width * 1.7, height: mac.height * 0.5).opacity(up ? 0.8 : 0).position(x: mac.midX, y: mac.maxY + 10)
                }
                RadialGradient(colors: [.clear, .black.opacity(0.55)], center: .init(x: mac.midX / max(1, g.size.width), y: mac.midY / max(1, g.size.height)), startRadius: mac.width * 0.55, endRadius: max(g.size.width, g.size.height) * 0.72)
            }
            .frame(width: g.size.width, height: g.size.height)
            .mask {
                if look.landing {
                    SwiftUI.TimelineView(.animation(minimumInterval: 1 / 60, paused: FirstLook.fixedT != nil)) { c in
                        let e = IntroWave.edge(look, c.date, g.size)
                        RadialGradient(colors: [.clear, .black], center: .init(x: home.x / max(1, g.size.width), y: home.y / max(1, g.size.height)), startRadius: max(0, e - 130), endRadius: max(1, e))
                    }
                } else { Color.black }
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 1.4).delay(0.15)) { up = true } }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

enum IntroWave {
    /// 那一圈光推到多远
    @MainActor static func edge(_ look: FirstLook, _ now: Date, _ size: CGSize) -> Double {
        let land = look.landAt.map { look.t(now) - $0 } ?? 0
        return easeInOut((land - 0.35) / 1.15) * (hypot(size.width, size.height) + 140)
    }
}

/// 开场那几秒窗口用深色，标题栏跟着一起暗；落定就还给系统
struct StageWindow: NSViewRepresentable {
    let dark: Bool
    final class V: NSView {
        var dark = false { didSet { paint() } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); paint() }
        func paint() { guard !Env.snapshot, let w = window else { return }; let want = dark ? NSAppearance(named: .darkAqua) : nil; if w.appearance?.name != want?.name { w.appearance = want } }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.dark = dark; return v }
    func updateNSView(_ v: V, context: Context) { if v.dark != dark { v.dark = dark } }
}

/// 开场叠在窗口上的几层：电脑前面过的图标、电脑后面过的图标和暗下来的底、窗口外观
struct IntroStageLayers: ViewModifier {
    @ObservedObject var look: FirstLook
    let on: Bool
    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(LandingKey.self) { layer($0, front: true) }
            .backgroundPreferenceValue(LandingKey.self) { layer($0, front: false) }
            .background { StageWindow(dark: on && !look.landing) }
    }
    @ViewBuilder func layer(_ spots: [String: Anchor<CGRect>], front: Bool) -> some View {
        if on { GeometryReader { g in IntroLayer(look: look, at: spots.mapValues { g[$0] }, front: front) }.allowsHitTesting(false).transition(.opacity) }
    }
}

/// 图标那一层。front：从电脑前面过的；另一半画在电脑后面
struct IntroLayer: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var tick = CheckTick.shared
    @ObservedObject var look: FirstLook
    let at: [String: CGRect]
    let front: Bool
    var body: some View {
        if let mac = at[LandingKey.mac] {
            ZStack {
                if !front { IntroStage(look: look, mac: mac) }
                FirstLookCanvas(look: look, updates: Set(model.sortedUpdates.map(\.result.app.path)).union(tick.live.filter(\.value).map(\.key)), mac: mac, targets: targets, front: front)
            }
        }
    }
    var targets: [String: CGRect] {
        var out: [String: CGRect] = [:]
        if let r = at[LandingKey.dock(.startup)] { for w in model.startupToOffer.prefix(24) { if let p = w.path { out[p] = r } } }
        if let r = at[LandingKey.dock(.updates)] { for p in model.landUpdates(tick.live) { out[p] = r } }
        return out
    }
}

struct FirstLookCanvas: View {
    @ObservedObject var look: FirstLook
    /// 有新版本的
    let updates: Set<String>
    let mac: CGRect
    let targets: [String: CGRect]
    let front: Bool

    var body: some View {
        SwiftUI.TimelineView(.animation(minimumInterval: 1 / 60, paused: FirstLook.fixedT != nil)) { c in
            Canvas { ctx, size in draw(&ctx, size, look.t(c.date), c.date) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    struct Sprite { var ic: IntroIcon, p: CGPoint, s: Double, alpha: Double, lit: Double, ring: Double, pop: Double, depth: Double, tail: [CGPoint] }

    /// 飞向侧栏的那条弧线
    func path(_ a: CGPoint, _ b: CGPoint, _ k: Double) -> CGPoint {
        let c = CGPoint(x: (a.x + b.x) / 2, y: min(a.y, b.y) - 70), u = 1 - k
        return CGPoint(x: u * u * a.x + 2 * u * k * c.x + k * k * b.x, y: u * u * a.y + 2 * u * k * c.y + k * k * b.y)
    }

    func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double, _ now: Date) {
        let seats = look.seats(), home = Orbit.home(mac), mid = Orbit.center(mac)
        let land = look.landAt.map { t - $0 } ?? -1
        let base = min(54, max(34, mac.width * 0.082))
        var all: [Sprite] = [], order = 0
        for (i, ic) in look.icons.enumerated() where i < seats.count {
            let b = look.born[ic.id] ?? 0, seat = seats[i]
            guard t >= b else { continue }
            let rad = Orbit.radius(seat.ring, size, mac)
            let to = targets[ic.id]
            // 卷回屏幕：越转越快，越转越近
            let back = land >= 0 && to == nil ? clamp01((land - Double((i * 37) % 100) / 100 * 0.25) / 0.8) : 0
            let pull = back * back * back
            let turn = t * (0.26 - Double(seat.ring) * 0.045) + pow(back, 2) * 2.6 - (1 - easeOut((t - b) / 1.3)) * 1.5
            let a = seat.angle + turn, d = sin(a)     // d：1 在最前，-1 在最后
            let out = easeOutBack((t - b) / 1.05) * (1 - pull)
            let rest = CGPoint(x: mid.x + cos(a) * rad.width, y: mid.y + d * rad.height + seat.lift * mac.height * 0.05 + sin(t * 0.9 + Double(i)) * 3)
            var p = CGPoint(x: lerp(home.x, rest.x, out), y: lerp(home.y, rest.y, out))
            var s = base * lerp(0.58, 1.18, (d + 1) / 2) * lerp(0.18, 1, clamp01(out))
            var alpha = clamp01((t - b) / 0.25) * lerp(0.55, 1, clamp01((d + 1) / 1.1)) * (1 - clamp01((back - 0.86) / 0.14))
            let since = look.seenAt[ic.id].map { t - max($0, b + 0.5) } ?? -1
            var lit = easeOut(since / 0.35), ring = updates.contains(ic.id) ? lit : 0, tail: [CGPoint] = []
            let pop = since > 0 && since < 0.6 ? sin(since / 0.6 * .pi) : 0
            var fore = d >= 0
            if land >= 0 { lit = max(lit, easeOut(land / 0.25)) }
            if land >= 0, let to {
                let raw = (land - 0.3 - Double(order % 24) * 0.03) / 0.85; order += 1
                let k = easeInOut(raw), end = CGPoint(x: to.midX, y: to.midY)
                if !fore { alpha *= max(0.0001, clamp01(land / 0.2)) }
                fore = true
                if k > 0.02, k < 0.99 { tail = (1...7).map { path(p, end, max(0, easeInOut(raw - Double($0) * 0.035))) } }
                p = path(p, end, k); s = lerp(s, to.width * 0.55, k); ring *= 1 - k; alpha *= 1 - clamp01((k - 0.93) / 0.07)
            }
            guard fore == front, alpha > 0.01 else { continue }
            all.append(Sprite(ic: ic, p: p, s: s * (1 + pop * 0.28), alpha: alpha, lit: lit, ring: ring, pop: pop, depth: d, tail: tail))
        }
        if front, land >= 0 {
            // 没散在外面的，落定时从屏幕里直接飞过去
            for (n, id) in look.extra.keys.sorted().enumerated() {
                guard let ic = look.extra[id], let to = targets[id] else { continue }
                let raw = (land - 0.3 - Double(n % 24) * 0.03) / 0.85, k = easeInOut(raw), end = CGPoint(x: to.midX, y: to.midY)
                guard k > 0.01, k < 0.995 else { continue }
                all.append(Sprite(ic: ic, p: path(home, end, k), s: lerp(12, to.width * 0.55, k), alpha: clamp01(k * 6) * (1 - clamp01((k - 0.93) / 0.07)), lit: 1, ring: 0, pop: 0, depth: 2,
                                  tail: (1...7).map { path(home, end, max(0, easeInOut(raw - Double($0) * 0.035))) }))
            }
            wave(&ctx, size, now, land)
        }
        for v in all.sorted(by: { $0.depth < $1.depth }) { paint(&ctx, v) }
        if front, land > 0 { arrive(&ctx, land) }
    }

    /// 推开的那一圈光的边
    func wave(_ ctx: inout GraphicsContext, _ size: CGSize, _ now: Date, _ land: Double) {
        let e = IntroWave.edge(look, now, size), home = Orbit.home(mac)
        // 先从屏幕里亮一下
        let flash = sin(clamp01((land - 0.15) / 0.75) * .pi)
        if flash > 0.01 {
            let r = mac.width * 0.42
            ctx.opacity = flash * 0.75
            ctx.fill(Path(ellipseIn: CGRect(x: home.x - r, y: home.y - r, width: r * 2, height: r * 2)), with: .radialGradient(Gradient(colors: [.white, Color(red: 0.62, green: 1, blue: 0.87).opacity(0.5), .clear]), center: home, startRadius: 0, endRadius: r))
        }
        guard e > 20 else { ctx.opacity = 1; return }
        let fade = 1 - clamp01((land - 1.1) / 0.5), c = Color(red: 0.55, green: 1, blue: 0.85)
        ctx.opacity = 0.55 * fade
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(Gradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: max(0, 1 - 170 / max(e + 30, 171))), .init(color: c.opacity(0.75), location: max(0.01, 1 - 60 / max(e + 30, 171))), .init(color: .clear, location: 1)]), center: home, startRadius: 0, endRadius: e + 30))
        ctx.opacity = 1
    }

    /// 飞到侧栏那一行，那一格亮一下
    func arrive(_ ctx: inout GraphicsContext, _ land: Double) {
        var spots: [CGRect] = []
        for r in targets.values where !spots.contains(r) { spots.append(r) }
        for r in spots {
            let k = clamp01((land - 1.05) / 0.75)
            guard k > 0, k < 1 else { continue }
            let w = r.width * lerp(0.7, 2.3, easeOut(k))
            ctx.opacity = (1 - k) * 0.8
            ctx.stroke(Path(ellipseIn: CGRect(x: r.midX - w / 2, y: r.midY - w / 2, width: w, height: w)), with: .color(UP.accent), lineWidth: 2.5 * (1 - k) + 0.5)
        }
        ctx.opacity = 1
    }

    func paint(_ ctx: inout GraphicsContext, _ v: Sprite) {
        let r = CGRect(x: v.p.x - v.s / 2, y: v.p.y - v.s / 2, width: v.s, height: v.s)
        // 身后拖着的那道光，越往后越细
        var last = v.p
        for (n, q) in v.tail.enumerated() {
            ctx.opacity = v.alpha * (1 - Double(n) / 7) * 0.55
            ctx.stroke(Path { $0.move(to: last); $0.addLine(to: q) }, with: .color(Color(red: 0.4, green: 0.93, blue: 0.75)), style: StrokeStyle(lineWidth: v.s * 0.32 * (1 - Double(n) / 8), lineCap: .round))
            last = q
        }
        if v.pop > 0.01 {
            let w = v.s * 1.9
            ctx.opacity = v.alpha * v.pop * 0.6
            ctx.fill(Path(ellipseIn: CGRect(x: v.p.x - w / 2, y: v.p.y - w / 2, width: w, height: w)), with: .radialGradient(Gradient(colors: [.white.opacity(0.9), .clear]), center: v.p, startRadius: 0, endRadius: w / 2))
        }
        if v.ring > 0.01 {
            let path = Path(roundedRect: r.insetBy(dx: -v.s * 0.02, dy: -v.s * 0.02), cornerRadius: v.s * 0.27, style: .continuous), w = v.s * 1.9
            ctx.opacity = v.alpha * v.ring * 0.75
            ctx.fill(Path(ellipseIn: CGRect(x: v.p.x - w / 2, y: v.p.y - w / 2, width: w, height: w)), with: .radialGradient(Gradient(colors: [Color(red: 0.2, green: 0.95, blue: 0.68).opacity(0.75), .clear]), center: v.p, startRadius: v.s * 0.3, endRadius: w / 2))
            ctx.opacity = v.alpha * v.ring
            ctx.stroke(path, with: .color(Color(red: 0.35, green: 0.95, blue: 0.72)), lineWidth: max(1.5, v.s * 0.05))
        }
        if v.lit < 1 { ctx.opacity = v.alpha * 0.92 * (1 - v.lit); ctx.draw(Image(decorative: v.ic.gray, scale: 2), in: r) }
        ctx.opacity = v.alpha * v.lit
        ctx.draw(Image(decorative: v.ic.color, scale: 2), in: r)
        ctx.opacity = 1
    }
}
