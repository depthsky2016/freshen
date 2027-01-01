import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Translation
import UpkeepCore

// 第四十七轮（12-31 作者「看看网上的小工具谁用最多的，加进来」）：翻译、倒计时、图片、密码，和装得最多的小工具。

// MARK: - 翻译

/// 系统自带的翻译，在本机翻，不经过常新也不经过别家。第一次用某种语言，系统会问要不要下载语言包
struct TranslatePane: View {
    @ObservedObject private var words = TranslateWords.shared
    var wide = false
    /// 菜单栏面板一失焦就收，下载语言包的那个框得在主窗口里弹
    @MainActor static var openMain: (() -> Void)?
    var body: some View {
        if wide {
            HStack(alignment: .top, spacing: 18) { input.frame(height: 130); output.frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading) }
        } else { input.frame(height: 72); output }
    }
    var input: some View {
        TextEditor(text: $words.text).font(UP.body).scrollContentBackground(.hidden).scrollIndicators(.never).padding(.horizontal, 6).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(alignment: .topLeading) { if words.text.isEmpty { Text(L10n.t("粘贴或输入一段字", "Paste or type some text")).font(UP.body).foregroundStyle(.tertiary).padding(.horizontal, 11).padding(.vertical, 8).allowsHitTesting(false) } }
            .overlay(alignment: .bottomTrailing) {
                if words.text.isEmpty, !Env.snapshot { PasteButton(payloadType: String.self) { s in MainActor.assumeIsolated { TranslateWords.shared.text = s.first ?? "" } }.labelStyle(.titleAndIcon).controlSize(.small).tint(UP.accent).padding(8) }
                else if !words.text.isEmpty { Button { words.text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).padding(8).accessibilityLabel(L10n.t("清空", "Clear")) }
            }
            .frame(maxWidth: .infinity)
    }
    @ViewBuilder var output: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L10n.t("翻成", "To")).foregroundStyle(.secondary)
                Menu { ForEach(TranslateWay.choices, id: \.self) { l in Button(TranslateWords.name(l)) { words.pick(l) } } } label: { Down(TranslateWords.name(words.to)) }.menuStyle(.button).buttonStyle(PillStyle()).fixedSize()
                Spacer(minLength: 0)
                if !words.out.isEmpty { CopyButton(text: words.out) }
            }
            switch words.state {
            case .idle: if words.out.isEmpty { Text(Tool.translate.story).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            case .busy: if words.out.isEmpty { Text(L10n.t("正在翻…", "Translating…")).foregroundStyle(.secondary) }
            case .pack:
                Text(L10n.t("第一次翻这种语言，要先下载语言包。", "This language needs a one-time download.")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !wide { Button(L10n.t("打开常新下载", "Download in Freshen")) { Self.openMain?() }.buttonStyle(UPLink()) }
            case .cannot: Text(L10n.t("系统翻不了这种语言。", "macOS can’t translate this language.")).foregroundStyle(UP.warning)
            case .failed: Text(L10n.t("没翻出来，过一会儿再试。", "Translation failed. Try again in a moment.")).foregroundStyle(UP.warning)
            }
            if !words.out.isEmpty { ScrollView { Text(words.out).font(UP.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: wide ? 220 : 130).fixedSize(horizontal: false, vertical: true) }
        }
        .modifier(Translating(wide: wide))
    }
}
@MainActor final class TranslateWords: ObservableObject {
    static let shared = TranslateWords()
    enum State { case idle, busy, pack, cannot, failed }
    @Published var text = "" { didSet { if text != oldValue { aim(); if text.isEmpty { out = ""; state = .idle } } } }
    @Published var out = ""
    @Published var state = State.idle
    @Published var from: String?
    @Published var to = TranslateWay.target(from: nil, home: L10n.lang.rawValue, other: "")
    private var picked: String?
    static var other: String { get { UserDefaults.standard.string(forKey: "toolTranslateTo") ?? "en" } set { UserDefaults.standard.set(newValue, forKey: "toolTranslateTo") } }
    func aim() {
        from = TranslateWay.detect(text)
        if text.isEmpty { picked = nil }
        if picked == nil || from.map({ TranslateWay.same($0, picked!) }) == true { picked = nil; to = TranslateWay.target(from: from, home: L10n.lang.rawValue, other: Self.other) }
    }
    func pick(_ l: String) { picked = l; to = l; if !TranslateWay.same(l, L10n.lang.rawValue) { Self.other = l } }
    static func name(_ l: String) -> String { L10n.locale.localizedString(forIdentifier: l) ?? l }
    /// 换了字或换了方向就重来
    var key: String { text + "\u{0}" + to }
}
private struct Translating: ViewModifier {
    let wide: Bool
    func body(content: Content) -> some View { if #available(macOS 15, *) { content.modifier(Translating15(wide: wide)) } else { content } }
}
@available(macOS 15, *) private struct Translating15: ViewModifier {
    @ObservedObject private var words = TranslateWords.shared
    @State private var plan: TranslationSession.Configuration?
    let wide: Bool
    func body(content: Content) -> some View {
        content
            .task(id: words.key) {
                let t = words.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty, !Env.snapshot else { return }
                // 打完字再翻，不一个字母翻一次
                do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
                guard let f = words.from else { words.state = .cannot; words.out = ""; return }
                let a = Locale.Language(identifier: f), b = Locale.Language(identifier: words.to), s = await LanguageAvailability().status(from: a, to: b)
                guard !Task.isCancelled else { return }
                switch s {
                case .unsupported: words.state = .cannot; words.out = ""; return
                case .supported: words.state = .pack; words.out = ""; if !wide { return }
                default: words.state = .busy
                }
                let p = TranslationSession.Configuration(source: a, target: b)
                if plan?.source == p.source, plan?.target == p.target { plan?.invalidate() } else { plan = p }
            }
            .translationTask(plan) { session in
                let (k, t) = await MainActor.run { (words.key, words.text) }
                do {
                    let r = try await session.translate(t).targetText
                    await MainActor.run { if words.key == k { words.out = r; words.state = .idle } }
                } catch {
                    // 不肯下载语言包也走到这儿：留着那句话
                    await MainActor.run { if words.key == k, words.state != .pack { words.out = ""; words.state = .failed } }
                }
            }
    }
}
/// 能点开挑的，字后面带个小箭头
struct Down: View {
    let t: String
    init(_ t: String) { self.t = t }
    var body: some View { HStack(spacing: 5) { Text(t); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) } }
}
struct CopyButton: View {
    @ObservedObject private var box = ToolBox.shared
    let text: String
    var secret = false
    var body: some View {
        Button { box.ui(.tool_copy); box.copy(text, secret: secret) } label: { Label(box.copied == text ? L10n.t("拷贝好了", "Copied") : L10n.t("拷贝", "Copy"), systemImage: box.copied == text ? "checkmark" : "doc.on.doc") }.buttonStyle(UPLink())
    }
}

