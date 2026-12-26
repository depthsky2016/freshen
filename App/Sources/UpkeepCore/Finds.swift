import AppKit
import CoreServices
import CryptoKit
import UniformTypeIdentifiers

// 再腾一些（第三十九轮，12-26 作者「小工具你还可以再增加一些，因为那个体验确实不错」）。
// 都是用户自己的文件：只找出来，不替他勾，移走的先进废纸篓。没有就不出现。
public enum Finds {
    public struct File: Identifiable, Hashable, Sendable {
        public let path: String, bytes: Int64, last: Date
        public var id: String { path }
        public var name: String { (path as NSString).lastPathComponent }
        public init(path: String, bytes: Int64, last: Date) { self.path = path; self.bytes = bytes; self.last = last }
    }
    public struct Twin: Identifiable, Hashable, Sendable {
        public let name: String, paths: [String]
        public var id: String { paths.joined(separator: "\n") }
        public init(name: String, paths: [String]) { self.name = name; self.paths = paths }
    }
    public struct Trash: Equatable, Sendable {
        /// 数的时候有哪些，清的时候只清这些：后来才扔进去的不动
        public let names: [String], bytes: Int64
        public init(names: [String], bytes: Int64) { self.names = names; self.bytes = bytes }
    }
    public struct Report: Equatable, Sendable {
        public var big: [File] = [], shots: [File] = [], twice: [File] = [], installers: [File] = [], twins: [Twin] = [], trash: Trash?
        public init() {}
        public var isEmpty: Bool { big.isEmpty && shots.isEmpty && twice.isEmpty && installers.isEmpty && twins.isEmpty && trash == nil }
    }

    static let halfYear: TimeInterval = 180 * 86400
    static let minBig: Int64 = 300_000_000, minTrash: Int64 = 200_000_000, minShots: Int64 = 50_000_000
    static let fm = FileManager.default

    public static func look(apps: [InstalledApp], downloads: Bool, home: String = NSHomeDirectory(), now: Date = Date()) -> Report {
        var r = Report()
        r.big = big(home: home, now: now)
        let s = shots(home: home, now: now)
        if s.reduce(0, { $0 + $1.bytes }) >= minShots { r.shots = s }
        if downloads { r.twice = twice(in: home + "/Downloads") }
        r.installers = macInstallers()
        r.twins = twins(apps.map { ($0.bundleID, $0.title, $0.path) })
        r.trash = trash(home: home)
        return r
    }

    // MARK: 聚焦搜索里查

