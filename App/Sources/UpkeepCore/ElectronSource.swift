import Foundation

/// electron-updater：读 App 内的 app-update.yml，找到 latest-mac.yml，取版本与下载包。
public enum ElectronSource {
    /// 极简 YAML：只读顶层 key: value 和 files 列表里的 url / sha512。
    public static func flat(_ yml: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in yml.split(separator: "\n") {
            guard !line.hasPrefix(" "), !line.hasPrefix("-"), let i = line.firstIndex(of: ":") else { continue }
            let k = line[..<i].trimmingCharacters(in: .whitespaces)
            var v = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
            if (v.hasPrefix("'") && v.hasSuffix("'")) || (v.hasPrefix("\"") && v.hasSuffix("\"")), v.count >= 2 { v = String(v.dropFirst().dropLast()) }
            out[k] = v
        }
        return out
    }

    public struct FileEntry: Equatable { public var url: String; public var sha512: String? }

    public static func files(_ yml: String) -> [FileEntry] {
        var out: [FileEntry] = []
        var inFiles = false
        for raw in yml.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("files:") { inFiles = true; continue }
            if inFiles, !line.hasPrefix(" "), !line.hasPrefix("-"), !line.isEmpty { inFiles = false }
            guard inFiles else { continue }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("- url:") {
                out.append(FileEntry(url: unquote(String(t.dropFirst(6))), sha512: nil))
            } else if t.hasPrefix("sha512:"), !out.isEmpty {
                out[out.count - 1].sha512 = unquote(String(t.dropFirst(7)))
            }
        }
        return out
    }

    static func unquote(_ s: String) -> String {
        var v = s.trimmingCharacters(in: .whitespaces)
        if (v.hasPrefix("'") && v.hasSuffix("'")) || (v.hasPrefix("\"") && v.hasSuffix("\"")), v.count >= 2 { v = String(v.dropFirst().dropLast()) }
        return v
    }

    /// 从 app-update.yml 推出 latest-mac.yml 的地址与下载基址。
    public static func feedBase(_ appUpdateYML: String) -> URL? {
        let c = flat(appUpdateYML)
        let channel = c["channel"].flatMap { $0.isEmpty ? nil : $0 } ?? "latest"
        _ = channel
        switch c["provider"] ?? "" {
        case "generic":
            guard var s = c["url"], !s.isEmpty else { return nil }
            if !s.hasSuffix("/") { s += "/" }
            return URL(string: s)
        case "github":
            guard let o = c["owner"], let r = c["repo"], !o.isEmpty, !r.isEmpty else { return nil }
            if c["private"] == "true" { return nil }
            return URL(string: "https://github.com/\(o)/\(r)/releases/latest/download/")
        case "s3":
            guard let b = c["bucket"] else { return nil }
            let path = (c["path"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let host = c["region"].map { "\(b).s3.\($0).amazonaws.com" } ?? "\(b).s3.amazonaws.com"
            return URL(string: "https://\(host)/" + (path.isEmpty ? "" : path + "/"))
        default:
            return nil
        }
    }

    /// 选下载包：本机 arm64 优先带 arm64 的，其次 universal，其次不带 x64 的；zip 优先于 dmg。
    public static func pick(_ files: [FileEntry], arm: Bool = isArm) -> FileEntry? { ranked(files, arm: arm).first }

    /// 按 pick 的顺序排好的全部候选（第一个下不到时换下一个）
    public static func ranked(_ files: [FileEntry], arm: Bool = isArm) -> [FileEntry] {
        let mac = files.filter { $0.url.hasSuffix(".zip") || $0.url.hasSuffix(".dmg") }
        func score(_ f: FileEntry) -> Int {
            let u = f.url.lowercased()
            var s = 0
            let hasArm = u.contains("arm64") || u.contains("aarch64") || u.contains("apple")
            let hasX64 = u.contains("x64") || u.contains("x86_64") || u.contains("intel")
            if arm { s += hasArm ? 30 : (u.contains("universal") ? 20 : (hasX64 ? -50 : 10)) }
            else { s += hasX64 ? 30 : (u.contains("universal") ? 20 : (hasArm ? -50 : 10)) }
            if u.hasSuffix(".zip") { s += 5 }
            return s
        }
        return mac.filter { score($0) > 0 }.sorted { score($0) > score($1) }
    }

    public static let isArm: Bool = {
        var sysinfo = utsname(); uname(&sysinfo)
        let m = withUnsafePointer(to: &sysinfo.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
        return m.hasPrefix("arm")
    }()

    /// channel 不是 latest 时，electron-updater 读 <channel>-mac.yml（Typeless 的 channel 是 arm64）。
    public static func feedNames(_ appUpdateYML: String) -> [String] {
        let ch = flat(appUpdateYML)["channel"].flatMap { $0.isEmpty ? nil : $0 } ?? "latest"
        return ch == "latest" ? ["latest-mac.yml"] : ["\(ch)-mac.yml", "latest-mac.yml"]
    }

    public static func check(_ app: InstalledApp, appUpdateYML: String) async throws -> UpdateInfo? {
        guard let base = feedBase(appUpdateYML) else { return nil }
        let data = try await HTTP.getFirst(feedNames(appUpdateYML).map { base.appendingPathComponent($0) })
        let yml = String(decoding: data, as: UTF8.self)
        let top = flat(yml)
        guard let v = top["version"], !v.isEmpty else { return nil }
        var entries = files(yml)
        if entries.isEmpty, let p = top["path"] { entries = [FileEntry(url: p, sha512: top["sha512"])] }
        func link(_ e: FileEntry) -> URL? {
            if e.url.hasPrefix("http") { return URL(string: e.url) }
            return URL(string: e.url.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? e.url, relativeTo: base)?.absoluteURL
        }
        var f = pick(entries)
        // 有新版时才核对：yml 里写的包不一定真传了（Gridea 0.9.3 只传了 dmg，zip 是 404），换下一个能下到的
        let cands = ranked(entries)
        if cands.count > 1, v != app.version, let first = cands.first, let u = link(first), !(await reachable(u)) {
            for e in cands.dropFirst() { if let u2 = link(e), await reachable(u2) { f = e; break } }
        }
        let dl = f.flatMap(link)
        let date = top["releaseDate"].flatMap { ISO8601DateFormatter.flexible($0) }
        return UpdateInfo(source: .electron, version: v, downloadURL: dl, sha512: f?.sha512, releaseDate: date)
    }
}

extension ElectronSource {
    /// 只取第一个字节看地址在不在
    static func reachable(_ url: URL) async -> Bool {
        var req = URLRequest(url: url)
        req.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        req.timeoutInterval = 15
        guard let (_, resp) = try? await HTTP.session.data(for: req), let h = resp as? HTTPURLResponse else { return false }
        return (200..<300).contains(h.statusCode)
    }
}

extension ISO8601DateFormatter {
    /// 带或不带毫秒的 ISO 8601。
    static func flexible(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}
