import SwiftUI
import AppKit
import UniformTypeIdentifiers
import UpkeepCore

// 主窗口里的「常用工具」。第五十三轮（2027-01-01，作者「哪些是需要用户一进来就能看见，本质上是希望用户能够了解功能」）：
// 一进来要看懂的是每样能帮他办什么，不是上次查出来的结果。上面四样各用一小块画面演示，
// 下面按场合分组，每样都带一句话；结果、细项点了才在自己那组底下出来。

struct ToolPage: View {
    @ObservedObject private var box = ToolBox.shared
    @ObservedObject private var pics = PictureBox.shared
    @ObservedObject private var tray = FileTrayBox.shared
    let to: ScrollViewProxy
    var body: some View {
        VStack(spacing: 14) {
            ToolFinder(go: find)
            TipRow { t in withAnimation(.snappy(duration: 0.3)) { to.scrollTo(t == .net ? "top" : "result", anchor: t == .net ? .top : nil) } }
            Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                GridRow { NetFeature(); FileFeature() }
                GridRow { TypingFeature(); AIFeature() }
            }
            .id("top")
            if !pics.files.isEmpty || !pics.made.isEmpty || !tray.files.isEmpty { PictureTray().id("files") }
            if box.focus == .ai || box.focus == .typing { result(box.focus!).id("result").transition(.opacity) }
            group(L10n.t("上网", "Online"), Tool.online)
            group(L10n.t("开会和离开时", "Meetings and Breaks"), Tool.away)
            group(L10n.t("手边的事", "Everyday"), Tool.daily)
            group(L10n.t("这台 Mac", "This Mac"), Tool.cares)
            PowerRow().id("power")
            VStack(alignment: .leading, spacing: 14) {
                if box.recentOn { Text(L10n.t("刚下载的", "Recent Downloads")).font(.system(size: 17, weight: .semibold)) }
                DownloadRow(large: true)
            }
            .padding(.horizontal, 22).padding(.vertical, box.recentOn ? 20 : 12).frame(maxWidth: .infinity, alignment: .topLeading).plate(22)
            PopularShelf()
        }
        .onChange(of: box.focus) { _, f in
            guard let f, f == .ai || f == .typing || Tool.listed.contains(f) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { withAnimation(.snappy(duration: 0.3)) { to.scrollTo("result") } }
        }
    }
    /// 一个场合一块，点开的接在自己这块底下
    @ViewBuilder func group(_ n: String, _ l: [Tool]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(n).font(.system(size: 17, weight: .semibold)).padding(.leading, 10)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 10, alignment: .top)], alignment: .leading, spacing: 2) { ForEach(l) { ToolTile(t: $0).id($0) } }
        }
        .padding(.horizontal, 12).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
        if let f = box.focus, l.contains(f), f != .pixels { result(f).id("result").transition(.opacity) }
    }
    /// 从「想做什么」点过来：要看结果的直接打开，开关滚过去让他自己拨
    func find(_ h: ToolFinderBox.Hit) {
        var at: AnyHashable = AnyHashable("top")
        if case .tool(let t) = h {
            switch t {
            case .net: break
            case .ip: box.readInfo()
            case .check, .site: if box.focus != .check { box.tap(.check) }; at = AnyHashable("result")
            case .mic, .awake, .desk: at = AnyHashable(t)
            case .typing: if TypingBox.shared.rules.on { box.focus = .typing; at = AnyHashable("result") }
            case .battery: at = AnyHashable("power"); if box.focus != .battery { box.tap(.battery) }
            default: if box.focus != t { box.tap(t) }; if t == .pixels || t == .off || t == .wipe || t == .color { return }; at = AnyHashable("result")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { withAnimation(.snappy(duration: 0.3)) { to.scrollTo(at, anchor: .center) } }
    }
    func result(_ f: Tool) -> some View {
        VStack(alignment: .leading, spacing: 12) { if f == .qr { QRPane(wide: true) } else {
            switch f {
            case .translate: TranslatePane(wide: true)
            case .convert: ConvertPane(wide: true)
            case .zones: ZonesPane(wide: true)
            case .days: DaysPane(wide: true)
            case .words: WordsPane(wide: true)
            case .opens: OpensPane(wide: true)
            case .fix: FixPane(wide: true)
            case .about: AboutPane(wide: true)
            case .ai: AIPane(wide: true)
            case .pure: PurePane(wide: true)
            case .traffic: NetUsers(large: true).frame(minHeight: 134, alignment: .top)
            case .check: CheckPane()
            case .typing: TypingPane(bare: true).frame(maxWidth: 520, alignment: .leading)
            default: ToolNote().content(f)
            }
        }  }
            .font(UP.body).padding(.leading, 22).padding(.trailing, 46).padding(.vertical, 18).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                Button { withAnimation(.snappy(duration: 0.25)) { box.focus = nil } } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).padding(8).accessibilityLabel(L10n.t("关闭", "Close"))
            }
            .plate(22)
    }
}

