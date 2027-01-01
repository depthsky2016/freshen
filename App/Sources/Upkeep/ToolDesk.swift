import SwiftUI
import AppKit
import UniformTypeIdentifiers
import UpkeepCore

// 第五十一轮（2027-01-01 作者「小工具不够，第一性原理的想用户还会需要什么」）。
// 人在电脑前会卡住的几种时候：随手要算、字要理一理、双击总被错的 App 打开、哪儿卡住了又不想重启、要报配置。

/// 输入框的底
private struct Well: ViewModifier { func body(content: Content) -> some View { content.padding(.horizontal, 10).frame(height: 28).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06))) } }
private extension View { func well() -> some View { modifier(Well()) } }

@MainActor final class DeskBox: ObservableObject {
    static let shared = DeskBox()
    private let d = UserDefaults.standard
    // 换算
    @Published var kind = Units.Kind(rawValue: UserDefaults.standard.string(forKey: "toolUnitKind") ?? "") ?? .money { didSet { if kind != oldValue { d.set(kind.rawValue, forKey: "toolUnitKind"); pickPair() } } }
    @Published var amount = "100"
    @Published var from = "USD"
    @Published var to = "CNY"
    @Published var rates = Rates.last
    @Published var ratesBusy = false
    @Published var ratesFailed = false
    // 那边几点
    @Published var cities: [String] = UserDefaults.standard.stringArray(forKey: "toolCities") ?? Zones.first(.current) { didSet { d.set(cities, forKey: "toolCities") } }
    @Published var ahead = 0.0
    // 算日子
    @Published var day1 = Date()
    @Published var day2 = Date().addingTimeInterval(30 * 86400)
    @Published var plus = "100"
    // 整理文字
    @Published var words = "" { didSet { if words != made { back = nil } } }
    @Published var back: String?
    private var made: String?
    // 双击用什么打开
    @Published var opens: [OpensWith.Row]?
    @Published var turned: (kind: OpensWith.Kind, was: String)?
    @Published var refused: OpensWith.Kind?
    // 小毛病
    @Published var fixing: QuickFix?
    @Published var fixed: [QuickFix: QuickFix.Outcome] = [:]
    // 本机
    @Published var mac: MacInfo?

    private init() { pickPair() }
    static func home() -> String { let c = Locale.current.currency?.identifier ?? "CNY"; return Rates.last.map { $0.codes.contains(c) } ?? true ? c : "EUR" }
    func units() -> [Units.Unit] { Units.units(kind).filter { !$0.local || L10n.isChinese } }
    /// 每一类记住上次换的那一对
    private func pickPair() {
        if let p = d.stringArray(forKey: "toolPair." + kind.rawValue), p.count == 2 { from = p[0]; to = p[1]; return }
        switch kind {
        case .money: let h = Self.home(); from = h == "USD" ? "EUR" : "USD"; to = h
        case .length: from = "in"; to = "cm"
        case .mass: from = "lb"; to = "kg"
        case .temperature: from = "F"; to = "C"
        case .area: from = "ft2"; to = "m2"
        case .volume: from = "floz"; to = "ml"
        case .speed: from = "mph"; to = "kmh"
        case .data: from = "Mbit"; to = "MB"
        }
    }
    func pick(from a: String, to b: String) { from = a; to = b; d.set([a, b], forKey: "toolPair." + kind.rawValue) }
    var result: Double? {
        guard let v = Units.number(amount) else { return nil }
        if kind == .money { return rates?.turn(v, from, to) }
        let l = Units.units(kind)
        guard let a = l.first(where: { $0.id == from }), let b = l.first(where: { $0.id == to }) else { return nil }
        return Units.turn(v, a, b)
    }
    /// 汇率半天取一次
    func readRates() {
        guard !Env.snapshot, kind == .money, !ratesBusy, rates.map({ Date().timeIntervalSince($0.at) > 43200 }) ?? true else { return }
        ratesBusy = true; ratesFailed = false
        Task { let r = await Rates.fetch(); if let r { rates = r }; ratesFailed = r == nil; ratesBusy = false }
    }
    func tidy(_ a: Tidy.Act) { let was = words, r = Tidy.run(a, words); made = r; words = r; back = was == r ? back : was }
    func undoTidy() { if let b = back { made = nil; words = b; back = nil } }

    func readOpens() { guard !Env.snapshot else { return }; Task { opens = await Task.detached(priority: .userInitiated) { OpensWith.look() }.value } }
    func open(_ k: OpensWith.Kind, with app: String) {
        let was = opens?.first { $0.kind == k }?.now
        guard was != app else { return }
        ToolBox.shared.ui(.tool_opens_set); refused = nil; turned = nil
        Task {
            let ok = await OpensWith.set(k, app)
            opens = await Task.detached(priority: .userInitiated) { OpensWith.look() }.value
            withAnimation(.snappy(duration: 0.2)) { if ok, let was { turned = (k, was) } else if !ok { refused = k } }
        }
    }
    func fix(_ f: QuickFix) {
        guard fixing == nil else { return }
        ToolBox.shared.ui(.tool_fix_run); fixing = f; fixed[f] = nil
        Task { let r = await Task.detached(priority: .userInitiated) { f.run() }.value; withAnimation(.snappy(duration: 0.2)) { fixed[f] = r; fixing = nil } }
    }
    func readMac() { guard !Env.snapshot, mac == nil else { return }; Task { mac = await Task.detached(priority: .userInitiated) { MacInfo.look() }.value } }

