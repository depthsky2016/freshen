import SwiftUI
import AppKit
import UpkeepCore

// 第五十轮（2027-01-01）：AI 服务能不能用、IP 干不干净、某个网站是不是它自己坏了，还有工具页最上面那行建议。
// 三样都要连外面，用户点了才查。界面只说查到的，查不准的写明不知道。

@MainActor final class NetDesk: ObservableObject {
    static let shared = NetDesk()
    @Published var ai: [AIReach.Found] = AIReach.last?.found ?? []
    @Published var aiAt: Date? = AIReach.last?.at
    @Published var aiBusy = false
    @Published var record: IPRecord?
    /// 查的是不是自己现在的公网 IP
    @Published var mine = true
    @Published var pureBusy = false
    @Published var pureFail: IPRecord.Failure?
    @Published var ipText = ""
    @Published var siteText = ""
    @Published var siteBusy = false
    @Published var site: (name: String, result: SiteCheck.Result)?

    let services = AIReach.Service.list(chinese: L10n.isChinese)
    func found(_ s: AIReach.Service) -> AIReach.Found? { ai.first { $0.service == s } }
    /// 能用的几家（官方支持，或连得上）
    var usable: Int { services.compactMap(found).filter { $0.state == .open || $0.state == .reached }.count }

    /// 正在查时也重画菜单栏那几个格子
    private func poke() { ToolBox.shared.objectWillChange.send() }

    func checkAI() {
        guard !aiBusy, !Env.snapshot else { return }
        Telemetry.shared.track(.ui(.tool_ai)); aiBusy = true; ai = []; aiAt = nil; poke()
        Task {
            // 查到一家亮一家
            await withTaskGroup(of: AIReach.Found.self) { g in
                for s in services { g.addTask { await AIReach.look(s) } }
                for await f in g { withAnimation(.snappy(duration: 0.25)) { ai.append(f) } }
            }
            let now = Date()
            // 一家都没连上多半是断网，不留着
            AIReach.last = ai.allSatisfy { $0.state == .cut } ? nil : .init(found: ai, at: now)
            withAnimation(.snappy(duration: 0.25)) { aiAt = now; aiBusy = false }
            poke()
        }
    }

    /// 点开看上次的；过了十分钟再顺手查一次
    func openAI() { if ai.isEmpty || aiAt.map({ Date().timeIntervalSince($0) > 600 }) ?? true { checkAI() } }
    func openPure() { if record == nil || !mine { checkPure() } }
    /// 不填就查自己的
    func checkPure(_ text: String = "") {
        guard !pureBusy, !Env.snapshot else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, case .failure(let e) = IPRecord.usable(t) { withAnimation(.snappy(duration: 0.2)) { record = nil; pureFail = e }; return }
        Telemetry.shared.track(.ui(.tool_pure)); pureBusy = true; pureFail = nil; mine = t.isEmpty; poke()
        Task {
            var ip = t
            if ip.isEmpty, let o = await NetInfo.outside() { ip = o.ip; ToolBox.shared.info?.wide = o.ip; ToolBox.shared.info?.country = o.country }
            let r: Result<IPRecord, IPRecord.Failure> = ip.isEmpty ? .failure(.offline) : await IPRecord.look(ip)
            withAnimation(.snappy(duration: 0.25)) {
                switch r { case .success(let v): record = v; pureFail = nil; case .failure(let e): record = nil; pureFail = e }
                pureBusy = false
            }
            poke()
        }
    }

    func checkSite() {
        guard !siteBusy, !Env.snapshot else { return }
        let u = SiteCheck.url(siteText), name = u?.host ?? siteText
        Telemetry.shared.track(.ui(.tool_site)); siteBusy = true; site = nil; poke()
        Task { let r = await SiteCheck.run(siteText); withAnimation(.snappy(duration: 0.25)) { site = (name, r); siteBusy = false }; poke() }
    }

    var aiLine: String {
        if aiBusy { return L10n.t("正在查", "Checking") }
        return ai.isEmpty ? L10n.t("能不能用", "What works") : L10n.t("能连 \(usable) 家", "\(usable) reachable")
    }
    var pureLine: String {
        if pureBusy { return L10n.t("正在查", "Checking") }
        guard mine, let r = record else { return L10n.t("干不干净", "Clean or not") }
        return PurePane.short(r.grade)
    }