// MARK: - 四样重点

/// 名字、一句话、一小块演示；右上角是它唯一的主要动作
private struct Feature<A: View, D: View>: View {
    let name: String, line: String
    var warn = false
    @ViewBuilder let act: () -> A
    @ViewBuilder let demo: () -> D
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Text(name).font(.system(size: 19, weight: .semibold)).tracking(-0.2).lineLimit(2).minimumScaleFactor(0.8).layoutPriority(1)
                Spacer(minLength: 0)
                act()
            }
            .frame(minHeight: 30)
            Text(line).font(UP.body).foregroundStyle(warn ? UP.warning : .secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            Spacer(minLength: 16)
            demo()
        }
        .padding(.horizontal, 22).padding(.vertical, 18).frame(maxWidth: .infinity, minHeight: 164, maxHeight: .infinity, alignment: .topLeading).plate(22)
    }
}

private struct NetFeature: View {
    @ObservedObject private var box = ToolBox.shared
    private var broken: NetCheck.Result? { box.checking ? nil : box.checked.flatMap { ToolNote().isFine($0) ? nil : $0 } }
    var body: some View {
        if let r = broken {
            // 断着的时候先说断在哪，测速没有意义
            Feature(name: ToolNote().finding(r).0, line: ToolNote().finding(r).1, warn: true) { EmptyView() } demo: { VStack(alignment: .leading, spacing: 12) { CheckFix(r: r); addresses } }
        } else {
            Feature(name: Tool.net.name, line: note) {
                Button { box.netAsk ? box.test() : box.tap(.net) } label: { Text(box.netAsk ? L10n.t("还是测", "Test Anyway") : L10n.t("测一下", "Test")) }.buttonStyle(PillStyle(prominent: true)).disabled(box.testing).fixedSize()
            } demo: {
                let s = box.testing ? nil : box.net ?? box.netLast?.speed
                VStack(alignment: .leading, spacing: 10) {
                    let pair = Group { number(s?.down, L10n.t("兆 下载", "Mbps down")); number(s?.up, L10n.t("兆 上传", "Mbps up"))
                    }
                    let when = box.net == nil && !box.testing ? box.netLast.map { Fmt.relative($0.at) } : nil
                    if s == nil {
                        HStack(spacing: 9) {
                            if box.testing { Spinner(line: 2).frame(width: 15, height: 15) }
                            Text(box.testing ? L10n.t("正在测…", "Testing…") : L10n.t("还没测过", "Not tested yet")).font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
                        }
                        .frame(height: 36)
                    } else { ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 20) { pair; if let when { Text(when).font(UP.small).foregroundStyle(.secondary).fixedSize() } }
                        HStack(alignment: .firstTextBaseline, spacing: 16) { pair }
                    } }
                    addresses
                }
            }
        }
    }
    private var note: String {
        if box.testing { return L10n.t("正在测，大约十秒…", "Testing, about ten seconds…") }
        if box.netAsk { return L10n.t("现在连的是手机热点，测一次要用一两百兆流量。", "You’re on a phone hotspot. A test uses 100 to 200 MB.") }
        if box.netFailed { return L10n.t("没测出来，先看看有没有连上网。", "The test didn’t finish. Check that you’re online.") }
        if let n = box.net { return ToolNote().verdict(n) }
        return Tool.net.story
    }
    private func number(_ v: Double?, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(v.map { $0 >= 10 ? "\(Int($0.rounded()))" : String(format: "%.1f", $0) } ?? "–").font(.system(size: 30, weight: .semibold)).tracking(-0.5).monospacedDigit().contentTransition(.numericText()).foregroundStyle(v == nil ? .secondary : .primary)
            Text(unit).font(UP.small).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private var addresses: some View {
        if let i = box.info, i.local != nil {
            let row = Group {
                if let v = i.local { address(L10n.t("本机", "This Mac"), v) }
                if let v = i.wide { address(ToolNote().place(i), v) } else {
                    HStack(spacing: 6) {
                        Text(L10n.t("公网", "Public")).foregroundStyle(.secondary)
                        if box.asking { Text(L10n.t("正在问…", "Looking up…")).foregroundStyle(.secondary) } else { Button(L10n.t("看一下", "Look Up")) { box.readInfo() }.buttonStyle(UPLink()) }
                    }
                }
            }
            ViewThatFits(in: .horizontal) { HStack(spacing: 18) { row }; VStack(alignment: .leading, spacing: 5) { row } }.font(UP.small).lineLimit(1)
        }
    }
    private func address(_ k: String, _ v: String) -> some View {
        Button { box.ui(.tool_copy); box.copy(v) } label: {
            HStack(spacing: 6) {
                Text(k).foregroundStyle(.secondary); Text(v).fontWeight(.medium).monospacedDigit()
                Image(systemName: box.copied == v ? "checkmark" : "doc.on.doc").font(.system(size: 10)).foregroundStyle(UP.accent).frame(width: 12)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(L10n.t("拷贝", "Copy")).accessibilityLabel("\(k) \(v)")
    }
}

/// 断网时能做的那一步
private struct CheckFix: View {
    let r: NetCheck.Result
    var body: some View {
        let box = ToolBox.shared
        HStack(spacing: 16) {
            if ToolNote().finding(r).2, let g = GuideTask.network(r, then: { box.checkNet() }) { Button(L10n.t("带我去设置", "Show Me How")) { SystemGuide.shared.start(g) }.buttonStyle(PillStyle(prominent: true)) }
            if r == .signIn { Button(L10n.t("打开登录页", "Open Sign‑In Page")) { if let u = URL(string: "http://captive.apple.com") { NSWorkspace.shared.open(u) } }.buttonStyle(PillStyle(prominent: true)) }
            Button(L10n.t("再查一次", "Check Again")) { box.checkNet() }.buttonStyle(UPLink())
        }
    }
}
/// 打不开网页：先说自己这边通不通，通就接着问是哪个网站
private struct CheckPane: View {
    @ObservedObject private var box = ToolBox.shared
    var body: some View {
        if box.checking || box.checked == nil { HStack(spacing: 8) { Spinner(line: 2).frame(width: 14, height: 14); Text(L10n.t("正在看网络…", "Checking your network…")).foregroundStyle(.secondary) } }
        else if let r = box.checked {
            let fine = ToolNote().isFine(r), f = ToolNote().finding(r)
            HStack(spacing: 8) { Image(systemName: fine ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(fine ? UP.accentBright : UP.warning); Text(f.0) }.font(.system(size: 15, weight: .semibold))
            Text(f.1).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if fine { SitePane(wide: true) } else { CheckFix(r: r) }
        }
    }
}

private struct FileFeature: View {
    @ObservedObject private var f = FileTrayBox.shared
    @State private var over = false
    private static let kinds: [(UTType, String)] = [(.mpeg4Movie, L10n.t("压小", "Shrink")), (.pdf, L10n.t("合成一个", "Combine")), (.jpeg, L10n.t("取出文字", "Copy Text Out")), (.zip, L10n.t("打包给 Windows", "Zip for Windows"))]
    var body: some View {
        Feature(name: L10n.t("把文件拖到这里", "Drop Files Here"), line: L10n.t("都在本机做，原文件不动", "Done on this Mac. Your originals stay as they are")) {
            Button(L10n.t("选文件", "Choose")) { f.choose() }.buttonStyle(PillStyle()).fixedSize()
        } demo: {
            HStack(alignment: .top, spacing: 0) {
                Spacer(minLength: 8)
                ForEach(Self.kinds, id: \.0) { k in
                    VStack(spacing: 5) {
                        Image(nsImage: NSWorkspace.shared.icon(for: k.0)).resizable().frame(width: 42, height: 42)
                        Text(k.1).font(UP.small).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    }
                    Spacer(minLength: 6)
                }
            }
            .padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(over ? UP.accent : Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: over ? 2 : 1.2, dash: [5, 4])))
        }
        .dropDestination(for: URL.self) { l, _ in withAnimation(.snappy(duration: 0.25)) { f.take(l) }; return !l.isEmpty } isTargeted: { over = $0 }
        .contextMenu { PasteButton(supportedContentTypes: [.fileURL, .image]) { l in PictureTray.load(l) } }
    }
}

private struct TypingFeature: View {
    @ObservedObject private var box = ToolBox.shared
    @ObservedObject private var typing = TypingBox.shared
    private static let apps = ["/Applications/Safari.app", "/System/Applications/Notes.app", "/System/Applications/Messages.app"]
    private var rival: String? { typing.rules.on && !Env.snapshot ? typing.rival : nil }
    private var main: String? { typing.name(typing.rules.main) ?? (typing.sources.first(where: \.method) ?? typing.sources.first)?.name }
    var body: some View {
        Feature(name: Tool.typing.name, line: rival.map { L10n.t("\($0) 也在切输入法，两个留一个就好。", "\($0) also switches input sources. Keep only one of them on.") } ?? Tool.typing.story, warn: rival != nil) {
            // 头一次打开，把细项摊开给他选
            GlassSwitch(on: typing.rules.on, label: Tool.typing.name) { withAnimation(.snappy(duration: 0.25)) { typing.flip(); box.focus = typing.rules.on ? .typing : box.focus == .typing ? nil : box.focus } }
        } demo: {
            HStack(spacing: 12) {
                HStack(spacing: 5) { ForEach(Self.apps, id: \.self) { AppIcon(path: $0, size: 32) } }
                Image(systemName: "arrow.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                if let main { HStack(spacing: 7) { Image(systemName: "keyboard").font(.system(size: 13)).foregroundStyle(UP.accent); Text(main).font(.system(size: 14, weight: .semibold)).lineLimit(1) }.padding(.horizontal, 12).frame(height: 32).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(UP.accentSoft)) }
                Spacer(minLength: 0)
                if typing.rules.on { Button(L10n.t("设置", "Settings")) { withAnimation(.snappy(duration: 0.25)) { box.focus = box.focus == .typing ? nil : .typing } }.buttonStyle(UPLink()).font(UP.body).fixedSize() }
            }
        }
        .onAppear { typing.read() }
    }
}

private struct AIFeature: View {
    @ObservedObject private var box = ToolBox.shared
    @ObservedObject private var desk = NetDesk.shared
    var body: some View {
        Feature(name: Tool.ai.name, line: desk.aiBusy ? L10n.t("正在一家家连…", "Connecting to each one…") : bad ?? Tool.ai.story, warn: !desk.aiBusy && bad != nil) {
            if let at = desk.aiAt { ViewThatFits(in: .horizontal) { Text(Fmt.relative(at)).font(UP.small).foregroundStyle(.secondary).lineLimit(1).fixedSize(); Color.clear.frame(width: 0, height: 1) } }
            Button(desk.ai.isEmpty && !desk.aiBusy ? L10n.t("查一下", "Check Now") : L10n.t("再查一次", "Check Again")) { desk.checkAI() }.buttonStyle(PillStyle()).disabled(desk.aiBusy).fixedSize()
        } demo: {
            VStack(alignment: .leading, spacing: 9) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .leading), count: 3), alignment: .leading, spacing: 7) {
                    ForEach(desk.services, id: \.self) { s in
                        HStack(spacing: 7) { AIPane().mark(s, 13).frame(width: 15, height: 15); Text(AIPane.name(s)).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85) }
                            .help(desk.found(s).map(AIPane.say) ?? "").accessibilityElement(children: .combine)
                    }
                }
            }
            .contentShape(Rectangle()).onTapGesture { if !desk.ai.isEmpty { box.tap(.ai) } }
        }
    }
    /// 有要紧的才换掉那句介绍：地区不支持、各家看到的国家不一样、一家都没连上
    private var bad: String? { desk.ai.contains { $0.state == .region } || AIReach.split(desk.ai) || (!desk.ai.isEmpty && desk.ai.allSatisfy { $0.state == .cut }) ? AIPane().remark : nil }
}