    func sample(_ s: String) {
        if s == "convert" { rates = Rates(date: "2026-12-31", rates: ["USD": 1.0585, "CNY": 7.0565]); kind = .money; from = "USD"; to = "CNY"; amount = "100" }
        if s == "units" { kind = .length; from = "in"; to = "cm"; amount = "27" }
        cities = ["America/Los_Angeles", "America/New_York", "Europe/London", "Asia/Tokyo"]
        words = s == "words" ? "这段字是从 PDF 里拷出来的，\n每一行都断开了，\n粘贴到邮件里很难看。" : ""
        let p = "/System/Applications/Preview.app", t = "/System/Applications/TextEdit.app"
        opens = [.init(kind: .web, now: "/Applications/Safari.app", apps: ["/Applications/Safari.app"]), .init(kind: .mail, now: "/System/Applications/Mail.app", apps: []), .init(kind: .pdf, now: p, apps: [p, t]), .init(kind: .picture, now: p, apps: [p]), .init(kind: .video, now: "/System/Applications/QuickTime Player.app", apps: []), .init(kind: .music, now: "/System/Applications/Music.app", apps: []), .init(kind: .text, now: t, apps: [t]), .init(kind: .zip, now: "/System/Library/CoreServices/Applications/Archive Utility.app", apps: [])]
        if s == "opens" { turned = (.pdf, "/Applications/Safari.app") }
        fixed = s == "fix" ? [.input: .done] : [:]
        var i = MacInfo(); i.model = "MacBook Pro (14-inch, Nov 2023)"; i.code = "Mac15,6"; i.chip = "Apple M3 Pro"; i.memory = "36 GB"; i.system = "macOS 27.3"; i.serial = "C02EXAMPLE"; i.disk = 994_662_584_320; i.free = 212_000_000_000; i.since = Date().addingTimeInterval(-9 * 86400); mac = i
        FileTrayBox.shared.sample(s); ToolFinderBox.shared.text = s.hasPrefix("find:") ? String(s.dropFirst(5)) : s == "find" ? L10n.t("视频太大", "video") : ""
    }
}

