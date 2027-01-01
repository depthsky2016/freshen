import AppKit
import AVFoundation
import PDFKit
import Quartz
import Vision

// 第五十一轮（2027-01-01 作者「小工具不够，第一性原理的想用户还会需要什么」）：文件发不出去、对方打不开、删不掉。
// 都在本机做，原文件不动，新的放在旁边。

public enum FileJob {
    public enum Kind: Sendable, Equatable { case picture, video, pdf, other }
    public static func kind(_ u: URL) -> Kind {
        guard let t = UTType(filenameExtension: u.pathExtension.lowercased()) else { return .other }
        return t.conforms(to: .pdf) ? .pdf : t.conforms(to: .image) ? .picture : t.conforms(to: .movie) ? .video : .other
    }
    public enum Act: String, Sendable, CaseIterable { case shrinkVideo, sound, join, shrinkPDF, pages, zip, holder }
    /// 这一批文件能做什么，最常用的在前
    public static func acts(_ l: [URL]) -> [Act] {
        guard !l.isEmpty else { return [] }
        let k = Set(l.map(kind))
        var a: [Act] = []
        if k == [.video] { a += [.shrinkVideo, .sound] }
        if k.isSubset(of: [.pdf, .picture]), l.count > 1 { a.append(.join) }
        if k == [.pdf] { a += [.shrinkPDF, .pages] }
        a.append(.zip)
        if l.count == 1 { a.append(.holder) }
        return a
    }
    public enum Trouble: Error, Equatable { case noGain, locked, unreadable, noSound, noWrite }
    public struct Made: Sendable, Equatable { public let out: URL, before: Int, after: Int; public init(out: URL, before: Int, after: Int) { self.out = out; self.before = before; self.after = after } }

    static func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
    /// 放在原文件旁边，重名就加数字
    static func beside(_ u: URL, name: String, ext: String) -> URL {
        let d = u.deletingLastPathComponent(), fm = FileManager.default
        func at(_ n: Int) -> URL { d.appendingPathComponent(name + (n > 1 ? " \(n)" : "") + (ext.isEmpty ? "" : "." + ext)) }
        var n = 1
        while fm.fileExists(atPath: at(n).path) { n += 1 }
        return at(n)
    }
    static func stem(_ u: URL) -> String { u.deletingPathExtension().lastPathComponent }

    // MARK: 视频

    /// H.264，微信和 Windows 都放得了。clear：1080，不然 720；不会放大。拍摄地点不带进新文件
    public static func video(_ u: URL, clear: Bool, suffix: String, progress: @escaping @Sendable (Double) -> Void) async throws -> Made {
        try await export(u, preset: clear ? AVAssetExportPreset1920x1080 : AVAssetExportPreset1280x720, type: .mp4, ext: "mp4", suffix: suffix, mustGain: true, progress: progress)
    }
    public static func sound(_ u: URL, suffix: String, progress: @escaping @Sendable (Double) -> Void) async throws -> Made {
        guard let n = try? await AVURLAsset(url: u).loadTracks(withMediaType: .audio).count else { throw Trouble.unreadable }
        if n == 0 { throw Trouble.noSound }
        return try await export(u, preset: AVAssetExportPresetAppleM4A, type: .m4a, ext: "m4a", suffix: suffix, mustGain: false, progress: progress)
    }
    private final class Box: @unchecked Sendable { let s: AVAssetExportSession; init(_ s: AVAssetExportSession) { self.s = s } }
    private static func export(_ u: URL, preset: String, type: AVFileType, ext: String, suffix: String, mustGain: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> Made {
        let a = AVURLAsset(url: u)
        guard (try? await a.load(.isExportable)) == true, let s = AVAssetExportSession(asset: a, presetName: preset) else { throw Trouble.unreadable }
        let out = beside(u, name: stem(u) + suffix, ext: ext), b = Box(s)
        s.outputURL = out; s.outputFileType = type; s.shouldOptimizeForNetworkUse = true; s.metadataItemFilter = .forSharing()
        let watch = Task { while !Task.isCancelled { progress(Double(b.s.progress)); try? await Task.sleep(nanoseconds: 300_000_000) } }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in s.exportAsynchronously { c.resume() } }
        watch.cancel()
        guard b.s.status == .completed else { try? FileManager.default.removeItem(at: out); throw Trouble.noWrite }
        let m = Made(out: out, before: size(u), after: size(out))
        // 省不下一成就不留：本来就压过了
        if mustGain, m.after * 10 > m.before * 9 { try? FileManager.default.removeItem(at: out); throw Trouble.noGain }
        return m
    }

    // MARK: PDF

