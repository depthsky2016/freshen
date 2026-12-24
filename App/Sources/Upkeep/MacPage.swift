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

    var macPhase: MacFresh.Phase {
        MacFresh.phase(loaded: !results.isEmpty && startupLoaded, working: freshBusy || installingAll,
                       updates: pendingCount, startup: startupToOffer.count, hasResult: freshRun != nil)
    }

    /// 一次焕新：先关开机启动（几秒就见效），再装更新
    func freshAll() async {
        guard !freshBusy, !installingAll, !startupBusy else { return }
        ui(.fresh_all)
        let offered = startupToOffer   // 只动这一页上摆出来的；用户在上面点了不动的，记成留下，以后不再问
        let off = offered.filter(startupOff)
        var run = FreshRun(ids: selectedUpdates.map(\.result.id))
        withAnimation(.snappy(duration: 0.3)) { freshRun = run; freshBusy = true }
        if !offered.isEmpty {
            await cleanStartup(off, seen: offered)
            startupChosen = [:]
            run.startup = startupResult?.owners.count ?? 0
            withAnimation(.snappy(duration: 0.3)) { freshRun = run }
        }
        if !run.ids.isEmpty {
            if let r = await installSafe(only: Set(run.ids)) { run.updated = r.installed + r.already; run.waiting = r.waiting; run.failed = r.failed }
            await measureStartup()   // 装的这会儿，有的可能已经被用户退出了
        }
        // 什么都没做成（取消了密码、别处正在装）：回到原来的样子，不说「焕新好了」
        let nothing = run.updated + run.waiting + run.failed + run.startup == 0
        withAnimation(.snappy(duration: 0.35)) { freshRun = nothing ? nil : run; freshBusy = false }
        if !nothing { firstVisit = false }
    }

    var freshMonth: MacFresh.Month {
        MacFresh.month(records: records.filter { $0.rolledBackAt == nil }.map { ($0.kind, $0.outcome, $0.date) }, startup: startupLog, revokes: revokes.map(\.date))
    }
}