    func sample(_ s: String) {
        ai = []; aiAt = nil; record = nil; pureFail = nil; mine = true; site = nil; siteText = ""; ipText = ""
        if s == "first" { return }
        let hk = s == "region", c = hk ? "HK" : "US"
        ai = services.map { v in
            switch v {
            case .chatgpt: return .init(v, hk ? .region : .open, country: c, ms: 412)
            case .claude: return .init(v, hk ? .region : .open, country: s == "split" ? "JP" : c, ms: 530, trouble: hk ? nil : .some)
            case .grok, .perplexity: return .init(v, .reached, country: c, ms: 610)
            case .copilot: return .init(v, hk ? .cut : .reached, ms: hk ? nil : 820)
            default: return .init(v, .reached, ms: 240)
            }
        }
        aiAt = Date().addingTimeInterval(-90)
        record = s == "bad" ? .init(ip: "203.0.113.42", provider: "Example Hosting", country: "NL", kind: .hosting, marks: [.vpn, .attacks], risk: 87)
            : hk ? .init(ip: "203.0.113.42", provider: "Example Cloud", country: "HK", kind: .hosting, marks: [.vpn], risk: 50)
            : .init(ip: "203.0.113.42", provider: "Example Broadband", country: "US", kind: .home, risk: 0)
        if s == "limit" { record = nil; pureFail = .limit }
        if s == "site" || s == "fine" { siteText = "example.com"; site = ("example.com", .broken(502)) }
    }
}

// MARK: - AI 服务

