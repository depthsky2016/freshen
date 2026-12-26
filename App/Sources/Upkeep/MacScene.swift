import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CoreImage
import UpkeepCore

// 「这台 Mac」正中的那台电脑（第二十八轮 A，12-24 作者 选定）：用户自己的机型和颜色，屏幕上是他自己的壁纸。
// 画一次要几十毫秒，放在后台；换了壁纸、插拔显示器、给了权限后重画。

@MainActor
final class MacScene: ObservableObject {
    static let shared = MacScene()
    @Published private(set) var image: NSImage?
    /// 屏幕上的那张壁纸：侧栏的 macOS 一行、macOS 那页都用它
    @Published private(set) var wall: NSImage?
    /// 壁纸的颜色，化开成一团光：开场时照在电脑四周
    @Published private(set) var glow: NSImage?
    private var key = "", running = false, again: Bool?

    /// fullDisk：给过「读所有文件」，壁纸放在哪都能读
    func load(fullDisk: Bool) {
        let screen = NSScreen.screens.first
        let url = screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        let ok = url.map { MacPortrait.canRead($0.path, home: NSHomeDirectory(), fullDisk: fullDisk) } ?? false
        let date = ok ? (try? url?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0 : 0
        let k = "\(ok ? url!.path : "system")|\(date)"
        if running { again = fullDisk; return }   // 正在画的时候又来了，画完再看一次
        guard k != key else { return }
        let model = Env.sceneModel ?? MacScene.hardware(), wall = Env.sceneWall.map { URL(fileURLWithPath: $0) } ?? (ok ? url : nil)
        // 系统图标要在主线程取，取完交给后台画
        let own = Env.sceneModel == nil ? MacScene.cg(NSImage(named: NSImage.computerName)) : nil
        if Env.snapshot { key = k; image = MacScene.draw(model, own, wall); let p = MacScene.paper(wall, 900); self.wall = MacScene.wrap(p); glow = MacScene.wrap(MacScene.halo(p)); return }
        running = true
        Task.detached(priority: .userInitiated) {
            let i = MacScene.draw(model, own, wall), p = MacScene.paper(wall, 900), w = MacScene.wrap(p), h = MacScene.wrap(MacScene.halo(p))
            await MainActor.run {
                self.running = false; self.key = k
                defer { if let f = self.again { self.again = nil; self.load(fullDisk: f) } }
                withAnimation(self.image == nil ? .easeOut(duration: 0.25) : .easeInOut(duration: 0.6)) { self.image = i; self.wall = w; self.glow = h }
            }
        }
    }

    nonisolated static func draw(_ model: String, _ own: CGImage?, _ wall: URL?) -> NSImage? {
        let type = UTType(tag: model, tagClass: UTTagClass(rawValue: "com.apple.device-model-code"), conformingTo: nil)
        let kind = type?.identifier ?? ""
        guard let device = own ?? type.flatMap({ cg(NSWorkspace.shared.icon(for: $0)) }) else { return nil }
        let paper = paper(wall)
        if let s = MacPortrait.screen(of: device, light: kind.contains("imac")) { return wrap(MacPortrait.compose(device: device, screen: s, wallpaper: paper)) }
        // 没有屏幕的 Mac（mini、Studio、Pro）：旁边配一台显示器
        if !kind.contains("macbook"), !kind.contains("imac"),
           let d = cg(NSImage(contentsOfFile: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/com.apple.studio-display.icns")), let s = MacPortrait.screen(of: d, light: true) {
            return wrap(MacPortrait.compose(device: d, screen: s, wallpaper: paper, companion: device))
        }
        return wrap(MacPortrait.trimmed(device))
    }

    /// 小图上先裁成椭圆再化开，四边到头已经全透明
    nonisolated static func halo(_ wall: CGImage?) -> CGImage? {
        let w = 460, h = 300, ink = CGRect(x: 105, y: 72, width: 250, height: 156)
        guard let wall, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.addEllipse(in: ink); c.clip(); c.draw(wall, in: ink)
        guard let small = c.makeImage() else { return nil }
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        let out = CIImage(cgImage: small).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5, kCIInputBrightnessKey: 0.04]).applyingGaussianBlur(sigma: 30).cropped(to: all)
        return IntroData.ci.createCGImage(out, from: all)
    }

    nonisolated static func paper(_ wall: URL?, _ side: Int = 1800) -> CGImage? {
        wall.flatMap { MacPortrait.wallpaper($0, max: side) } ?? MacPortrait.wallpaper(URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic"), max: side)
    }
    nonisolated static func wrap(_ c: CGImage?) -> NSImage? { c.map { NSImage(cgImage: $0, size: NSSize(width: $0.width / 2, height: $0.height / 2)) } }
    nonisolated static func cg(_ i: NSImage?) -> CGImage? {
        var r = CGRect(x: 0, y: 0, width: 1024, height: 1024)
        return i?.cgImage(forProposedRect: &r, context: nil, hints: nil)
    }
    nonisolated static func hardware() -> String {
        var n = 0
        guard sysctlbyname("hw.model", nil, &n, nil, 0) == 0, n > 0 else { return "" }
        var b = [CChar](repeating: 0, count: n)
        return sysctlbyname("hw.model", &b, &n, nil, 0) == 0 ? String(cString: b) : ""
    }
}

/// 那台电脑。shine 变一次，一道光从屏幕上扫过去（焕新做完的时候）
struct MacPicture: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var scene = MacScene.shared
    var shine = 0
    /// 开场最先那一下，屏幕还没亮
    var dim = false
    @State private var sweep: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            // 还没画好时占住位置，画好了不跳
            if let i = scene.image {
                Image(nsImage: i).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .overlay {
                        if sweep > -1, sweep < 1 {
                            GeometryReader { g in
                                LinearGradient(colors: [.white.opacity(0), .white.opacity(0.55), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: g.size.width * 0.35, height: g.size.height * 1.6).rotationEffect(.degrees(18))
                                    .position(x: g.size.width * (0.5 + sweep), y: g.size.height / 2)
                            }
                            .mask { Image(nsImage: i).resizable().aspectRatio(contentMode: .fit) }
                        }
                    }
            } else { Color.clear.aspectRatio(1.72, contentMode: .fit) }
        }
        .brightness(dim ? -0.55 : 0).saturation(dim ? 0.2 : 1).scaleEffect(dim ? 0.93 : 1)
        .accessibilityHidden(true)
        .onAppear { reload() }
        .onChange(of: model.permissionAccess == .ready) { _, _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in reload() }
        .onChange(of: shine) { _, _ in
            guard !still else { return }
            sweep = -0.99
            withAnimation(.easeInOut(duration: 1.1)) { sweep = 1 }
        }
    }
    func reload() { scene.load(fullDisk: model.permissionAccess == .ready) }
}