    static func open(_ u: URL) throws -> PDFDocument {
        guard let d = PDFDocument(url: u) else { throw Trouble.unreadable }
        if d.isLocked { throw Trouble.locked }
        return d
    }
    /// 按拖进来的次序接成一个；图片一张一页
    public static func join(_ l: [URL], name: String) throws -> Made {
        guard let first = l.first else { throw Trouble.unreadable }
        let all = PDFDocument()
        for u in l {
            if kind(u) == .pdf {
                let d = try open(u)
                for i in 0..<d.pageCount { if let p = d.page(at: i)?.copy() as? PDFPage { all.insert(p, at: all.pageCount) } }
            } else {
                guard let c = picture(u), let p = page(c) else { throw Trouble.unreadable }
                all.insert(p, at: all.pageCount)
            }
        }
        let out = beside(first, name: name, ext: "pdf")
        guard all.pageCount > 0, all.write(to: out, withOptions: [.saveImagesAsJPEGOption: true]) else { throw Trouble.noWrite }
        return Made(out: out, before: l.reduce(0) { $0 + size($1) }, after: size(out))
    }
    /// 转正，最长 2400：打印够清楚，文件不会太大
    private static func picture(_ u: URL) -> CGImage? {
        CGImageSourceCreateWithURL(u as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2400] as CFDictionary) }
    }
    /// 每页一样宽（A4 的 595 点），翻起来不会忽大忽小
    private static func page(_ c: CGImage) -> PDFPage? {
        let w = 595.0, h = (w * Double(c.height) / Double(c.width)).rounded()
        return PDFPage(image: NSImage(cgImage: c, size: NSSize(width: w, height: h)))
    }
    /// 系统「减少文件大小」同一种滤镜，大小和画质自己定：系统那份把图压得太糊。PDFKit 自带的压图选项在真文件上没有效果（2027-01-01 实测）
    private static var small: QuartzFilter {
        QuartzFilter(properties: ["Domains": ["Applications": true], "FilterType": 1, "Name": "Freshen", "FilterData": ["ColorSettings": ["ImageSettings": ["Compression Quality": 0.5, "ImageCompression": "ImageJPEGCompress", "ImageScaleSettings": ["ImageScaleFactor": 0, "ImageScaleInterpolate": true, "ImageSizeMax": 1700, "ImageSizeMin": 128]] as [String: Any]]]] as [String: Any])
    }
    /// 只压里面的图，字还是字，能选能搜
    public static func shrink(pdf u: URL, suffix: String) throws -> Made {
        let d = try open(u), out = beside(u, name: stem(u) + suffix, ext: "pdf")
        guard d.write(to: out, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): small]) else { throw d.isEncrypted ? Trouble.locked : Trouble.noWrite }
        let m = Made(out: out, before: size(u), after: size(out))
        if m.after * 10 > m.before * 9 { try? FileManager.default.removeItem(at: out); throw Trouble.noGain }
        return m
    }
    /// 每页一张 JPG，放进一个文件夹
    public static func pages(_ u: URL, progress: (Double) -> Void = { _ in }) throws -> Made {
        let d = try open(u), dir = beside(u, name: stem(u), ext: "")
        guard d.pageCount > 0, (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)) != nil else { throw Trouble.noWrite }
        let wide = String(d.pageCount).count
        var total = 0
        for i in 0..<d.pageCount {
            try autoreleasepool {
                guard let p = d.page(at: i) else { return }
                let b = p.bounds(for: .cropBox), turned = p.rotation % 180 != 0, k = min(2.5, 6000 / max(b.width, b.height, 1))
                let w = Int((turned ? b.height : b.width) * k), h = Int((turned ? b.width : b.height) * k)
                guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Trouble.noWrite }
                c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.scaleBy(x: k, y: k)
                p.draw(with: .cropBox, to: c)
                let f = dir.appendingPathComponent(String(format: "%0\(wide)d.jpg", i + 1))
                guard let g = c.makeImage(), let to = CGImageDestinationCreateWithURL(f as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw Trouble.noWrite }
                CGImageDestinationAddImage(to, g, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
                guard CGImageDestinationFinalize(to) else { throw Trouble.noWrite }
                total += size(f)
            }
            progress(Double(i + 1) / Double(d.pageCount))
        }
        return Made(out: dir, before: size(u), after: total)
    }

    // MARK: 压缩包

    /// 不带 .DS_Store 和 __MACOSX，文件名在 Windows 上不乱码
    public static func zip(_ l: [URL], name: String) throws -> Made {
        guard let first = l.first else { throw Trouble.unreadable }
        let out = beside(first, name: l.count == 1 ? (isFolder(first) ? first.lastPathComponent : stem(first)) : name, ext: "zip")
        var a = ["--format", "zip", "--no-mac-metadata", "--no-xattrs", "--no-acls", "--exclude", ".DS_Store", "--exclude", "__MACOSX", "-cf", out.path]
        // 韩文、日文、带重音的名字在 Mac 上常是拆开存的，到 Windows 会散成一个个字母：先照一份，把名字合起来
        let stage = l.contains(where: split) ? try stand(l, near: out) : nil
        defer { if let stage { try? FileManager.default.removeItem(at: stage) } }
        for u in l { a += ["-C", (stage ?? u.deletingLastPathComponent()).path, "./" + u.lastPathComponent.precomposedStringWithCanonicalMapping] }
        guard let r = Shell.run("/usr/bin/env", ["LC_ALL=en_US.UTF-8", "/usr/bin/bsdtar", "-s", "|^\\./||"] + a, timeout: 3600), r.status == 0, size(out) > 0 else { try? FileManager.default.removeItem(at: out); throw Trouble.noWrite }
        return Made(out: out, before: 0, after: size(out))
    }
    private static func names(_ d: String) -> [String] {
        guard let h = opendir(d) else { return [] }
        defer { closedir(h) }
        var l: [String] = []
        while let e = readdir(h) { let n = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) } }; if n != ".", n != ".." { l.append(n) } }
        return l
    }
    private static func odd(_ n: String) -> Bool { Array(n.utf8) != Array(n.precomposedStringWithCanonicalMapping.utf8) }
    private static func plainFolder(_ p: String) -> Bool { var s = stat(); return lstat(p, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR }
    /// 里面有没有拆开写的名字。URL 自己会把名字拆开，得直接问磁盘
    static func split(_ u: URL) -> Bool {
        func inside(_ d: String) -> Bool { names(d).contains { odd($0) || (plainFolder(d + "/" + $0) && inside(d + "/" + $0)) } }
        let n = u.lastPathComponent.precomposedStringWithCanonicalMapping
        return names(u.deletingLastPathComponent().path).contains { $0.precomposedStringWithCanonicalMapping == n && odd($0) } || (plainFolder(u.path) && inside(u.path))
    }
    /// 同一块盘上的照抄不占地方，也不用等
    private static func stand(_ l: [URL], near out: URL) throws -> URL {
        let d = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: out, create: true)
        func fix(_ dir: String) {
            for n in names(dir) {
                let p = dir + "/" + n
                if plainFolder(p) { fix(p) }
                if odd(n) { let t = dir + "/." + UUID().uuidString; if rename(p, t) == 0 { rename(t, dir + "/" + n.precomposedStringWithCanonicalMapping) } }
            }
        }
        do { for u in l { try FileManager.default.copyItem(at: u, to: d.appendingPathComponent(u.lastPathComponent)) } } catch { try? FileManager.default.removeItem(at: d); throw Trouble.noWrite }
        fix(d.path)
        return d
    }
    static func isFolder(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }

    // MARK: 谁占着

    /// lsof -Fpcn 的回话：p 进程号、c 名字
    static func holders(_ s: String) -> [(pid: Int32, name: String)] {
        var l: [(Int32, String)] = [], pid: Int32?
        for r in s.split(separator: "\n") {
            if r.first == "p" { pid = Int32(r.dropFirst()) } else if r.first == "c", let p = pid { l.append((p, String(r.dropFirst()))); pid = nil }
        }
        return l
    }
    /// 一个文件、一个文件夹或一整块磁盘。返回 App 路径或程序名，不重复。只看得到自己名下的
    public static func holding(_ u: URL) -> [String] {
        let disk = (try? u.resourceValues(forKeys: [.isVolumeKey]).isVolume) == true
        let a = disk ? ["-nP", "-Fpc", "+f", "--", u.path] : isFolder(u) ? ["-nP", "-Fpc", "+D", u.path] : ["-nP", "-Fpc", "--", u.path]
        guard let r = Shell.run("/usr/sbin/lsof", a, timeout: 20) else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        var seen = Set<String>()
        return holders(r.stdout).filter { $0.pid != me }.map { h in NetUse.owner(NetUse.path(h.pid), name: h.name) }.map { $0.system ? NetUse.systemID : $0.id }.filter { seen.insert($0).inserted }
    }

    /// 图里的二维码写着什么
    public static func codes(_ u: URL) -> [String] {
        let r = VNDetectBarcodesRequest()
        guard (try? VNImageRequestHandler(url: u).perform([r])) != nil else { return [] }
        var seen = Set<String>()
        return (r.results ?? []).compactMap(\.payloadStringValue).filter { seen.insert($0).inserted }
    }
}
