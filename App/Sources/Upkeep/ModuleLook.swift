import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

// 清爽的一套颜色（第三十八轮，12-26 作者「配色……还是稍微复杂了一点，没有那种清爽感」）。
// 白底、浅灰块、一个绿。绿只给能按的、勾上的、你在的那一页；颜色留给用户自己的 App 图标和壁纸。
// 前两稿：第三十六轮整页跟着模块变色，第三十七轮只统一了底，七种图标色、七种小字色和彩色柱子都还在。

extension HomePage {
    /// 一页里最重的那块绿：页头图标
    static var fresh: LinearGradient { LinearGradient(colors: [UP.dynamic(light: 0x2CC49A, dark: 0x2CC49A), UP.dynamic(light: 0x12A07B, dark: 0x12A07B)], startPoint: .top, endPoint: .bottom) }
    /// 侧栏用的线条图标
    var line: String { self == .system ? "macwindow" : glyph.replacingOccurrences(of: ".fill", with: "") }
    var glyph: String {
        switch self {
        case .updates: return "arrow.triangle.2.circlepath"
        case .startup: return "power"
        case .space: return "internaldrive.fill"
        case .speed: return "gauge.with.dots.needle.67percent"
        case .permissions: return "hand.raised.fill"
        case .tools: return "switch.2"
        case .addons: return "puzzlepiece.extension.fill"
        default: return "trash.fill"
        }
    }
}

/// 每页一件实物：铝和绿玻璃，和首页那台 Mac 是一种材料。原图 design/2026-12-26-完整模块/70/物件
enum Objects {
    private static var kept: [String: NSImage] = [:]
    static let folder: URL? = {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("Objects"), FileManager.default.fileExists(atPath: r.path) { return r }
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Objects")
        return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
    }()
    @MainActor static func image(_ n: String) -> NSImage? {
        if let k = kept[n] { return k }
        guard let u = folder?.appendingPathComponent(n + ".png"), let i = NSImage(contentsOf: u) else { return nil }
        kept[n] = i
        return i
    }
}
extension HomePage {
    var object: String? {
        switch self {
        case .updates: return "updates"
        case .startup: return "startup"
        case .space: return "space"
        case .speed: return "speed"
        case .permissions: return "permissions"
        case .uninstall: return "uninstall"
        case .tools: return "tools"
        case .addons: return "addons"
        default: return nil
        }
    }
}

/// 页面底：左上来一片柔光，和物件上的光是同一个方向
struct Ambient: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [UP.dynamic(light: 0xEDF3F3, dark: 0x202526), UP.dynamic(light: 0xE3EBEC, dark: 0x181C1D)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [UP.dynamic(light: 0xFFFFFF, dark: 0x33403F), UP.dynamic(light: 0xFFFFFF, dark: 0x33403F, lightAlpha: 0, darkAlpha: 0)], center: .init(x: 0.42, y: -0.05), startRadius: 0, endRadius: 760)
            RadialGradient(colors: [UP.dynamic(light: 0xBFE8DC, dark: 0x1D5546, lightAlpha: 0.55, darkAlpha: 0.5), UP.dynamic(light: 0xBFE8DC, dark: 0x1D5546, lightAlpha: 0, darkAlpha: 0)], center: .init(x: 1.02, y: 1.05), startRadius: 0, endRadius: 620)
        }
        .ignoresSafeArea().accessibilityHidden(true)
    }
}

/// 一块有厚度的料：没勾上是铝，勾上是绿玻璃。上沿接光，下沿压暗，玻璃的下半截透出一层亮
struct Slab: View {
    let radius: CGFloat, lit: Bool
    var body: some View {
        let s = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if lit {
                s.fill(LinearGradient(colors: [UP.dynamic(light: 0x9FE2CC, dark: 0x1F6F5A), UP.dynamic(light: 0x7FD5B9, dark: 0x1A5C4B), UP.dynamic(light: 0xA9EBD5, dark: 0x2A9A7B)], startPoint: .top, endPoint: .bottom))
                s.fill(LinearGradient(stops: [.init(color: .white.opacity(0.55), location: 0), .init(color: .white.opacity(0.12), location: 0.32), .init(color: .white.opacity(0), location: 0.33)], startPoint: .topLeading, endPoint: .bottomTrailing)).opacity(0.55)
                s.strokeBorder(LinearGradient(colors: [.white.opacity(0.9), UP.dynamic(light: 0x0E8F6E, dark: 0x5FE0BC, lightAlpha: 0.35, darkAlpha: 0.35)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
            } else {
                s.fill(LinearGradient(colors: [UP.dynamic(light: 0xFFFFFF, dark: 0x3A4142), UP.dynamic(light: 0xEEF2F2, dark: 0x2A3031), UP.dynamic(light: 0xDFE5E6, dark: 0x232829)], startPoint: .top, endPoint: .bottom))
                s.strokeBorder(LinearGradient(colors: [UP.dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, darkAlpha: 0.22), UP.dynamic(light: 0x6E7B7E, dark: 0xFFFFFF, lightAlpha: 0.25, darkAlpha: 0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
        }
        .compositingGroup().shadow(color: UP.dynamic(light: lit ? 0x0B705C : 0x26383C, dark: 0x000000, lightAlpha: lit ? 0.20 : 0.13, darkAlpha: 0.35), radius: 6, y: 3)
    }
}

/// 浮在底色上的一块：白，边上一道光，底下一层很轻的影
struct Plate: ViewModifier {
    var radius: CGFloat = 20
    func body(content: Content) -> some View {
        let s = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background {
                s.fill(UP.dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.78, darkAlpha: 0.065))
                    .overlay(s.strokeBorder(LinearGradient(colors: [UP.dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, darkAlpha: 0.2), UP.dynamic(light: 0x4A6266, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: UP.dynamic(light: 0x26383C, dark: 0x000000, lightAlpha: 0.08, darkAlpha: 0.25), radius: 14, y: 6)
        }
    }
}
extension View {
    func plate(_ r: CGFloat = 20) -> some View { modifier(Plate(radius: r)) }
    /// 滚动的内容在上下两头化掉，不用拿实底去挡
    func fadesOut(top: CGFloat = 14, bottom: CGFloat = 18) -> some View {
        mask { VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: top)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottom)
        } }
    }
}