struct MacPage: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var tick = CheckTick.shared
    let go: (HomePage) -> Void
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    @State private var expanded: Set<String> = []
    @State private var picks = MacPicks()
    @State private var shine = 0
    @StateObject private var look = FirstLook()

    var body: some View {
        ZStack {
            if let p = model.macPart {
                MacDetail(part: p, picks: $picks, go: go, ask: ask, allow: allow).id(p)
                    .transition(.asymmetric(insertion: .scale(scale: 0.97).combined(with: .opacity), removal: .opacity))
            } else {
                overview.transition(.opacity)
            }
        }
        .task {
            guard !Env.snapshot else { return }
            load()
            // 量大小要过一遍每个 App 的文件夹，等这一页先出来
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled, model.footprints.isEmpty { model.measureFootprints() }
        }
        .onAppear { if Env.snapshot { snapshotPicks(); if model.showIntro { look.begin(); if FirstLook.fixedT! >= 5 { look.land(landIDs) } } } }
        .task(id: model.showIntro) { if model.showIntro, !Env.snapshot { await firstLook() } }
        .onChange(of: tick.live.count) { _, _ in if model.showIntro { look.saw(tick.live) } }
        .onChange(of: model.results.count) { _, _ in if !Env.snapshot { load(); model.measureFootprints() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in load() }
    }

    /// 落定时要飞到上面两角的（每角先露两排）
    var landIDs: [String] { sortedUpdates.prefix(8).map(\.result.app.path) + model.startupToOffer.prefix(8).compactMap(\.path) }

    /// 开场从头到尾：图标出来，等查完，落到四角，换成首页本身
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
        model.replaying = false
        if end == "landed" { shine += 1 }
    }

    /// 出图核对勾选后的样子
    func snapshotPicks() {
        guard let n = Env.snapshotPermPick else { return }
        picks.apps = Set(model.idleApps.prefix(n).map(\.id))
        for w in model.startupToOffer.prefix(n) { picks.startup[w.id] = true }
        for h in model.holders(of: [.control]).prefix(n) { picks.caps[h.path] = [.control] }
    }

    func open(_ p: HomePage) {
        if p == .permissions { model.ui(.mac_permissions) } else if p == .uninstall { model.ui(.mac_idle_apps) }
        withAnimation(.snappy(duration: 0.25)) { model.macPart = p }
    }

    /// 正中是用户自己的 Mac，四件事在四角（第二十八轮 A）。窗口矮的时候电脑先缩，按钮留在第一屏
    var overview: some View {
        let phase = model.macPhase
        return GeometryReader { g in
            let side: CGFloat = g.size.width < 1080 ? 232 : 256
            // 电脑的大小只看窗口，四角的图标多一排少一排都不跟着动
            let room = min(g.size.width, 1320) - 88 - side * 2 - 40, wide = min(660, room, max(200, g.size.height - 330) * 1.68)
            ScrollView {
                VStack(spacing: 0) {
                    if model.showIntro, !look.landing { opening } else { header(phase).transition(.opacity) }
                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading, spacing: 0) { updatesCard(phase); Spacer(minLength: 30); permissionsCard }.frame(width: side, alignment: .leading).opacity(model.showIntro ? 0 : 1)
                        VStack(spacing: 0) {
                            MacPicture(shine: shine).frame(width: wide, height: wide / 1.68, alignment: .bottom).landing(LandingKey.mac, model.showIntro)
                            if model.showIntro { progress.opacity(look.landing ? 0 : 1).padding(.top, 26) } else { action(phase).padding(.top, 26).transition(.opacity) }
                        }
                        .frame(maxWidth: .infinity)
                        VStack(alignment: .trailing, spacing: 0) { startupCard(phase); Spacer(minLength: 30); uninstallCard }.frame(width: side, alignment: .trailing).opacity(model.showIntro ? 0 : 1)
                    }
                    .frame(minHeight: min(560, g.size.height - 200))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 34)
                }
                .padding(.horizontal, 44).padding(.top, min(90, max(20, (g.size.height - 640) / 2.4))).padding(.bottom, 28)
                .frame(maxWidth: 1320).frame(maxWidth: .infinity)
            }
            .environment(\.landingOn, model.showIntro).disabled(model.showIntro)
            .overlayPreferenceValue(LandingKey.self) { spots in
                if model.showIntro, let m = spots[LandingKey.mac] {
                    FirstLookCanvas(look: look, updates: Set(sortedUpdates.map(\.result.app.path)).union(tick.live.filter(\.value).map(\.key)), mac: g[m], targets: spots.mapValues { g[$0] })
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if model.showIntro, !look.landing {
                    Button(L10n.t("跳过", "Skip")) { withAnimation(.easeOut(duration: 0.3)) { model.showIntro = false } }
                        .buttonStyle(UPLink()).font(UP.body).keyboardShortcut(.cancelAction).padding(24)
                }
            }
        }
        .onChange(of: phase) { old, new in if old == .working, new == .done || new == .fresh { shine += 1 } }
    }

    func load() {
        model.loadStartup(seen: false)
        if UserDefaults.standard.bool(forKey: Model.permissionsReadyKey) { Task { await model.refreshPermissions(seen: false) } }
    }

    // MARK: 开场

    var opening: some View {
        VStack(spacing: 7) {
            title(L10n.t("先看看你的 Mac", "First, a Look at Your Mac"))
            note(tick.progress.total > 0 ? L10n.t("查新版本 \(tick.progress.done) / \(tick.progress.total)", "Checking for new versions, \(tick.progress.done) of \(tick.progress.total)")
                                         : L10n.t("装了哪些 App，哪些跟着开机启动", "Which apps are installed and which start by themselves"))
        }
        .multilineTextAlignment(.center).frame(maxWidth: 720).transition(.opacity)
    }

    /// 真的查到哪了，不演
    var progress: some View {
        let p = tick.progress
        return Capsule().fill(Color.primary.opacity(0.1)).frame(width: 240, height: 5).overlay(alignment: .leading) {
            Capsule().fill(UP.accent).frame(width: 240 * (p.total > 0 ? max(0.03, Double(p.done) / Double(p.total)) : 0.03), height: 5)
        }
        .animation(.snappy, value: p.done).frame(height: 46)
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
                title(model.firstVisit ? L10n.t("让这台 Mac 回到刚买来那天", "Take This Mac Back to Day One") : L10n.t("像刚买来那天", "Like the Day You Got It"))
                note(plan)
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

    /// 按一下会做什么，照现在勾着的说
    var plan: String {
        let up = model.selectedUpdates.count, off = model.startupToOffer.filter(model.startupOff).count
        if up > 0, off > 0 { return L10n.t("换上 \(up) 个新版本，关掉 \(off) 个开机启动", "Updates to install: \(up). Startup apps to turn off: \(off)") }
        if up > 0 { return L10n.t("换上 \(up) 个新版本", "Updates to install: \(up)") }
        if off > 0 { return L10n.t("关掉 \(off) 个开机启动", "Startup apps to turn off: \(off)") }
        return L10n.t("四周的图标点亮哪些，就做哪些", "Light up the icons you want, and only those are handled")
    }

    // MARK: 电脑下面：按钮、进度、结果

    @ViewBuilder func action(_ phase: MacFresh.Phase) -> some View {
        switch phase {
        case .looking: ProgressView().controlSize(.small).frame(height: 46)
        case .ready:
            let off = model.startupToOffer.filter(model.startupOff)
            VStack(spacing: 12) {
                Button { Task { await model.freshAll() } } label: { Text(L10n.t("焕新这台 Mac", "Freshen This Mac")).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 18).padding(.vertical, 13) }
                    .buttonStyle(PillStyle(prominent: true)).fixedSize().disabled(model.selectedUpdates.count + off.count == 0 || model.startupBusy)
                foot(needsPassword(off) ? L10n.t("有几个是系统级的，要输一次管理员密码。", "Some need your administrator password once.")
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
            } else { month }
        }
    }

    @ViewBuilder var result: some View {
        let run = model.freshRun ?? FreshRun(), s = model.startupResult
        VStack(spacing: 18) {
            HStack(alignment: .top, spacing: 30) {
                if run.updated > 0 { stat("\(run.updated)", L10n.t("个 App 换上新版本", "apps updated")) }
                if run.startup > 0 { stat("\(run.startup)", L10n.t("个不再跟着开机启动", "no longer start by themselves")) }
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

    /// 这一个有结果了：装上了、等退出、没装上
    func settled(_ id: String) -> Bool {
        switch model.rowStates[id] { case .done, .waitingForQuit, .failed: return true; default: return false }
    }

    var sortedUpdates: [Update] { model.safeUpdates.sorted { model.displayName($0.result.app).localizedStandardCompare(model.displayName($1.result.app)) == .orderedAscending } }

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

    func startupNote(_ w: StartupOwner) -> String {
        if w.kind == .gone { return L10n.t("App 已经不在", "App is gone") }
        if model.isStartupBack(w) { return L10n.t("关过又自己开了", "Came back") }
        if model.isStartupIdle(w), let d = model.startupIdleDays(w) { return UninstallPage.lastUsedText(d) }
        return ""
    }

    // MARK: 四角：更新、启动、权限、卸载

    struct Peek: Identifiable { let id: String, path: String, name: String, note: String; var warn = false; var kind = StartupOwner.Kind.app }

    @ViewBuilder func updatesCard(_ phase: MacFresh.Phase) -> some View {
        let ups = phase == .ready ? sortedUpdates : [], look = attention
        let ids = phase == .working ? model.freshRun?.ids ?? model.batchIDs : []
        if !ids.isEmpty {
            corner(.updates, L10n.t("更新", "Updates"), L10n.t("换好 \(ids.filter(settled).count) / \(ids.count)", "\(ids.filter(settled).count) of \(ids.count) done")) { say in
                tiles("updates", ids) { id in
                    if let r = model.results.first(where: { $0.id == id }) { CornerIcon(say: say, name: model.displayName(r.app), path: r.app.path, state: model.rowStates[id] ?? .idle) }
                }
            }
        } else if !ups.isEmpty {
            let n = model.selectedUpdates.count
            corner(.updates, L10n.t("更新", "Updates"), look.isEmpty ? L10n.t("\(n) 个新版本，按一下就换好", "\(n) updates, ready in one click")
                    : L10n.t("\(n) 个按一下就换好，另外 \(look.count) 个要你看过", "\(n) ready in one click, \(look.count) more need a look")) { say in
                tiles("updates", ups.map(\.result.id)) { id in
                    if let u = ups.first(where: { $0.result.id == id }) {
                        CornerIcon(say: say, name: model.displayName(u.result.app), note: u.info.version, path: u.result.app.path, off: !model.isSelected(u)) { withAnimation(.snappy(duration: 0.2)) { model.toggle(u) } }
                    }
                }
            }
        } else {
            corner(.updates, L10n.t("更新", "Updates"), model.lastChecked == nil ? L10n.t("正在检查…", "Checking…") : model.offline ? L10n.t("没连上，还没查新版本", "No connection, so updates weren’t checked") : look.isEmpty ? L10n.t("能装的都装好了", "All caught up")
                    : L10n.t("\(look.count) 个要你看过", "\(look.count) need a look")) { say in peeks(look, say) { _ in open(.updates) } }
        }
    }

    /// 没装上的、等退出的、大版本和刚发布的、归 App Store 和官网的
    var attention: [Peek] {
        let b = UpdateBuckets(model, query: "")
        func p(_ r: CheckResult, _ note: String, _ warn: Bool = false) -> Peek { Peek(id: r.id, path: r.app.path, name: model.displayName(r.app), note: note, warn: warn) }
        return (b.decide + b.failed).map { p($0.0.result, L10n.t("没装上", "Couldn’t Update"), true) }
            + model.waitingForQuit.map { p($0, L10n.t("等你退出", "Waiting for You to Quit")) }
            + (b.major + b.fresh).map { p($0.result, $0.info.version) }
            + (macReadyLeft ? b.ready.map { p($0.result, $0.info.version) } : [])
            + model.appStoreUpdates.map { p($0.0, "App Store") } + model.siteUpdates.map { p($0.0, L10n.t("到官网", "Website")) }
    }
    /// 焕新完、还有没装的安全更新：上面不再摆成绿的，归到要看的里
    var macReadyLeft: Bool { model.macPhase == .done || model.macPhase == .fresh }

    @ViewBuilder func startupCard(_ phase: MacFresh.Phase) -> some View {
        let offer = phase == .ready ? model.startupToOffer : []
        let name = L10n.t("启动", "Startup"), n = model.atLoginCount
        if phase == .working, model.startupBusy {
            let left = model.startupToOffer.filter { model.startupOff($0) && !model.startupGone.contains($0.id) }
            corner(.startup, name, L10n.t("正在关掉…", "Turning off…")) { say in
                tiles("startup", left.map(\.id)) { id in
                    if let w = left.first(where: { $0.id == id }) { CornerIcon(say: say, name: model.startupName(w), path: w.path ?? "", kind: w.kind).transition(.scale(scale: 0.3).combined(with: .opacity)) }
                }
            }
        } else if phase == .working, let done = model.freshRun?.startup, done > 0 {
            corner(.startup, name, L10n.t("\(done) 个 App 不再跟着开机启动", "\(done) apps no longer start by themselves")) { say in startupStaying(say) }
        } else if !offer.isEmpty {
            let off = offer.filter(model.startupOff).count
            corner(.startup, name, L10n.t("开机有 \(n) 个 App 跟着启动，按一下关掉 \(off) 个", "Apps that start with this Mac: \(n). One click turns off \(off)")) { say in
                tiles("startup", offer.map(\.id)) { id in
                    if let w = offer.first(where: { $0.id == id }) {
                        CornerIcon(say: say, name: model.startupName(w), note: startupNote(w), path: w.path ?? "", kind: w.kind, off: !model.startupOff(w)) {
                            withAnimation(.snappy(duration: 0.2)) { model.startupChosen[w.id] = !model.startupOff(w) }
                        }
                    }
                }
            }
        } else {
            corner(.startup, name, !model.startupLoaded ? L10n.t("正在看开机时会启动什么…", "Checking what starts with this Mac…")
                    : n == 0 ? L10n.t("开机没有 App 跟着启动", "No apps start with this Mac") : L10n.t("开机有 \(n) 个 App 跟着启动", "Apps that start with this Mac: \(n)")) { say in startupStaying(say) }
        }
    }

    /// 还跟着开机启动的
    func startupStaying(_ say: Binding<String?>) -> some View {
        let on = model.startup.owners.filter { $0.kind != .script && $0.startsAtLogin }
        return peeks(on.map { Peek(id: $0.id, path: $0.path ?? "", name: model.startupName($0), note: StartupPage.note($0, model), warn: model.isStartupBack($0), kind: $0.kind) }, say) { _ in open(.startup) }
    }

    @ViewBuilder var permissionsCard: some View {
        let name = L10n.t("权限", "Permissions")
        if model.permissionAccess == .ready {
            // 很久没打开的在前，再是拿得多的
            let l = model.holders(of: Capability.systemLevel).sorted { a, b in a.idle != b.idle ? a.idle > b.idle : a.caps > b.caps }
            corner(.permissions, name, model.idleHolding > 0 ? L10n.t("\(l.count) 个有看屏幕、控制电脑这类权限，\(model.idleHolding) 个很久没打开", "Apps with powerful permissions: \(l.count). Not opened in a while: \(model.idleHolding)")
                    : L10n.t("\(l.count) 个有看屏幕、控制电脑这类权限", "Apps with powerful permissions: \(l.count)")) { say in
                peeks(l.map { Peek(id: $0.path, path: $0.path, name: $0.name, note: $0.idle >= 0 ? UninstallPage.lastUsedText($0.idle) : L10n.t("\($0.caps) 项", "\($0.caps) of 4"), warn: $0.idle >= 0) }, say) { _ in open(.permissions) }
            }
        } else {
            corner(.permissions, name, L10n.t("看看哪些 App 能看屏幕、控制电脑", "See which apps can view the screen or control this Mac")) { _ in
                if model.permissionAccess == .unknown, UserDefaults.standard.bool(forKey: Model.permissionsReadyKey) { ProgressView().controlSize(.small) }
                else { Button(L10n.t("去允许", "Open Settings")) { go(.permissions) }.buttonStyle(PillStyle()).fixedSize().padding(.top, 6) }
            }
        }
    }

    @ViewBuilder var uninstallCard: some View {
        let old = model.idleApps
        corner(.uninstall, L10n.t("卸载", "Uninstall"), model.footprints.isEmpty ? L10n.t("正在看哪些很久没打开…", "Checking which apps you haven’t opened…")
                : old.isEmpty ? L10n.t("没有很久没打开的 App", "No apps left unopened for months")
                : L10n.t("\(old.count) 个很久没打开，占着 \(Fmt.bytes(old.reduce(Int64(0)) { $0 + model.appSize($1) }))", "Apps not opened in 3+ months: \(old.count), taking up \(Fmt.bytes(old.reduce(Int64(0)) { $0 + model.appSize($1) }))")) { say in
            if model.footprints.isEmpty { ProgressView().controlSize(.small) }
            // 点哪个，进去就已经勾上哪个
            peeks(old.map { Peek(id: $0.id, path: $0.app.path, name: model.displayName($0.app), note: Fmt.bytes(model.appSize($0))) }, say) { id in if let id { picks.apps.insert(id) }; open(.uninstall) }
        }
    }

    /// 右边两角靠右排
    func corner<C: View>(_ p: HomePage, _ name: String, _ line: String, @ViewBuilder _ content: @escaping (Binding<String?>) -> C) -> some View {
        MacCorner(name: name, line: line, right: p == .startup || p == .uninstall, tap: { open(p) }, content: content)
    }

    /// 先露两排，多的收成最后一格「+N」，点它进去看全
    func peeks(_ l: [Peek], _ say: Binding<String?>, _ tap: @escaping (String?) -> Void) -> some View {
        let shown = l.count <= 8 ? l : Array(l.prefix(7))
        let by = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return IconRows(ids: shown.map(\.id), more: l.count - shown.count, tapMore: { tap(nil) }) { id in
            if let p = by[id] { CornerIcon(say: say, name: p.name, note: p.note, path: p.path, kind: p.kind, warn: p.warn) { tap(p.id) } }
        }
    }

    /// 要动的那几个：点「+N」就地展开，动手之前每一个都看得到
    func tiles<C: View>(_ key: String, _ ids: [String], @ViewBuilder _ tile: @escaping (String) -> C) -> some View {
        let open = expanded.contains(key) || ids.count <= 8
        return IconRows(ids: open ? ids : Array(ids.prefix(7)), more: open ? 0 : ids.count - 7, tapMore: { withAnimation(.snappy(duration: 0.25)) { _ = expanded.insert(key) } }, tile: tile)
    }
}

/// 一角：大名字、一句现状、两排图标。鼠标停在图标上，那句现状换成它是谁、点下去会怎样
struct MacCorner<C: View>: View {
    let name: String, line: String
    let right: Bool
    let tap: () -> Void
    @ViewBuilder let content: (Binding<String?>) -> C
    @State private var say: String?
    @State private var hover = false

    var body: some View {
        VStack(alignment: right ? .trailing : .leading, spacing: 6) {
            Button(action: tap) {
                VStack(alignment: right ? .trailing : .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(name).font(.system(size: 22, weight: .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(hover ? UP.accent : Color.secondary.opacity(0.6))
                    }
                    Text(say ?? line).font(.system(size: 12.5)).foregroundStyle(say == nil ? Color.secondary : UP.accent).monospacedDigit()
                        .lineLimit(2, reservesSpace: true).multilineTextAlignment(right ? .trailing : .leading)
                }
                .frame(maxWidth: .infinity, alignment: right ? .topTrailing : .topLeading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
            .accessibilityLabel(name).accessibilityValue(line)
            // 图标不满两排、还没给权限时也占两排的高，左右两边的标题才在一条线上
            content($say).frame(minHeight: 118, alignment: .top)
        }
        .environment(\.cornerRight, right)
        .frame(maxWidth: .infinity, alignment: right ? .trailing : .leading)
    }
}

private struct CornerRight: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var cornerRight: Bool { get { self[CornerRight.self] } set { self[CornerRight.self] = newValue } } }

/// 一排四个；右边两角不满一排时靠右
struct IconRows<C: View>: View {
    let ids: [String]
    let more: Int
    let tapMore: () -> Void
    @ViewBuilder let tile: (String) -> C
    @Environment(\.cornerRight) private var right

    var body: some View {
        let cells = more > 0 ? ids + ["+"] : ids
        let rows = stride(from: 0, to: cells.count, by: 4).map { Array(cells[$0..<min($0 + 4, cells.count)]) }
        VStack(alignment: right ? .trailing : .leading, spacing: 10) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 6) { ForEach(rows[r], id: \.self) { id in if id == "+" { MoreTile(n: more, tap: tapMore) } else { tile(id) } } }
            }
        }
        // 系统图标四周自带一圈空白，往外挪一点才和标题对齐
        .padding(right ? .trailing : .leading, -4)
    }
}

struct MoreTile: View {
    let n: Int
    let tap: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: tap) {
            Text("+\(n)").font(.system(size: 14, weight: .semibold)).foregroundStyle(UP.accent).monospacedDigit().minimumScaleFactor(0.7).frame(width: 45, height: 45)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(hover ? 0.12 : 0.05)))
                .frame(width: 54, height: 54).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.accessibilityLabel(L10n.t("还有 \(n) 个", "\(n) more"))
    }
}

