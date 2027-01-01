import AppKit
import UniformTypeIdentifiers

// 第五十一轮：随手要算的，和这台 Mac 闹小毛病时用的。都不要额外的权限。

// MARK: - 换算

public enum Units {
    public enum Kind: String, CaseIterable, Sendable { case money, length, mass, temperature, area, volume, speed, data }
    public struct Unit: Sendable, Hashable, Identifiable {
        public let id: String
        /// 换到基准单位：v * k + b
        let k: Double, b: Double
        /// 只有中文里用的
        public let local: Bool
        init(_ id: String, _ k: Double, _ b: Double = 0, local: Bool = false) { self.id = id; self.k = k; self.b = b; self.local = local }
    }
    public static func units(_ k: Kind) -> [Unit] {
        switch k {
        case .money: return []
        case .length: return [.init("mm", 0.001), .init("cm", 0.01), .init("m", 1), .init("km", 1000), .init("in", 0.0254), .init("ft", 0.3048), .init("yd", 0.9144), .init("mi", 1609.344), .init("chi", 1.0 / 3, local: true), .init("li", 500, local: true)]
        case .mass: return [.init("g", 0.001), .init("kg", 1), .init("t", 1000), .init("oz", 0.028349523125), .init("lb", 0.45359237), .init("liang", 0.05, local: true), .init("jin", 0.5, local: true)]
        case .temperature: return [.init("C", 1), .init("F", 5.0 / 9, -160.0 / 9), .init("K", 1, -273.15)]
        case .area: return [.init("m2", 1), .init("ha", 10000), .init("km2", 1e6), .init("ft2", 0.09290304), .init("acre", 4046.8564224), .init("mu", 2000.0 / 3, local: true)]
        case .volume: return [.init("ml", 0.001), .init("l", 1), .init("m3", 1000), .init("cup", 0.2365882365), .init("floz", 0.0295735295625), .init("gal", 3.785411784)]
        case .speed: return [.init("kmh", 1 / 3.6), .init("mph", 0.44704), .init("ms", 1), .init("kn", 1852.0 / 3600)]
        // 网速按兆比特说，文件按兆字节说，最容易弄混
        case .data: return [.init("KB", 1e3), .init("MB", 1e6), .init("GB", 1e9), .init("TB", 1e12), .init("Mbit", 1e6 / 8), .init("Gbit", 1e9 / 8), .init("GiB", 1_073_741_824)]
        }
    }
    public static func turn(_ v: Double, _ a: Unit, _ b: Unit) -> Double { (v * a.k + a.b - b.b) / b.k }
    /// 逗号和点谁在最后谁是小数点；只有一个逗号、后面正好三位的当千分号
    public static func number(_ s: String) -> Double? {
        var t = s.replacingOccurrences(of: "。", with: ".").replacingOccurrences(of: "，", with: ",").filter { !$0.isWhitespace }
        if let c = t.lastIndex(of: ",") {
            let dot = t.lastIndex(of: "."), tail = t[t.index(after: c)...].count
            let decimal = dot.map { $0 < c } ?? (t.filter { $0 == "," }.count == 1 && tail != 3)
            t = decimal ? t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") : t.replacingOccurrences(of: ",", with: "")
        }
        return Double(t).flatMap { $0.isFinite ? $0 : nil }
    }
    /// 大数两位小数，小数留四位有效
    public static func text(_ v: Double, locale: Locale = .current) -> String {
        let f = NumberFormatter(); f.locale = locale; f.numberStyle = .decimal
        if v != 0, abs(v) < 1 { f.usesSignificantDigits = true; f.maximumSignificantDigits = 4 } else { f.maximumFractionDigits = abs(v) >= 1000 ? 2 : 4 }
        return f.string(from: v as NSNumber) ?? "\(v)"
    }
}

