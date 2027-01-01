import SwiftUI
import AppKit
import UpkeepCore

// 「这台 Mac」（第二十五轮，12-24 作者「我们继续去把 Mac 常新这个概念做掉」「让用户感觉自己经常像买了一台新电脑」）。
// Mac 常新 = 这台 Mac 一直像刚买来那天。打开常新先看到它：
// 1. 能还原、不用逐个判断的两件事（换上新版本、开机不再启动）放在一起，一个按钮全做完，看着图标打勾、消失；
// 2. 要用户自己定的（很久没打开的、还拿着权限的、大版本、归 App Store 的）一行一件，点过去处理；
// 3. 做完就是清爽的样子，平时只提新冒出来的。
// 不打分、不扫描、不说「快了多少」：每个数字都是数得出来的 App。

/// 这一次焕新的结果
struct FreshRun: Equatable {
    var ids: [String] = []
    var updated = 0, waiting = 0, failed = 0, startup = 0
    /// 腾出来的
    var freed: Int64 = 0
}

extension Model {
    /// 启动页和「这台 Mac」页一起用：现在该拿出来问的那几个
    var startupOffer: [StartupOwner] { startupPicks.filter { startupKnown == nil || startupSuggested($0) } }
    func startupOff(_ w: StartupOwner) -> Bool { startupChosen[w.id] ?? startupSuggested(w) }
    /// 「这台 Mac」页只摆建议关的；默认留下的那几类不在这里出现
    var startupToOffer: [StartupOwner] { startupOffer.filter(startupSuggested) }

    /// 看过焕新的结果，收起来；还在做的不收
    func closeFresh() {
        guard !Env.snapshot, !freshBusy, startupResult?.quitting != true else { return }
        if freshRun != nil { freshRun = nil }
        if startupResult != nil { startupResult = nil }
    }

    var sortedUpdates: [Update] { safeUpdates.sorted { displayName($0.result.app).localizedStandardCompare(displayName($1.result.app)) == .orderedAscending } }

    /// 按一下「焕新」会做什么，照现在勾着的说
    var freshJobs: [(HomePage, String)] {
        let up = selectedUpdates.count, off = startupToOffer.filter(startupOff).count
        let room = spaceOfferBytes
        var l: [(HomePage, String)] = []
        if up > 0 { l.append((.updates, L10n.t("换上 \(up) 个新版本", "Updates to install: \(up)"))) }
        if off > 0 { l.append((.startup, L10n.t("关掉 \(off) 个开机启动", "Startup apps to turn off: \(off)"))) }
        if room > 0 { l.append((.space, L10n.t("清掉 \(Fmt.bytes(room)) 缓存", "Caches to clear: \(Fmt.bytes(room))"))) }
        return l
    }

    var macPhase: MacFresh.Phase {
        MacFresh.phase(loaded: !results.isEmpty && startupLoaded, working: freshBusy || installingAll,
                       updates: pendingCount, startup: startupToOffer.count + (spaceOffer.isEmpty ? 0 : 1), hasResult: freshRun != nil)
    }

    /// 一次焕新：先关开机启动（几秒就见效），再装更新
    func freshAll() async {
        guard !freshBusy, !installingAll, !startupBusy else { return }
        ui(.fresh_all)
        let offered = startupToOffer   // 只动这一页上摆出来的；用户在上面点了不动的，记成留下，以后不再问
        let off = offered.filter(startupOff), room = spaceOffer
        var run = FreshRun(ids: selectedUpdates.map(\.result.id))
        withAnimation(.snappy(duration: 0.3)) { freshRun = run; freshBusy = true }
        if !offered.isEmpty {
            await cleanStartup(off, seen: offered)
            startupChosen = [:]
            run.startup = startupResult?.owners.count ?? 0
            withAnimation(.snappy(duration: 0.3)) { freshRun = run }
        }
        if !room.isEmpty {
            run.freed = await clearSpace(room).freed
            withAnimation(.snappy(duration: 0.3)) { freshRun = run }
        }
        if !run.ids.isEmpty {
            if let r = await installSafe(only: Set(run.ids)) { run.updated = r.installed + r.already; run.waiting = r.waiting; run.failed = r.failed }
            await measureStartup()   // 装的这会儿，有的可能已经被用户退出了
        }
        // 什么都没做成（取消了密码、别处正在装）：回到原来的样子，不说「焕新好了」
        let nothing = run.updated + run.waiting + run.failed + run.startup == 0 && run.freed == 0
        withAnimation(.snappy(duration: 0.35)) { freshRun = nothing ? nil : run; freshBusy = false }
        if !nothing { firstVisit = false; FirstSteps.shared.freshened = true }
    }