// MARK: - 其余的，每样一句话

private struct ToolTile: View {
    @ObservedObject private var box = ToolBox.shared
    @ObservedObject private var clock = Clock.shared
    let t: Tool
    @State private var hover = false
    private var flips: Bool { t == .mic || t == .awake || t == .desk }
    private var dead: Bool { t == .mic && !box.micReady }
    private var line: String {
        switch t {
        case .mic where dead: return L10n.t("正在用的这只麦克风不让系统静音，请在会议软件里静音。", "macOS can’t mute this microphone. Mute yourself in the meeting app instead.")
        case .awake where box.awake: return box.state(.awake)
        case .timer: return clock.left.map(Countdown.text) ?? t.story
        case .color: return box.hex ?? t.story
        default: return t.story
        }
    }
    var body: some View {
        if flips { face.onHover { hover = $0 } }
        else { Button { box.tap(t) } label: { face }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityLabel(t.name).accessibilityHint(t.story).accessibilityAddTraits(box.focus == t ? .isSelected : []) }
    }
    private var face: some View {
        let on = box.isOn(t), open = box.focus == t && !flips
        return HStack(alignment: .top, spacing: 11) {
            Group { if box.isBusy(t) { Spinner(line: 2).frame(width: 15, height: 15) } else { Image(systemName: on ? t.lit : t.icon).font(.system(size: 15, weight: .medium)).foregroundStyle(UP.accent) } }
                .frame(width: 34, height: 34).background(Circle().fill(on ? UP.picked : UP.accentSoft))
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(line).font(UP.small).foregroundStyle(.secondary).monospacedDigit().lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if flips { GlassSwitch(on: on, label: t.name) { flip() }.disabled(dead).opacity(dead ? 0.4 : 1).padding(.top, 3) }
        }
        .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(open ? UP.accentSoft : Color.primary.opacity(hover && !flips ? 0.045 : 0))).contentShape(Rectangle())
    }
    private func flip() { switch t { case .mic: box.toggleMic(); case .desk: box.tap(.desk); default: box.tap(t) } }
}