// MARK: - 倒计时

@MainActor final class Clock: ObservableObject {
    static let shared = Clock()
    /// 还剩几秒；没在数是空的
    @Published var left: Int?
    private(set) var minutes = 0
    private var end: Date?, tick: Timer?, panel: NSPanel?
    private static let endKey = "toolTimerEnd", lastKey = "toolTimerMinutes"
    /// 到点让 Mac 睡：看片、听书睡着了用。先给半分钟反悔
    @Published var sleeps = UserDefaults.standard.bool(forKey: "toolTimerSleeps") { didSet { UserDefaults.standard.set(sleeps, forKey: "toolTimerSleeps") } }
    var last: Int { UserDefaults.standard.object(forKey: Self.lastKey) as? Int ?? 25 }
    func start(_ m: Int) {
        ToolBox.shared.ui(.tool_timer); minutes = m; panel?.close(); panel = nil
        UserDefaults.standard.set(m, forKey: Self.lastKey)
        run(Date().addingTimeInterval(Double(m) * 60))
    }
    /// 常新退出又打开，没到点的接着数
    func resume() { if let e = UserDefaults.standard.object(forKey: Self.endKey) as? Date { if e > Date() { minutes = last; run(e) } else { UserDefaults.standard.removeObject(forKey: Self.endKey) } } }
    private func run(_ e: Date) {
        end = e; UserDefaults.standard.set(e, forKey: Self.endKey); step()
        tick?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { Clock.shared.step() } }
        RunLoop.main.add(t, forMode: .common); tick = t
    }
    func stop() { tick?.invalidate(); tick = nil; end = nil; left = nil; UserDefaults.standard.removeObject(forKey: Self.endKey) }
    private func step() {
        guard let end else { return }
        let l = Countdown.left(end)
        if l > 0 { left = l } else { stop(); ring() }
    }
    /// 不看通知许可，也不抢他正在打字的窗口：右上角浮一块，点了才走
    private func ring() {
        guard !Env.snapshot else { return }
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating; p.isFloatingPanel = true; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.backgroundColor = .clear; p.isOpaque = false; p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let h = NSHostingView(rootView: TimeUp(minutes: minutes, sleeps: sleeps, again: { Clock.shared.start($0) }, close: { Clock.shared.dismiss() }))
        p.contentView = h; p.setContentSize(h.fittingSize)
        if let f = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame { p.setFrameOrigin(NSPoint(x: f.maxX - h.fittingSize.width - 16, y: f.maxY - h.fittingSize.height - 16)) }
        panel?.close(); panel = p; p.orderFrontRegardless()
        if sleeps { return }
        NSSound(named: "Glass")?.play()
    }
    func dismiss() { panel?.close(); panel = nil }
}
struct TimeUp: View {
    let minutes: Int
    var sleeps = false
    let again: (Int) -> Void, close: () -> Void
    @State private var left = 30
    private let beat = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "timer").font(.system(size: 24, weight: .medium)).foregroundStyle(UP.accent).frame(width: 46, height: 46).background(Circle().fill(UP.accentSoft))
            VStack(alignment: .leading, spacing: 8) {
                Text(sleeps ? L10n.t("\(left) 秒后让 Mac 睡眠", "Sleeping in \(left) s") : L10n.t("\(minutes) 分钟到了", "Time’s up: \(minutes) min")).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                HStack(spacing: 8) {
                    Button(sleeps ? L10n.t("先不睡", "Not Now") : L10n.t("好", "OK"), action: close).buttonStyle(PillStyle(prominent: true))
                    Button(L10n.t("再来 5 分钟", "5 More Minutes")) { again(5) }.buttonStyle(PillStyle())
                }
            }
        }
        .padding(18).fixedSize().background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)))
        .onReceive(beat) { _ in
            guard sleeps, left > 0 else { return }
            left -= 1
            if left == 0 { close(); Task.detached { Shell.run("/usr/bin/pmset", ["sleepnow"], timeout: 10) } }
        }
    }
}
struct TimerPane: View {
    @ObservedObject private var clock = Clock.shared
    @State private var own = ""
    var body: some View {
        if let l = clock.left {
            HStack(spacing: 14) {
                Text(Countdown.text(l)).font(.system(size: 30, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                Spacer(minLength: 0)
                Button(L10n.t("停止", "Stop")) { withAnimation(.snappy(duration: 0.2)) { clock.stop() } }.buttonStyle(PillStyle())
            }
            nap
        } else {
            HStack(spacing: 6) {
                ForEach([5, 10, 25, 60], id: \.self) { m in
                    Button { withAnimation(.snappy(duration: 0.2)) { clock.start(m) } } label: {
                        Text(L10n.t("\(m) 分钟", "\(m) min")).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity).frame(height: 28)
                            .background(Capsule().fill(Color.primary.opacity(0.06))).contentShape(Capsule())
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                TextField("\(clock.last)", text: $own).textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit().frame(width: 52, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06))).onSubmit(go).accessibilityLabel(L10n.t("几分钟", "Minutes"))
                Text(L10n.t("分钟", "min")).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button(L10n.t("开始", "Start"), action: go).buttonStyle(UPLink()).disabled(value == nil)
            }
            nap
        }
    }
    var nap: some View { Toggle(L10n.t("到点让 Mac 睡眠", "Put the Mac to sleep when time’s up"), isOn: $clock.sleeps).toggleStyle(.checkbox) }
    var value: Int? { let n = own.isEmpty ? clock.last : Int(own) ?? 0; return (1...1440).contains(n) ? n : nil }
    func go() { if let v = value { withAnimation(.snappy(duration: 0.2)) { clock.start(v) }; own = "" } }
}

// MARK: - 密码

struct PasswordPane: View {
    @ObservedObject private var one = One.shared
    @MainActor final class One: ObservableObject {
        static let shared = One()
        @Published var text = ""
        @Published var length = UserDefaults.standard.object(forKey: "toolPasswordLength") as? Double ?? 16 { didSet { if Int(length) != Int(oldValue) { UserDefaults.standard.set(Double(Int(length)), forKey: "toolPasswordLength"); make() } } }
        @Published var marks = UserDefaults.standard.object(forKey: "toolPasswordMarks") as? Bool ?? true { didSet { UserDefaults.standard.set(marks, forKey: "toolPasswordMarks"); make() } }
        func make() { text = Passwords.make(length: Int(length), marks: marks) }
    }
    /// 每次打开都是新的一个
    @MainActor static func fresh() { One.shared.make() }
    var body: some View {
        HStack(spacing: 10) {
            Text(one.text).font(.system(size: 17, weight: .medium, design: .monospaced)).textSelection(.enabled).lineLimit(2).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            Button { one.make() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(UPLink()).help(L10n.t("换一个", "Make Another")).accessibilityLabel(L10n.t("换一个", "Make Another"))
            CopyButton(text: one.text, secret: true)
        }
        HStack(spacing: 10) {
            Text(L10n.t("\(Int(one.length)) 位", "\(Int(one.length)) characters")).monospacedDigit().fixedSize()
            Slider(value: $one.length, in: 8...40).controlSize(.small).tint(UP.accent).frame(maxWidth: 260).accessibilityLabel(L10n.t("几位", "Length"))
            Toggle(L10n.t("带符号", "Symbols"), isOn: $one.marks).toggleStyle(.checkbox).fixedSize()
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 图片

@MainActor final class PictureBox: ObservableObject {
    static let shared = PictureBox()
    @Published var files: [URL] = []
    @Published var format = Pictures.Format.auto
    @Published var side = 0
    @Published var busy = false
    @Published var made: [Pictures.Made] = []
    @Published var notes: [String] = []
    @Published var words: String?
    /// 从剪贴板来的图没有原来的文件夹，做好的放下载里
    private static let temp = FileManager.default.temporaryDirectory.appendingPathComponent("freshen-pictures")
    static var downloads: URL? { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first }

    func take(_ l: [URL]) {
        let p = l.filter(Pictures.isPicture)
        clear()
        if p.isEmpty { if !l.isEmpty { notes = [L10n.t("这里只收图片。", "Only images work here.")] } } else { files = p }
    }
    func take(_ d: Data) {
        guard let rep = NSBitmapImageRep(data: d), let png = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(at: Self.temp, withIntermediateDirectories: true)
        let u = Self.temp.appendingPathComponent(L10n.t("剪贴板图片", "Pasted Image") + ".png")
        if (try? png.write(to: u)) != nil { take([u]) }
    }
    func clear() { files = []; made = []; notes = []; words = nil }
    func choose() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.allowedContentTypes = [.image]; p.canChooseDirectories = false
        if p.runModal() == .OK { take(p.urls) }
    }
    func shrink() {
        guard !busy else { return }
        ToolBox.shared.ui(.tool_shrink); busy = true; made = []; notes = []; words = nil
        let l = files, f = format, s = side, spare = Self.downloads, temp = Self.temp.path
        Task {
            var good: [Pictures.Made] = [], bad: [(String, Pictures.Trouble)] = []
            for u in l {
                let r = await Task.detached(priority: .userInitiated) { () -> Result<Pictures.Made, Error> in
                    Result {
                        guard u.path.hasPrefix(temp), let spare else { return try Pictures.shrink(u, format: f, side: s, spare: spare) }
                        // 临时文件夹里的做好了挪到下载
                        let m = try Pictures.shrink(u, format: f, side: s, spare: nil), to = Pictures.place(m.out, in: spare)
                        try FileManager.default.moveItem(at: m.out, to: to)
                        return .init(from: m.from, out: to, before: m.before, after: m.after)
                    }
                }.value
                switch r { case .success(let m): good.append(m); case .failure(let e): bad.append((u.lastPathComponent, e as? Pictures.Trouble ?? .noWrite)) }
            }
            withAnimation(.snappy(duration: 0.25)) { made = good; notes = bad.map { say($0.0, $0.1) }; busy = false }
        }
    }
    func say(_ n: String, _ t: Pictures.Trouble) -> String {
        switch t {
        case .noGain: return L10n.t("\(n) 已经够小了。", "\(n) is already small.")
        case .moving: return L10n.t("\(n) 是动图，这里不处理。", "\(n) is animated, so it was skipped.")
        case .unreadable: return L10n.t("\(n) 打不开。", "\(n) can’t be opened.")
        case .noWrite: return L10n.t("\(n) 没存上，看看磁盘还有没有空间。", "\(n) couldn’t be saved. Check your free space.")
        }
    }
    func read() {
        guard !busy else { return }
        ToolBox.shared.ui(.tool_read_text); busy = true; made = []; notes = []; words = nil
        let l = files, langs = Array(NSOrderedSet(array: ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"].contains(L10n.lang.rawValue) ? [Self.vision(L10n.lang), "en-US", "zh-Hans"] : ["en-US"])) as? [String] ?? ["en-US"]
        Task {
            let t = await Task.detached(priority: .userInitiated) { l.compactMap { try? Pictures.text($0, languages: langs) }.filter { !$0.isEmpty }.joined(separator: "\n\n") }.value
            withAnimation(.snappy(duration: 0.25)) { words = t; if t.isEmpty { notes = [L10n.t("图里没认出字。", "No text was found.")] }; busy = false }
        }
    }
    /// 读出来是网址就给个打开；不自己打开，码里写什么都有可能
    var link: URL? { words.flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }.flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil ? $0 : nil } }
    func scan() {
        guard !busy else { return }
        ToolBox.shared.ui(.tool_qr_read); busy = true; made = []; notes = []; words = nil
        let l = files
        Task {
            let t = await Task.detached(priority: .userInitiated) { l.flatMap(FileJob.codes) }.value.joined(separator: "\n")
            withAnimation(.snappy(duration: 0.25)) { words = t; if t.isEmpty { notes = [L10n.t("图里没找到二维码。", "No QR code was found.")] }; busy = false }
        }
    }
    static func vision(_ l: L10n.Lang) -> String { switch l { case .zhHans: return "zh-Hans"; case .zhHant: return "zh-Hant"; case .en: return "en-US"; case .ja: return "ja-JP"; case .ko: return "ko-KR"; case .de: return "de-DE"; case .fr: return "fr-FR"; case .es: return "es-ES" } }
}
struct PictureTray: View {
    @ObservedObject private var p = PictureBox.shared
    @ObservedObject private var f = FileTrayBox.shared
    @State private var over = false
    var body: some View {
        Group { if f.files.isEmpty { pictures } else { FilePart() } }
        .padding(.horizontal, 22).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading).plate(22)
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(UP.accent, lineWidth: over ? 2 : 0) }
        .dropDestination(for: URL.self) { l, _ in withAnimation(.snappy(duration: 0.25)) { f.take(l) }; return !l.isEmpty } isTargeted: { over = $0 }
    }
    var pictures: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                if p.files.isEmpty {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 20, weight: .medium)).foregroundStyle(UP.accent).frame(width: 46, height: 46).background(Circle().fill(UP.accentSoft))
                } else { thumbs }
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.files.isEmpty ? L10n.t("把文件拖到这里", "Drop Files Here") : p.files.count == 1 ? p.files[0].lastPathComponent : L10n.t("\(p.files.count) 张图片", "\(p.files.count) images")).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(p.files.isEmpty ? L10n.t("图片、视频、PDF 压小或转换，别的文件打包给 Windows。都在本机做，原文件不动", "Shrink or convert images, videos and PDFs, or zip anything for Windows. All on this Mac, originals untouched") : L10n.t("位置信息不会带进新图", "Location info is left out of the new image")).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if p.files.isEmpty {
                    if !Env.snapshot {
                        PasteButton(supportedContentTypes: [.fileURL, .image]) { l in PictureTray.load(l) }.labelStyle(.titleAndIcon).tint(UP.accent)
                    }
                    Button(L10n.t("选文件", "Choose")) { f.choose() }.buttonStyle(PillStyle()).fixedSize()
                } else {
                    Button(L10n.t("清空", "Clear")) { withAnimation(.snappy(duration: 0.2)) { p.clear() } }.buttonStyle(UPLink()).fixedSize()
                }
            }
            if !p.files.isEmpty { controls }
            if !p.made.isEmpty { results }
            ForEach(p.notes, id: \.self) { Text($0).font(UP.body).foregroundStyle(.secondary).lineLimit(2) }
            if let w = p.words, !w.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ScrollView { Text(w).font(UP.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 200).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) { CopyButton(text: w); if let u = p.link { Button(L10n.t("打开网址", "Open Link")) { NSWorkspace.shared.open(u) }.buttonStyle(UPLink()).help(u.absoluteString) } }.font(UP.body)
                }
            }
        }
    }
    var thumbs: some View {
        HStack(spacing: -22) {
            ForEach(p.files.prefix(3), id: \.self) { u in
                Thumb(url: u).frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
            }
        }
    }
    var controls: some View {
        HStack(spacing: 10) {
            Button { p.shrink() } label: { Text(p.format == .auto ? L10n.t("压小", "Shrink") : L10n.t("转换", "Convert")) }.buttonStyle(PillStyle(prominent: true))
            Button(L10n.t("取出文字", "Copy Text Out")) { p.read() }.buttonStyle(PillStyle())
            Button(L10n.t("读二维码", "Read QR Code")) { p.scan() }.buttonStyle(PillStyle())
            Button(L10n.t("存成 PDF", "Save as PDF")) { let l = p.files; f.take([]); f.files = l; f.run(.join) }.buttonStyle(PillStyle())
            if p.busy { Spinner(line: 2.2).frame(width: 18, height: 18) }
            Spacer(minLength: 8)
            Menu {
                Button(L10n.t("自动", "Automatic")) { p.format = .auto }
                ForEach([Pictures.Format.jpeg, .png, .heic], id: \.self) { f in Button(f.rawValue.uppercased()) { p.format = f } }
            } label: { Down(p.format == .auto ? L10n.t("格式自动", "Auto Format") : p.format.rawValue.uppercased()) }.menuStyle(.button).buttonStyle(PillStyle()).fixedSize()
            Menu {
                Button(L10n.t("尺寸不变", "Same Size")) { p.side = 0 }
                ForEach([2560, 1920, 1280, 800], id: \.self) { s in Button(L10n.t("最长 \(s)", "Max \(s) px")) { p.side = s } }
            } label: { Down(p.side == 0 ? L10n.t("尺寸不变", "Same Size") : L10n.t("最长 \(p.side)", "Max \(p.side) px")) }.menuStyle(.button).buttonStyle(PillStyle()).fixedSize()
        }
        .disabled(p.busy)
    }
    var results: some View {
        let a = p.made.reduce(0) { $0 + $1.before }, b = p.made.reduce(0) { $0 + $1.after }
        return HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(UP.accent)
            Text("\(Fmt.bytes(Int64(a))) → \(Fmt.bytes(Int64(b)))").font(.system(size: 15, weight: .semibold)).monospacedDigit()
            if a > b { Text(L10n.t("小了 \((a - b) * 100 / max(a, 1))%", "\((a - b) * 100 / max(a, 1))% smaller")).font(UP.body).foregroundStyle(.secondary).monospacedDigit() }
            Spacer(minLength: 8)
            Button(L10n.t("在访达里显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting(p.made.map(\.out)) }.buttonStyle(UPLink()).font(UP.body)
        }
    }
    nonisolated static func load(_ l: [NSItemProvider]) {
        for i in l {
            if i.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in FileTrayBox.shared.take(PictureBox.shared.files + FileTrayBox.shared.files + [u]) } } }
            } else { i.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { d, _ in if let d { Task { @MainActor in PictureBox.shared.take(d) } } } }
        }
    }
}
private struct Thumb: View {
    let url: URL
    @State private var img: NSImage?
    var body: some View {
        ZStack { Color.primary.opacity(0.08); if let img { Image(nsImage: img).resizable().scaledToFill() } }
            .task(id: url) {
                let u = url
                let c = await Task.detached { () -> CGImage? in
                    CGImageSourceCreateWithURL(u as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 120] as CFDictionary) }
                }.value
                img = c.map { NSImage(cgImage: $0, size: .zero) }
            }
    }
}