/// 四角里的一个 App。off：这次不动它，变淡；做的时候转进度、打勾
struct CornerIcon: View {
    @Binding var say: String?
    let name: String
    var note = "", path: String
    var kind: StartupOwner.Kind = .app
    /// 没装上的、很久没打开还拿着权限的：右上角一个橙点
    var warn = false
    var off: Bool?
    var state: RowState = .idle
    var tap: (() -> Void)?
    @State private var hover = false
    @State private var said: String?
    @Environment(\.landingOn) private var landingOn

    init(say: Binding<String?>, name: String, note: String = "", path: String, kind: StartupOwner.Kind = .app, warn: Bool = false, off: Bool? = nil, state: RowState = .idle, tap: (() -> Void)? = nil) {
        _say = say; self.name = name; self.note = note; self.path = path; self.kind = kind; self.warn = warn; self.off = off; self.state = state; self.tap = tap
    }

    var line: String {
        // 一共两行：第二行要留给「点一下会怎样」，长的就只写名字
        let who = note.isEmpty || off != nil && name.count + note.count > 22 ? name : name + "  " + note
        guard let off else { return who }
        return who + "\n" + (off ? L10n.t("点一下，这次一起做", "Click to include it") : L10n.t("点一下，这次不动它", "Click to leave it as is"))
    }

    func speak() { said = line; say = line }
    /// 只收自己说的那句，别的图标已经接上话的不动
    func hush() { if said != nil, say == said { say = nil }; said = nil }

    var body: some View {
        Button { tap?() } label: {
            Group { if state == .idle { StartupIcon(path: path, size: 54, kind: kind) } else { MenuTile(path: path, state: state, size: 54) } }
                .opacity(off == true ? 0.3 : 1).scaleEffect(hover ? 1.08 : 1)
                .overlay(alignment: .topTrailing) {
                    if warn { Circle().fill(UP.attention).frame(width: 10, height: 10).overlay(Circle().strokeBorder(UP.panel, lineWidth: 1.5).padding(-1.5)).offset(x: -1, y: 1) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).landing(path, landingOn)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h && tap != nil }; if h { speak() } else { hush() } }
        .onChange(of: line) { _, _ in if said != nil, say == said { speak() } }
        .onDisappear { hush() }
        .accessibilityLabel(name).accessibilityValue(note).accessibilityHint(off == nil ? "" : off! ? L10n.t("点一下，这次一起做", "Click to include it") : L10n.t("点一下，这次不动它", "Click to leave it as is")).accessibilityAddTraits(off == false ? .isSelected : [])
    }
}
