import SwiftUI
import AppKit
import UpkeepCore

// 「运行」（第三十一轮，12-26 作者「有没有一个选项也是可以优化电脑的……运行速度之类的」）。
// 别家给的是一组维护任务，常新给的是名字：现在哪个 App 占着处理器、哪些开着占内存，点几个，底下一次请它们退出。
// 只在打开这一页时看几秒，离开就停；不打分、不说快了多少。
// 第三十六轮加「一键加速」（BoostDial.swift）：真退出几个、真腾出多少，圆盘就走多少。

struct SpeedReport: Equatable {
    var loads: [AppLoad.Load] = []
    var jobs: [AppLoad.SystemJob] = []
    var machine = AppLoad.Machine()
}
/// 顺手能减的负担，见 UpkeepCore/Chores.swift
struct ChoreList: Equatable {
    struct Intel: Identifiable, Equatable { let path: String, name: String, site: URL?; var id: String { path } }
    var disks: [Chores.Disk] = [], awake: [Chores.Awake] = [], intel: [Intel] = []
}
struct SpeedItem: Identifiable, Equatable {
    let path: String, name: String
    let cores: Double, bytes: Int64
    /// 在程序坞里的；不是的就是只在后台、菜单栏的
    let front: Bool
    /// 能请它退出（系统认得它是一个开着的 App）
    let quits: Bool
    let caution: StartupCaution?
    let intel: Bool
    var id: String { path }
    var hot: Bool { cores >= 0.5 }
}

extension SpeedReport {
    @MainActor static func items(_ m: Model, _ loads: [AppLoad.Load]) -> [SpeedItem] {
        var kinds: [String: (front: Bool, intel: Bool)] = [:]
        for a in NSWorkspace.shared.runningApplications {
            guard let p = a.bundleURL?.path, a.activationPolicy != .prohibited, !a.isTerminated else { continue }
            kinds[p] = (a.activationPolicy == .regular, a.executableArchitecture == NSBundleExecutableArchitectureX86_64)
        }
        let known = Dictionary(m.results.map { ($0.app.path, $0.app) }, uniquingKeysWith: { a, _ in a })
        let owners = Dictionary(m.startup.owners.compactMap { w in w.path.map { ($0, w) } }, uniquingKeysWith: { a, _ in a })
        let arm = ElectronSource.isArm
        return loads.compactMap { l in
            guard !l.app.hasPrefix("/System/"), l.app != Bundle.main.bundlePath, !l.app.hasSuffix("/Freshen.app") else { return nil }
            let k = kinds[l.app]
            // 认不出是哪个 App 的（开发工具带的 Python 之类），真占着处理器才提
            guard k != nil || known[l.app] != nil || l.cores >= 0.5 else { return nil }
            let id = known[l.app]?.bundleID ?? ""
            return SpeedItem(path: l.app, name: known[l.app].map { m.displayName($0) } ?? PermissionsPage.fileName(l.app), cores: l.cores, bytes: l.bytes, front: k?.front ?? false,
                             quits: k != nil, caution: owners[l.app]?.caution ?? StartupStore.caution(bundleID: id, path: l.app), intel: arm && (k?.intel ?? false))
        }
    }
}

extension Model {
    /// 只看一眼谁占内存最多，写在侧栏上。一分钟里不重复看
    func glanceSpeed() async {
        if let t = speedGlanced, Date().timeIntervalSince(t) < 60 { return }
        speedGlanced = Date()
        let (l, m) = await Task.detached(priority: .utility) { (AppLoad.glance(), AppLoad.machine()) }.value
        memoryTight = m.pressure != .normal
        let items = SpeedReport.items(self, l)
        speedTop = items.max { $0.bytes < $1.bytes }?.name
        await findIdle(items)
    }

    func lookSpeed() async {
        guard !speedLooking else { return }
        speedLooking = true
        defer { speedLooking = false }
        // 先把各占多少内存摆出来，处理器要看几秒才知道
        if speed == nil {
            let g = await Task.detached(priority: .userInitiated) { (AppLoad.glance(), AppLoad.machine()) }.value
            withAnimation(.snappy(duration: 0.3)) { speed = SpeedReport(loads: g.0, machine: g.1); memoryTight = g.1.pressure != .normal }
        }
        let r = await AppLoad.sample(seconds: 3)
        let new = SpeedReport(loads: r.loads, jobs: r.jobs, machine: r.machine)
        withAnimation(.snappy(duration: 0.3)) { speed = new }
        memoryTight = new.machine.pressure != .normal
        speedTop = speedItems.max { $0.bytes < $1.bytes }?.name
        await findIdle(speedItems)
        await findChores()
    }

