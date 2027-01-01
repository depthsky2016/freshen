import SwiftUI
import AppKit
import UpkeepCore

/// 离屏出图自检（界面核对用，不上屏）：Upkeep --snapshot-selftest <目录>，检查一遍、出深浅两张 PNG 后退出。
enum Snapshot {
    @MainActor
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot-selftest"), i + 1 < args.count else { return false }
        let dir = args[i + 1]
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            let model = Model()
            model.allowAuto = false
            await model.check()
            let env = ProcessInfo.processInfo.environment
            // 卸载页要等大小算完（最多 3 分钟）
            if env["UPKEEP_SNAPSHOT_TAB"] == "uninstall" {
                model.measureFootprints()
                let want = model.results.filter { Installer.canUninstall($0.app) && !$0.app.hints.isApple }.count
                for _ in 0..<360 where model.footprints.count < want { try? await Task.sleep(nanoseconds: 500_000_000) }
            }
            // 权限页要等权限读完（最多 1 分钟）
            if env["UPKEEP_SNAPSHOT_TAB"] == "permissions" || Env.snapshotPermInspector {
                model.loadPermissions()
                for _ in 0..<120 where model.permissionAccess == .unknown { try? await Task.sleep(nanoseconds: 500_000_000) }
            }
            if ["startup", "mac"].contains(env["UPKEEP_SNAPSHOT_TAB"] ?? "") || env["UPKEEP_SNAPSHOT_STARTUP_INSPECTOR"] != nil { await model.refreshStartup(); SnapshotFixture.startup(model, env["UPKEEP_SNAPSHOT_STARTUP"] ?? "") }
            // 出图用的样本：把 N 个已是最新的真实 App 改成「有新版本」，按 作者 12-07 截图的比例配大版本、刚发布、没装上
            if let n = Int(env["UPKEEP_SNAPSHOT_FAKE"] ?? "") { SnapshotFixture.apply(model, count: n) }
            // 出图核对用：把第一个可安装的标成没装上
            if env["UPKEEP_SNAPSHOT_FAIL"] != nil, let u = model.safeUpdates.first {
                model.setFailed(u.result.id, Installer.InstallError.extractFailed("dmg：image not recognized"))
            }
            if env["UPKEEP_SNAPSHOT_TAB"] == "mac" {
                // UPKEEP_SNAPSHOT_PARTS=home,updates,…：查一遍，一次把几页都出了，文件名带上是哪一页
                let every = env["UPKEEP_SNAPSHOT_PARTS"] != nil
                model.macPart = SnapshotFixture.parts[env["UPKEEP_SNAPSHOT_PART"] ?? ""]
                await model.glanceSpeed()
                if every || env["UPKEEP_SNAPSHOT_SPACE"] != nil || model.macPart == .space || model.macPart == .system {
                    model.spaceDownloads = false
                    await model.loadIssues(); await model.loadSpace(all: every || model.macPart == .space)
                    if env["UPKEEP_SNAPSHOT_FINDS"] != nil { model.finds = SnapshotFixture.finds }
                    if env["UPKEEP_SNAPSHOT_SPACE"] == "done" { model.spaceResult = SpaceResult(freed: 8_200_000_000, later: 640_000_000, trashed: 2, failed: 1) }
                }
                if every || model.macPart == .speed { await model.lookSpeed(); if env["UPKEEP_SNAPSHOT_INTEL"] != nil { model.chores.intel = [.init(path: "/Applications/Notion.app", name: "Notion", site: nil), .init(path: "/Applications/Joplin.app", name: "Joplin", site: nil)] }; await SnapshotFixture.liveBoost(model, env["UPKEEP_SNAPSHOT_BOOST_ONLY"]); SnapshotFixture.boost(model, env["UPKEEP_SNAPSHOT_SPEED"] ?? "") }
                await model.loadAddons()
                await model.refreshPermissions(seen: false)
                model.measureFootprints()
                // 出整套时等大小都量完
                for _ in 0..<(every ? 120 : 0) where model.footprints.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
                if !every { try? await Task.sleep(nanoseconds: 8_000_000_000) }
            }
            // 「这台 Mac」页一次出几种样子：UPKEEP_SNAPSHOT_MAC=ready,working,freed,fresh（按这个先后），文件名带上样子
            // 开场出图：UPKEEP_SNAPSHOT_INTRO=0.8,2.5,5.4（秒；第 5 秒开始落定），一个时刻两张
            let intro = (env["UPKEEP_SNAPSHOT_INTRO"] ?? "").split(separator: ",").map { "t\($0)" }
            let states = intro.isEmpty ? (env["UPKEEP_SNAPSHOT_PARTS"] ?? env["UPKEEP_SNAPSHOT_MAC"] ?? "").split(separator: ",").map(String.init) : intro
            var shots: [(String, NSAppearance.Name, String)] = []
            for st in states.isEmpty ? [""] : states { for (n, a) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] where env["UPKEEP_SNAPSHOT_ONLY"] ?? n == n { shots.append((st.isEmpty ? n : "\(st)-\(n)", a, st)) } }
            for (name, appearance, state) in shots {
                // UPKEEP_SNAPSHOT_STEPS=0|1|all：上手三步，一件没做 / 焕新过 / 都做完
                if let v = env["UPKEEP_SNAPSHOT_STEPS"] { FirstSteps.shared.preview(v) }
                if !intro.isEmpty { model.firstVisit = true; FirstLook.fixedT = Double(state.dropFirst()) ?? 0; model.showIntro = FirstLook.fixedT! < 5 + FirstLook.landFor }
                else if env["UPKEEP_SNAPSHOT_PARTS"] != nil { ToolBox.shared.sample(env["UPKEEP_SNAPSHOT_TOOLS"] ?? ""); model.macPart = SnapshotFixture.parts[state] }
                else if appearance == .aqua { SnapshotFixture.mac(model, state) }
                let view: AnyView
                switch env["UPKEEP_SNAPSHOT_SHEET"] {
                case "ignored": view = AnyView(IgnoreListView().environmentObject(model))
                case let t? where t.hasPrefix("settings-"):
                    model.settingsTab = SettingsTab(rawValue: String(t.dropFirst(9))) ?? .general
                    view = AnyView(SettingsRoot().environmentObject(model))
                case "about": view = AnyView(AboutView())
                case "phone":    // 严选里 iPhone App 点开的码
                    view = AnyView(HStack(spacing: 20) { ForEach(DiscoverCatalog.cached.filter { ["ahmo", "farsheep"].contains($0.id) }) { PhoneCode(item: $0).background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor))) } }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .underPageBackgroundColor)))
                case "timeup":   // 倒计时到点浮出来的那一块
                    view = AnyView(TimeUp(minutes: 25, again: { _ in }, close: {}).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .underPageBackgroundColor)))
                case "grant-panel":   // 授权时跟在系统设置旁边的小窗
                    let st = GrantPanelState()
                    st.side = .right
                    print("grant panel size \(NSHostingView(rootView: GrantPanelView(state: st)).fittingSize)")
                    view = AnyView(GrantPanelView(state: st).padding(18).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .underPageBackgroundColor)))
                case let t? where t.hasPrefix("guide"):   // 带去系统设置的小窗，各处的样子
                    if t == "guide-a" { await model.loadAddons(force: true) } else { await model.refreshStartup(seen: false); await model.refreshPermissions(seen: false) }
                    let held = model.permissions.apps.first { $0.value.held.contains(.control) && $0.value.held.contains(.screen) }.map { GuideTask.Access(id: $0.key, name: model.permissionName($0.key), path: $0.key, caps: $0.value.held) }
                    let l: [(GuideTask?, GuideState.Phase, Int)] = t == "guide-a" ? [(.extensions(model.addons?.stay ?? [], model: model), .busy, 1), (.extensions(model.addons?.stay ?? [], model: model), .closeFirst, 0), (.extensions(model.addons?.stay ?? [], model: model), .done, 0), (.notifications {}, .busy, 0), (.helper(), .busy, 0)]
                        : t == "guide-b" ? [(.startup(Array(model.startup.owners.filter { $0.kind == .app }.prefix(2)), on: false, model: model), .busy, 1), (held.map { .revoke([$0], model: model) }, .busy, 0), (.clearGone(Capability.ordered, model: model), .busy, 1), (held.map { .allow(RevokeEntry(appName: $0.name, bundleID: "", path: $0.id, caps: [.allFiles]), model: model) }, .busy, 0)]
                        : t == "guide-c" ? [(.fix(.securityUpdatesOff, model: model), .busy, 0), (.fix(.diskNotEncrypted, model: model), .busy, 0), (.fix(.gatekeeperOff, model: model), .busy, 0), (.fix(.noBackup, model: model), .busy, 0), (.fix(.battery(percent: 78), model: model), .busy, 0)]
                        : [(.fix(.macUpdate("macOS 27.4"), model: model), .busy, 0), (.fix(.backupOld(days: 40), model: model), .busy, 0), (.network(.deadProxy("127.0.0.1:7895"), then: {}), .busy, 0), (.network(.noNames, then: {}), .busy, 0), (.network(.noAddress, then: {}), .busy, 0)]
                    view = AnyView(VStack(spacing: 16) { ForEach(Array(l.enumerated()), id: \.offset) { _, x in if let g = x.0 {
                        let st: GuideState = { let s = GuideState(); s.stages = g.stages; s.checks = g.check != nil; s.phase = x.1; s.done = g.done; s.doneNote = g.doneNote; s.off = Set(g.stages.first?.rows.prefix(x.2).map(\.id) ?? []); return s }()
                        SystemGuideView(state: st)
                    } } }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Color(nsColor: .underPageBackgroundColor)))
                case "login":       // 开机照看提问条，叠在严选页底部
                    view = AnyView(HomeView(page: .discover).environmentObject(model)
                        .overlay(alignment: .bottom) { LoginPrompt(force: true).environmentObject(model) })
                case "autoprompt":  // 「以后直接装上？」提问条，叠在更新页底部
                    view = AnyView(HomeView(page: .updates).environmentObject(model)
                        .overlay(alignment: .bottom) { AutoPrompt(force: true).environmentObject(model) })
                case "uninstall":   // 卸载确认框：拿一个有 Homebrew 残留清单的 App
                    let c = await model.catalog()
                    let want = env["UPKEEP_SNAPSHOT_APP"] ?? "Raycast"
                    let r = model.results.first { $0.app.name == want } ?? model.upToDate.first!
                    let plan = Installer.shared.planUninstall(r.app, cask: c.cask(for: r.app), others: model.bundleIDs)
                    view = AnyView(UninstallSheet(plan: plan).environmentObject(model).background(UP.panel))
                case "uninstall-many":   // 一次卸载多个的确认框
                    let c = await model.catalog()
                    let apps = model.libraryApps.filter { Installer.canUninstall($0.app) }.prefix(5).map(\.app)
                    let b = UninstallBatch(plans: apps.map { Installer.shared.planUninstall($0, cask: c.cask(for: $0), others: model.bundleIDs) })
                    view = AnyView(BatchUninstallSheet(batch: b).environmentObject(model).background(UP.panel))
                case "site":        // 从官网装的窗口（网页本身不出图）：UPKEEP_SNAPSHOT_SITE 填 done / failed / checking / unreachable
                    model.openSite(model.siteUpdates)
                    let st: SiteStep.Stage = ["done": .done("9.1"), "failed": .failed("\(Installer.InstallError.unsigned(by: nil))", .unsigned), "checking": .checking, "unreachable": .unreachable, "downloading": .downloading(0.4)][env["UPKEEP_SNAPSHOT_SITE"] ?? ""] ?? .page
                    SiteFlow.shared.step?.stage = st
                    view = AnyView(SiteFlowView().environmentObject(SiteFlow.shared).environmentObject(model))
                case "detail":      // 严选介绍页：UPKEEP_SNAPSHOT_APP 填目录 id，ours. 开头是我们自己的 App
                    let want = env["UPKEEP_SNAPSHOT_APP"] ?? "raycast"
                    let c = PickLibrary.shared.catalog!
                    let app: ShelfApp
                    if want.hasPrefix("ours."), let o = c.ours?.first(where: { "ours." + $0.id == want }),
                       let i = DiscoverCatalog.load().first(where: { $0.id == o.id }) { app = .ours(i, o) }
                    else if want.hasPrefix("lib."), let l = PickLibrary.shared.libByID[String(want.dropFirst(4))] { app = .lib(l) }
                    else { app = .pick(c.picks.first { $0.id == want } ?? c.picks[0]) }
                    let g = c.groups.first { $0.id == app.groupID }?.displayTitle ?? ""
                    view = AnyView(AppDetailView(app: app, groupTitle: g).environmentObject(model))
                case "menubar":     // 菜单栏面板：UPKEEP_SNAPSHOT_MENU 填 ready / working / done / part / clean
                    SnapshotFixture.menu(model, env["UPKEEP_SNAPSHOT_MENU"] ?? "ready")
                    ToolBox.shared.sample(env["UPKEEP_SNAPSHOT_TOOLS"] ?? "")
                    view = AnyView(MenuBarPanel(delegate: AppDelegate()).environmentObject(model).background(Color(nsColor: .windowBackgroundColor)).frame(maxHeight: .infinity, alignment: .top))
                case "inspector":   // 简介浮窗的内容
                    let failedID = env["UPKEEP_SNAPSHOT_FAIL"] != nil ? model.rowStates.first(where: { if case .failed = $0.value { return true }; return false })?.key : nil
                    let held = Env.snapshotPermInspector ? model.results.filter { (model.permissions.apps[$0.app.path]?.held.count ?? 0) > 1 }.map(\.id).sorted().first : nil
                    let named = env["UPKEEP_SNAPSHOT_APP"].flatMap { n in model.results.first { $0.app.name == n }?.id }
                    let id = named ?? held ?? failedID ?? model.toConfirm.first?.result.id ?? model.safeUpdates.first?.result.id ?? model.upToDate.first?.id
                    view = AnyView(AppInspector(selection: id, ask: { _ in }, allow: { _ in }, inPopover: true).environmentObject(model).background(UP.panel))
                default:
                    let tab = env["UPKEEP_SNAPSHOT_TAB"] ?? ""
                    if tab == "history" { model.expandedRecord = model.records.first(where: \.canRollBack)?.id ?? model.records.first?.id }
                    let page: HomePage = ["updates": .updates, "confirm": .updates, "failed": .updates, "history": .history, "discover": .discover, "uninstall": .uninstall, "permissions": .permissions, "startup": .startup, "mac": .mac][tab] ?? .home
                    // 出图核对用：选中一个 App，看右侧检查器
                    let sel: String?
                    switch env["UPKEEP_SNAPSHOT_SELECT"] {
                    case "confirm": sel = model.toConfirm.first(where: { $0.verdict.kind == .major })?.result.id ?? model.toConfirm.first?.result.id
                    case "update": sel = model.safeUpdates.first?.result.id
                    case "current": sel = model.upToDate.first?.id
                    default: sel = nil
                    }
                    // 出图核对滚动后顶栏有没有挡住内容：UPKEEP_SNAPSHOT_SCROLL=bottom 让页面一打开就停在最底下
                    let content = ContentView(page: page, selected: sel).environmentObject(model)
                    view = env["UPKEEP_SNAPSHOT_SCROLL"] == "bottom" ? AnyView(content.defaultScrollAnchor(.bottom)) : AnyView(content)
                }
                // 「关于」用真窗口的建法，高度按内容定
                if env["UPKEEP_SNAPSHOT_SHEET"] == "about" {
                    let w = AboutWindow.make()
                    w.appearance = NSAppearance(named: appearance)
                    w.layoutIfNeeded()
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    w.layoutIfNeeded()
                    guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                    v.cacheDisplay(in: v.bounds, to: rep)
                    let url = URL(fileURLWithPath: dir).appendingPathComponent("about-\(name).png")
                    try? rep.representation(using: .png, properties: [:])?.write(to: url)
                    print("wrote \(url.path) \(v.bounds.size)")
                    continue
                }
                let host = NSHostingView(rootView: view)
                host.appearance = NSAppearance(named: appearance)
                let h = Double(ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_H"] ?? "") ?? 820
                let sheet = env["UPKEEP_SNAPSHOT_SHEET"] ?? ""
                let size = sheet == "grant-panel" ? NSSize(width: 356, height: CGFloat(Double(env["UPKEEP_SNAPSHOT_H"] ?? "") ?? 330)) : sheet == "menubar" ? NSSize(width: 288, height: CGFloat(Double(env["UPKEEP_SNAPSHOT_H"] ?? "") ?? 640)) : sheet == "about" ? NSSize(width: 320, height: 380) : sheet == "site" ? NSSize(width: 1080, height: 760) : sheet == "uninstall" ? NSSize(width: 480, height: 470) : sheet == "uninstall-many" ? NSSize(width: 480, height: 560) : sheet == "inspector" ? NSSize(width: 300, height: 520) : sheet == "detail" ? NSSize(width: 640, height: 680)
                    : sheet.hasPrefix("settings-") ? NSSize(width: 600, height: model.settingsTab.height)
                    : !sheet.isEmpty ? NSSize(width: 600, height: 640) : NSSize(width: CGFloat(Double(env["UPKEEP_SNAPSHOT_W"] ?? "") ?? 1280), height: h)
                let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
                win.appearance = NSAppearance(named: appearance)
                // UPKEEP_SNAPSHOT_FRAME=1：连标题栏、红绿灯、工具栏一起出，看它们和内容压不压
                let framed = env["UPKEEP_SNAPSHOT_FRAME"] != nil
                if framed { win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]; win.toolbarStyle = .unified; host.sceneBridgingOptions = [.toolbars, .title]; win.title = L10n.t("常新", "Freshen") }
                win.contentView = host
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(nanoseconds: UInt64((Double(env["UPKEEP_SNAPSHOT_WAIT"] ?? "") ?? 1.5) * 1_000_000_000))
                host.layoutSubtreeIfNeeded()
                let shot: NSView = framed ? host.superview ?? host : host
                guard let rep = shot.bitmapImageRepForCachingDisplay(in: shot.bounds) else { continue }
                shot.cacheDisplay(in: shot.bounds, to: rep)
                let url = URL(fileURLWithPath: dir).appendingPathComponent("main-\(name).png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
                print("wrote \(url.path)")
                // 有活动样例表时接着点掉活动位，再出一张关掉后的
                if env["UPKEEP_SNAPSHOT_SPOT"] != nil, let item = Chain.shared.spot.item(for: .home) {
                    Chain.shared.spot.close(item, at: .home)
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    host.layoutSubtreeIfNeeded()
                    guard let after = shot.bitmapImageRepForCachingDisplay(in: shot.bounds) else { continue }
                    shot.cacheDisplay(in: shot.bounds, to: after)
                    let u = URL(fileURLWithPath: dir).appendingPathComponent("main-\(name)-closed.png")
                    try? after.representation(using: .png, properties: [:])?.write(to: u)
                    print("wrote \(u.path)")
                }
            }
            exit(0)
        }
        NSApplication.shared.run()
        return true
    }
}