// MARK: - 装得最多的小工具

/// 要一直开着、要辅助功能权限的，常新不自己做：列出装得最多的那款，点一下装好
struct PopularShelf: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var lib = PickLibrary.shared
    @ObservedObject private var jobs = AppJobs.shared
    /// 刚在这里装上的先留着，按钮变成「打开」
    @State private var got = Set<String>()
    var body: some View {
        let missing = Set(Popular.missing(installed: Env.snapshot ? [] : model.bundleIDs).map(\.id))
        let l = Popular.needs.filter { missing.contains($0.id) || got.contains($0.id) }.compactMap { n in lib.libByID[n.id].map { (n, $0) } }.prefix(6)
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L10n.t("大家装得最多的", "Most Installed Mac Utilities")).font(.system(size: 17, weight: .semibold))
                    Spacer(minLength: 8)
                    Text(L10n.t("按 Homebrew 一年的安装次数", "By yearly Homebrew installs")).font(UP.small).foregroundStyle(.secondary)
                }
                .padding(.bottom, 6)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 28), GridItem(.flexible(), spacing: 28)], spacing: 4) { ForEach(Array(l), id: \.0.id) { row($0.0, $0.1) } }
            }
            .padding(.horizontal, 22).padding(.vertical, 20).frame(maxWidth: .infinity, alignment: .topLeading).plate(22)
        }
    }
    static func use(_ id: String) -> String {
        switch id {
        case "stats": return L10n.t("菜单栏看 CPU 和内存", "CPU and memory in the menu bar")
        case "rectangle": return L10n.t("窗口一键分屏", "Snap windows side by side")
        case "maccy": return L10n.t("找回复制过的东西", "Clipboard history")
        case "betterdisplay": return L10n.t("调外接显示器的亮度", "Brightness for external displays")
        case "localsend": return L10n.t("和手机、Windows 互传文件", "Send files to phones and PCs")
        case "alt-tab": return L10n.t("切换窗口带预览", "Switch windows with previews")
        case "linearmouse": return L10n.t("鼠标和触控板分开设方向", "Separate mouse and trackpad scrolling")
        case "keka": return L10n.t("解压各种压缩包", "Open any archive")
        default: return L10n.t("收起多余的菜单栏图标", "Tidy the menu bar")
        }
    }
    func row(_ n: Popular.Need, _ a: LibraryApp) -> some View {
        let s = lib.shelf(a), c = Popular.count(a.installs)
        return HStack(spacing: 12) {
            ShelfIcon(app: s, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.use(n.id)).font(.system(size: 14, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let m = jobMessage(jobs.of(s)) { Text(m.0).font(UP.small).foregroundStyle(m.1 ? UP.attention : .secondary).lineLimit(2) }
                else { Text(L10n.t("\(s.name)，\(c.zh)次", "\(s.name), \(c.en) installs")).font(UP.small).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
            }
            Spacer(minLength: 6)
            GetButton(app: s).simultaneousGesture(TapGesture().onEnded { if jobs.installed(s) == nil { got.insert(n.id); model.ui(.tool_popular) } })
        }
        .padding(.vertical, 6)
    }
}

/// 出图用的样子
@MainActor enum MoreSample {
    static func set(_ s: String) {
        Clock.shared.left = s == "timer" ? 1478 : nil
        let w = TranslateWords.shared
        w.text = s == "translate" ? "Could we move Thursday’s meeting to three? I’ll bring the updated floor plan." : ""
        w.out = s == "translate" ? "周四的会能改到三点吗？我会带上更新后的户型图。" : ""
        PasswordPane.One.shared.text = "mK7#tVq2Rw&9eHxP"
        let p = PictureBox.shared; p.clear()
        if s == "picture" || s == "words" {
            let u = ["全家福", "阳台", "客厅"].map { URL(fileURLWithPath: (ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_PICS"] ?? "/tmp") + "/\($0).jpg") }
            p.files = s == "words" ? [u[0]] : u
            if s == "picture" { p.made = [.init(from: u[0], out: u[0], before: 14_600_000, after: 2_900_000)] } else { p.words = "物业通知\n1 月 3 日上午 9 点到 11 点停水，请提前备好用水。" }
        }
    }
}
