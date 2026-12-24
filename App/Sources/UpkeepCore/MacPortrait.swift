import Foundation
import CoreGraphics
import ImageIO

/// 「这台 Mac」正中那台电脑：系统自带的设备图，屏幕换成用户自己的壁纸。
/// 设备图的屏幕是一整块颜色，从屏幕中间往外找同色的一片就是屏幕，刘海和圆角跟着这一片走，
/// 不按机型记位置，以后出的新机型也对得上。找不到（没有屏幕的机型、图的画法变了）返回 nil，由调用方退回原图。
public enum MacPortrait {
    /// 屏幕那一片：mask 是 side×side 的灰度图（白的是屏幕），rect 是外框，左上角为原点
    public struct Screen { public let mask: CGImage; let under: CGImage?; public let rect: CGRect; public let side: Int }

    public static func render(_ image: CGImage, side: Int) -> CGContext? {
        guard let c = context(side) else { return nil }
        c.interpolationQuality = .high   // 原图就是 1024，照原样画，边上不多糊一圈
        c.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return c
    }

    static func context(_ side: Int) -> CGContext? {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// light：屏幕画成浅灰的机型（24 寸 iMac）也认；mini、Studio 的机身也是浅灰，不能当成屏幕
    public static func screen(of image: CGImage, side: Int = 1024, light: Bool = false) -> Screen? {
        guard let c = render(image, side: side), let data = c.data else { return nil }
        let p = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        func px(_ i: Int) -> (Int, Int, Int, Int) { (Int(p[i * 4]), Int(p[i * 4 + 1]), Int(p[i * 4 + 2]), Int(p[i * 4 + 3])) }
        // 机身的上下边，屏幕中心大约在上面三分之一多一点
        let mid = side / 2
        guard let top = (0..<side).first(where: { px($0 * side + mid).3 > 200 }), let bottom = (0..<side).last(where: { px($0 * side + mid).3 > 200 }), bottom - top > side / 6 else { return nil }
        let start = (top + (bottom - top) * 2 / 5) * side + mid
        let s = px(start)
        guard s.3 > 250, s.2 - s.0 > 50 || light && min(s.0, s.1, s.2) > 200 else { return nil }
        let total = side * side
        var hit = [UInt8](repeating: 0, count: total), stack = [Int32]()
        var x0 = mid, x1 = mid, y0 = side, y1 = 0, n = 0
        stack.reserveCapacity(total / 4); stack.append(Int32(start))
        hit.withUnsafeMutableBufferPointer { h in
            h[start] = 1
            while let top = stack.popLast() {
                let i = Int(top), x = i % side, y = i / side, r = Int(p[i * 4]), g = Int(p[i * 4 + 1]), b = Int(p[i * 4 + 2])
                n += 1; if x < x0 { x0 = x }; if x > x1 { x1 = x }; if y < y0 { y0 = y }; if y > y1 { y1 = y }
                // 屏幕里是慢慢过渡的，到边框颜色会跳一下
                func go(_ j: Int) {
                    guard h[j] == 0, p[j * 4 + 3] > 250, abs(r - Int(p[j * 4])) + abs(g - Int(p[j * 4 + 1])) + abs(b - Int(p[j * 4 + 2])) < 12 else { return }
                    h[j] = 1; stack.append(Int32(j))
                }
                if x > 0 { go(i - 1) }; if x < side - 1 { go(i + 1) }; if y > 0 { go(i - side) }; if y < side - 1 { go(i + side) }
            }
        }
        let w = x1 - x0 + 1, h = y1 - y0 + 1
        guard w > side / 4, h > side / 6, Double(n) / Double(w * h) > 0.93, (1.3...2.1).contains(Double(w) / Double(h)) else { return nil }
        // 边上那一圈是屏幕和黑边框掺在一起的：先整圈涂黑，再按原来的深浅把壁纸透上去，圆角和刘海就和原图一样顺，也不漏出原来的蓝
        let ring = light ? 1 : 3
        var m = [UInt8](repeating: 0, count: total), u = m
        let base = max(1, Int(p[start * 4]) + Int(p[start * 4 + 1]) + Int(p[start * 4 + 2]))
        for y in max(0, y0 - ring)...min(side - 1, y1 + ring) { for x in max(0, x0 - ring)...min(side - 1, x1 + ring) {
            let i = y * side + x
            if hit[i] == 1 { m[i] = 255; u[i] = 255; continue }
            var near = -1
            for dy in -ring...ring where near < 0 && y + dy >= 0 && y + dy < side { for dx in -ring...ring where x + dx >= 0 && x + dx < side && hit[(y + dy) * side + x + dx] == 1 { near = (y + dy) * side + x + dx; break } }
            guard near >= 0 else { continue }
            let own = Int(p[near * 4]) + Int(p[near * 4 + 1]) + Int(p[near * 4 + 2]), here = Int(p[i * 4]) + Int(p[i * 4 + 1]) + Int(p[i * 4 + 2])
            m[i] = light ? 255 : UInt8(min(255, here * 255 / max(own, base / 2))); u[i] = 255
        } }
        func gray(_ b: [UInt8]) -> CGImage? {
            CGDataProvider(data: Data(b) as CFData).flatMap {
                CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            }
        }
        guard let mask = gray(m) else { return nil }
        return Screen(mask: mask, under: light ? nil : gray(u), rect: CGRect(x: x0 - 1, y: y0 - 1, width: w + 2, height: h + 2), side: side)
    }

    /// 把壁纸铺进屏幕（按系统的「充满屏幕」裁），四周透明的部分裁掉。companion 是没有屏幕的那台，摆在显示器右前方
    public static func compose(device: CGImage, screen s: Screen, wallpaper: CGImage?, companion: CGImage? = nil, side: Int = 1600) -> CGImage? {
        guard let c = render(device, side: side) else { return nil }
        if let wallpaper {
            let k = CGFloat(side) / CGFloat(s.side)
            let r = CGRect(x: s.rect.minX * k, y: CGFloat(side) - s.rect.maxY * k, width: s.rect.width * k, height: s.rect.height * k)
            let f = max(r.width / CGFloat(wallpaper.width), r.height / CGFloat(wallpaper.height))
            let w = CGFloat(wallpaper.width) * f, h = CGFloat(wallpaper.height) * f
            let full = CGRect(x: 0, y: 0, width: side, height: side)
            if let under = s.under { c.saveGState(); c.clip(to: full, mask: under); c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); c.fill(full); c.restoreGState() }
            c.saveGState()
            c.clip(to: full, mask: s.mask)
            c.draw(wallpaper, in: CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h))
            c.restoreGState()
        }
        if let companion, let small = render(companion, side: 512), let box = bounds(small), let cut = small.makeImage()?.cropping(to: box), let all = bounds(c) {
            let w = CGFloat(side) * 0.3, h = w * box.height / box.width
            c.draw(cut, in: CGRect(x: all.maxX - w * 0.92, y: CGFloat(side) - all.maxY, width: w, height: h))
        }
        guard let box = bounds(c) else { return nil }
        return c.makeImage()?.cropping(to: box)
    }

    /// 去掉四周透明的边
    public static func trimmed(_ image: CGImage, side: Int = 1024) -> CGImage? {
        guard let c = render(image, side: side), let b = bounds(c) else { return nil }
        return c.makeImage()?.cropping(to: b)
    }

    /// 看得见的那一块（左上角为原点）
    static func bounds(_ c: CGContext) -> CGRect? {
        guard let data = c.data else { return nil }
        let w = c.width, h = c.height, p = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w where p[(y * w + x) * 4 + 3] > 3 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        return x1 < 0 ? nil : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    /// 这张壁纸能不能直接读：放在桌面、文稿、下载、别的 App 的文件夹、外接盘和 iCloud 里的，一读系统就会弹窗问权限，
    /// 只为画一张图不值得问，没给过「读所有文件」时就用系统自带的壁纸
    public static func canRead(_ path: String, home: String, fullDisk: Bool) -> Bool {
        let p = (path as NSString).standardizingPath
        // 外接盘、网络盘可能已经断开，去读会卡住
        if p.hasPrefix("/Volumes/") { return false }
        if fullDisk { return true }
        func under(_ d: String) -> Bool { p.hasPrefix(d + "/") }
        if ["/System", "/Library", (home as NSString).deletingLastPathComponent + "/Shared"].contains(where: under) { return true }
        if under(home + "/Pictures") { return !p.contains(".photoslibrary/") }
        return ["Application Support", "Caches"].contains { under(home + "/Library/" + $0) } && !p.contains("/CloudStorage/")
    }

    /// 读壁纸，缩到够用的大小；系统的动态壁纸是个 .madesktop 清单，用里面写的那张缩略图
    public static func wallpaper(_ url: URL, max side: Int = 1800) -> CGImage? {
        var url = url
        if url.pathExtension == "madesktop" {
            guard let d = try? Data(contentsOf: url), let o = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any], let t = o["thumbnailPath"] as? String else { return nil }
            url = URL(fileURLWithPath: t)
        }
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
    }
}