    var freshMonth: MacFresh.Month {
        MacFresh.month(records: records.filter { $0.rolledBackAt == nil && $0.leftover != true }.map { ($0.kind, $0.outcome, $0.date) }, startup: startupLog, revokes: revokes.map(\.date))
    }
}

/// 侧栏每一行那句现状要的数。侧栏一直在，从哪一页打开窗口都要读，所以挂在窗口上
struct SidebarFeed: ViewModifier {
    @EnvironmentObject var model: Model
    func body(content: Content) -> some View {
        content
            .onAppear { MacScene.shared.load(fullDisk: model.permissionAccess == .ready) }
            .task {
                guard !Env.snapshot else { return }
                load()
                // 量大小要过一遍每个 App 的文件夹，等这一页先出来
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if !Task.isCancelled, model.footprints.isEmpty { model.measureFootprints() }
                await model.loadIssues()
                await model.glanceSpeed()
                // 开场正演着就先不量，别让它卡
                while model.showIntro, !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                if !Task.isCancelled { await model.loadSpace(all: false) }
                if !Task.isCancelled { await model.loadAddons() }
            }
            .onChange(of: model.results.count) { _, _ in if !Env.snapshot { load(); model.measureFootprints(); if !model.showIntro { Task { await model.loadSpace(all: false) } } } }
            .onChange(of: model.macPart) { _, _ in if !Env.snapshot { Task { await model.glanceSpeed() } } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if !Env.snapshot { load(); Task { await model.glanceSpeed() } } }
    }
    func load() {
        model.loadStartup(seen: false)
        if UserDefaults.standard.bool(forKey: Model.permissionsReadyKey) { Task { await model.refreshPermissions(seen: false) } }
    }
}