/// 一行能点的小键
private struct Chip: View {
    let t: String, on: Bool, go: () -> Void
    var body: some View {
        Button(action: go) { Text(t).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? UP.accent : .primary).lineLimit(1).padding(.horizontal, 10).frame(height: 26).background(Capsule().fill(on ? UP.accentSoft : Color.primary.opacity(0.06))).contentShape(Capsule()) }
            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - 换算

struct ConvertPane: View {
    @ObservedObject private var d = DeskBox.shared
    var wide = false
    var body: some View {
        Flow(spacing: 6) { ForEach(Units.Kind.allCases, id: \.self) { k in Chip(t: Self.name(k), on: d.kind == k) { withAnimation(.snappy(duration: 0.15)) { d.kind = k }; d.readRates() } } }
        let a = HStack(spacing: 8) {
            TextField("0", text: $d.amount).textFieldStyle(.plain).font(.system(size: 17, weight: .medium)).monospacedDigit().well().frame(minWidth: 70, maxWidth: wide ? 160 : .infinity).accessibilityLabel(L10n.t("数量", "Amount"))
            unit(d.from) { d.pick(from: $0, to: $0 == d.to ? d.from : d.to) }
        }
        let b = HStack(spacing: 8) {
            Text(d.result.map { v in d.kind == .money && abs(v) >= 0.1 ? v.formatted(.number.precision(.fractionLength(2)).locale(L10n.locale)) : Units.text(v, locale: L10n.locale) } ?? "–").font(.system(size: 17, weight: .semibold)).monospacedDigit().textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.6).frame(minWidth: 70, maxWidth: wide ? nil : .infinity, alignment: .leading).fixedSize(horizontal: wide, vertical: true).padding(.leading, wide ? 0 : 10)
            unit(d.to) { d.pick(from: $0 == d.from ? d.to : d.from, to: $0) }
        }
        let swap = Button { d.pick(from: d.to, to: d.from) } label: { Image(systemName: wide ? "arrow.left.arrow.right" : "arrow.up.arrow.down").foregroundStyle(UP.accent).frame(width: 28, height: wide ? 28 : 18).contentShape(Rectangle()) }.buttonStyle(.plain).help(L10n.t("对调", "Swap")).accessibilityLabel(L10n.t("对调", "Swap"))
        Group { if wide { HStack(spacing: 14) { a; swap; b; Spacer(minLength: 0) } } else { VStack(alignment: .leading, spacing: 4) { a; swap; b } } }.onAppear { d.readRates() }
        if d.kind == .money {
            Group {
                if let r = d.rates { Text(L10n.t("\(r.date) 欧洲央行参考价，银行和刷卡的价会差一点。", "European Central Bank reference rate, \(r.date). Banks and cards differ a little.")) }
                else if d.ratesBusy { Text(L10n.t("正在取汇率…", "Getting rates…")) }
                else if d.ratesFailed { Text(L10n.t("汇率没取到，先看看有没有连上网。", "Couldn’t get rates. Check that you’re online.")) }
            }.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    func unit(_ now: String, _ set: @escaping (String) -> Void) -> some View {
        Menu {
            if d.kind == .money {
                let all = d.rates?.codes ?? ["CNY", "EUR", "USD"], top = ["CNY", "USD", "EUR", "JPY", "HKD", "GBP", "KRW"].filter(all.contains)
                ForEach(top, id: \.self) { c in Button(Self.money(c)) { set(c) } }
                Divider()
                ForEach(all.filter { !top.contains($0) }, id: \.self) { c in Button(Self.money(c)) { set(c) } }
            } else { ForEach(d.units()) { u in Button(Self.name(u.id)) { set(u.id) } } }
        } label: { Down(d.kind == .money ? now : Self.name(now)) }.menuStyle(.button).buttonStyle(PillStyle()).fixedSize()
    }
    static func money(_ c: String) -> String { L10n.locale.localizedString(forCurrencyCode: c).map { "\(c) \($0)" } ?? c }
    static func name(_ k: Units.Kind) -> String {
        switch k {
        case .money: return L10n.t("汇率", "Currency")
        case .length: return L10n.t("长度", "Length")
        case .mass: return L10n.t("重量", "Weight")
        case .temperature: return L10n.t("温度", "Temperature")
        case .area: return L10n.t("面积", "Area")
        case .volume: return L10n.t("容量", "Volume")
        case .speed: return L10n.t("速度", "Speed")
        case .data: return L10n.t("文件和网速", "Data")
        }
    }
    static func name(_ u: String) -> String {
        switch u {
        case "mm": return L10n.t("毫米", "mm")
        case "cm": return L10n.t("厘米", "cm")
        case "m": return L10n.t("米", "m")
        case "km": return L10n.t("公里", "km")
        case "in": return L10n.t("英寸", "in")
        case "ft": return L10n.t("英尺", "ft")
        case "yd": return L10n.t("码", "yd")
        case "mi": return L10n.t("英里", "mi")
        case "chi": return "尺"
        case "li": return "里"
        case "g": return L10n.t("克", "g")
        case "kg": return L10n.t("公斤", "kg")
        case "t": return L10n.t("吨", "t")
        case "oz": return L10n.t("盎司", "oz")
        case "lb": return L10n.t("磅", "lb")
        case "liang": return L10n.t("两", "liang")
        case "jin": return "斤"
        case "C": return L10n.t("摄氏度", "°C")
        case "F": return L10n.t("华氏度", "°F")
        case "K": return L10n.t("开尔文", "K")
        case "m2": return L10n.t("平方米", "m²")
        case "ha": return L10n.t("公顷", "ha")
        case "km2": return L10n.t("平方公里", "km²")
        case "ft2": return L10n.t("平方英尺", "ft²")
        case "acre": return L10n.t("英亩", "acre")
        case "mu": return L10n.t("亩", "mu")
        case "ml": return L10n.t("毫升", "ml")
        case "l": return L10n.t("升", "L")
        case "m3": return L10n.t("立方米", "m³")
        case "cup": return L10n.t("美制杯", "US cup")
        case "floz": return L10n.t("美制液盎司", "US fl oz")
        case "gal": return L10n.t("美制加仑", "US gal")
        case "kmh": return L10n.t("公里/时", "km/h")
        case "mph": return L10n.t("英里/时", "mph")
        case "ms": return L10n.t("米/秒", "m/s")
        case "kn": return L10n.t("节", "kn")
        case "Mbit": return L10n.t("Mbps（宽带说的兆）", "Mbps")
        case "Gbit": return "Gbps"
        case "MB": return L10n.t("MB（文件的兆）", "MB")
        default: return u
        }
    }
}
/// 一行放不下就换行
struct Flow: Layout {
    var spacing: CGFloat = 6
    private func rows(_ w: CGFloat, _ s: Subviews) -> ([CGPoint], CGSize) {
        var p: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0, m: CGFloat = 0
        for v in s { let z = v.sizeThatFits(.unspecified); if x > 0, x + z.width > w { x = 0; y += h + spacing; h = 0 }; p.append(.init(x: x, y: y)); x += z.width + spacing; h = max(h, z.height); m = max(m, x - spacing) }
        return (p, .init(width: m, height: y + h))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { rows(proposal.width ?? .infinity, subviews).1 }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { for (p, v) in zip(rows(b.width, subviews).0, subviews) { v.place(at: .init(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) } }
}

// MARK: - 那边几点

struct ZonesPane: View {
    @ObservedObject private var d = DeskBox.shared
    var wide = false
    var body: some View {
        SwiftUI.TimelineView(.everyMinute) { c in
            // 挪动时按整半小时走，约时间用得上
            let at = d.ahead == 0 ? c.date : Date(timeIntervalSince1970: (c.date.addingTimeInterval(d.ahead * 3600).timeIntervalSince1970 / 1800).rounded() * 1800)
            VStack(alignment: .leading, spacing: 8) {
                row(TimeZone.current.identifier, at, here: true)
                ForEach(d.cities, id: \.self) { row($0, at, here: false) }
                HStack(spacing: 10) {
                    Slider(value: $d.ahead, in: -12...12, step: 0.5).controlSize(.small).tint(UP.accent).accessibilityLabel(L10n.t("挪到几点", "Shift time"))
                    if d.ahead == 0 { Text(L10n.t("拖着约时间", "Drag to plan")).foregroundStyle(.secondary).fixedSize() } else { Button(L10n.t("回到现在", "Now")) { d.ahead = 0 }.buttonStyle(UPLink()).fixedSize() }
                }.padding(.top, 2)
                HStack(spacing: 14) {
                    Menu(L10n.t("加一个城市", "Add a City")) { ForEach(Zones.all.filter { !d.cities.contains($0) }, id: \.self) { z in Button(Zones.city(z, locale: L10n.locale)) { withAnimation(.snappy(duration: 0.2)) { d.cities.append(z) } } } }.menuStyle(.button).buttonStyle(PillStyle()).menuIndicator(.hidden).fixedSize()
                    Spacer(minLength: 0)
                    CopyButton(text: ([TimeZone.current.identifier] + d.cities).map { Zones.city($0, locale: L10n.locale) + " " + time($0, at) + (day($0, at).map { " " + $0 } ?? "") }.joined(separator: "\n"))
                }
            }
        }
        .frame(maxWidth: wide ? 520 : .infinity)
    }
    func time(_ z: String, _ at: Date) -> String { let f = DateFormatter(); f.locale = L10n.locale; f.timeZone = TimeZone(identifier: z); f.dateStyle = .none; f.timeStyle = .short; return f.string(from: at) }
    func day(_ z: String, _ at: Date) -> String? { let s = Zones.shift(at, TimeZone(identifier: z) ?? .current, from: .current); return s == 0 ? nil : s > 0 ? L10n.t("后一天", "next day") : L10n.t("前一天", "day before") }
    func row(_ z: String, _ at: Date, here: Bool) -> some View {
        let t = TimeZone(identifier: z) ?? .current, up = Zones.awake(at, t)
        return HStack(spacing: 8) {
            Image(systemName: up ? "sun.max" : "moon.fill").font(.system(size: 12)).foregroundStyle(up ? UP.accent : .secondary).frame(width: 18).accessibilityLabel(up ? L10n.t("白天", "Daytime") : L10n.t("夜里", "Night"))
            Text(Zones.city(z, locale: L10n.locale)).lineLimit(1)
            if here { Text(L10n.t("这边", "Here")).foregroundStyle(.secondary) }
            Spacer(minLength: 8)
            if let s = day(z, at) { Text(s).foregroundStyle(.secondary) }
            Text(time(z, at)).font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(up ? .primary : .secondary)
            if !here { Button { withAnimation(.snappy(duration: 0.2)) { d.cities.removeAll { $0 == z } } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(L10n.t("拿掉", "Remove")) } else { Color.clear.frame(width: 18, height: 18) }
        }.frame(minHeight: 22)
    }
}

// MARK: - 算日子

struct DaysPane: View {
    @ObservedObject private var d = DeskBox.shared
    var wide = false
    var body: some View {
        let g = DayMath.gap(d.day1, d.day2), n = Int(d.plus.trimmingCharacters(in: .whitespaces))
        let between = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) { date($d.day1, L10n.t("从", "From")); Image(systemName: "arrow.right").foregroundStyle(.secondary); date($d.day2, L10n.t("到", "To")) }
            (Text(L10n.t("\(abs(g.days)) 天", "\(abs(g.days)) days")).font(.system(size: 20, weight: .semibold)) + Text("  ") + Text(L10n.t("去掉周末 \(g.work) 天", "\(g.work) without weekends")).foregroundStyle(.secondary)).monospacedDigit()
        }
        let after = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                date($d.day1, L10n.t("从", "From"))
                Text(L10n.t("过", "plus")).foregroundStyle(.secondary)
                TextField("0", text: $d.plus).textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit().well().frame(width: 64).accessibilityLabel(L10n.t("几天", "Days"))
                Text(L10n.t("天", "days")).foregroundStyle(.secondary)
            }
            Text(n.flatMap { abs($0) < 200_000 ? full(DayMath.after(d.day1, $0)) : nil } ?? "–").font(.system(size: 20, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
        }
        if wide { HStack(alignment: .top, spacing: 40) { between; after; Spacer(minLength: 0) } } else { between; Divider(); after }
        Text(L10n.t("填负数就是往前数。放假和调休没有算进去。", "Use a negative number to count back. Public holidays aren’t taken out.")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    func date(_ b: Binding<Date>, _ l: String) -> some View { DatePicker(l, selection: b, displayedComponents: .date).labelsHidden().datePickerStyle(.field).environment(\.locale, L10n.locale).fixedSize() }
    func full(_ x: Date) -> String { x.formatted(Date.FormatStyle(locale: L10n.locale).year().month().day().weekday(.wide)) }
}

// MARK: - 整理文字

struct WordsPane: View {
    @ObservedObject private var d = DeskBox.shared
    var wide = false
    var body: some View {
        TextEditor(text: $d.words).font(UP.body).scrollContentBackground(.hidden).scrollIndicators(.never).padding(.horizontal, 6).padding(.vertical, 8).frame(height: wide ? 150 : 96)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(alignment: .topLeading) { if d.words.isEmpty { Text(L10n.t("粘贴进来就去掉了格式", "Paste here to drop the formatting")).font(UP.body).foregroundStyle(.tertiary).padding(.horizontal, 11).padding(.vertical, 8).allowsHitTesting(false) } }
            .overlay(alignment: .bottomTrailing) { if d.words.isEmpty, !Env.snapshot { PasteButton(payloadType: String.self) { s in MainActor.assumeIsolated { DeskBox.shared.words = s.first ?? "" } }.labelStyle(.titleAndIcon).controlSize(.small).tint(UP.accent).padding(8) } }
        if !d.words.isEmpty {
            let n = Tidy.count(d.words)
            Flow(spacing: 6) { ForEach(acts, id: \.self) { a in Chip(t: Self.name(a), on: false) { withAnimation(.snappy(duration: 0.15)) { d.tidy(a) } } } }
            HStack(spacing: 14) {
                Text(L10n.t("\(n.words) 字，\(n.chars) 个字符", "\(n.words) words, \(n.chars) characters")).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if d.back != nil { Button(L10n.t("退回", "Undo")) { d.undoTidy() }.buttonStyle(UPLink()) }
                Button(L10n.t("清空", "Clear")) { d.words = "" }.buttonStyle(UPLink())
                CopyButton(text: d.words)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
    var acts: [Tidy.Act] { (Tidy.isJSON(d.words) ? [.json] : []) + [.join, .blank] + (L10n.isChinese ? [.simple, .trad] : [.upper, .lower]) }
    static func name(_ a: Tidy.Act) -> String {
        switch a {
        case .join: return L10n.t("接上断行", "Join Lines")
        case .blank: return L10n.t("去掉空行", "Remove Blank Lines")
        case .json: return L10n.t("排好 JSON", "Format JSON")
        case .simple: return L10n.t("转简体", "To Simplified")
        case .trad: return L10n.t("转繁体", "To Traditional")
        case .upper: return L10n.t("全大写", "UPPERCASE")
        case .lower: return L10n.t("全小写", "lowercase")
        }
    }
}

// MARK: - 双击用什么打开

struct OpensPane: View {
    @ObservedObject private var d = DeskBox.shared
    var wide = false
    var body: some View {
        if let l = d.opens {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 32, alignment: .leading), count: wide ? 2 : 1), alignment: .leading, spacing: wide ? 10 : 7) { ForEach(l) { row($0) } }
            if let t = d.turned {
                HStack(spacing: 12) { Text(L10n.t("\(Self.name(t.kind))以后用\(app(d.opens?.first { $0.kind == t.kind }?.now ?? ""))打开。", "\(Self.name(t.kind)) now open in \(app(d.opens?.first { $0.kind == t.kind }?.now ?? "")).")).foregroundStyle(.secondary); Button(L10n.t("换回去", "Undo")) { d.open(t.kind, with: t.was) }.buttonStyle(UPLink()) }
            }
            if let r = d.refused { Text(L10n.t("\(Self.name(r))没换成，系统没同意。", "macOS didn’t allow the change for \(Self.name(r)).")).foregroundStyle(UP.warning) }
        } else { HStack(spacing: 8) { Spinner(line: 2).frame(width: 14, height: 14); Text(L10n.t("正在看…", "Looking…")).foregroundStyle(.secondary) } }
    }
    func app(_ p: String) -> String { Model.current?.appName(p) ?? PermissionsPage.fileName(p) }
    func row(_ r: OpensWith.Row) -> some View {
        HStack(spacing: 8) {
            Text(Self.name(r.kind)).lineLimit(1)
            Spacer(minLength: 8)
            Menu { ForEach(r.apps, id: \.self) { p in Toggle(app(p), isOn: Binding(get: { p == r.now }, set: { _ in d.open(r.kind, with: p) })) } } label: {
                HStack(spacing: 6) { if let n = r.now { AppIcon(path: n, size: 18); Text(app(n)).lineLimit(1).truncationMode(.middle) } else { Text(L10n.t("没有", "None")) }; if r.apps.count > 1 { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(UP.accent) } }.contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().disabled(r.apps.count < 2).accessibilityLabel(Self.name(r.kind)).accessibilityValue(r.now.map(app) ?? "")
        }.frame(minHeight: 24)
    }
    static func name(_ k: OpensWith.Kind) -> String {
        switch k {
        case .web: return L10n.t("网页", "Web pages")
        case .mail: return L10n.t("邮件链接", "Email links")
        case .pdf: return "PDF"
        case .picture: return L10n.t("图片", "Images")
        case .video: return L10n.t("视频", "Videos")
        case .music: return L10n.t("音乐", "Music files")
        case .text: return L10n.t("纯文本", "Text files")
        case .markdown: return "Markdown"
        case .word: return L10n.t("Word 文档", "Word documents")
        case .sheet: return L10n.t("表格", "Spreadsheets")
        case .zip: return L10n.t("压缩包", "Archives")
        }
    }
}

// MARK: - 小毛病

struct FixPane: View {
    @ObservedObject private var d = DeskBox.shared
    var wide = false
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 32, alignment: .leading), count: wide ? 2 : 1), alignment: .leading, spacing: wide ? 12 : 9) { ForEach(QuickFix.allCases) { row($0) } }
        Text(L10n.t("只重启卡住的那一处，你开着的 App 不受影响。", "Only the stuck part restarts. Your open apps aren’t touched.")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    func row(_ f: QuickFix) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.name(f)).fixedSize(horizontal: false, vertical: true)
                if let n = note(f) { Text(n.0).font(.system(size: 11)).foregroundStyle(n.1 ? UP.warning : Color.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 6)
            if d.fixing == f { Spinner(line: 2).frame(width: 16, height: 16).frame(minWidth: 52) }
            else if d.fixed[f] == .done { Image(systemName: "checkmark.circle.fill").foregroundStyle(UP.accent).frame(minWidth: 52).accessibilityLabel(L10n.t("好了", "Done")) }
            else { Button(L10n.t("重启它", "Restart")) { d.fix(f) }.buttonStyle(UPLink()).fixedSize().disabled(d.fixing != nil) }
        }.frame(minHeight: 24)
    }
    func note(_ f: QuickFix) -> (String, Bool)? {
        switch d.fixed[f] {
        case .done: return (L10n.t("重启好了。还不行就重启这台 Mac。", "Restarted. If it’s still stuck, restart this Mac."), false)
        case .notBack: return (L10n.t("它没自己起来，请重启这台 Mac。", "It didn’t come back. Please restart this Mac."), true)
        case .nothing: return (L10n.t("它现在没在运行，问题不在这里。", "It isn’t running, so this isn’t the cause."), false)
        case nil: break
        }
        switch f {
        case .finder: return (L10n.t("正在拷贝大文件时先等它拷完", "Wait if a large copy is in progress"), false)
        case .paste: return (L10n.t("现在拷贝着的内容会清掉", "Clears what you copied last"), false)
        case .cloud: return (L10n.t("文件不会丢，会接着同步", "Files are safe and syncing continues"), false)
        default: return nil
        }
    }
    static func name(_ f: QuickFix) -> String {
        switch f {
        case .input: return L10n.t("输入法切不动、不出候选字", "Keyboard input is stuck")
        case .paste: return L10n.t("拷贝粘贴没反应", "Copy and paste stopped working")
        case .finder: return L10n.t("访达卡住、桌面图标不见了", "Finder is stuck or desktop icons are gone")
        case .dock: return L10n.t("程序坞或调度中心卡住", "The Dock or Mission Control is stuck")
        case .menubar: return L10n.t("右上角图标不见了、点不动", "Menu bar icons are missing or stuck")
        case .notice: return L10n.t("通知不弹，或卡在屏幕上", "Notifications don’t show or won’t go away")
        case .preview: return L10n.t("按空格预览是空白", "Quick Look previews are blank")
        case .airdrop: return L10n.t("隔空投送找不到人", "AirDrop can’t find anyone")
        case .cloud: return L10n.t("iCloud 文件不同步", "iCloud files aren’t syncing")
        }
    }
}

// MARK: - 本机信息

struct AboutPane: View {
    @ObservedObject private var d = DeskBox.shared
    var wide = false
    var body: some View {
        if let m = d.mac {
            let l = lines(m)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 32, alignment: .leading), count: wide ? 2 : 1), alignment: .leading, spacing: 7) { ForEach(l, id: \.0) { ToolNote().address($0.0, $0.1) } }
            HStack(spacing: 16) {
                CopyAll(text: l.filter { $0.0 != Self.serial }.map { $0.0 + L10n.t("：", ": ") + $0.1 }.joined(separator: "\n"))
                Button(L10n.t("查保修", "Check Warranty")) { ToolBox.shared.copy(m.serial); NSWorkspace.shared.open(URL(string: "https://checkcoverage.apple.com")!) }.buttonStyle(UPLink()).help(L10n.t("序列号会先拷贝好，到苹果网站粘贴", "Copies the serial number so you can paste it on Apple’s site"))
            }
            Text(L10n.t("「全部拷贝」不带序列号，发给别人放心。", "Copy All leaves out the serial number, so it’s safe to share.")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else { HStack(spacing: 8) { Spinner(line: 2).frame(width: 14, height: 14); Text(L10n.t("正在看…", "Looking…")).foregroundStyle(.secondary) } }
    }
    static var serial: String { L10n.t("序列号", "Serial Number") }
    func lines(_ m: MacInfo) -> [(String, String)] {
        var l = [(L10n.t("型号", "Model"), m.model), (L10n.t("芯片", "Chip"), m.chip), (L10n.t("内存", "Memory"), m.memory), (L10n.t("磁盘", "Storage"), L10n.t("\(Fmt.bytes(m.disk))，剩 \(Fmt.bytes(m.free))", "\(Fmt.bytes(m.disk)), \(Fmt.bytes(m.free)) free")), (L10n.t("系统", "System"), m.system), (L10n.t("型号代码", "Model ID"), m.code), (Self.serial, m.serial)]
        if let s = m.since { l.append((L10n.t("上次开机", "Last Restart"), Fmt.relative(s))) }
        return l.filter { !$0.1.isEmpty }
    }
    private struct CopyAll: View {
        @ObservedObject private var box = ToolBox.shared
        let text: String
        var body: some View { Button { box.ui(.tool_copy); box.copy(text) } label: { Text(box.copied == text ? L10n.t("拷贝好了", "Copied") : L10n.t("全部拷贝", "Copy All")) }.buttonStyle(PillStyle()) }
    }
}

// MARK: - 查屏幕

/// 整块屏幕一种颜色，坏点、漏光、残影一眼看到。点一下换颜色，Esc 走
@MainActor final class PixelCheck: ObservableObject {
    static let shared = PixelCheck()
    @Published var at = 0
    static let colors: [Color] = [.white, .black, .red, .green, .blue, Color(white: 0.5)]
    private var windows: [NSWindow] = [], monitor: Any?
    private final class Cover: NSWindow { override var canBecomeKey: Bool { true } }
    func start() {
        guard windows.isEmpty, !Env.snapshot else { return }
        at = 0
        for (n, s) in NSScreen.screens.enumerated() {
            let w = Cover(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver; w.isReleasedWhenClosed = false; w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = NSHostingView(rootView: PixelView(words: n == 0)); w.setFrame(s.frame, display: true); w.orderFrontRegardless(); windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true); windows.first?.makeKeyAndOrderFront(nil)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { e in
            let out = e.type == .keyDown && e.keyCode == 53
            MainActor.assumeIsolated { out ? PixelCheck.shared.stop() : PixelCheck.shared.next() }
            return nil
        }
    }
    func next() { if at + 1 < Self.colors.count { at += 1 } else { stop() } }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; NSApp.presentationOptions = []; windows.forEach { $0.orderOut(nil); $0.close() }; windows = []
    }
}
private struct PixelView: View {
    @ObservedObject private var p = PixelCheck.shared
    let words: Bool
    var body: some View {
        PixelCheck.colors[min(p.at, PixelCheck.colors.count - 1)].ignoresSafeArea()
            .overlay(alignment: .bottom) { if words, p.at == 0 { Text(L10n.t("看有没有不一样的小点。点一下换颜色，按 Esc 结束", "Look for odd dots. Click for the next color, Esc to end")).font(.system(size: 15)).foregroundStyle(.black.opacity(0.6)).padding(.bottom, 60) } }
    }
}

// MARK: - 什么文件都收

@MainActor final class FileTrayBox: ObservableObject {
    static let shared = FileTrayBox()
    @Published var files: [URL] = []
    @Published var clear = false
    @Published var busy: FileJob.Act?
    @Published var part = 0.0
    @Published var made: [FileJob.Made] = []
    @Published var notes: [String] = []
    @Published var holders: [String]?
    func wipe() { files = []; reset() }
    private func reset() { made = []; notes = []; holders = nil; part = 0 }
    /// 全是图片走图片那一套，其余都到这里
    func take(_ l: [URL]) {
        let l = l.filter(\.isFileURL)
        if !l.isEmpty, l.allSatisfy(Pictures.isPicture) { wipe(); PictureBox.shared.take(l); return }
        PictureBox.shared.clear(); reset(); files = l
        if !l.isEmpty { ToolBox.shared.ui(.tool_file) }
    }
    func choose() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = true
        if p.runModal() == .OK { take(p.urls) }
    }
    func run(_ a: FileJob.Act, on own: [URL]? = nil) {
        guard busy == nil else { return }
        let l = own ?? files, hd = clear, small = L10n.t(" 压小", " small")
        ToolBox.shared.ui(a == .shrinkVideo ? .tool_video : a == .sound ? .tool_audio : a == .zip ? .tool_zip : a == .holder ? .tool_holder : .tool_pdf)
        reset(); busy = a
        let tell: @Sendable (Double) -> Void = { v in Task { @MainActor in FileTrayBox.shared.part = v } }
        Task {
            var good: [FileJob.Made] = [], bad: [String] = []
            @MainActor func go(_ n: String, _ f: @escaping @Sendable () async throws -> FileJob.Made) async {
                do { good.append(try await Task.detached(priority: .userInitiated, operation: f).value) } catch { bad.append(say(n, error as? FileJob.Trouble ?? .noWrite)) }
            }
            switch a {
            case .shrinkVideo: for u in l { await go(u.lastPathComponent) { try await FileJob.video(u, clear: hd, suffix: small, progress: tell) } }
            case .sound: for u in l { await go(u.lastPathComponent) { try await FileJob.sound(u, suffix: "", progress: tell) } }
            case .shrinkPDF: for u in l { await go(u.lastPathComponent) { try FileJob.shrink(pdf: u, suffix: small) } }
            case .pages: for u in l { await go(u.lastPathComponent) { try FileJob.pages(u, progress: tell) } }
            case .join: let n = L10n.t("合并", "Combined"); await go(n + ".pdf") { try FileJob.join(l, name: n) }
            case .zip: let n = L10n.t("打包", "Archive"); await go(n + ".zip") { try FileJob.zip(l, name: n) }
            case .holder: if let u = l.first { holders = await Task.detached(priority: .userInitiated) { FileJob.holding(u) }.value }
            }
            withAnimation(.snappy(duration: 0.25)) { made = good; notes = bad; busy = nil }
        }
    }
    func say(_ n: String, _ t: FileJob.Trouble) -> String {
        switch t {
        case .noGain: return L10n.t("\(n) 已经够小了。", "\(n) is already small.")
        case .locked: return L10n.t("\(n) 有密码保护，先在预览里解开。", "\(n) is protected. Unlock it in Preview first.")
        case .unreadable: return L10n.t("\(n) 打不开。", "\(n) can’t be opened.")
        case .noSound: return L10n.t("\(n) 里没有声音。", "\(n) has no sound.")
        case .noWrite: return L10n.t("\(n) 没存上，看看磁盘还有没有空间。", "\(n) couldn’t be saved. Check your free space.")
        }
    }
    func sample(_ s: String) {
        wipe()
        let h = URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
        if s == "video" { files = [h.appendingPathComponent("阳台施工.mov")]; made = [.init(out: files[0], before: 486_000_000, after: 62_400_000)] }
        if s == "pdf" { files = ["户型图.pdf", "报价单.pdf"].map(h.appendingPathComponent) }
        if s == "holder" { files = [h.appendingPathComponent("装修预算.xlsx")]; holders = ["/System/Applications/Preview.app"] }
    }
}
struct FilePart: View {
    @ObservedObject private var f = FileTrayBox.shared
    var body: some View {
        let acts = FileJob.acts(f.files)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: f.files[0].pathExtension) ?? .data)).resizable().frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(f.files.count == 1 ? f.files[0].lastPathComponent : L10n.t("\(f.files.count) 个文件", "\(f.files.count) files")).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(L10n.t("做好的放在原文件旁边，原文件不动", "The new file goes next to the original, which stays as it is")).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button(L10n.t("清空", "Clear")) { withAnimation(.snappy(duration: 0.2)) { f.wipe() } }.buttonStyle(UPLink()).fixedSize().disabled(f.busy != nil)
            }
            HStack(alignment: .top, spacing: 10) {
                Flow(spacing: 10) { ForEach(Array(acts.enumerated()), id: \.element) { i, a in Button(Self.name(a)) { f.run(a) }.buttonStyle(PillStyle(prominent: i == 0)) } }
                if acts.first == .shrinkVideo {
                    Spacer(minLength: 8)
                    Menu { Button(L10n.t("小一点，720p", "Smaller, 720p")) { f.clear = false }; Button(L10n.t("清楚一点，1080p", "Sharper, 1080p")) { f.clear = true } } label: { Down(f.clear ? "1080p" : "720p") }.menuStyle(.button).buttonStyle(PillStyle()).fixedSize()
                }
            }.disabled(f.busy != nil)
            if let b = f.busy {
                HStack(spacing: 10) {
                    if [.shrinkVideo, .sound, .pages].contains(b) { ProgressView(value: min(max(f.part, 0), 1)).tint(UP.accent).frame(maxWidth: 260); Text("\(Int(f.part * 100))%").font(UP.small).foregroundStyle(.secondary).monospacedDigit() }
                    else { Spinner(line: 2.2).frame(width: 18, height: 18); Text(L10n.t("正在做…", "Working…")).font(UP.body).foregroundStyle(.secondary) }
                }
            }
            if !f.made.isEmpty { results }
            ForEach(f.notes, id: \.self) { Text($0).font(UP.body).foregroundStyle(.secondary).lineLimit(2) }
            if let h = f.holders { HolderLine(l: h, none: L10n.t("没有 App 占着它。还是删不掉的话，重新登录一次再试。", "No app is using it. If you still can’t delete it, log out and back in.")) }
        }
    }
    var results: some View {
        let a = f.made.reduce(0) { $0 + $1.before }, b = f.made.reduce(0) { $0 + $1.after }
        return HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(UP.accent)
            Text(a > b ? "\(Fmt.bytes(Int64(a))) → \(Fmt.bytes(Int64(b)))" : f.made.count == 1 ? f.made[0].out.lastPathComponent : L10n.t("做好了 \(f.made.count) 个", "\(f.made.count) done")).font(.system(size: 15, weight: .semibold)).monospacedDigit().lineLimit(1).truncationMode(.middle)
            if a > b { Text(L10n.t("小了 \((a - b) * 100 / max(a, 1))%", "\((a - b) * 100 / max(a, 1))% smaller")).font(UP.body).foregroundStyle(.secondary).monospacedDigit() }
            Spacer(minLength: 8)
            Button(L10n.t("在访达里显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting(f.made.map(\.out)) }.buttonStyle(UPLink()).font(UP.body)
        }
    }
    static func name(_ a: FileJob.Act) -> String {
        switch a {
        case .shrinkVideo, .shrinkPDF: return L10n.t("压小", "Shrink")
        case .sound: return L10n.t("只留声音", "Keep Only Sound")
        case .join: return L10n.t("合成一个 PDF", "Combine into One PDF")
        case .pages: return L10n.t("每页存成图片", "Pages to Images")
        case .zip: return L10n.t("打包给 Windows", "Zip for Windows")
        case .holder: return L10n.t("谁占着它", "What’s Using It")
        }
    }
}
/// 谁占着：点名，能退的给个退出
struct HolderLine: View {
    let l: [String], none: String
    @State private var gone = Set<String>()
    var body: some View {
        if l.isEmpty { Text(none).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        ForEach(l, id: \.self) { p in
            let app = p.hasSuffix(".app")
            HStack(spacing: 8) {
                if app { AppIcon(path: p, size: 20) } else { Image(systemName: p == NetUse.systemID ? "apple.logo" : "terminal").foregroundStyle(.secondary).frame(width: 20) }
                Text(app ? L10n.t("\(Model.current?.appName(p) ?? PermissionsPage.fileName(p))正开着它", "\(Model.current?.appName(p) ?? PermissionsPage.fileName(p)) is using it") : p == NetUse.systemID ? L10n.t("系统正在用它，等一会儿再试", "macOS is using it. Try again in a moment") : L10n.t("\(p) 正开着它", "\(p) is using it")).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if app, p != Bundle.main.bundlePath { if gone.contains(p) { Text(L10n.t("请它退出了", "Asked to quit")).foregroundStyle(.secondary) } else { Button(L10n.t("退出", "Quit")) { NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == p }.forEach { $0.terminate() }; gone.insert(p) }.buttonStyle(UPLink()) } }
            }
        }
    }
}