/// 汇率：frankfurter.dev，欧洲央行每个工作日公布的参考价，不用密钥。请求里只有「要汇率表」，不带金额和币种
public struct Rates: Codable, Sendable, Equatable {
    public let date: String, rates: [String: Double]
    public var at = Date()
    private enum CodingKeys: String, CodingKey { case date, rates, at }
    public init(date: String, rates: [String: Double], at: Date = Date()) { self.date = date; self.rates = rates; self.at = at }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        date = try c.decode(String.self, forKey: .date); rates = try c.decode([String: Double].self, forKey: .rates); at = (try? c.decode(Date.self, forKey: .at)) ?? Date()
    }
    /// 都是 1 欧元换多少
    public var codes: [String] { (Array(rates.keys) + ["EUR"]).sorted() }
    public func turn(_ v: Double, _ a: String, _ b: String) -> Double? {
        func r(_ c: String) -> Double? { c == "EUR" ? 1 : rates[c] }
        guard let x = r(a), let y = r(b), x > 0 else { return nil }
        return v / x * y
    }
    static let key = "toolRates"
    public static var last: Rates? { get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Rates.self, from: $0) } } set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) } }
    public static func fetch() async -> Rates? {
        var q = URLRequest(url: URL(string: "https://api.frankfurter.dev/v1/latest")!, timeoutInterval: 12)
        q.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (d, r) = try? await URLSession.shared.data(for: q), (r as? HTTPURLResponse)?.statusCode == 200, let v = try? JSONDecoder().decode(Rates.self, from: d), v.rates.count > 5 else { return nil }
        last = v
        return v
    }
}

// MARK: - 那边几点

public enum Zones {
    /// 可以挑的城市，从西到东
    public static let all = ["Pacific/Honolulu", "America/Los_Angeles", "America/Vancouver", "America/Denver", "America/Chicago", "America/Mexico_City", "America/New_York", "America/Toronto", "America/Sao_Paulo", "Europe/London", "Europe/Lisbon", "Europe/Paris", "Europe/Berlin", "Europe/Madrid", "Europe/Rome", "Europe/Amsterdam", "Europe/Zurich", "Europe/Stockholm", "Africa/Cairo", "Africa/Johannesburg", "Europe/Istanbul", "Europe/Moscow", "Asia/Dubai", "Asia/Kolkata", "Asia/Bangkok", "Asia/Jakarta", "Asia/Singapore", "Asia/Kuala_Lumpur", "Asia/Hong_Kong", "Asia/Shanghai", "Asia/Taipei", "Asia/Seoul", "Asia/Tokyo", "Australia/Sydney", "Australia/Melbourne", "Pacific/Auckland"]
    /// 头一次打开：避开自己在的时区
    public static func first(_ here: TimeZone) -> [String] { Array(["America/Los_Angeles", "America/New_York", "Europe/London", "Asia/Shanghai", "Asia/Tokyo"].filter { TimeZone(identifier: $0)?.secondsFromGMT() != here.secondsFromGMT() }.prefix(3)) }
    /// 城市名用系统的译名
    public static func city(_ id: String, locale: Locale) -> String {
        if id == "Asia/Shanghai", locale.language.languageCode?.identifier == "zh" { return "北京" }
        let f = DateFormatter(); f.locale = locale; f.timeZone = TimeZone(identifier: id); f.dateFormat = "VVV"
        return f.string(from: Date())
    }
    /// 那边是前一天、同一天还是后一天
    public static func shift(_ d: Date, _ z: TimeZone, from here: TimeZone) -> Int {
        func day(_ t: TimeZone) -> Int { Int(((d.timeIntervalSince1970 + Double(t.secondsFromGMT(for: d))) / 86400).rounded(.down)) }
        return day(z) - day(here)
    }
    /// 八点到晚上十点算方便
    public static func awake(_ d: Date, _ z: TimeZone) -> Bool { var c = Calendar(identifier: .gregorian); c.timeZone = z; return (8..<22).contains(c.component(.hour, from: d)) }
}

// MARK: - 算日子

public enum DayMath {
    public struct Gap: Equatable, Sendable { public let days: Int, work: Int }
    /// 头不算尾算。work 只去掉周末，不认放假和调休
    public static func gap(_ a: Date, _ b: Date, _ c: Calendar = .current) -> Gap {
        let x = c.startOfDay(for: a), y = c.startOfDay(for: b), n = c.dateComponents([.day], from: x, to: y).day ?? 0
        let (lo, m) = n >= 0 ? (x, n) : (y, -n)
        var w = m / 7 * 5
        for i in 0..<(m % 7) { if let d = c.date(byAdding: .day, value: m / 7 * 7 + i + 1, to: lo), ![1, 7].contains(c.component(.weekday, from: d)) { w += 1 } }
        return .init(days: n, work: w)
    }
    public static func after(_ d: Date, _ n: Int, _ c: Calendar = .current) -> Date { c.date(byAdding: .day, value: n, to: c.startOfDay(for: d)) ?? d }
}