struct AIPane: View {
    @ObservedObject private var desk = NetDesk.shared
    var wide = false
    var body: some View {
        if wide {
            HStack(spacing: 16) {
                Group {
                    if let s = remark { Text(s).font(UP.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    else { Text(L10n.t("正在一家家连…", "Connecting to each one…")).font(UP.body).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
                if desk.ai.isEmpty, !desk.aiBusy { Button(L10n.t("查一下", "Check Now")) { desk.checkAI() }.buttonStyle(PillStyle(prominent: true)).fixedSize() }
                else {
                    if let at = desk.aiAt { Text(Fmt.relative(at)).font(UP.small).foregroundStyle(.secondary).fixedSize() }
                    Button(L10n.t("再查一次", "Check Again")) { desk.checkAI() }.buttonStyle(PillStyle()).disabled(desk.aiBusy).fixedSize()
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20, alignment: .leading), count: 3), alignment: .leading, spacing: 14) { ForEach(desk.services, id: \.self) { cell($0) } }
        } else {
            VStack(spacing: 6) { ForEach(desk.services, id: \.self) { line($0) } }
            if let s = remark { Text(s).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 16) {
                Button(L10n.t("再查一次", "Check Again")) { desk.checkAI() }.buttonStyle(UPLink()).disabled(desk.aiBusy)
                if let at = desk.aiAt { Text(Fmt.relative(at)).foregroundStyle(.secondary) }
                // 地区不支持的，下一步想知道的是自己从哪出去的
                if blocked { Button(L10n.t("看我的 IP", "Check My IP")) { ToolBox.shared.tap(.pure) }.buttonStyle(UPLink()) }
            }
            .font(UP.small)
        }
    }
    var blocked: Bool { desk.ai.contains { $0.state == .region } }
    var remark: String? {
        if desk.aiBusy { return nil }
        if desk.ai.isEmpty { return wide ? L10n.t("从这台 Mac 连一次它们的网站，几秒看完。不用登录。", "Connects to each site once from this Mac. Takes seconds, no sign‑in.") : nil }
        if desk.ai.allSatisfy({ $0.state == .cut }) { return L10n.t("一家都没连上，先看看网络通不通。", "None could be reached. Check your connection first.") }
        if AIReach.split(desk.ai) { return L10n.t("各家看到的你不在同一个国家，多半是代理把网站分开走了。", "They see you in different countries, usually because your proxy routes sites separately.") }
        if blocked {
            let n = desk.services.filter { desk.found($0)?.state == .region }.map(AIPane.name).joined(separator: L10n.isChinese ? "、" : ", ")
            return L10n.t("\(n) 的官方名单里没有你现在的地区，可能不让登录。", "Your current region isn’t on the official list for \(n), so sign‑in may be refused.")
        }
        return L10n.t("连得上不等于账号一定能用，还要看注册地区。", "Reachable doesn’t guarantee your account works. That also depends on where it was registered.")
    }
    func line(_ s: AIReach.Service) -> some View {
        door(s) {
            HStack(spacing: 9) {
                mark(s, 14).frame(width: 16, height: 16)
                Text(AIPane.name(s)).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 8)
                if let f = desk.found(s) { Text(AIPane.say(f)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).layoutPriority(1) }
            }
            .font(UP.small)
        }
    }
    func cell(_ s: AIReach.Service) -> some View {
        door(s) {
            HStack(alignment: .top, spacing: 10) {
                mark(s, 17).frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AIPane.name(s)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(desk.found(s).map(AIPane.say) ?? (desk.aiBusy ? L10n.t("正在连…", "Connecting…") : L10n.t("还没查", "Not checked"))).font(UP.small).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
        }
    }
    func door<V: View>(_ s: AIReach.Service, @ViewBuilder _ v: () -> V) -> some View {
        Button { if let u = URL(string: s.site) { NSWorkspace.shared.open(u) } } label: { v().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help(L10n.t("在浏览器里打开", "Open in Browser") + (desk.found(s)?.ms.map { L10n.t("，回应用了 \($0) 毫秒", ". Answered in \($0) ms") } ?? ""))
            .accessibilityElement(children: .combine)
    }
    @ViewBuilder func mark(_ s: AIReach.Service, _ size: CGFloat) -> some View {
        if let f = desk.found(s) {
            Image(systemName: f.state == .cut ? "xmark.circle.fill" : f.state == .region ? "minus.circle.fill" : f.trouble == nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: size)).foregroundStyle(f.state == .cut || f.state == .region || f.trouble != nil ? UP.warning : UP.accentBright)
        } else if desk.aiBusy { Spinner(line: 1.8).frame(width: size - 1, height: size - 1) }
        else { Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1.5).frame(width: size - 1, height: size - 1) }
    }
    static func say(_ f: AIReach.Found) -> String {
        let c = f.country.flatMap { L10n.locale.localizedString(forRegionCode: $0) }
        let t: String
        switch f.state {
        case .cut: return L10n.t("连不上", "Can’t reach")
        case .region: t = L10n.t("不支持这个地区", "Region not supported")
        case .open: t = f.trouble == .down ? L10n.t("官方说正在出故障", "Outage reported") : f.trouble == .some ? L10n.t("官方说部分不稳", "Partial issues") : L10n.t("可以用", "Available")
        case .reached: t = f.trouble == .down ? L10n.t("官方说正在出故障", "Outage reported") : f.trouble == .some ? L10n.t("官方说部分不稳", "Partial issues") : L10n.t("连得上", "Reachable")
        }
        return [c, t].compactMap { $0 }.joined(separator: " · ")
    }
    static func name(_ s: AIReach.Service) -> String {
        switch s {
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .copilot: return "Copilot"
        case .grok: return "Grok"
        case .perplexity: return "Perplexity"
        case .deepseek: return "DeepSeek"
        case .doubao: return L10n.t("豆包", "Doubao")
        case .kimi: return "Kimi"
        case .mistral: return "Mistral"
        }
    }
}

// MARK: - IP 纯净度

struct PurePane: View {
    @ObservedObject private var desk = NetDesk.shared
    @EnvironmentObject private var model: Model
    @Environment(\.openSettings) private var openSettings
    var wide = false
    var body: some View {
        if wide {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    state
                    field
                    source
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                if !desk.pureBusy, let r = desk.record { Divider(); facts(r).frame(maxWidth: .infinity, alignment: .topLeading) }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            state
            if !desk.pureBusy, let r = desk.record { facts(r) }
            field
            source
        }
    }
    @ViewBuilder var state: some View {
        if desk.pureBusy { HStack(spacing: 8) { Spinner(line: 2).frame(width: 14, height: 14); say(L10n.t("正在查…", "Checking…")).foregroundStyle(.secondary) } }
        else if let r = desk.record { verdict(r) }
        else if let f = desk.pureFail { failed(f) }
        else { say(L10n.t("有的网站会先看你的 IP：机房、VPN 或有过坏记录的，容易要你反复验证，甚至打不开。", "Some sites look at your IP first. Addresses from data centers, VPNs or with a bad record get extra checks or are turned away.")).foregroundStyle(.secondary) }
    }
    var source: some View {
        Text(L10n.t("只会把这个 IP 发给 proxycheck.io。这是它一家的记录，别家可能不同。", "Only the IP address is sent to proxycheck.io. This is one service’s record, and others may differ.")).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    func say(_ s: String) -> some View { Text(s).font(wide ? UP.body : UP.small).fixedSize(horizontal: false, vertical: true) }

    func verdict(_ r: IPRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: r.grade == .clean ? "checkmark.shield.fill" : r.grade == .unknown ? "shield" : "exclamationmark.shield.fill").foregroundStyle(r.grade == .clean ? UP.accentBright : r.grade == .unknown ? Color.secondary : UP.warning)
                Text(PurePane.title(r.grade)).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: wide ? 15 : 13, weight: .semibold))
            say(PurePane.why(r)).foregroundStyle(.secondary)
        }
    }
    func facts(_ r: IPRecord) -> some View {
        VStack(spacing: wide ? 9 : 5) {
            row(desk.mine ? L10n.t("你的 IP", "Your IP") : "IP", r.ip)
            if let c = r.country.flatMap({ L10n.locale.localizedString(forRegionCode: $0) }) { row(L10n.t("国家或地区", "Country or Region"), c) }
            if let k = r.kind { row(L10n.t("类型", "Type"), PurePane.kind(k)) }
            if let p = r.provider { row(L10n.t("网络归属", "Network"), p) }
            if !r.marks.isEmpty { row(L10n.t("被记过", "Flagged As"), r.marks.map(PurePane.mark).joined(separator: L10n.isChinese ? "、" : ", ")) }
            if let n = r.risk { row(L10n.t("风险分", "Risk Score"), L10n.t("\(n)（满分 100，越低越好）", "\(n) of 100, lower is better")) }
        }
    }
    func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(k).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
            Text(v).monospacedDigit().lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(v).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(wide ? UP.body : UP.small)
    }
    @ViewBuilder func failed(_ f: IPRecord.Failure) -> some View {
        switch f {
        case .notIP: say(L10n.t("这不是一个完整的 IP 地址。", "That isn’t a complete IP address.")).foregroundStyle(UP.warning)
        case .inside: say(L10n.t("这是内网地址，只在你家或公司里用，外面没有它的记录。", "That’s a private address used only inside your own network, so there’s no public record of it.")).foregroundStyle(.secondary)
        case .limit, .badKey:
            say(f == .limit ? L10n.t("今天的免费次数用完了。明天再查，或在设置里填一个你自己的密钥。", "Today’s free lookups are used up. Try tomorrow, or add your own key in Settings.")
                : L10n.t("设置里填的密钥不能用，改一下或清空它。", "The key in Settings doesn’t work. Fix it or clear it.")).foregroundStyle(UP.warning)
            Button(L10n.t("打开网络设置", "Open Network Settings")) { model.settingsTab = .network; openSettings(); model.ui(.open_settings) }.buttonStyle(UPLink()).font(wide ? UP.body : UP.small)
        case .offline: say(L10n.t("没查到，先看看有没有连上网。", "The lookup didn’t finish. Check that you’re online.")).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder var field: some View {
        HStack(spacing: 10) {
            Button(desk.record == nil && desk.pureFail == nil ? L10n.t("查我的 IP", "Check My IP") : L10n.t("我的 IP", "My IP")) { desk.ipText = ""; desk.checkPure() }
                .buttonStyle(PillStyle(prominent: desk.record == nil && desk.pureFail == nil)).disabled(desk.pureBusy).fixedSize()
            LineField(L10n.t("或填别的 IP", "Or enter another IP"), text: $desk.ipText) { desk.checkPure(desk.ipText) }
        }
    }

    static func short(_ g: IPRecord.Grade) -> String {
        switch g { case .clean: return L10n.t("干净", "Clean"); case .unknown: return L10n.t("没有坏记录", "No bad record"); case .known: return L10n.t("容易被多问", "Extra checks"); case .bad: return L10n.t("容易被拦", "Often blocked") }
    }
    static func title(_ g: IPRecord.Grade) -> String {
        switch g {
        case .clean: return L10n.t("这个 IP 很干净", "This IP Looks Clean")
        case .unknown: return L10n.t("没有查到坏记录", "No Bad Record Found")
        case .known: return L10n.t("有的网站会多问一步", "Some Sites May Add Checks")
        case .bad: return L10n.t("这个 IP 容易被拦", "This IP Is Often Blocked")
        }
    }
    static func why(_ r: IPRecord) -> String {
        switch r.grade {
        case .clean: return L10n.t("看起来是普通人在用的网络，也没有坏记录。", "It looks like an ordinary connection with no bad record.")
        case .unknown: return L10n.t("不过它也看不出这是家里的网还是机房。", "The service can’t tell if it’s a home line or a data center, though.")
        case .known:
            if r.marks.contains(.vpn) || r.marks.contains(.proxy) { return L10n.t("它被认成 VPN 或代理，登录、付款时可能要多验证。", "It’s recognized as a VPN or proxy, so sign‑in and payment may ask for more proof.") }
            if r.kind == .hosting { return L10n.t("它属于机房，不像家里的网，登录、付款时可能要多验证。", "It belongs to a data center, not a home, so sign‑in and payment may ask for more proof.") }
            return L10n.t("它的风险分偏高，登录、付款时可能要多验证。", "Its risk score is on the high side, so sign‑in and payment may ask for more proof.")
        case .bad: return L10n.t("有过坏记录，多半是和你共用它的别人留下的。换一个网络或重启路由器，再查一次。", "It has a bad record, most likely from others sharing it. Try another network or restart your router, then check again.")
        }
    }
    static func kind(_ k: IPRecord.Kind) -> String {
        switch k { case .home: return L10n.t("家庭宽带", "Home broadband"); case .mobile: return L10n.t("手机网络", "Mobile network"); case .business: return L10n.t("公司或机构", "Business"); case .hosting: return L10n.t("机房", "Data center") }
    }
    static func mark(_ m: IPRecord.Mark) -> String {
        switch m {
        case .vpn: return "VPN"
        case .proxy: return L10n.t("代理", "Proxy")
        case .tor: return "Tor"
        case .hacked: return L10n.t("被入侵的设备", "Compromised device")
        case .scraper: return L10n.t("爬虫", "Scraper")
        case .attacks: return L10n.t("攻击过别的网站", "Past attacks")
        }
    }
}

/// 一行输入加一个查的按钮
struct LineField: View {
    let hint: String, go: () -> Void
    @Binding var text: String
    init(_ hint: String, text: Binding<String>, go: @escaping () -> Void) { self.hint = hint; _text = text; self.go = go }
    var body: some View {
        HStack(spacing: 4) {
            TextField(hint, text: $text).textFieldStyle(.plain).font(UP.body).lineLimit(1).onSubmit { if !text.isEmpty { go() } }
            Button(action: go) { Image(systemName: "arrow.right.circle.fill").font(.system(size: 16)).foregroundStyle(text.isEmpty ? Color.secondary.opacity(0.5) : UP.accent).contentShape(Rectangle()) }
                .buttonStyle(.plain).disabled(text.isEmpty).accessibilityLabel(L10n.t("查", "Check"))
        }
        .padding(.leading, 10).padding(.trailing, 6).frame(height: 28).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

// MARK: - 查一个网站

struct SitePane: View {
    @ObservedObject private var desk = NetDesk.shared
    var wide = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LineField(L10n.t("打不开的网址，例如 example.com", "The site that won’t open, like example.com"), text: $desk.siteText) { desk.checkSite() }
            if desk.siteBusy { HStack(spacing: 8) { Spinner(line: 2).frame(width: 14, height: 14); Text(L10n.t("正在连它…", "Connecting…")).foregroundStyle(.secondary) } }
            else if let s = desk.site {
                let (t, more) = SitePane.say(s.result, s.name)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: isFine(s.result) ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(isFine(s.result) ? UP.accentBright : UP.warning)
                    Text(t).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                }
                Text(more).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(wide ? UP.body : UP.small)
    }
    func isFine(_ r: SiteCheck.Result) -> Bool { if case .fine = r { return true }; return false }
    static func say(_ r: SiteCheck.Result, _ n: String) -> (String, String) {
        switch r {
        case .fine(let ms): return (L10n.t("\(n) 是好的", "\(n) Is Up"), L10n.t("\(ms) 毫秒就回应了。浏览器里还打不开，就清一下它的缓存，或关掉浏览器插件再试。", "It answered in \(ms) ms. If your browser still can’t open it, clear that site’s cache or turn off extensions."))
        case .missing: return (L10n.t("网站在，这一页没有了", "The Site Is Up, This Page Is Gone"), L10n.t("网址可能写错了，或者它把这页删了。", "The address may be wrong, or they removed the page."))
        case .refused(let c): return (L10n.t("它不让你进", "It Turned You Away"), L10n.t("网站是好的，但拒绝了这次访问（\(c)）。可能要先登录，也可能是不认你的 IP 或地区。", "The site is up but refused this visit (\(c)). It may need sign‑in, or it doesn’t accept your IP or region."))
        case .broken(let c): return (L10n.t("是它那边坏了", "The Problem Is on Their End"), L10n.t("\(n) 的服务器出错了（\(c)），你这边没问题，过一会儿再来。", "\(n)’s server returned an error (\(c)). Nothing is wrong on your side. Try again later."))
        case .noName: return (L10n.t("找不到这个网站", "No Such Site Found"), L10n.t("先看看网址有没有写错。写对了的话，是它的域名停用了，或你的 DNS 查不到它。", "Check the spelling first. If it’s right, the domain is gone or your DNS can’t find it."))
        case .badCert: return (L10n.t("它的安全证书有问题", "Its Security Certificate Has a Problem"), L10n.t("可能是它忘了续期，也可能有人在中间拦着。先别在上面输密码。", "They may have let it expire, or something is intercepting the connection. Don’t enter passwords there for now."))
        case .silent: return (L10n.t("它没有回应", "It Didn’t Answer"), L10n.t("别的网站能开，你的网是通的。先看看网址有没有写错；写对了，就是它停了，或从你这个网络到不了它。", "Other sites open, so your network works. Check the spelling. If it’s right, the site is down or can’t be reached from your network."))
        case .mine: return (L10n.t("是你这边没网", "You’re Offline"), L10n.t("别的网站现在也打不开，先把网络弄通。", "Other sites won’t open either. Fix your connection first."))
        case .notSite: return (L10n.t("这不像一个网址", "That Doesn’t Look Like a Site"), L10n.t("写成 example.com 这样就行。", "Type it like example.com."))
        }
    }
}

// MARK: - 现在用得上的

/// 用过、关掉的记下来，不再说第二次
@MainActor final class Tips: ObservableObject {
    static let shared = Tips()
    private static let goneKey = "toolTipsGone", usedKey = "toolsUsed"
    @Published private var gone = Set(UserDefaults.standard.stringArray(forKey: Tips.goneKey) ?? [])
    @Published private var tried = Set(UserDefaults.standard.stringArray(forKey: Tips.usedKey) ?? [])
    private var fixed: [ToolTip]?

    static func tool(_ t: ToolTip) -> Tool? { switch t { case .signal: return .net; case .exit: return .pure; case .ai: return .ai; case .drives: return .drives; case .wrap: return .wrap; case .menubar: return nil } }
    func used(_ t: Tool) {
        guard !Env.snapshot else { return }
        if let k = NSApp.keyWindow, MenuBarPanel.isPanel(k) { drop(.menubar) }
        if tried.insert(t.rawValue).inserted { UserDefaults.standard.set(tried.sorted(), forKey: Self.usedKey) }
        if let tip = ToolTip.allCases.first(where: { Self.tool($0) == t }) { drop(tip) }
    }
    func drop(_ t: ToolTip) {
        guard gone.insert(t.rawValue).inserted else { return }
        UserDefaults.standard.set(gone.sorted(), forKey: Self.goneKey)
    }
    func now(_ b: ToolBox) -> [ToolTip] {
        if Env.snapshot { return fixed ?? [] }
        let i = b.info
        return ToolTip.pick(.init(weak: i?.strength == .weak, tunnel: i.map { $0.tunnel || $0.proxy != nil } ?? false, drives: b.drives.count,
                                  open: NSWorkspace.shared.runningApplications.lazy.filter { $0.activationPolicy == .regular }.count,
                                  hour: Calendar.current.component(.hour, from: Date()), used: tried.count), gone: gone)
    }
    func sample(_ s: String) { fixed = s == "first" || s == "tips" ? [.ai, .drives] : s == "keep" ? [.menubar] : [] }
}

/// 工具页最上面：这台 Mac 现在用得上的一两件，按一下就办
struct TipRow: View {
    @ObservedObject private var tips = Tips.shared
    @ObservedObject private var box = ToolBox.shared
    let went: (Tool) -> Void
    var body: some View {
        let l = tips.now(box)
        if !l.isEmpty {
            HStack(spacing: 14) { ForEach(l, id: \.self) { cell($0) } }.fixedSize(horizontal: false, vertical: true).transition(.opacity)
        }
    }
    func cell(_ t: ToolTip) -> some View {
        let tool = Tips.tool(t)
        return HStack(spacing: 12) {
            Image(systemName: tool?.icon ?? "menubar.arrow.up.rectangle").font(.system(size: 16, weight: .medium)).foregroundStyle(UP.accent).frame(width: 24)
            Text(say(t)).font(UP.body).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if let tool { Button(act(t)) { box.ui(.tool_tip); run(tool) }.buttonStyle(PillStyle()).fixedSize() }
            Button { box.ui(.tool_tip_close); withAnimation(.snappy(duration: 0.25)) { tips.drop(t) } } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(Rectangle()) }
                .buttonStyle(.plain).help(L10n.t("不再提这件", "Don’t Show This Again")).accessibilityLabel(L10n.t("不再提这件", "Don’t Show This Again"))
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 12).frame(maxWidth: .infinity, maxHeight: .infinity).plate(22)
    }
    func run(_ t: Tool) {
        withAnimation(.snappy(duration: 0.25)) { Tips.shared.used(t) }
        if box.focus != t || !(t == .ai || Tool.online.contains(t)) { box.tap(t) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { went(t) }
    }
    func say(_ t: ToolTip) -> String {
        switch t {
        case .signal: return L10n.t("这里 Wi‑Fi 信号弱，测一下够不够用", "Wi‑Fi is weak here. See if it’s fast enough")
        case .ai: return L10n.t("你开着代理或 VPN，看看哪些 AI 服务能用", "A proxy or VPN is on. See which AI services work through it")
        case .exit: return L10n.t("看看代理的出口 IP 会不会被网站拦", "See if sites are likely to block your proxy’s IP")
        case .drives: return L10n.t("插着外接磁盘，走之前一次推出", "External disks are connected. Eject them all before you go")
        case .wrap: return L10n.t("开着的 App 不少，下班一次退完，明天一起开回来", "Many apps are open. Quit them all now and bring them back tomorrow")
        case .menubar: return L10n.t("这些在菜单栏里也有：点屏幕右上角的常新图标，不用开窗口", "These are in the menu bar too. Click the Freshen icon at the top right, no window needed")
        }
    }
    func act(_ t: ToolTip) -> String {
        switch t { case .signal: return L10n.t("测网速", "Speed Test"); case .ai, .exit: return L10n.t("查一下", "Check Now"); case .drives: return Tool.drives.name; case .wrap: return L10n.t("挑一下", "Choose Apps"); case .menubar: return "" }
    }
}
