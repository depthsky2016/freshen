import Foundation

/// Sparkle appcast 解析：取当前系统能装、正式渠道里最高的一条。
public enum SparkleSource {
    public struct Item: Equatable {
        public var shortVersion: String?
        public var version: String?
        public var url: URL?
        public var edSignature: String?
        public var minimumSystem: String?
        public var channel: String?
        public var os: String?
        public var releaseNotes: URL?
        public var notes: String?
        public var pubDate: Date?
        /// enclosure 写的文件字节数（没写或写 0 为 nil）
        public var length: Int64?
        public var displayVersion: String { shortVersion ?? version ?? "" }
    }

    public static func parse(_ data: Data) -> [Item] {
        let d = Delegate()
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = false
        p.delegate = d
        p.parse()
        return d.items
    }

    /// 选出最新的可装条目。
    public static func best(_ items: [Item], osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Item? {
        let os = [osVersion.majorVersion, osVersion.minorVersion, osVersion.patchVersion]
        let ok = items.filter { it in
            guard it.url != nil else { return false }
            if let ch = it.channel, !ch.isEmpty { return false }           // 只要正式渠道
            if let o = it.os, !o.lowercased().contains("mac") { return false }
            if let m = it.minimumSystem, Version.compare(Version.components(m), os) == .orderedDescending { return false }
            return !it.displayVersion.isEmpty
        }
        return ok.max { a, b in
            let av = Version.components(a.version ?? a.displayVersion), bv = Version.components(b.version ?? b.displayVersion)
            let r = Version.compare(av, bv)
            if r != .orderedSame { return r == .orderedAscending }
            return Version.compare(Version.components(a.displayVersion), Version.components(b.displayVersion)) == .orderedAscending
        }
    }

    /// Sparkle 的规则是拿 CFBundleVersion 和 sparkle:version 比。两边能比就按它，否则退回展示版本。
    public static func isOutdated(_ app: InstalledApp, _ item: Item) -> Bool {
        if let rb = item.version, !rb.isEmpty, let r = Version.compare(app.build, rb) {
            // build 能比较时以 build 为准；但若展示版本远端反而更旧，判不更新（防 build 体系换过）
            if let rs = item.shortVersion, let s = Version.compare(app.version, rs), s == .orderedDescending { return false }
            return r == .orderedAscending
        }
        return Version.isOutdated(installedVersion: app.version, installedBuild: app.build,
                                  remoteVersion: item.displayVersion, remoteBuild: nil)
    }

    /// maxMajor：用户选了「停在 N.x」时，只在 N.x 里挑最新；N.x 里没有更新时返回整体最新（之后会被忽略规则挡住）。
    public static func check(_ app: InstalledApp, feed: String, maxMajor: Int? = nil) async throws -> UpdateInfo? {
        guard let url = URL(string: feed) else { return nil }
        let data = try await HTTP.get(url)
        let items = parse(data)
        guard var it = best(items) else { return nil }
        if let m = maxMajor, let held = best(items.filter { (Version.components($0.displayVersion).first ?? 0) <= m }), isOutdated(app, held) {
            it = held
        }
        if let u = it.url, let l = it.length { DownloadHints.shared.setLength(l, for: u) }
        return UpdateInfo(source: .sparkle, version: it.displayVersion, build: it.version, downloadURL: it.url,
                          edSignature: it.edSignature, releaseNotesURL: it.releaseNotes, releaseDate: it.pubDate,
                          notes: it.notes)
    }

    /// RFC 822（Sparkle 的 pubDate），兼容几种常见写法。
    public static func parseDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "yyyy-MM-dd'T'HH:mm:ssZ"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        if let n = Double(s), n > 1_000_000_000 { return Date(timeIntervalSince1970: n) }
        return nil
    }

    final class Delegate: NSObject, XMLParserDelegate {
        var items: [Item] = []
        var cur: Item?
        var text = ""
        var inDeltas = false
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName q: String?, attributes a: [String: String] = [:]) {
            text = ""
            switch name {
            case "item": cur = Item()
            case "sparkle:deltas": inDeltas = true
            case "enclosure":
                // 增量包（sparkle:deltas 里的）不要，签名也只取整包那一个
                guard cur != nil, !inDeltas, cur?.url == nil else { return }
                // 有的源一条 item 带多个 enclosure（不同系统），只取第一个 mac 的
                let os = a["sparkle:os"]
                if let o = os, !o.lowercased().contains("mac") { return }
                guard let u = a["url"].flatMap({ URL(string: $0.trimmingCharacters(in: .whitespaces)) }) else { return }
                cur?.url = u
                if let v = a["sparkle:version"], cur?.version == nil { cur?.version = v }
                if let v = a["sparkle:shortVersionString"], cur?.shortVersion == nil { cur?.shortVersion = v }
                if let v = a["sparkle:edSignature"] { cur?.edSignature = v }
                if let l = a["length"].flatMap({ Int64($0.trimmingCharacters(in: .whitespaces)) }), l > 0 { cur?.length = l }
                if let o = os { cur?.os = o }
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ parser: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName q: String?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            defer { text = "" }
            guard cur != nil else { return }
            switch name {
            case "sparkle:version": if !t.isEmpty { cur?.version = t }
            case "sparkle:shortVersionString": if !t.isEmpty { cur?.shortVersion = t }
            case "sparkle:minimumSystemVersion": cur?.minimumSystem = t
            case "sparkle:channel": cur?.channel = t
            case "sparkle:releaseNotesLink", "sparkle:fullReleaseNotesLink": if cur?.releaseNotes == nil { cur?.releaseNotes = URL(string: t) }
            case "pubDate": if !inDeltas { cur?.pubDate = SparkleSource.parseDate(t) }
            case "description": if !inDeltas, cur?.notes == nil { cur?.notes = ReleaseNotes.plainText(t) }
            case "sparkle:deltas": inDeltas = false
            case "item": if let c = cur { items.append(c) }; cur = nil
            default: break
            }
        }
    }
}
