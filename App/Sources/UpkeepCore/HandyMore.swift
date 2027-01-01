import Foundation
import ImageIO
import NaturalLanguage
import Security
import UniformTypeIdentifiers
import Vision

// 第四十七轮（12-31 作者「看看网上的小工具谁用最多的，加进来」）。
// 照 Raycast 商店和 Homebrew 的安装次数挑：点一下就办完、不要额外权限的自己做；要常驻、要辅助功能权限的，列出装得最多的那款给人装。

/// 翻译往哪边翻：外语翻成自己的话，自己的话翻成外语
public enum TranslateWay {
    public static let choices = ["zh-Hans", "zh-Hant", "en", "ja", "ko", "fr", "de", "es", "it", "pt", "ru"]
    public static func detect(_ s: String) -> String? {
        let r = NLLanguageRecognizer(); r.processString(s)
        guard let l = r.dominantLanguage, l != .undetermined else { return nil }
        // 几个字的中文常被认成日文：没有假名就按中文算
        if l == .japanese, !s.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "zh-Hans" }
        return l.rawValue
    }
    public static func same(_ a: String, _ b: String) -> Bool { a.prefix { $0 != "-" } == b.prefix { $0 != "-" } }
    /// other 是他上次选的外语
    public static func target(from: String?, home: String, other: String) -> String {
        guard let from, same(from, home) else { return home }
        return same(other, home) ? (same(home, "en") ? "zh-Hans" : "en") : other
    }
}