@MainActor
enum SnapshotFixture {
    /// 出图用的样例：不把这台 Mac 上真实的文件名画进去
    static var finds: Finds.Report {
        let h = NSHomeDirectory(), old = { (m: Double) in Date().addingTimeInterval(-m * 30.6 * 86400) }
        var r = Finds.Report()
        r.big = [.init(path: h + "/Movies/家庭聚会 4K.mov", bytes: 6_420_000_000, last: old(14)), .init(path: h + "/Downloads/毕业照原图.zip", bytes: 2_180_000_000, last: old(9)), .init(path: h + "/Documents/装修/全景扫描.key", bytes: 640_000_000, last: old(7))]
        r.shots = (0..<214).map { .init(path: h + "/Desktop/截屏 \($0).png", bytes: 2_300_000, last: old(8)) }
        r.twice = (0..<6).map { .init(path: h + "/Downloads/合同 (\($0)).pdf", bytes: 31_000_000, last: old(2)) }
        r.trash = .init(names: ["a"], bytes: 3_870_000_000)
        r.twins = [.init(name: "Flux", paths: ["/Applications/Flux.app", h + "/Applications/Flux.app"])]
        return r
    }
    /// 真跑一遍一键加速，只动名字以 only 开头的测试 App：带 Busy 的让路，其余的退出
    @MainActor static func liveBoost(_ m: Model, _ only: String?) async {
        guard let only, !only.isEmpty else { return }
        let l = m.speedItems.filter { $0.path.contains("/" + only) }
        print("live before", l.map { "\($0.path.split(separator: "/").last ?? "") cores=\(String(format: "%.1f", $0.cores)) bytes=\($0.bytes)" })
        let busy = l.filter { $0.path.contains("Busy") }
        await m.runBoost(l.filter { !$0.path.contains("Busy") }, busy: busy, off: [], room: [])
        print("live run", m.boost as Any, "saved", AppAside.saved)
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        m.restoreAside()
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        print("live restored", m.aside, AppAside.saved)
    }
    /// 一键加速的几种样子：ready 勾上几个，working 做到一半，done 做完
    @MainActor static func boost(_ m: Model, _ s: String) {
        guard !s.isEmpty else { return }
        let l = m.speedItems.filter { $0.quits && $0.caution == nil }.sorted { $0.bytes > $1.bytes }.dropFirst().prefix(5).map { $0 }
        m.speedIdle = Set(l.map(\.path))
        let hot = m.speedItems.filter { $0.quits && !m.speedIdle.contains($0.path) }.sorted { $0.bytes > $1.bytes }.dropFirst().prefix(1).map { $0 }
        m.speedBusy = Set(hot.map(\.path))
        guard s != "ready" else { return }
        var r = BoostRun(apps: l.map { .init(path: $0.path, name: $0.name, bytes: $0.bytes) }, startup: 3, room: 324_700_000, wasTight: true)
        r.busy = hot.map(\.path); r.cores = 1.4; r.moved = true; m.aside = Set(r.busy)
        r.gone = Set(l.prefix(s == "done" ? 4 : 2).map(\.path)); r.startupDone = 3
        if s == "done" { r.working = false; r.roomDone = 324_700_000; r.stuck = l.suffix(1).map(\.name); r.eased = true } else { m.speedQuitting = true }
        m.boost = r
    }
    static let parts: [String: HomePage] = ["updates": .updates, "startup": .startup, "permissions": .permissions, "uninstall": .uninstall, "speed": .speed, "space": .space, "system": .system, "tools": .tools, "addons": .addons]
    /// 启动页：done 刚关完、freed 退出以后；其余照本机
    static func startup(_ model: Model, _ state: String) {
        guard ["done", "freed"].contains(state) else { return }
        let off = model.startupPicks.filter { model.startupSuggested($0) }
        var r = StartupResult(before: model.atLoginCount, after: model.atLoginCount - off.count, owners: off)
        model.startup.owners.removeAll { off.contains($0) }
        model.startup.owners += off.map { w in
            var w = w
            w.items = w.items.map { i in StartupItem(label: i.label, kind: i.kind, when: i.when, state: i.isOn ? .offHere : i.state, plist: i.plist, program: i.program ?? w.path, system: i.system) }
            return w
        }
        r.open = 6; r.openBytes = 2_140_000_000
        if state == "freed" { r.freed = 2_140_000_000 }
        model.startupResult = r
    }
    /// 「这台 Mac」页：working 正在做、done 做完、freed 退出以后、fresh 平时；其余照本机
    private static var macIDs: [String] = [], macStartup = 0
    static func mac(_ model: Model, _ state: String) {
        guard !state.isEmpty, state != "ready" else { return }
        if macIDs.isEmpty { macIDs = model.safeUpdates.map(\.result.id); macStartup = model.startupToOffer.count; startup(model, "done") }
        let ids = macIDs, n = macStartup
        if state == "freed" { model.startupResult?.freed = model.startupResult?.openBytes }
        model.freshBusy = false
        switch state {
        case "working":
            menu(model, "working"); model.freshBusy = true
            model.freshRun = FreshRun(ids: ids, startup: n)
        case "fresh":
            menu(model, "clean"); model.startupResult = nil; model.freshRun = nil
        default:
            menu(model, "done")
            model.freshRun = FreshRun(ids: ids, updated: ids.count, startup: n)
        }
    }
    static func menu(_ model: Model, _ state: String) {
        let ids = macIDs.isEmpty ? model.safeUpdates.map(\.result.id) : macIDs
        switch state {
        case "working":
            model.installingAll = true; model.batch = (ids.count, 2); model.batchIDs = ids
            for (n, id) in ids.enumerated() { model.rowStates[id] = n < 2 ? .done("") : n == 2 ? .working(.downloading, 0.6) : .idle }
        case "done", "part":
            model.batchIDs = ids; model.installingAll = false
            for (n, id) in ids.enumerated() { model.rowStates[id] = state == "part" && n == 1 ? .waitingForQuit : .done("") }
            model.lastRun = .init(installed: ids.count - (state == "part" ? 1 : 0), waiting: state == "part" ? 1 : 0)
        case "clean": model.installingAll = false; for id in ids { model.rowStates[id] = .done("") }
        default: break
        }
    }
    static func bump(_ v: String) -> String {
        var parts = v.split(separator: ".").map(String.init)
        guard let last = parts.last, let n = Int(last) else { return v + ".1" }
        parts[parts.count - 1] = String(n + 1)
        return parts.joined(separator: ".")
    }
    static func apply(_ model: Model, count: Int) {
        var rs = model.results
        let pool = rs.indices.filter { i in
            if case .upToDate = rs[i].status, !rs[i].app.version.isEmpty, Version.components(rs[i].app.version).first.map({ $0 < 100 }) == true { return true }
            return false
        }.prefix(count)
        let notes = ["修复了在外接显示器上窗口位置不对的问题。", "新增深色模式下的图标；改进了启动速度。", "修复若干崩溃问题，提升稳定性。"]
        var failed: [String] = []
        for (k, i) in pool.enumerated() {
            let a = rs[i].app
            let major = k % 9 == 4
            let fresh = k == 7
            let v = major ? "\((Version.components(a.version).first ?? 1) + 1).0" : bump(a.version)
            let days = fresh ? 1.0 : Double((k * 7) % 45 + 3)
            let info = UpdateInfo(source: .sparkle, version: v, downloadURL: URL(string: "https://example.com/a.dmg"),
                                  releaseDate: Date().addingTimeInterval(-days * 86400), notes: k % 5 == 0 ? notes[k % 3] : nil)
            rs[i] = CheckResult(app: a, status: .updateAvailable(info))
            if [2, 5, 11, 13, 16, 17].contains(k) { failed.append(rs[i].id) }
        }
        model.results = rs
        // 12-08 作者 另一台 Mac 截图里的几类：公证查不到 / 没连上 Apple / 换签名 / Sparkle 签名对不上 / 改名 / 下载失败
        typealias E = Installer.InstallError
        let errs: [E] = [.notNotarized, .notarizationUnchecked, .teamMismatch(old: "Tiansheng Qin（3K44EUN829）", new: "Logseq Inc.（K378MFWK59）"),
                         .edSignatureInvalid, .renamed(name: "ElectronReact", id: "x"), .network(host: "github.com", why: .timedOut)]
        for (j, id) in failed.enumerated() { model.setFailed(id, errs[j % errs.count]) }
    }
}
