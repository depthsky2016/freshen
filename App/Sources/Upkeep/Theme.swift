// Upkeep 设计 token：恒量层（颜色、字体、圆角、间距）+ 结构层（卡片等）。界面代码只引用 UP.xxx。
import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformColor = UIColor
#endif

// MARK: - 第一层 · 恒量层

enum UP {
    /// 明暗自适应：浅色外观用 light，深色用 dark，随系统切换。
    static func dynamic(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) -> Color {
        func make(_ hex: UInt32, _ a: Double) -> PlatformColor {
            PlatformColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                          green: CGFloat((hex >> 8) & 0xFF) / 255,
                          blue: CGFloat(hex & 0xFF) / 255,
                          alpha: CGFloat(a))
        }
        #if os(macOS)
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? make(dark, darkAlpha) : make(light, lightAlpha)
        })
        #else
        return Color(uiColor: UIColor { tc in
            tc.userInterfaceStyle == .dark ? make(dark, darkAlpha) : make(light, lightAlpha)
        })
        #endif
    }

    // 颜色：语义命名（不要用「绿」「蓝」这种外观名），每个都写日夜两值
    static let accent      = dynamic(light: 0x0B8567, dark: 0x45CBA6)
    /// 大块的绿：按钮、勾、小点，比写字的亮一档
    static let accentBright = dynamic(light: 0x12A07B, dark: 0x2CC49A)
    static let page        = dynamic(light: 0xFFFFFF, dark: 0x1B1D1E)      // 主界面底色
    static let block       = dynamic(light: 0xF5F7F7, dark: 0xFFFFFF, darkAlpha: 0.055)   // 主界面上的一块
    static let picked      = dynamic(light: 0x12A57F, dark: 0x45CBA6, lightAlpha: 0.15, darkAlpha: 0.22)   // 勾上的那块
    static let accentSoft  = dynamic(light: 0x12A57F, dark: 0x45CBA6, lightAlpha: 0.10, darkAlpha: 0.16)
    static let onAccent    = dynamic(light: 0xFFFFFF, dark: 0x06201A)      // 强调色按钮上的文字
    static let warning     = dynamic(light: 0x9A5B00, dark: 0xE8A23A)
    static let danger      = dynamic(light: 0xC0392B, dark: 0xE5675B)
    static let background  = dynamic(light: 0xF6F4EC, dark: 0x141914)      // 屏底
    static let surface     = dynamic(light: 0xFFFFFF, dark: 0x1E251D)      // 卡面
    static let ink         = dynamic(light: 0x232A20, dark: 0xECF1E6)      // 正文墨色
    static let ink2        = dynamic(light: 0x4F5A45, dark: 0xB8C2AC)      // 次级文字
    static let line        = dynamic(light: 0x232A20, dark: 0xECF1E6, lightAlpha: 0.09, darkAlpha: 0.10)

    // 字体阶梯（Mac 偏小：正文 13；iOS 正文 17 起，按平台改）
    static let display   = Font.system(size: 28, weight: .semibold)
    static let title     = Font.system(size: 17, weight: .semibold)
    static let body      = Font.system(size: 13)
    static let secondary = Font.system(size: 12)
    static let caption   = Font.system(size: 11)

    // 圆角阶梯
    static let rSm: CGFloat = 8
    static let rMd: CGFloat = 12
    static let rLg: CGFloat = 18

    // 间距栅格（4pt）
    static let s4: CGFloat = 4
    static let s8: CGFloat = 8
    static let s12: CGFloat = 12
    static let s16: CGFloat = 16
    static let s20: CGFloat = 20
    static let s24: CGFloat = 24
}

// MARK: - 第二层 · 结构层（只引用上面的恒量）

/// 卡片：surface 底 + 细线描边 + 中圆角。界面里写 `.xxCard()`，不要自己拼背景和圆角。
struct UPCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(UP.s16)
            .background(UP.surface, in: RoundedRectangle(cornerRadius: UP.rMd, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: UP.rMd, style: .continuous).stroke(UP.line, lineWidth: 1))
    }
}

extension View {
    func upCard() -> some View { modifier(UPCard()) }
}