    /// 大小和日期都从索引里读，不碰文件本身，不会弹出「想访问桌面」
    static func search(_ q: String, in dirs: [String]) -> [(path: String, dates: [Date])] {
        guard let m = MDQueryCreate(kCFAllocatorDefault, q as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(m, dirs as CFArray, 0)
        guard MDQueryExecute(m, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(m)).compactMap { i in
            guard let raw = MDQueryGetResultAtIndex(m, i) else { return nil }
            let it = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let p = MDItemCopyAttribute(it, kMDItemPath) as? String else { return nil }
            return (p, [kMDItemLastUsedDate, kMDItemFSContentChangeDate, "kMDItemDateAdded" as CFString].compactMap { MDItemCopyAttribute(it, $0!) as? Date })
        }
    }
    /// 真占着多少；只在 iCloud 里、没下载到本机的是 0
    static func onDisk(_ p: String) -> Int64 {
        var s = stat()
        guard lstat(p, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { return 0 }
        return Int64(s.st_blocks) * 512
    }

    /// 用户自己放的文件：不在「资源库」和隐藏文件夹里，也不是 App、照片图库这类整包东西里面的一块
    static func own(_ path: String, home: String) -> Bool {
        guard path.hasPrefix(home + "/") else { return false }
        let c = path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        guard let first = c.first, first != "Library", !c.contains(where: { $0.hasPrefix(".") || $0 == "node_modules" }) else { return false }
        return !c.dropLast().contains { isPackage(($0 as NSString).pathExtension) }
    }
    static func isPackage(_ ext: String) -> Bool {
        guard !ext.isEmpty, ext.count <= 20 else { return false }
        return UTType(filenameExtension: ext, conformingTo: .directory)?.conforms(to: .package) ?? false
    }

    static func big(home: String, now: Date) -> [File] {
        search("kMDItemFSSize > \(minBig) && kMDItemContentTypeTree != 'public.folder'", in: [home]).compactMap { p, d in
            guard own(p, home: home), let last = d.max(), now.timeIntervalSince(last) > halfYear else { return nil }
            let n = onDisk(p)
            return n >= minBig ? File(path: p, bytes: n, last: last) : nil
        }.sorted { $0.bytes > $1.bytes }
    }

    /// 只看还散在桌面、下载、图片和截图文件夹里的；自己归进别的文件夹的是要留着的
    static func shots(home: String, now: Date) -> [File] {
        var dirs = ["Desktop", "Downloads", "Pictures", "Pictures/Screenshots"].map { home + "/" + $0 }
        if let l = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") { dirs.append((l as NSString).expandingTildeInPath) }
        let at = Set(dirs.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 })
        return search("kMDItemIsScreenCapture == 1", in: at.sorted()).compactMap { p, d in
            guard at.contains((p as NSString).deletingLastPathComponent), let last = d.max(), now.timeIntervalSince(last) > halfYear else { return nil }
            let n = onDisk(p)
            return n > 0 ? File(path: p, bytes: n, last: last) : nil
        }.sorted { $0.last < $1.last }
    }

    // MARK: 下了两遍的

    /// 内容一模一样的只留最早那个，列出多出来的
    static func twice(in dir: String) -> [File] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey, .addedToDirectoryDateKey, .creationDateKey]
        let l = ((try? fm.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []).compactMap { u -> (u: URL, size: Int, at: Date)? in
            guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true, let s = v.fileSize, s >= 1_000_000, s <= 4_000_000_000, onDisk(u.path) > 0 else { return nil }
            return (u, s, v.addedToDirectoryDate ?? v.creationDate ?? .distantPast)
        }
        var out: [File] = []
        for g in Dictionary(grouping: l, by: \.size).values where g.count > 1 {
            for same in Dictionary(grouping: g.compactMap { f in digest(f.u).map { ($0, f) } }, by: \.0).values where same.count > 1 {
                out += same.map(\.1).sorted { ($0.at, $0.u.path.count) < ($1.at, $1.u.path.count) }.dropFirst().map { File(path: $0.u.path, bytes: onDisk($0.u.path), last: $0.at) }
            }
        }
        return out.sorted { $0.bytes > $1.bytes }
    }
    static func digest(_ u: URL) -> Data? {
        guard let h = try? FileHandle(forReadingFrom: u) else { return nil }
        defer { try? h.close() }
        var s = SHA256()
        while true {
            // 读到头给的是 nil，读不了才是抛错
            let more: Bool? = autoreleasepool {
                do {
                    guard let d = try h.read(upToCount: 4 << 20), !d.isEmpty else { return false }
                    s.update(data: d)
                    return true
                } catch { return nil }
            }
            guard let more else { return nil }
            if !more { return Data(s.finalize()) }
        }
    }

    // MARK: 装了两份、macOS 安装器

    /// 标识和名字都一样才算同一个 App；只指给用户看，留哪个由他定
    static func twins(_ l: [(id: String, name: String, path: String)]) -> [Twin] {
        Dictionary(grouping: l.filter { !$0.id.isEmpty && !$0.id.hasPrefix("com.apple.") && !$0.path.hasPrefix("/Volumes/") }) { $0.id.lowercased() + "\n" + $0.name }.values
            .filter { Set($0.map(\.path)).count > 1 }.map { Twin(name: $0[0].name, paths: $0.map(\.path).sorted()) }.sorted { $0.name < $1.name }
    }
    static func macInstallers(in dir: String = "/Applications") -> [File] {
        ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".app") }.compactMap { n in
            let p = dir + "/" + n
            guard let id = NSDictionary(contentsOfFile: p + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String, id.hasPrefix("com.apple.InstallAssistant.") else { return nil }
            let m = Space.measure(URL(fileURLWithPath: p)).bytes
            return m >= 1_000_000_000 ? File(path: p, bytes: m, last: .distantPast) : nil
        }
    }

    // MARK: 废纸篓

    /// 没有「完全磁盘访问」读不到，读不到就不提
    static func trash(home: String) -> Trash? {
        let dir = home + "/.Trash"
        guard let l = try? fm.contentsOfDirectory(atPath: dir).filter({ $0 != ".DS_Store" }), !l.isEmpty else { return nil }
        let n = l.reduce(Int64(0)) { $0 + Space.measure(URL(fileURLWithPath: dir + "/" + $1)).bytes }
        return n >= minTrash ? Trash(names: l, bytes: n) : nil
    }
    /// 清掉就找不回来，调用前一定要用户点头。返回还剩几样没清掉
    public static func empty(_ t: Trash, home: String = NSHomeDirectory()) -> Int {
        for n in t.names where !n.contains("/") && n != "." && n != ".." { try? fm.removeItem(atPath: home + "/.Trash/" + n) }
        return t.names.filter { (try? fm.attributesOfItem(atPath: home + "/.Trash/" + $0)) != nil }.count
    }
    /// 移进废纸篓，返回真移走的。列出来以后又变了大小的不动
    public static func discard(_ l: [File]) -> [File] {
        l.filter { f in onDisk(f.path) == f.bytes && (try? fm.trashItem(at: URL(fileURLWithPath: f.path), resultingItemURL: nil)) != nil }
    }
}