// MARK: - 整理文字

public enum Tidy {
    public enum Act: String, CaseIterable, Sendable { case join, blank, json, simple, trad, upper, lower }
    /// 中日韩算一个字一个，别的按词
    public static func count(_ s: String) -> (words: Int, chars: Int) {
        var n = 0, inWord = false
        for u in s.unicodeScalars {
            if wide(u) { n += 1; inWord = false }
            else if CharacterSet.alphanumerics.contains(u) || (inWord && (u == "'" || u == "’" || u == "-")) { if !inWord { n += 1; inWord = true } }
            else { inWord = false }
        }
        return (n, s.filter { !$0.isWhitespace }.count)
    }
    static func wide(_ u: Unicode.Scalar) -> Bool { (0x3040...0x30FF).contains(u.value) || (0x3400...0x9FFF).contains(u.value) || (0xAC00...0xD7AF).contains(u.value) || (0x20000...0x323AF).contains(u.value) }
    private static func cjk(_ c: Character?) -> Bool { guard let u = c?.unicodeScalars.first else { return false }; return wide(u) || (0x3000...0x303F).contains(u.value) || (0xFF00...0xFFEF).contains(u.value) }
    /// 从 PDF 拷出来一行一断的接回整段：空行还是分段，列表项不接；中文直接接，西文补空格，行尾连字符去掉
    public static func join(_ s: String) -> String {
        var out: [String] = [], now = ""
        func item(_ l: String) -> Bool { l.range(of: #"^([-•·*▪◦]|\d{1,3}[.、)）]|[（(]\d{1,3}[)）]|[一二三四五六七八九十]{1,3}、)"#, options: .regularExpression) != nil }
        func flush() { if !now.isEmpty { out.append(now); now = "" } }
        for raw in s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { flush(); if out.last != "" { out.append("") }; continue }
            if item(l) { flush() }
            if now.isEmpty { now = l }
            else if now.hasSuffix("-"), now.dropLast().last?.isLetter == true, l.first?.isLowercase == true { now = String(now.dropLast()) + l }
            else { now += (cjk(now.last) || cjk(l.first) ? "" : " ") + l }
        }
        flush()
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public static func isJSON(_ s: String) -> Bool { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return (t.hasPrefix("{") || t.hasPrefix("[")) && (try? JSONSerialization.jsonObject(with: Data(t.utf8))) != nil }
    /// 只动空白，不重新排键、不改数字
    static func pretty(_ s: String) -> String {
        var o = "", d = 0, quoted = false, escaped = false
        func line() { o += "\n" + String(repeating: "  ", count: d) }
        let c = Array(s.trimmingCharacters(in: .whitespacesAndNewlines))
        var i = 0
        while i < c.count {
            let x = c[i]; i += 1
            if quoted { o.append(x); if escaped { escaped = false } else if x == "\\" { escaped = true } else if x == "\"" { quoted = false }; continue }
            switch x {
            case "\"": quoted = true; o.append(x)
            case "{", "[":
                o.append(x)
                var j = i; while j < c.count, c[j].isWhitespace { j += 1 }
                if j < c.count, c[j] == "}" || c[j] == "]" { o.append(c[j]); i = j + 1 } else { d += 1; line() }
            case "}", "]": d = max(0, d - 1); line(); o.append(x)
            case ",": o.append(x); line()
            case ":": o += ": "
            default: if !x.isWhitespace { o.append(x) }
            }
        }
        return o
    }
    public static func run(_ a: Act, _ s: String) -> String {
        switch a {
        case .join: return join(s)
        case .blank: return s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
        case .json: return pretty(s)
        case .simple: return s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s
        case .trad: return s.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? s
        case .upper: return s.uppercased()
        case .lower: return s.lowercased()
        }
    }
}

// MARK: - 双击用什么打开

public enum OpensWith {
    public enum Kind: String, CaseIterable, Sendable, Identifiable {
        case web, mail, pdf, picture, video, music, text, markdown, word, sheet, zip
        public var id: String { rawValue }
        var types: [String] {
            switch self {
            case .web: return []
            case .mail: return []
            case .pdf: return ["pdf"]
            case .picture: return ["jpg", "png", "heic", "gif", "webp", "tiff"]
            case .video: return ["mp4", "mov", "m4v", "mkv", "avi"]
            case .music: return ["mp3", "m4a", "wav", "flac"]
            case .text: return ["txt"]
            case .markdown: return ["md"]
            case .word: return ["docx", "doc"]
            case .sheet: return ["xlsx", "xls", "csv"]
            case .zip: return ["zip", "rar", "7z"]
            }
        }
        var scheme: String? { self == .web ? "https" : self == .mail ? "mailto" : nil }
    }
    public struct Row: Sendable, Identifiable, Equatable { public let kind: Kind, now: String?, apps: [String]; public var id: String { kind.rawValue }; public init(kind: Kind, now: String?, apps: [String]) { self.kind = kind; self.now = now; self.apps = apps } }
    /// 同一个 App 有几份的只留一份；安装盘、废纸篓和编译目录里的不算
    static func clean(_ l: [URL], now: URL?, id: (URL) -> String?) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for u in (now.map { [$0] } ?? []) + l {
            let p = u.path
            guard p == now?.path || p.hasPrefix("/Applications/") || p.hasPrefix("/System/Applications/") || p.hasPrefix(NSHomeDirectory() + "/Applications/") || p == "/System/Library/CoreServices/Applications/Archive Utility.app" else { continue }
            if seen.insert(id(u) ?? p).inserted { out.append(p) }
        }
        return out
    }
    private static func sample(_ k: Kind) -> UTType? { k.types.first.flatMap { UTType(filenameExtension: $0) } }
    public static func look() -> [Row] {
        let w = NSWorkspace.shared, id: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }
        return Kind.allCases.compactMap { k in
            let now: URL?, l: [URL]
            if let s = k.scheme { let u = URL(string: k == .web ? "https://example.com" : "mailto:a@example.com")!; now = w.urlForApplication(toOpen: u); l = w.urlsForApplications(toOpen: u); _ = s }
            else if let t = sample(k) { now = w.urlForApplication(toOpen: t); l = w.urlsForApplications(toOpen: t) }
            else { return nil }
            let a = clean(l, now: now, id: id)
            return a.isEmpty ? nil : Row(kind: k, now: now?.path, apps: a)
        }
    }
    /// 这一类里这个 App 认得的格式都换过去。网页和邮件系统会再问一次。返回换成了没有
    public static func set(_ k: Kind, _ app: String) async -> Bool {
        let u = URL(fileURLWithPath: app), w = NSWorkspace.shared
        if let s = k.scheme {
            do { try await w.setDefaultApplication(at: u, toOpenURLsWithScheme: s == "https" ? "http" : s) } catch { return false }
        } else {
            var ok = false
            for (i, t) in k.types.compactMap({ UTType(filenameExtension: $0) }).enumerated() {
                guard w.urlsForApplications(toOpen: t).contains(where: { $0.path == app }) else { continue }
                do { try await w.setDefaultApplication(at: u, toOpen: t); if i == 0 { ok = true } } catch {}
            }
            return ok
        }
        return true
    }
}