// MARK: - 想做什么

/// 工具多了，说得出想做什么就找得到。只在本机比对，打的字不上传
@MainActor final class ToolFinderBox: ObservableObject {
    static let shared = ToolFinderBox()
    @Published var text = ""
    enum Hit: Hashable { case tool(Tool), file(FileJob.Act), picture, qrRead }
    /// 人会怎么说。中英都认；别的语言按名字和说明比
    static func words(_ h: Hit) -> String {
        switch h {
        case .picture: return "图片 照片 压缩 变小 太大 格式 转换 jpg png heic 识字 文字 提取 ocr image photo compress resize convert text"
        case .qrRead: return "扫码 识别二维码 图里的码 scan read qr"
        case .file(.shrinkVideo): return "视频太大 压缩 变小 发不出去 微信 mp4 mov video too big compress smaller"
        case .file(.sound): return "视频 提取 音频 声音 mp3 m4a extract audio"
        case .file(.join): return "pdf 合并 拼 图片转pdf 扫描 merge combine"
        case .file(.shrinkPDF): return "pdf 压缩 太大 变小 compress smaller"
        case .file(.pages): return "pdf 转图片 jpg pdf to image"
        case .file(.zip): return "压缩包 打包 zip 乱码 windows 发给 archive"
        case .file(.holder): return "删不掉 占用 正在使用 文件被 can't delete in use locked"
        case .tool(let t):
            switch t {
            case .mic: return "静音 开会 听不到 mute meeting"
            case .awake: return "不要睡眠 一直亮 别黑屏 caffeine prevent sleep awake"
            case .wrap: return "下班 关掉所有 退出所有 quit all"
            case .net: return "网速 慢 宽带 测速 internet slow"
            case .ip: return "ip 地址 路由器 address router"
            case .check: return "上不了网 断网 打不开网页 连不上 offline no internet"
            case .drives: return "硬盘 u盘 弹出 推不出 拔 usb eject unplug"
            case .wipe: return "擦 清洁 键盘 灰 clean wipe keyboard"
            case .battery: return "电池 充电 健康 循环 charge health"
            case .color: return "颜色 取色 色值 color hex"
            case .sound: return "音箱 耳机 没声音 扬声器 speaker headphones"
            case .desk: return "桌面 乱 投屏 录屏 desktop clean"
            case .off: return "黑屏 关显示器 熄屏 display off"
            case .traffic: return "谁在用网 占网速 流量 bandwidth"
            case .qr: return "二维码 传到手机 wifi 密码 分享网络 qr phone share wifi"
            case .translate: return "翻译 英文 外语 看不懂 translate"
            case .timer: return "计时 闹钟 番茄 定时睡眠 自动关机 alarm pomodoro sleep timer"
            case .password: return "密码 随机 password generate"
            case .ai: return "chatgpt claude gemini ai 能不能用"
            case .pure: return "ip 纯净 干净 风控 代理 vpn reputation"
            case .site: return "网站打不开 某个网站 website down"
            case .convert: return "汇率 美元 人民币 日元 单位 英寸 厘米 磅 斤 华氏 换算 currency dollar unit inch"
            case .zones: return "几点了 时差 时区 几点 开会 约时间 time zone world clock"
            case .days: return "几天 日期 倒数 间隔 工作日 days between date"
            case .words: return "去格式 纯文本 断行 字数 简体 繁体 json 大写 plain text word count"
            case .opens: return "默认 打开方式 双击 默认浏览器 default app browser"
            case .fix: return "输入法卡住 访达卡住 程序坞卡住 打不了字 不能粘贴 桌面图标不见了 卡住 没反应 输入法 访达 程序坞 粘贴 隔空投送 通知 icloud stuck frozen finder dock airdrop"
            case .about: return "配置 型号 序列号 保修 内存 芯片 specs serial warranty"
            case .typing: return "输入法 自动切换 默认输入法 总是英文 总是中文 拼音 搜狗 微信输入法 input source keyboard switch language"
            case .pixels: return "坏点 漏光 显示器 验机 买屏幕 dead pixel"
            }
        }
    }
    static func name(_ h: Hit) -> (String, String, String) {
        switch h {
        case .tool(let t): return (t.icon, t.name, t.story)
        case .picture: return ("photo", L10n.t("图片压小、换格式、取出文字", "Shrink, Convert or Read Images"), L10n.t("把图片拖进下面的框", "Drop images in the box below"))
        case .qrRead: return ("qrcode.viewfinder", L10n.t("读图里的二维码", "Read a QR Code in an Image"), L10n.t("把带码的图片或截图拖进下面的框", "Drop an image or screenshot in the box below"))
        case .file(let a):
            let drop = L10n.t("把文件拖进下面的框", "Drop files in the box below")
            switch a {
            case .shrinkVideo: return ("film", L10n.t("把视频压小", "Shrink a Video"), drop)
            case .sound: return ("waveform", L10n.t("只留视频里的声音", "Get the Sound from a Video"), drop)
            case .join: return ("doc.on.doc", L10n.t("PDF 和图片合成一个", "Combine PDFs and Images"), drop)
            case .shrinkPDF: return ("doc.zipper", L10n.t("把 PDF 压小", "Shrink a PDF"), drop)
            case .pages: return ("photo.on.rectangle", L10n.t("PDF 每页存成图片", "PDF Pages to Images"), drop)
            case .zip: return ("shippingbox", L10n.t("打包给 Windows", "Zip for Windows"), drop)
            case .holder: return ("lock.doc", L10n.t("看谁占着文件", "See What’s Using a File"), drop)
            }
        }
    }
    static var all: [Hit] { Tool.allCases.filter { ($0 != .battery || Battery.exists) && ($0 != .translate || Tool.canTranslate) && ($0 != .desk || Tool.deskWorks) }.map(Hit.tool) + FileJob.Act.allCases.map(Hit.file) + [.picture, .qrRead] }
    /// 名字里有的排前面；一句话拆开，命中越多越靠前
    static func find(_ q: String) -> [Hit] {
        let q = q.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var bits = q.split(separator: " ").map(String.init)
        // 中文不分词：两个字两个字地比
        for b in bits where b.unicodeScalars.contains(where: { $0.value > 0x2E80 }) && b.count > 2 { let c = Array(b); bits += (0..<(c.count - 1)).map { String(c[$0...($0 + 1)]) } }
        let scored = all.map { h -> (Hit, Int) in
            let n = name(h), name = n.1.lowercased(), rest = (n.2 + " " + words(h)).lowercased()
            var s = name.contains(q) ? 30 : words(h).contains(q) ? 20 : 0
            for b in Set(bits) { s += name.contains(b) ? 4 : rest.contains(b) ? 2 : 0 }
            return (h, s)
        }.filter { $0.1 > 0 }.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }.map(\.element)
        guard let top = scored.first?.1 else { return [] }
        return scored.filter { $0.1 * 3 >= top }.prefix(5).map(\.0)
    }
}
struct ToolFinder: View {
    @ObservedObject private var f = ToolFinderBox.shared
    let go: (ToolFinderBox.Hit) -> Void
    var body: some View {
        let l = ToolFinderBox.find(f.text)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                TextField(L10n.t("想做什么？例如：视频太大、输入法卡住、那边几点", "What do you need? Try “video too big” or “time zone”"), text: $f.text).textFieldStyle(.plain).font(.system(size: 15)).onSubmit { if let h = l.first { pick(h) } }.onExitCommand { f.text = "" }
                if !f.text.isEmpty { Button { f.text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel(L10n.t("清空", "Clear")) }
            }.frame(height: 30)
            if !f.text.isEmpty {
                if l.isEmpty { Text(L10n.t("还没有这样的工具。可以在「设置」里发反馈告诉我们，你想做什么。", "No tool for that yet. Tell us what you need with Send Feedback in Settings.")).font(UP.body).foregroundStyle(.secondary).padding(.vertical, 6).fixedSize(horizontal: false, vertical: true) }
                ForEach(l, id: \.self) { h in
                    let n = ToolFinderBox.name(h)
                    Button { pick(h) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: n.0).font(.system(size: 15, weight: .medium)).foregroundStyle(UP.accent).frame(width: 24)
                            Text(n.1).font(.system(size: 14, weight: .semibold)).fixedSize()
                            Text(n.2).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 8).frame(height: 34).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(h == l.first ? UP.accentSoft : .clear)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).plate(22)
    }
    func pick(_ h: ToolFinderBox.Hit) { ToolBox.shared.ui(.tool_find); withAnimation(.snappy(duration: 0.2)) { f.text = "" }; go(h) }
}