    /// 正忙着的可能在干活，不替他勾；占得太少的退了也没用
    func findIdle(_ items: [SpeedItem]) async {
        guard !Env.snapshot, !speedQuitting else { return }
        let open = IdleApps.open()
        let l = await Task.detached(priority: .utility) { IdleApps.look(open) }.value
        let new = Set(items.filter { $0.quits && !$0.hot && $0.bytes >= 80_000_000 && l.idle.contains($0.path) }.map(\.path))
        let busy = Set(items.filter { $0.quits && $0.hot && l.hidden.contains($0.path) && !aside.contains($0.path) }.map(\.path))
        if new != speedIdle || busy != speedBusy { withAnimation(.snappy(duration: 0.3)) { speedIdle = new; speedBusy = busy } }
    }

    func appName(_ path: String) -> String { results.first { $0.app.path == path }.map { displayName($0.app) } ?? PermissionsPage.fileName(path) }

    func findChores() async {
        let apps = results.map(\.app)
        let r = await Task.detached(priority: .utility) { (Chores.disks(), Chores.awake(), Chores.intel(apps)) }.value
        let c = r.2.isEmpty ? nil : await catalog()
        let intel = r.2.map { a in ChoreList.Intel(path: a.path, name: displayName(a), site: c?.cask(for: a)?.homepage) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let new = ChoreList(disks: r.0, awake: r.1, intel: intel)
        if new != chores { withAnimation(.snappy(duration: 0.3)) { chores = new } }
    }
    func eject(_ d: Chores.Disk) async {
        ui(.speed_eject)
        if await Task.detached(operation: { Chores.eject(d) }).value { withAnimation(.snappy(duration: 0.3)) { chores.disks.removeAll { $0 == d } } }
        else { notice = L10n.t("「\(d.name)」里还有东西开着，关掉再推出。", "Something on “\(d.name)” is still open. Close it, then eject.") }
    }
    func quitAwake(_ a: Chores.Awake) async {
        ui(.speed_awake_quit)
        let l = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == a.app }
        l.forEach { $0.terminate() }
        for _ in 0..<40 where l.contains(where: { !$0.isTerminated }) { try? await Task.sleep(nanoseconds: 250_000_000) }
        if l.isEmpty || l.contains(where: { !$0.isTerminated }) { notice = L10n.t("\(appName(a.app)) 没有退出，可能有没保存的内容。", "\(appName(a.app)) did not quit, maybe because of unsaved work.") }
        else { withAnimation(.snappy(duration: 0.3)) { chores.awake.removeAll { $0 == a } } }
    }
    /// 每一刻钟看一眼。只请它退出，不强退
    func quitUnused() async {
        guard AutoQuit.on, !Env.snapshot, !speedQuitting, !freshBusy, !installingAll else { return }
        let go = await AutoQuit.look(IdleApps.open(), touched: touched, since: watchSince)
        guard !go.isEmpty, AutoQuit.on else { return }
        let l = NSWorkspace.shared.runningApplications.filter { go.contains($0.processIdentifier) && !$0.isActive }
        l.forEach { $0.terminate() }
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        let names = l.filter(\.isTerminated).map { $0.bundleURL.map { appName($0.path) } ?? $0.localizedName ?? "" }
        if !names.isEmpty { AutoQuit.last = .init(names: names, at: Date()); objectWillChange.send() }
    }

    /// 系统自带的、常新自己不列：关不了，也不该关
    var speedItems: [SpeedItem] { speed.map { SpeedReport.items(self, $0.loads) } ?? [] }
}