/// 谁在用网：最多四个，长短是和第一名比。点开量一次
struct NetUsers: View {
    @ObservedObject private var box = ToolBox.shared
    var large = false
    @State private var over: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
    }
    @ViewBuilder private var content: some View {
        if let l = box.users {
            if l.isEmpty { Text(L10n.t("现在没有 App 在大量用网。", "No app is using much bandwidth right now.")).font(large ? UP.body : UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            VStack(spacing: large ? 10 : 7) { ForEach(l.prefix(4)) { line($0, top: l[0].total) } }
            again
        } else if box.usersFailed { Text(L10n.t("这次没读出来。", "Couldn’t read this right now.")).font(large ? UP.body : UP.small).foregroundStyle(.secondary); again }
        else { HStack(spacing: 8) { Spinner(line: 2).frame(width: 14, height: 14); Text(L10n.t("正在看…", "Looking…")).font(large ? UP.body : UP.small).foregroundStyle(.secondary) } }
    }
    /// 量的是点开那一下，不一直跟着量
    var again: some View { Button(L10n.t("再看一次", "Look Again")) { box.lookUsers() }.buttonStyle(UPLink()).font(large ? UP.body : UP.small).disabled(box.measuring).padding(.top, 4) }
    func line(_ u: NetUse.User, top: Double) -> some View {
        let can = !Env.snapshot && over == u.id && box.canQuit(u)
        return HStack(spacing: 10) {
            if u.app { AppIcon(path: u.id, size: large ? 26 : 20) }
            else { Image(systemName: u.system ? "apple.logo" : "terminal").font(.system(size: large ? 14 : 11)).foregroundStyle(.secondary).frame(width: large ? 26 : 20, height: large ? 26 : 20) }
            Text(box.name(u)).lineLimit(1).truncationMode(.middle).frame(width: large ? 190 : 92, alignment: .leading)
            GeometryReader { g in Capsule().fill(UP.accentBright.opacity(0.85)).frame(width: max(4, g.size.width * u.total / max(top, 0.001))).frame(maxHeight: .infinity) }.frame(height: 5)
            Group {
                if can { Button(L10n.t("退出", "Quit")) { box.quit(u) }.buttonStyle(UPLink()) }
                else { Text(L10n.t("\(String(format: u.total >= 10 ? "%.0f" : "%.1f", u.total)) 兆", "\(String(format: u.total >= 10 ? "%.0f" : "%.1f", u.total)) Mbps")).foregroundStyle(.secondary).monospacedDigit() }
            }
            .lineLimit(1).frame(minWidth: large ? 58 : 48, alignment: .trailing).fixedSize()
        }
        .font(large ? UP.body : UP.small).contentShape(Rectangle()).onHover { over = $0 ? u.id : over == u.id ? nil : over }
        .accessibilityElement(children: .combine)
    }
}

/// 和页头那件实物同一种材质的开关
struct GlassSwitch: View {
    let on: Bool, label: String, flip: () -> Void
    var body: some View {
        Button { withAnimation(.spring(duration: 0.28, bounce: 0.25)) { flip() } } label: {
            Capsule().fill(on ? LinearGradient(colors: [UP.dynamic(light: 0x0F9270, dark: 0x178A6B), UP.dynamic(light: 0x35C79F, dark: 0x35B991)], startPoint: .top, endPoint: .bottom)
                              : LinearGradient(colors: [UP.dynamic(light: 0xC5CDCF, dark: 0x1A1E1F), UP.dynamic(light: 0xDDE3E4, dark: 0x343A3B)], startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().strokeBorder(Color.black.opacity(0.08)))
                .frame(width: 46, height: 26)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(LinearGradient(colors: [UP.dynamic(light: 0xFFFFFF, dark: 0xF0F3F3), UP.dynamic(light: 0xE2E8E9, dark: 0xB9C1C2)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 22, height: 22).shadow(color: .black.opacity(0.28), radius: 1.5, y: 1).padding(2)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(.isToggle).accessibilityValue(on ? L10n.t("开着", "On") : L10n.t("关着", "Off"))
    }
}

/// 菜单栏面板里换声音
struct SoundList: View {
    @ObservedObject private var box = ToolBox.shared
    @State private var all = false
    var body: some View {
        // 正在用的就算是虚拟声卡也列出来
        let l = box.outs.filter { all || !$0.made || $0.id == box.out }
        ForEach(l) { d in
            Button { box.play(d) } label: {
                HStack(spacing: 8) { Text(d.name).lineLimit(1); Spacer(minLength: 6); if box.out == d.id { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(UP.accent) } }
                    .frame(minHeight: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(box.out == d.id ? .isSelected : [])
        }
        if l.count < box.outs.count { Button(L10n.t("还有 \(box.outs.count - l.count) 个虚拟声卡", "\(box.outs.count - l.count) virtual devices")) { all = true }.buttonStyle(UPLink()) }
    }
}

// MARK: - 二维码

struct QRPane: View {
    @ObservedObject private var box = ToolBox.shared
    /// 主窗口里码在左、字在右
    var wide = false
    @State private var wifi = false
    @State private var net = ""
    @State private var pass = ""
    var body: some View {
        let t = wifi ? WiFiCode.text(name: net, password: pass) : box.qrText.trimmingCharacters(in: .whitespacesAndNewlines), code = QRCode.make(t)
        if wide {
            HStack(alignment: .center, spacing: 22) {
                if let code { picture(code) }
                VStack(alignment: .leading, spacing: 10) { field; note(t, code != nil) }.frame(maxWidth: 460)
            }
        } else { field; if let code { picture(code).frame(maxWidth: .infinity) }; note(t, code != nil) }
    }
    @ViewBuilder var field: some View {
        Picker("", selection: $wifi) { Text(L10n.t("网址或文字", "Link or Text")).tag(false); Text("Wi‑Fi").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
        if wifi { line(L10n.t("Wi‑Fi 名称", "Wi‑Fi name"), $net); line(L10n.t("密码，没有就空着", "Password, if it has one"), $pass) } else { link }
    }
    func line(_ h: String, _ b: Binding<String>) -> some View { TextField(h, text: b).textFieldStyle(.plain).font(UP.body).lineLimit(1).padding(.horizontal, 10).frame(height: 28).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06))) }
    var link: some View {
        HStack(spacing: 8) {
            TextField(L10n.t("网址或一段字", "A link or some text"), text: $box.qrText).textFieldStyle(.plain).font(UP.body).lineLimit(1)
                .padding(.horizontal, 10).frame(height: 28).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
            // 系统的粘贴按钮：不用再问一次能不能读剪贴板
            if !Env.snapshot { PasteButton(payloadType: String.self) { s in MainActor.assumeIsolated { box.qrText = s.first ?? "" } }.labelStyle(.iconOnly).tint(UP.accent) }
        }
    }
    func picture(_ c: CGImage) -> some View {
        Image(decorative: c, scale: 1).interpolation(.none).resizable().frame(width: 140, height: 140).padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white)).accessibilityElement().accessibilityLabel(Tool.qr.name)
    }
    @ViewBuilder func note(_ t: String, _ ok: Bool) -> some View {
        if wifi { Text(L10n.t("客人用手机相机扫一下就连上，不用念密码。内容不经过网络，也不保存。", "Guests scan it to join, no need to read out the password. Nothing is sent or saved.")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        else if ok { Text(L10n.t("用手机相机扫一下，内容不经过网络。", "Scan it with your phone’s camera. Nothing is sent online.")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        else if !t.isEmpty { Text(L10n.t("太长了，手机扫不清。", "That’s too long to scan reliably.")).foregroundStyle(UP.warning) }
        else { Text(Tool.qr.story).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }
}

// MARK: - 电量

/// 这台 Mac 和配件的电量，一行说完；点一下看细的
private struct PowerRow: View {
    @ObservedObject private var box = ToolBox.shared
    var body: some View {
        if box.battery != nil || !box.accessories.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 20) {
                    if let b = box.battery {
                        Button { box.tap(.battery) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: b.charging ? "battery.100percent.bolt" : b.percent > 60 ? "battery.75percent" : b.percent > 30 ? "battery.50percent" : "battery.25percent").font(.system(size: 19)).foregroundStyle(b.percent <= 15 && !b.plugged ? UP.warning : UP.accent)
                                Text("\(b.percent)%").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                                Text(line(b)).font(UP.body).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(box.focus == .battery ? 180 : 0))
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 0)
                    }
                    ViewThatFits(in: .horizontal) { Batteries(large: true).fixedSize().padding(.trailing, -28); Batteries().fixedSize().padding(.trailing, -12) }
                }
                if box.focus == .battery { ToolNote().content(.battery).font(UP.body) }
            }
            .padding(.horizontal, 22).padding(.vertical, 15).frame(maxWidth: .infinity, alignment: .leading).plate(22)
        }
    }
    func line(_ b: Battery) -> String {
        if b.charging { return b.minutes.map { L10n.t("充满还要 \(ToolNote().span($0))", "Full in \(ToolNote().span($0))") } ?? L10n.t("正在充电", "Charging") }
        if b.plugged { return L10n.t("接着电源", "Plugged In") }
        return b.minutes.map { L10n.t("还能用 \(ToolNote().span($0))", "Battery lasts \(ToolNote().span($0))") } ?? L10n.t("正在用电", "Using")
    }
}