/// 倒计时：记的是几点到，Mac 睡过去再醒来也不会差
public enum Countdown {
    public static func left(_ end: Date, now: Date = Date()) -> Int { max(0, Int(end.timeIntervalSince(now).rounded(.up))) }
    public static func text(_ s: Int) -> String {
        s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// 密码：系统的随机数，不留底，不用容易看错的字
public enum Passwords {
    static let lower = Array("abcdefghijkmnpqrstuvwxyz"), upper = Array("ABCDEFGHJKLMNPQRSTUVWXYZ"), digits = Array("23456789"), marks = Array("!@#$%&*-_=+?")
    public static let range = 8...40
    public static func make(length: Int, marks useMarks: Bool) -> String {
        var g = SystemRandomNumberGenerator()   // 苹果平台上就是系统的加密级随机数
        let sets = [lower, upper, digits] + (useMarks ? [marks] : []), all = sets.flatMap { $0 }
        let n = min(max(length, range.lowerBound), range.upperBound)
        // 每一类至少一个，网站才不会退回来
        var c = sets.map { $0.randomElement(using: &g)! }
        while c.count < n { c.append(all.randomElement(using: &g)!) }
        c.shuffle(using: &g)
        return String(c)
    }
}

/// 图片：压小、换格式、取出里面的字。都在本机做，原图不动
public enum Pictures {
    public enum Format: String, CaseIterable, Sendable {
        case auto, jpeg, png, heic
        func type(clear: Bool) -> UTType { switch self { case .jpeg: return .jpeg; case .png: return .png; case .heic: return .heic; case .auto: return clear ? .png : .jpeg } }
    }
    public struct Made: Sendable, Equatable {
        public let from: URL, out: URL, before: Int, after: Int
        public init(from: URL, out: URL, before: Int, after: Int) { self.from = from; self.out = out; self.before = before; self.after = after }
    }
    public enum Trouble: Error, Equatable { case unreadable, moving, noGain, noWrite }

    public static func isPicture(_ u: URL) -> Bool { UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) ?? false }

    /// side 是最长边，0 不缩。写在原图旁边，那儿不让写就写到 spare；从不盖掉已有的文件
    public static func shrink(_ u: URL, format: Format, side: Int, spare: URL?) throws -> Made {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), CGImageSourceGetCount(s) > 0,
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { throw Trouble.unreadable }
        let kind = CGImageSourceGetType(s).flatMap { UTType($0 as String) }
        if CGImageSourceGetCount(s) > 1, kind == .gif || kind == .png || kind == .webP { throw Trouble.moving }
        // 照拍摄方向摆正再存；位置和相机信息不带过去
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
                                  kCGImageSourceThumbnailMaxPixelSize: side > 0 ? min(side, max(w, h)) : max(w, h)]
        guard let img = CGImageSourceCreateThumbnailAtIndex(s, 0, o as CFDictionary) else { throw Trouble.unreadable }
        let clear = seeThrough(img)
        let type = format.type(clear: clear)
        guard let data = pack(img, type, clear) else { throw Trouble.unreadable }
        let before = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        // 他指定了格式就照换；只想压小而省不下一成的，不多留一个文件
        if format == .auto, before > 0, data.count * 10 > before * 9 { throw Trouble.noGain }
        for dir in [u.deletingLastPathComponent(), spare].compactMap({ $0 }) {
            let out = free(dir, u.deletingPathExtension().lastPathComponent, type.preferredFilenameExtension == "jpeg" ? "jpg" : type.preferredFilenameExtension ?? "jpg")
            if (try? data.write(to: out, options: .withoutOverwriting)) != nil { return Made(from: u, out: out, before: before, after: data.count) }
        }
        throw Trouble.noWrite
    }
    /// 挪进一个文件夹，重名就往后排
    public static func place(_ u: URL, in dir: URL) -> URL {
        let b = u.deletingPathExtension().lastPathComponent
        var n = 1, t = dir.appendingPathComponent(u.lastPathComponent)
        while FileManager.default.fileExists(atPath: t.path) { n += 1; t = dir.appendingPathComponent("\(b)-\(n).\(u.pathExtension)") }
        return t
    }
    static func pack(_ i: CGImage, _ t: UTType, _ clear: Bool) -> Data? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, t.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, t == .jpeg && clear ? onWhite(i) : i, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }
    static func free(_ dir: URL, _ name: String, _ ext: String) -> URL {
        var n = 1, u = dir.appendingPathComponent("\(name)-small.\(ext)")
        while FileManager.default.fileExists(atPath: u.path) { n += 1; u = dir.appendingPathComponent("\(name)-small-\(n).\(ext)") }
        return u
    }
    /// 真有透明的地方才算；很多截图带着透明通道却一处都不透
    static func seeThrough(_ i: CGImage) -> Bool {
        switch i.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: return false; default: break }
        let w = min(i.width, 256), h = min(i.height, 256)
        var a = [UInt8](repeating: 0, count: w * h)
        return a.withUnsafeMutableBytes { b in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return true }
            c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
            return b.contains { $0 < 250 }
        }
    }
    static func onWhite(_ i: CGImage) -> CGImage {
        guard let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return i }
        let r = CGRect(x: 0, y: 0, width: i.width, height: i.height)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(r); c.draw(i, in: r)
        return c.makeImage() ?? i
    }

    /// 从上到下读出图里的字；一个字都没有给空串
    public static func text(_ u: URL, languages: [String]) throws -> String {
        let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = true
        let can = (try? r.supportedRecognitionLanguages()) ?? []
        r.recognitionLanguages = languages.filter(can.contains); r.automaticallyDetectsLanguage = true
        do { try VNImageRequestHandler(url: u).perform([r]) } catch { throw Trouble.unreadable }
        return (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

/// 装得最多的小工具，一种用处一款。装了同类里任何一款，就不再提这一种
public enum Popular {
    public struct Need: Identifiable, Sendable {
        /// 软件库里的 id
        public let id: String
        /// 同类的，按 Bundle ID 开头认
        let same: [String]
    }
    public static let needs: [Need] = [
        .init(id: "stats", same: ["eu.exelban.Stats", "com.bjango.istatmenus"]),
        .init(id: "rectangle", same: ["com.knollsoft.", "com.crowdcafe.windowmagnet", "com.manytricks.Moom", "com.hegenberg.BetterTouchTool", "com.raycast.macos"]),
        .init(id: "maccy", same: ["org.p0deje.Maccy", "com.wiheads.paste", "com.raycast.macos", "com.runningwithcrayons.Alfred", "com.clipy-app.Clipy"]),
        .init(id: "betterdisplay", same: ["pro.betterdisplay.", "me.guillaumeb.MonitorControl", "fyi.lunar.Lunar"]),
        .init(id: "localsend", same: ["org.localsend."]),
        .init(id: "alt-tab", same: ["com.lwouis.alt-tab-macos", "com.ethanbills.DockDoor"]),
        .init(id: "linearmouse", same: ["com.lujjjh.LinearMouse", "com.caldis.Mos", "com.pilotmoon.scroll-reverser", "com.nuebling.mac-mouse-fix", "com.logi."]),
        .init(id: "keka", same: ["com.aone.keka", "com.macpaw.site.theunarchiver", "cx.c3.theunarchiver", "com.macitbetter.betterzip"]),
        .init(id: "thaw", same: ["com.stonerl.Thaw", "com.jordanbaird.Ice", "com.dwarvesv.minimalbar", "com.surteesstudios.Bartender"]),
    ]
    public static func missing(installed: Set<String>) -> [Need] {
        let l = installed.map { $0.lowercased() }
        return needs.filter { n in !n.same.contains { s in let s = s.lowercased(); return l.contains { $0.hasPrefix(s) } } }
    }
    /// 16 万、54 万这样的大数
    public static func count(_ n: Int) -> (zh: String, en: String) {
        (n >= 10000 ? "\(Int((Double(n) / 10000).rounded())) 万" : "\(n)", n >= 1000 ? "\(Int((Double(n) / 1000).rounded()))K" : "\(n)")
    }
}

/// App Store 网页链接补上地区
public enum StoreLink {
    public static func inRegion(_ u: URL, _ region: String?) -> URL {
        guard u.host == "apps.apple.com", u.path.hasPrefix("/app/"), var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u }
        let r = (region ?? "").lowercased()
        c.path = "/" + (r.count == 2 && r.allSatisfy { ("a"..."z").contains($0) } ? r : "us") + c.path
        return c.url ?? u
    }
}