struct MacPage: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var tick = CheckTick.shared
    let go: (HomePage) -> Void
    let open: (HomePage) -> Void
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    @State private var picks = MacPicks()
    @State private var shine = 0
    @ObservedObject var look: FirstLook
    @ObservedObject private var steps = FirstSteps.shared

    var body: some View {
        GeometryReader { g in
            let compact = g.size.height < 580
            VStack(spacing: 0) {
                ZStack {
                    if let p = model.macPart {
                        MacDetail(part: p, picks: $picks, compact: compact, narrow: g.size.width < 880, go: go, ask: ask, allow: allow).id(p).transition(.opacity)
                    } else {
                        overview.transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !model.showIntro, !steps.on, model.notice == nil, model.macPart == nil, !model.firstVisit { SpotLine() }
                // 第一次查完问一次要不要开机照看；头一回打开先让他焕新一次，尝到好处再问
                if steps.on { if model.notice == nil, model.macPart == nil { FirstStepsBar(go: go) } }
                else if model.notice == nil, model.macPart == nil, !(model.firstVisit && [.looking, .ready, .working].contains(model.macPhase)) { LoginPrompt(); AutoPrompt() }
            }
            .overlay(alignment: .bottomTrailing) {
                if model.showIntro, !look.landing {
                    Button(L10n.t("跳过", "Skip")) { withAnimation(.easeOut(duration: 0.3)) { model.showIntro = false } }
                        .buttonStyle(UPLink()).font(UP.body).keyboardShortcut(.cancelAction).padding(24)
                }
            }
        }
        .onAppear { if Env.snapshot { snapshotPicks(); if model.showIntro { look.begin(); if FirstLook.fixedT! >= 5 { look.land(landIDs) } } } }
        .task(id: model.showIntro) { if model.showIntro, !Env.snapshot { await firstLook() } }
        .onChange(of: tick.live.count) { _, _ in if model.showIntro { look.saw(tick.live) } }
    }

    /// 落定时飞进侧栏「更新」「开机启动」两行的
    var landIDs: [String] { model.landUpdates(tick.live) + model.startupToOffer.prefix(24).compactMap(\.path) }

    /// 开场从头到尾：图标出来，等查完，落进侧栏，换成首页本身
    func firstLook() async {
        let first = !model.replaying
        look.begin()
        if first { model.ui(.intro_start) }
        if !first || !tick.live.isEmpty { look.saw(Dictionary(model.results.map { ($0.id, false) }, uniquingKeysWith: { a, _ in a }).merging(tick.live) { _, b in b }) }
        let icons = Task { await look.loadIcons() }
        defer { icons.cancel() }
        try? await Task.sleep(nanoseconds: 700_000_000)
        shine += 1
        var end = "landed"
        while !Task.isCancelled {
            let t = look.t(Date())
            if model.macPhase != .looking, t >= FirstLook.minShow { break }
            if t >= FirstLook.maxShow { end = "slow"; break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let s = look.t(Date())
        if !Task.isCancelled, end == "landed" {
            withAnimation(.easeInOut(duration: 0.45)) { look.land(landIDs) }
            try? await Task.sleep(nanoseconds: UInt64(FirstLook.landFor * 1e9))
        }
        // 点了跳过、去了别的页、关了窗口：showIntro 已经关掉或这一页没了，都算看过
        if Task.isCancelled { end = "skipped" }
        if first {
            IntroData.markSeen()
            if end != "slow" { model.ui(end == "skipped" ? .intro_skip : .intro_done) }
            if end == "landed", model.offline { end = "offline" }
            Telemetry.shared.track(.firstLook(end: end, seconds: look.t(Date()), updates: model.pendingCount, startup: model.startupToOffer.count))
        }
        HangWatch.log.notice("mark intro_end \(end, privacy: .public) \(s, privacy: .public)")
        if model.showIntro { withAnimation(.easeOut(duration: 0.3)) { model.showIntro = false } }
        // 落定了再从底下升上来，不和开场抢
        try? await Task.sleep(nanoseconds: 700_000_000)
        withAnimation(.snappy(duration: 0.5)) { steps.begin() }   // 查得慢的也记下，条子等查完再升上来
        model.replaying = false
        if end == "landed" { shine += 1 }
    }

    /// 出图核对勾选后的样子
    func snapshotPicks() {
        guard let n = Env.snapshotPermPick else { return }
        picks.apps = Set(model.idleApps.prefix(n).map(\.id))
        model.pick(Array(model.toConfirm.prefix(n)), true)
        picks.speed = Set(model.speedItems.filter(\.quits).prefix(n).map(\.path))
        for h in model.holders(of: [.control]).prefix(n) { picks.caps[h.path] = [.control] }
    }

    /// 正中是用户自己的 Mac 和一个按钮，七个模块在侧栏里。窗口矮的时候电脑先缩，按钮留在第一屏
    var overview: some View {
        let phase = model.macPhase
        return GeometryReader { g in
            // 做完以后下面要放结果和几个按钮，电脑让出一截
            let below: CGFloat = phase == .done ? 210 : 104, tall = min(400, max(96, g.size.height - 104 - below - 40)), wide = min(660, g.size.width - 88, tall * 1.68)
            ScrollView {
                VStack(spacing: 0) {
                    if model.showIntro, !look.landing { opening } else { header(phase).transition(.opacity) }
                    MacPicture(shine: shine, dim: model.showIntro && !look.up).frame(width: wide, height: wide / 1.68, alignment: .bottom).landing(LandingKey.mac, model.showIntro).padding(.top, 20)
                    if model.showIntro { Color.clear.frame(height: 46).padding(.top, 22) } else { action(phase).padding(.top, 22).transition(.opacity) }
                }
                .padding(.horizontal, 44).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: g.size.height)
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never).disabled(model.showIntro)
            .offset(x: model.showIntro && !look.landing ? -(Sidebar.width + 8) / 2 : 0)   // 开场时侧栏还没出来，电脑在整个窗口正中
        }
        .onChange(of: phase) { old, new in if old == .working, new == .done || new == .fresh { shine += 1 } }
    }

    // MARK: 开场

    /// 台上是暗的，字用白的。有新版本的一个个数出来，等着的时候就知道它在做什么
    var opening: some View {
        let n = Set(tick.live.filter(\.value).keys).union(model.replaying || Env.snapshot ? Set(model.sortedUpdates.map(\.result.id)) : []).count
        return VStack(spacing: 7) {
            title(n > 0 ? L10n.t("\(n) 个 App 有新版本", "New versions found: \(n)") : L10n.t("先看看你的 Mac", "First, a Look at Your Mac")).foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(n))).animation(.snappy, value: n)
            note(tick.progress.total > 0 ? L10n.t("查新版本 \(tick.progress.done) / \(tick.progress.total)", "Checking for new versions, \(tick.progress.done) of \(tick.progress.total)")
                                         : L10n.t("装了哪些 App，哪些跟着开机启动", "Which apps are installed and which start by themselves"))
            Capsule().fill(.white.opacity(0.16)).frame(width: 220, height: 4).overlay(alignment: .leading) {
                let p = tick.progress
                Capsule().fill(Color(red: 0.35, green: 0.95, blue: 0.72)).frame(width: 220 * (p.total > 0 ? max(0.03, Double(p.done) / Double(p.total)) : 0.03), height: 4).animation(.snappy, value: p.done)
            }
            .padding(.top, 5)
        }
        .environment(\.colorScheme, .dark)
        .multilineTextAlignment(.center).frame(maxWidth: 720).transition(.opacity)
    }

    // MARK: 上面两行字

    @ViewBuilder func header(_ phase: MacFresh.Phase) -> some View {
        VStack(spacing: 7) {
            switch phase {
            case .looking:
                title(L10n.t("正在看这台 Mac", "Looking at this Mac"))
                note(tick.progress.total > 0 ? L10n.t("查新版本 \(tick.progress.done) / \(tick.progress.total)", "Checking for new versions, \(tick.progress.done) of \(tick.progress.total)")
                                             : L10n.t("装了哪些 App，哪些跟着开机启动", "Which apps are installed and which start by themselves"))
            case .ready:
                title(L10n.t("让这台 Mac 回到刚买来那天", "Take This Mac Back to Day One"))
                todo
            case .working:
                title(L10n.t("正在焕新这台 Mac", "Freshening this Mac"))
                note(model.workingLine ?? L10n.t("可以先去忙别的，关掉窗口也会接着做完。", "Feel free to do something else. It keeps going even if you close the window."))
            case .done:
                let waiting = model.waitingForQuit.count
                let clean = model.pendingCount == 0 && waiting == 0 && model.failedInstalls.isEmpty && model.startupToOffer.isEmpty
                title(clean ? L10n.t("这台 Mac 清爽如新", "This Mac feels new again") : L10n.t("焕新好了", "Freshened"))
                note(waiting > 0 ? L10n.t("\(waiting) 个正在用，退出后自动换上新版本。", "\(waiting) in use; they update when you quit them.")
                     : model.failedInstalls.count > 0 ? L10n.t("\(model.failedInstalls.count) 个没装上，原因在「更新」里。", "\(model.failedInstalls.count) didn’t install. See why in Updates.")
                     : clean ? L10n.t("以后有新冒出来的，会在这里提出来。", "Anything new that turns up will show here.") : L10n.t("没装的新版本还留在「更新」里。", "The updates you skipped are still in Updates."))
            case .fresh where model.offline:
                title(L10n.t("这次没连上网络", "Couldn’t Connect"))
                note(L10n.t("连上以后再查一次，就知道哪些 App 有新版本。", "Check again once you’re online to see which apps have updates."))
            case .fresh:
                let n = model.atLoginCount, left = !model.failedInstalls.isEmpty || !model.waitingForQuit.isEmpty
                title(left ? L10n.t("能装的都装好了", "All caught up") : L10n.t("这台 Mac 清爽如新", "This Mac feels new again"))
                note(left ? L10n.t("还有几个在「更新」里，处理完就清爽了。", "A few are left in Updates.") : n == 0 ? L10n.t("能装的新版本都装好了。", "Every update Freshen can install is in.")
                     : L10n.t("能装的新版本都装好了，开机有 \(n) 个 App 跟着启动。", "Every update Freshen can install is in. Apps that start with this Mac: \(n)."))
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: 720)
    }

    /// 按钮要做的几件事，图标和侧栏里的是同一个；点哪件就去看哪件
    @ViewBuilder var todo: some View {
        let l = model.freshJobs
        if l.isEmpty { note(L10n.t("在左边的「更新」「开机启动」「磁盘空间」里勾几个，再回来一起做", "Choose some in Updates, Startup or Storage on the left, then do them all here")) }
        else {
            HStack(spacing: 28) {
                ForEach(l, id: \.0) { j in
                    Button { open(j.0) } label: {
                        HStack(spacing: 8) { Image(systemName: j.0.line).font(.system(size: 15, weight: .medium)).foregroundStyle(UP.accent); Text(j.1).font(.system(size: 15, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize() }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 5)
        }
    }

    // MARK: 电脑下面：按钮、进度、结果

    @ViewBuilder func action(_ phase: MacFresh.Phase) -> some View {
        switch phase {
        case .looking: ProgressView().controlSize(.small).frame(height: 46)
        case .ready:
            let off = model.startupToOffer.filter(model.startupOff)
            VStack(spacing: 12) {
                Button { Task { await model.freshAll() } } label: { Text(L10n.t("焕新这台 Mac", "Freshen This Mac")).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 18).padding(.vertical, 13) }
                    .buttonStyle(PillStyle(prominent: true)).fixedSize().disabled(model.selectedUpdates.count + off.count == 0 && model.spaceOffer.isEmpty || model.startupBusy)
                foot(needsPassword(off) ? L10n.t("有几个是系统级的，要输一次管理员密码。", "Some need your administrator password once.") + (model.spaceOffer.isEmpty ? "" : L10n.t("清的只是会自己再生成的缓存。", " Only caches that rebuild themselves are cleared."))
                     : !model.spaceOffer.isEmpty ? L10n.t("旧版本留 3 天，关掉的能开回来，清的只是会自己再生成的缓存。", "Old versions are kept for 3 days, startup apps can be turned back on, and only caches that rebuild themselves are cleared.")
                                        : L10n.t("旧版本留 3 天，关掉的随时能开回来。", "Old versions are kept for 3 days, and anything turned off can be turned back on."))
            }
        case .working:
            if let b = model.batch, b.total > 0 {
                VStack(spacing: 12) {
                    Capsule().fill(Color.primary.opacity(0.1)).frame(height: 6).overlay(alignment: .leading) {
                        GeometryReader { g in Capsule().fill(UP.accent).frame(width: g.size.width * max(0.02, Double(b.done) / Double(b.total))) }
                    }
                    .animation(.snappy, value: b.done)
                    Button(model.stopRequested ? L10n.t("正在停止", "Stopping") : L10n.t("停止", "Stop")) { model.stopRequested = true; model.ui(.stop) }
                        .buttonStyle(UPLink()).font(UP.small).disabled(model.stopRequested)
                }
                .frame(maxWidth: 320).padding(.top, 14)
            } else { ProgressView().controlSize(.small).frame(height: 46) }
        case .done: result
        case .fresh where model.offline:
            Button(L10n.t("再查一次", "Check Again")) { Task { await model.check() } }.buttonStyle(PillStyle(prominent: true)).fixedSize().disabled(model.checking)
        case .fresh:
            // 刚买来的新 Mac，没什么可焕新的：给他找 App 的地方
            if model.freshMonth.isEmpty, model.results.filter({ !$0.app.hints.isApple }).count < 10 {
                Button(L10n.t("去严选看看", "Browse Picks")) { go(.discover) }.buttonStyle(PillStyle(prominent: true)).fixedSize()
            } else {
                VStack(spacing: 18) {
                    if !model.speedIdle.isEmpty || !model.speedBusy.isEmpty { Button { open(.speed) } label: { Text(L10n.t("再加个速", "Speed It Up Too")).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 18).padding(.vertical, 13) }.buttonStyle(PillStyle(prominent: true)).fixedSize() }
                    month
                }
            }
        }
    }

    @ViewBuilder var result: some View {
        let run = model.freshRun ?? FreshRun(), s = model.startupResult
        VStack(spacing: 18) {
            HStack(alignment: .top, spacing: 30) {
                if run.updated > 0 { stat("\(run.updated)", L10n.t("个 App 换上新版本", "apps updated")) }
                if run.startup > 0 { stat("\(run.startup)", L10n.t("个不再跟着开机启动", "no longer start by themselves")) }
                if run.freed > 0 { stat(Fmt.bytes(run.freed), L10n.t("空间腾了出来", "of space freed")) }
                if let f = s?.freed, f > 0 { stat(StartupPage.memory(f), L10n.t("内存腾了出来", "of memory freed")) }
            }
            if let s {
                if s.quitting {
                    HStack(spacing: 10) { ProgressView().controlSize(.small); Text(L10n.t("正在请它们退出…", "Asking them to quit…")).font(UP.body).foregroundStyle(.secondary) }
                } else if s.freed == nil, s.open > 0 {
                    Button(L10n.t("现在就退出还开着的 \(s.open) 个", "Quit the \(s.open) Still Open")) { Task { await model.quitStartup() } }.buttonStyle(PillStyle(prominent: true)).fixedSize()
                    foot(L10n.t("它们现在占着 \(StartupPage.memory(s.openBytes)) 内存", "They’re using \(StartupPage.memory(s.openBytes)) of memory now"))
                }
                if s.stuck > 0 { foot(L10n.t("\(s.stuck) 个没有退出，可能有没保存的内容。", " \(s.stuck) didn’t quit, maybe because of unsaved work.")) }
                Button(L10n.t("开机启动全部开回", "Turn Startup Items Back On")) {
                    Task { await model.undoCleanStartup(); model.freshRun?.startup = 0; if model.freshRun?.updated == 0 { model.freshRun = nil } }
                }
                .buttonStyle(UPLink()).font(UP.small).disabled(model.startupBusy || s.quitting)
            }
        }
    }

    @ViewBuilder var month: some View {
        let m = model.freshMonth
        if !m.isEmpty {
            let parts = [m.updated > 0 ? L10n.t("装上 \(m.updated) 个新版本", "\(m.updated) updates installed") : nil,
                         m.startupOff > 0 ? L10n.t("关掉 \(m.startupOff) 个开机启动", "\(m.startupOff) startup apps turned off") : nil,
                         m.removed > 0 ? L10n.t("卸载 \(m.removed) 个 App", "\(m.removed) apps uninstalled") : nil,
                         m.revoked > 0 ? L10n.t("收回 \(m.revoked) 个 App 的权限", "permissions taken back from \(m.revoked) apps") : nil].compactMap { $0 }
            VStack(spacing: 8) {
                foot(L10n.t("最近 30 天：", "Last 30 days: ") + parts.joined(separator: L10n.t("，", ", ")))
                Button(L10n.t("看记录", "History")) { go(.history) }.buttonStyle(UPLink()).font(UP.small)
            }
        }
    }

    // MARK: 小件

    func title(_ s: String) -> some View { Text(s).font(.system(size: 40, weight: .semibold)).tracking(-0.6).fixedSize(horizontal: false, vertical: true) }
    func note(_ s: String) -> some View { Text(s).font(.system(size: 15)).foregroundStyle(.secondary).monospacedDigit().lineLimit(2).fixedSize(horizontal: false, vertical: true) }
    func foot(_ s: String) -> some View { Text(s).font(UP.small).foregroundStyle(.secondary).monospacedDigit().multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }

    func stat(_ n: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(n).font(.system(size: 34, weight: .semibold)).foregroundStyle(UP.accent).monospacedDigit().lineLimit(1).fixedSize()
            Text(label).font(UP.small).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }

    func needsPassword(_ off: [StartupOwner]) -> Bool { !PasswordFree.isOn && off.contains { model.startupTodo($0).contains(where: \.system) } }
}