extension MacDetail {
    /// 占内存多的在前；正占着处理器的哪怕内存少也排进第一屏
    @ViewBuilder var speed: some View {
        let l = model.speedItems.filter { $0.hot || $0.bytes >= 30_000_000 }.sorted { $0.bytes > $1.bytes }
        let hot = l.filter(\.hot).sorted { $0.cores > $1.cores }
        stage(speedTitle(l, hot), speedState(l, hot)) {
            if model.speed != nil { link(model.speedLooking ? L10n.t("正在看…", "Looking…") : L10n.t("再看一次", "Look Again")) { Task { await model.lookSpeed() } }.disabled(model.speedLooking) }
        } act: { EmptyView() } content: { to in
            if model.speed != nil { boostHero; facts }
            if model.speed == nil { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 90) }
            else if l.isEmpty { calm("gauge.with.dots.needle.33percent", L10n.t("现在没有别的 App 开着。", "No other apps are open right now.")) }
            else { SpeedBars(items: l, tall: compact ? 120 : 160, picks: speedChoice, more: expanded.contains("rest"), expand: { toggle("rest", to) }).disabled(model.speedQuitting) }
            quietFacts
        }
        .onAppear(perform: seedSpeed).onChange(of: model.speedIdle) { _, _ in seedSpeed() }
        .task { if !Env.snapshot { if !model.speedQuitting { model.boost = nil }; await model.lookSpeed() } }
    }

    func speedTitle(_ l: [SpeedItem], _ hot: [SpeedItem]) -> String {
        guard model.speed != nil else { return L10n.t("正在看", "Checking") }
        if let h = hot.first { return L10n.t("\(h.name)正忙着", "\(h.name) is busy") }
        return model.memoryTight ? L10n.t("内存有点紧", "Memory is running low") : L10n.t("内存够用", "Memory is fine")
    }

    func speedState(_ l: [SpeedItem], _ hot: [SpeedItem]) -> String {
        guard let s = model.speed else { return L10n.t("看几秒，找出现在是谁占着这台 Mac…", "Watching for a few seconds to see what’s using this Mac…") }
        let mem = Fmt.bytes(s.loads.reduce(0) { $0 + $1.bytes }), all = ByteCountFormatter.string(fromByteCount: s.machine.memory, countStyle: .memory)
        if let h = hot.first { return hot.count == 1 ? L10n.t("占着 \(cores(h)) 个处理器核心，一直占着会发热、掉电快", "It’s using \(cores(h)) processor cores, which can warm up the Mac and drain the battery")
            : L10n.t("\(hot.count) 个 App 正占着处理器，一直占着会发热、掉电快", "Apps keeping the processor busy: \(hot.count). That can warm up the Mac and drain the battery") }
        if s.machine.pressure != .normal { return L10n.t("App 用着 \(mem)，一共 \(all)。退出几个不用的就会松下来", "Apps are using \(mem) of \(all). Quitting a few you don’t need helps") }
        return model.speedIdle.isEmpty ? L10n.t("柱子越高，占的内存越多。觉得慢，先退出最高的那几个", "Taller bars use more memory. If it feels slow, quit the tallest ones first")
            : L10n.t("开着没在用的已经替你勾好了", "Open apps you aren’t using are already selected")
    }
    func cores(_ i: SpeedItem) -> String { String(format: "%.1f", i.cores) }

    /// 不是哪个 App 占得多的事，但真压着这台 Mac 的：一行一件，能办的后面就跟着办法
    @ViewBuilder var facts: some View {
        if let s = model.speed {
            let m = s.machine, c = model.chores
            block(18) { VStack(alignment: .leading, spacing: 0) {
                if !model.aside.isEmpty, model.boost == nil { fact("tortoise", L10n.t("\(model.aside.count) 个 App 正在后台慢慢跑，切过去就恢复全速。", "Apps running slowly in the background: \(model.aside.count). They return to full speed when you switch to them.")) { link(L10n.t("恢复全速", "Restore Full Speed")) { model.restoreAside() } } }
                if m.diskTight, let f = m.free {
                    fact("internaldrive", L10n.t("启动磁盘只剩 \(Fmt.bytes(f))，太满会让整台 Mac 变慢。", "Only \(Fmt.bytes(f)) left on the startup disk. A full disk slows the whole Mac down.")) {
                        link(L10n.t("腾出一些", "Free Up Space")) { model.ui(.tab_space); withAnimation(.snappy(duration: 0.25)) { model.macPart = .space } }
                    }
                }
                ForEach(c.awake, id: \.app) { a in
                    fact("moon.zzz", L10n.t("\(model.appName(a.app)) 已经 \(a.hours()) 小时没让 Mac 睡。没在用它干活的话，退出就能睡了。", "\(model.appName(a.app)) has kept this Mac awake for \(a.hours()) hours. If it isn’t working on something, quit it to let the Mac sleep.")) {
                        link(L10n.t("退出它", "Quit It")) { Task { await model.quitAwake(a) } }
                    }
                }
                if !c.intel.isEmpty { fact("cpu", L10n.t("你在用的 App 里有 \(c.intel.count) 个还是 Intel 版，跑起来更慢更费电，macOS 28 起大多打不开。官网多半有 Apple 芯片版。", "Intel apps you still use: \(c.intel.count). They run slower, use more power, and most won’t open in macOS 28. Their websites often have an Apple silicon version.")) {
                    Menu(L10n.t("去换", "Replace")) { ForEach(c.intel) { a in Button(a.name) { model.ui(.speed_intel_site); if let u = a.site { NSWorkspace.shared.open(u) } else { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: a.path)]) } } } }
                        .menuStyle(.borderlessButton).foregroundStyle(UP.accent).tint(UP.accent).fixedSize()
                } }
                ForEach(c.disks, id: \.dev) { d in
                    fact("eject", L10n.t("安装盘「\(d.name)」还挂着，装完就可以推出了。", "The installer disk “\(d.name)” is still mounted. You can eject it once the app is installed.")) { link(L10n.t("推出", "Eject")) { Task { await model.eject(d) } } }
                }
                autoQuitRow
            } }
        }
    }
    /// 只是告诉一声、不用动手的，放在最底下
    @ViewBuilder var quietFacts: some View {
        if let s = model.speed, !s.jobs.isEmpty || s.machine.days >= 14 {
            let m = s.machine
            VStack(alignment: .leading, spacing: 0) {
                if m.days >= 14 { fact("power", L10n.t("已经 \(m.days) 天没重启。觉得慢的话，重启一次最省事。", "\(m.days) days since the last restart. If things feel slow, restarting is the easiest fix.")) { EmptyView() } }
                ForEach(s.jobs, id: \.self) { j in fact("gearshape.2", Self.job(j)) { EmptyView() } }
            }
            .padding(.horizontal, 18).foregroundStyle(.secondary)
        }
    }
    /// 一直开着：以后不用再来按
    var autoQuitRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("开着没在用的 App 自动退出", "Quit unused apps automatically")).font(UP.body)
                Text(model.autoQuit ? AutoQuit.last.map { L10n.t("上次退出了 \($0.names.joined(separator: "、"))，\(Fmt.dateTime($0.at))", "Last quit: \($0.names.joined(separator: ", ")), \(Fmt.dateTime($0.at))") } ?? L10n.t("三小时没碰、窗口也都关了的才退", "Only apps with no windows, untouched for three hours") : L10n.t("三小时没碰、窗口也都关了的才退。聊天、播放和正忙着的不动", "Only apps with no windows, untouched for three hours. Chat, media and busy apps stay open"))
                    .font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: Binding(get: { model.autoQuit }, set: { on in model.ui(on ? .speed_autoquit_on : .speed_autoquit_off); AutoQuit.on = on; withAnimation(.snappy(duration: 0.2)) { model.autoQuit = on } }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(UP.accentBright).accessibilityLabel(L10n.t("开着没在用的 App 自动退出", "Quit unused apps automatically"))
        }
        .padding(.vertical, 6)
    }
    /// 左边一句话，办法都靠右对齐
    func fact<A: View>(_ icon: String, _ t: String, @ViewBuilder _ act: () -> A) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 22)
            Text(t).font(UP.body).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 16)
            act().fixedSize()
        }
        .padding(.vertical, 7)
    }

    static func job(_ j: AppLoad.SystemJob) -> String {
        switch j {
        case .spotlight: return L10n.t("系统正在给文件建搜索索引，做完就好，不用管它。", "macOS is indexing files for search. It stops when it’s done.")
        case .backup: return L10n.t("时间机器正在备份，做完就好。", "Time Machine is backing up. It stops when it’s done.")
        case .photos: return L10n.t("系统正在整理照片，插着电源放一阵就好。", "macOS is going through your photos. Leave the Mac plugged in for a while.")
        case .icloud: return L10n.t("iCloud 正在同步文件，传完就好。", "iCloud is syncing files. It stops when it’s done.")
        case .heat: return L10n.t("机器有点热，系统在主动放慢来降温。挪到通风的地方会好得快些。", "This Mac is warm, so macOS is slowing it down to cool off. Better airflow helps.")
        case .malware: return L10n.t("系统正在做例行的安全检查，做完就好。", "macOS is running its regular security check. It stops when it’s done.")
        case .update: return L10n.t("系统正在下载或准备更新，做完就好。", "macOS is downloading or preparing an update. It stops when it’s done.")
        }
    }
}