// MARK: - 小毛病

/// 哪里卡住就只重启哪里，不用重启整台 Mac。都是系统自己会马上再拉起来的
public enum QuickFix: String, CaseIterable, Sendable, Identifiable {
    case input, paste, finder, dock, menubar, notice, preview, airdrop, cloud
    public var id: String { rawValue }
    /// 要重启的进程名，第一个是看有没有再起来的那个
    public var names: [String] {
        switch self {
        case .input: return ["TextInputMenuAgent", "TextInputSwitcher", "imklaunchagent"]
        case .paste: return ["pboard"]
        case .finder: return ["Finder"]
        case .dock: return ["Dock"]
        case .menubar: return ["ControlCenter", "SystemUIServer"]
        case .notice: return ["NotificationCenter", "usernoted"]
        case .preview: return ["QuickLookUIService", "QuickLookSatellite"]
        case .airdrop: return ["sharingd"]
        case .cloud: return ["bird", "fileproviderd"]
        }
    }
    public enum Outcome: Sendable, Equatable { case done, notBack, nothing }
    /// 只动系统自带的、自己名下的
    static func system(_ p: String) -> Bool { ["/System/", "/usr/libexec/", "/usr/sbin/"].contains(where: p.hasPrefix) }
    static func typing(_ p: String) -> Bool { ["/Library/Input Methods/", "/System/Library/Input Methods/", NSHomeDirectory() + "/Library/Input Methods/"].contains(where: p.hasPrefix) }
    static func running(_ names: Set<String>, allowed: (String) -> Bool = system) -> [pid_t: String] {
        let n = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        var ids = [pid_t](repeating: 0, count: Int(n) / 4 + 32)
        let got = Int(proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &ids, Int32(ids.count * 4))) / 4
        var o: [pid_t: String] = [:]
        for p in ids.prefix(max(0, got)) where p > 0 { if let q = NetUse.path(p), allowed(q) { let m = (q as NSString).lastPathComponent; if names.isEmpty || names.contains(m) { o[p] = m } } }
        return o
    }
    public func run() -> Outcome {
        if self == .preview { Shell.run("/usr/bin/qlmanage", ["-r"], timeout: 10); Shell.run("/usr/bin/qlmanage", ["-r", "cache"], timeout: 10); for p in Self.running(Set(names)).keys { kill(p, SIGTERM) }; return .done }
        // 搜狗、微信这些输入法也在这里：停掉，下次打字系统会再拉起来
        if self == .input { for p in Self.running([], allowed: Self.typing).keys { kill(p, SIGTERM) } }
        return Self.restart(names, allowed: Self.system)
    }
    static func restart(_ names: [String], allowed: (String) -> Bool, wait: Double = 8) -> Outcome {
        let old = running(Set(names), allowed: allowed)
        guard !old.isEmpty else { return .nothing }
        for p in old.keys { kill(p, SIGTERM) }
        // 排在第一、原来就开着的那个回来了才算好
        guard let key = names.first(where: { old.values.contains($0) }) else { return .nothing }
        let end = Date().addingTimeInterval(wait)
        while Date() < end {
            usleep(250_000)
            if running([key], allowed: allowed).keys.contains(where: { old[$0] == nil }) { return .done }
        }
        return .notBack
    }
}