/// 一个 App 一根柱子，高低就是占的内存；图标在柱底。窗口多宽就摆多少根，其余的收在后面
struct SpeedBars: View {
    let items: [SpeedItem]
    let tall: CGFloat
    @Binding var picks: Set<String>
    let more: Bool
    let expand: () -> Void
    @State private var width: CGFloat = 980

    var body: some View {
        let fit = max(4, Int((width + 12) / 116)), n = items.count > fit ? fit : items.count
        // 正占着处理器的不能被挤到后面去
        let hot = items.filter(\.hot).prefix(n), ids = Set(hot.map(\.id) + items.filter { !$0.hot }.prefix(n - hot.count).map(\.id))
        let front = items.filter { ids.contains($0.id) }, rest = items.filter { !ids.contains($0.id) }, top = Double(max(1, items.first?.bytes ?? 1))
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(front) { i in SpeedBar(i: i, height: max(82, tall * CGFloat(Double(i.bytes) / top)), on: picks.contains(i.path)) { tap(i) } }
                if front.count < fit { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !rest.isEmpty {
                Button(more ? L10n.t("收起", "Show Less") : L10n.t("还有 \(rest.count) 个占得少的", "\(rest.count) more using less"), action: expand).buttonStyle(UPLink()).font(UP.small)
                if more {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 98, maximum: 130), spacing: 6, alignment: .top)], alignment: .leading, spacing: 8) {
                        ForEach(rest) { i in IconPick(path: i.path, name: i.name, note: SpeedBars.note(i), picked: i.quits ? picks.contains(i.path) : nil, hint: SpeedBars.hint(i)) { tap(i) } }
                    }
                    .padding(.horizontal, -18).id("rest")
                }
            }
        }
        .background { GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } } }
    }

    func tap(_ i: SpeedItem) {
        if i.quits { withAnimation(.snappy(duration: 0.18)) { picks.formSymmetricDifference([i.path]) } }
        else if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") { NSWorkspace.shared.openApplication(at: u, configuration: .init()) }
    }
    static func hint(_ i: SpeedItem) -> String { i.quits ? L10n.t("退出", "Quit") : L10n.t("在活动监视器里看", "Open Activity Monitor") }
    static func note(_ i: SpeedItem) -> String {
        let m = StartupPage.memory(i.bytes)
        return i.intel ? L10n.t("\(m) · Intel 版", "\(m) · Intel") : m
    }
}