// MARK: - 本机信息

public struct MacInfo: Sendable, Equatable {
    public var model = "", code = "", chip = "", memory = "", serial = "", system = "", disk: Int64 = 0, free: Int64 = 0, since: Date?
    public init() {}
    static func read(_ d: Data) -> MacInfo {
        var i = MacInfo()
        let h = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["SPHardwareDataType"] as? [[String: Any]]
        guard let r = h?.first else { return i }
        func s(_ k: String) -> String { r[k] as? String ?? "" }
        i.model = s("machine_name"); i.code = s("machine_model"); i.chip = s("chip_type").isEmpty ? s("cpu_type") : s("chip_type"); i.memory = s("physical_memory"); i.serial = s("serial_number")
        return i
    }
    /// 「MacBook Pro (14-inch, Nov 2023)」这样的全名，苹果芯片的机器上才有
    static var fullName: String? {
        let e = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard e != 0 else { return nil }
        defer { IOObjectRelease(e) }
        guard let d = IORegistryEntryCreateCFProperty(e, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data else { return nil }
        let t = String(decoding: d.prefix { $0 != 0 }, as: UTF8.self)
        return t.isEmpty ? nil : t
    }
    public static func look() -> MacInfo {
        var i = read(Data((Shell.run("/usr/sbin/system_profiler", ["SPHardwareDataType", "-json"], timeout: 20)?.stdout ?? "").utf8))
        if let n = fullName { i.model = n }
        let v = ProcessInfo.processInfo.operatingSystemVersion
        i.system = "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
        if let r = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) { i.disk = Int64(r.volumeTotalCapacity ?? 0); i.free = r.volumeAvailableCapacityForImportantUsage ?? 0 }
        var t = timeval(), n = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &t, &n, nil, 0) == 0, t.tv_sec > 0 { i.since = Date(timeIntervalSince1970: Double(t.tv_sec)) }
        return i
    }
}

/// 扫一下就连上 Wi‑Fi 的那种二维码
public enum WiFiCode {
    static func escape(_ s: String) -> String { s.reduce(into: "") { o, c in if "\\;,\":".contains(c) { o.append("\\") }; o.append(c) } }
    public static func text(name: String, password: String) -> String { name.isEmpty ? "" : "WIFI:T:\(password.isEmpty ? "nopass" : "WPA");S:\(escape(name));" + (password.isEmpty ? "" : "P:\(escape(password));") + ";" }
}