struct SpeedBar: View {
    let i: SpeedItem
    let height: CGFloat
    let on: Bool
    let tap: () -> Void
    @State private var hover = false
    /// 勾上的变绿，其余都是一样的浅灰，颜色让给图标
    var pillar: some View {
        Slab(radius: 22, lit: on).brightness(hover ? 0.015 : 0)
    }
    var body: some View {
        Button(action: tap) {
            VStack(spacing: 8) {
                VStack(spacing: 1) {
                    Text(StartupPage.memory(i.bytes)).font(.system(size: 14.5, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    if i.hot { Text(L10n.t("占 \(String(format: "%.1f", i.cores)) 个核心", "\(String(format: "%.1f", i.cores)) cores")).font(UP.tiny).foregroundStyle(UP.warning).monospacedDigit().lineLimit(1) }
                }
                pillar
                    .frame(height: height)
                    .overlay(alignment: .bottom) { AppIcon(path: i.path, size: 62).padding(.bottom, 10) }
                    .overlay(alignment: .topTrailing) { if on { Tick().offset(x: -8, y: 8).transition(.scale(scale: 0.3).combined(with: .opacity)) } else if i.quits { Untick().offset(x: -8, y: 8) } }
                Text(hover ? SpeedBars.hint(i) : i.intel ? L10n.t("\(i.name) · Intel 版", "\(i.name) · Intel") : i.name).font(.system(size: 12.5)).foregroundStyle(hover ? UP.accent : .primary).lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(minWidth: 76, maxWidth: 126).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(i.name)
        .animation(.snappy(duration: 0.3), value: height)
        .accessibilityLabel(i.name).accessibilityValue(StartupPage.memory(i.bytes)).accessibilityAddTraits(on ? .isSelected : [])
    }
}
