import SwiftUI
import AppKit
import ServiceManagement
import UpkeepCore

// 启动页背后的动作：读一遍、关掉、清掉、开回。每个动作做完都重新读一遍，真变了才算数。

/// 一次关掉以后报给用户看的
struct StartupResult: Equatable {
    let before: Int, after: Int
    let owners: [StartupOwner]
    /// 真关掉的是哪几项；挪走的启动文件。撤销和退出只动这些
    var keys: Set<String> = [], moved: [StartupEntry] = []
    /// 关掉的里面现在还开着几个、占多少内存
    var open = 0, openBytes: Int64 = 0
    var quitting = false
    /// 退出后腾出来的；没点过是空
    var freed: Int64?
    /// 请它退、它没退的
    var stuck = 0
}

struct StartupAsk: Identifiable {
    let id = UUID()
    let owners: [StartupOwner]
}

extension Model {
    /// seen：用户真的打开了启动页或 App 简介。后台自己复查的不算进「看过启动页」的统计
    func loadStartup(seen: Bool = true) { Task { await refreshStartup(seen: seen) } }

    /// 打开常新时，以前关过启动项的，后台看一眼它们有没有自己又打开，有就在标签上标出个数
    func recheckStartup() {
        guard !startupLoaded, !results.isEmpty, startupKnown != nil || startupLog.contains(where: { $0.action == .off && !$0.undone }) else { return }
        loadStartup(seen: false)
    }
    /// 又自己打开了的 App 数
    var startupBackCount: Int { startup.owners.filter { w in w.closable.contains { startupBack.contains($0.label) } }.count }

    func refreshStartup(seen: Bool = true) async {
        guard !results.isEmpty else { return }
        // 正在读的时候又来一次（App 清单刚变）：记下来，读完再读一遍，不能丢
        guard !loadingStartup else { startupStale = true; return }
        loadingStartup = true
        startupStale = false
        defer { loadingStartup = false; if startupStale { startupStale = false; loadStartup(seen: seen) } }
        let installed = results.map { (bundleID: $0.app.bundleID, path: $0.app.path) }
        let runningNow = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }.compactMap(PermissionStore.topApp))
        let turnedOff = StartupLog.turnedOff(startupLog)
        let (o, used): (StartupOverview, [String: Date]) = await Task.detached(priority: .userInitiated) {
            _ = StartupNames.pane
            var o = StartupStore.overview(installed: installed, user: StartupStore.launchd(StartupStore.userDomain), system: StartupStore.launchd("system"),
                                          list: Env.snapshotStartupNoList ? nil : StartupStore.lists(), turnedOff: turnedOff,
                                          probe: .init(locate: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }))
            o.loginListDenied = !o.loginListRead && (Env.snapshotStartupNoList || !StartupStore.canReadDatabase())
            var used: [String: Date] = [:]
            for w in o.owners where w.kind == .app { if let p = w.path, let t = AppFootprint.lastUsed(URL(fileURLWithPath: p)) { used[p] = t } }
            return (o, used)
        }.value
        let (shown, opened) = Env.snapshotStartupFake ? Self.fakeStartup(o, used) : (o, used)
        if startup != shown { startup = shown }
        if startupOpened != opened { startupOpened = opened }
        if runningApps != runningNow { runningApps = runningNow }
        let back = StartupLog.cameBack(startupLog, on: o.onLabels)
        if startupBack != back { startupBack = back }
        if !startupLoaded { startupLoaded = true }
        if seen, !startupReported {
            startupReported = true
            Telemetry.shared.track(.startupSeen(list: o.loginListRead, atLogin: atLoginCount, idle: o.owners.filter { isStartupIdle($0) && $0.startsAtLogin }.count,
                                                gone: o.owners.filter { $0.kind == .gone }.count, back: back.count))
        }
    }

    /// 开机会自己启动的 App 数（脚本不算）
    var atLoginCount: Int { startup.owners.filter { $0.startsAtLogin && ($0.kind == .app || $0.kind == .program) }.count }

    func startupIdleDays(_ w: StartupOwner) -> Int? {
        guard let p = w.path, let d = startupOpened[p] else { return nil }
        return max(0, Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0)
    }
    /// 1 个月以上没打开、现在也没开着。没有打开记录的不算：开机自己起来的 App 本来就可能没有记录
    func isStartupIdle(_ w: StartupOwner) -> Bool {
        guard w.kind == .app, let p = w.path, p != Bundle.main.bundlePath, !runningApps.contains(p) else { return false }
        return (startupIdleDays(w) ?? 0) >= PermissionStore.idleDays
    }

    /// 点「关掉」要关的是哪几项。很久没打开的和 App 已经不在的：开机起的、定时跑的都关；
    /// 还在用的只关开机启动，定时跑的（多半是检查更新）留着；本来就只有定时的，关定时的。
    func startupTodo(_ w: StartupOwner) -> [StartupItem] {
        // App 已经删了的：开着的关掉；早就关着、文件在自己 Library 里的，一起挪走
        if w.kind == .gone { return w.items.filter { $0.closable || ($0.movable() && $0.safeLabel) } }
        let can = w.closable.filter { $0.when != .onDemand }
        // 很久没打开的顺手关掉定时那几项，但不为了它们多要一次管理员密码
        if isStartupIdle(w) { return can.filter { $0.when == .login || !$0.system } }
        let login = can.filter { $0.when == .login }
        return login.isEmpty && !w.startsAtLogin ? can : login
    }

    /// 开机启动在常新里关着、定时那几项还留着的：算「开机不启动」，开关显示关
    func startupHeldOff(_ w: StartupOwner) -> Bool { !w.startsAtLogin && w.reopenable.contains { $0.when == .login } }

    // MARK: 一次清爽

    static let startupKnownKey = "startupKnown"
    /// 上次挑完时见过的那些。没挑过是 nil；挑过以后再出现的就是新混进来的
    var startupKnown: Set<String>? { (UserDefaults.standard.stringArray(forKey: Self.startupKnownKey)).map(Set.init) }
    func rememberStartup(_ ids: Set<String>) {
        guard !Env.snapshot else { return }
        UserDefaults.standard.set(Array((startupKnown ?? []).union(ids)).sorted(), forKey: Self.startupKnownKey)
    }
    func isSelf(_ w: StartupOwner) -> Bool { w.path.map { $0 == Bundle.main.bundlePath || $0.hasSuffix("/Freshen.app") } ?? false }
    func isStartupBack(_ w: StartupOwner) -> Bool { w.items.contains { $0.isOn && $0.when == .login && startupBack.contains($0.label) } }

    /// 能挑的：开机会自己起来的 App 和后台程序，加上 App 已经删了还留着启动项的。脚本多半是用户自己写的，不混进来
    var startupPicks: [StartupOwner] {
        startup.owners.filter { w in
            guard w.kind != .script, !startupTodo(w).isEmpty else { return false }
            return w.kind == .gone ? w.isOn : w.startsAtLogin
        }
    }
    /// 替用户先放在「关掉」那边的。安全、网络、键鼠、同步这几类和常新自己放在「留下」；挑过以后，只有新来的和又自己打开的才再提
    func startupSuggested(_ w: StartupOwner) -> Bool {
        if w.kind == .gone { return true }
        guard w.caution == nil, !isSelf(w) else { return false }
        return isStartupBack(w) || !(startupKnown?.contains(w.id) ?? false)
    }
    /// 标签上的数字：挑过以后又多出来的
    var startupNewCount: Int { startupKnown == nil ? startupBackCount : startupPicks.filter { startupSuggested($0) }.count }

    /// 一次关掉挑好的几个。图标一个个消失，最后报开机从几个变成几个
    func cleanStartup(_ off: [StartupOwner], seen: [StartupOwner]) async {
        guard !startupBusy else { return }
        ui(.startup_clean)
        let before = atLoginCount
        startupGone = []; startupResult = nil
        var keys = Set<String>(), files: [StartupEntry] = []
        if !off.isEmpty { (keys, files) = await turnOffStartup(off, showNotice: false) { [weak self] id in withAnimation(.snappy(duration: 0.28)) { _ = self?.startupGone.insert(id) } } }
        let stillOn = Set(startup.owners.filter { $0.startsAtLogin || ($0.kind == .gone && $0.isOn) }.map(\.id))
        let done = off.filter { !stillOn.contains($0.id) }
        startupGone = []
        // 一个都没关成（取消了密码）就当没挑过；没关成的那几个不算见过，下次还提
        if off.isEmpty || !done.isEmpty { rememberStartup(Set(seen.map(\.id)).subtracting(off.map(\.id)).union(done.map(\.id))) }
        guard !done.isEmpty else { return }
        let r = StartupResult(before: before, after: atLoginCount, owners: done, keys: keys, moved: files)
        withAnimation(.snappy(duration: 0.35)) { startupResult = r }
        await measureStartup()
    }

    /// 关掉的里面，现在还开着的占多少内存
    func measureStartup() async {
        guard let r = startupResult else { return }
        let paths = quittable(r)
        let procs = await Task.detached(priority: .userInitiated) { AppMemory.processes(in: paths) }.value
        let open = Set(paths.filter { p in procs.contains { $0.path.hasPrefix(p + "/") } })
        startupResult?.open = open.count
        startupResult?.openBytes = procs.reduce(0) { $0 + $1.bytes }
    }
    private func quittable(_ r: StartupResult) -> [String] { r.owners.compactMap(\.path).filter { $0.hasSuffix(".app") && $0 != Bundle.main.bundlePath && !$0.hasSuffix("/Freshen.app") } }

    /// 不等重启，现在就退出刚关掉的几个。请它们自己退出，不强制：有没保存内容的会自己问
    func quitStartup() async {
        guard let r = startupResult, !r.quitting else { return }
        ui(.startup_quit_now)
        startupResult?.quitting = true
        let paths = quittable(r)
        let agents = r.owners.flatMap(\.items).filter { r.keys.contains($0.key) && $0.kind != .login && !$0.system && $0.pid != nil && $0.safeLabel }
        let before = await Task.detached { () -> [AppMemory.Proc] in
            let l = AppMemory.processes(in: paths)
            // 先让系统不再看着它们的后台部分，免得刚退出又被拉起来
            for i in agents { _ = StartupStore.stop(i) }
            return l
        }.value
        for a in NSWorkspace.shared.runningApplications {
            guard let p = a.bundleURL?.path, paths.contains(where: { p == $0 || p.hasPrefix($0 + "/") }) else { continue }
            a.terminate()
        }
        var left = before
        for _ in 0..<20 where !left.isEmpty {
            try? await Task.sleep(nanoseconds: 500_000_000)
            left = left.filter(AppMemory.alive)
        }
        let gone = Set(before).subtracting(left)
        startupResult?.quitting = false
        startupResult?.freed = gone.reduce(0) { $0 + $1.bytes }
        startupResult?.stuck = Set(paths.filter { p in left.contains { $0.path.hasPrefix(p + "/") } }).count
        await refreshStartupAgain()
    }

    /// 「全部开回」：回到按之前的样子
    func undoCleanStartup() async {
        guard let r = startupResult, !startupBusy else { return }
        ui(.startup_undo_all)
        startupResult = nil
        // 挪走的启动文件先放回原处
        for e in r.moved {
            let moved = e.moved
            if await Task.detached(operation: { StartupStore.putBack(moved) }).value { StartupLog.shared.markUndone(labels: Set(e.labels)) }
        }
        startupLog = StartupLog.shared.all()
        let ids = Set(r.owners.map(\.id))
        let back = startup.owners.filter { ids.contains($0.id) && $0.reopenable.contains { r.keys.contains($0.key) } }
        if back.isEmpty { await refreshStartupAgain() } else { await turnOnStartup(back, keys: r.keys) }
    }

    func openLoginSettings() {
        ui(.startup_open_settings)
        SMAppService.openSystemSettingsLoginItems()
    }

    /// 只有系统设置里能拨的，带他过去
    func guideStartup(_ l: [StartupOwner], on: Bool) {
        ui(.startup_open_settings)
        SystemGuide.shared.start(.startup(l, on: on, model: self))
    }

    /// 关掉几个 App 的启动项。只管以后开机，现在开着的不动。
    /// each：每关完一个叫一次，页面拿来让图标消失
    @discardableResult
    func turnOffStartup(_ owners: [StartupOwner], showNotice: Bool = true, each: ((String) -> Void)? = nil) async -> (Set<String>, [StartupEntry]) {
        guard !startupBusy else { return ([], []) }
        startupBusy = true
        defer { startupBusy = false }
        let before = startup
        let jobs = owners.map { ($0, startupTodo($0)) }
        var moved: [String: [String: String]] = [:], drafts = Set<UUID>()
        func entries(_ w: StartupOwner, cleaned: [StartupItem], off: [StartupItem], files: [String: String]) -> [StartupEntry] {
            var l: [StartupEntry] = []
            // 挪走了文件的一定要记：备份放在哪只有这里知道
            if !cleaned.isEmpty { l.append(StartupEntry(action: .clean, appName: startupName(w), path: w.path ?? "", labels: cleaned.map(\.label), moved: files)) }
            if !off.isEmpty {
                // 从名单里移除的要记住它在哪，开回时放回去
                let logins = Dictionary(off.filter { $0.kind == .login }.compactMap { i in i.program.map { (i.label, $0) } }, uniquingKeysWith: { a, _ in a })
                l.append(StartupEntry(action: .off, appName: startupName(w), path: w.path ?? "", labels: off.map(\.label), logins: logins))
            }
            return l
        }
        for (w, items) in jobs {
            let (files, did): ([String: String], Set<String>) = await Task.detached(priority: .userInitiated) {
                var files: [String: String] = [:], did = Set<String>()
                for i in items where !i.system {
                    // App 已经不在的：启动文件留着也没用，挪走；动不了的（在 /Library 里）只关掉
                    if w.kind == .gone, i.movable() {
                        let m = StartupStore.clean(i, shared: before.sharesLabel(i), bin: StartupLog.shared.bin)
                        if !m.isEmpty { files.merge(m) { a, _ in a }; continue }
                    }
                    // 坏的这份和别处好的那份同名：按标签停会连好的一起停，不动
                    if w.kind == .gone, before.sharesLabel(i) { continue }
                    if StartupStore.turnOff(i, stopNow: false) { did.insert(i.key) }
                }
                return (files, did)
            }.value
            moved[w.id] = files
            // 做完一个记一个。后面可能停在密码框上，这时退出常新也不能丢了它原来在哪
            let draft = entries(w, cleaned: items.filter { i in i.plist.map { files[$0] != nil } ?? false }, off: items.filter { did.contains($0.key) }, files: files)
            StartupLog.shared.add(draft)
            drafts.formUnion(draft.map(\.id))
            if !items.contains(where: \.system), let each { each(w.id); try? await Task.sleep(nanoseconds: 90_000_000) }
        }
        // 要管理员的攒到最后一次做，密码最多输一遍
        let ops = StartupStore.systemOps(jobs.flatMap(\.1), on: false)
        if !ops.isEmpty {
            let ok = await Task.detached(priority: .userInitiated) { PasswordFree.quiet(ops) }.value
            if ok, let each { for (w, items) in jobs where items.contains(where: \.system) { each(w.id); try? await Task.sleep(nanoseconds: 90_000_000) } }
        }
        await refreshStartupAgain()
        let on = startup.onKeys
        var final: [StartupEntry] = [], keys = Set<String>(), refused = 0, items = 0
        for (w, todo) in jobs {
            let files = moved[w.id] ?? [:]
            let cleaned = todo.filter { i in i.plist.map { files[$0] != nil } ?? false }
            let off = todo.filter { !cleaned.contains($0) && !on.contains($0.key) }
            refused += todo.count - cleaned.count - off.count
            items += cleaned.count + off.count
            keys.formUnion(off.map(\.key))
            final += entries(w, cleaned: cleaned, off: off, files: files)
        }
        StartupLog.shared.replace(drafts, with: final)
        startupLog = StartupLog.shared.all()
        // 从名单移除的那几个，有了记录才列得出来（能开回）
        await refreshStartupAgain()
        Telemetry.shared.track(.startupChange(action: "off", apps: Set(final.map(\.appName)).count, items: items, refused: refused, atLoginLeft: atLoginCount))
        if refused > 0 {
            let stuck = startup.owners.filter { w in ops.isEmpty && owners.contains { $0.id == w.id } && w.startsAtLogin }
            if !stuck.isEmpty { SystemGuide.shared.start(.startup(stuck, on: false, model: self)) }
            notice = ops.isEmpty ? L10n.t("有 \(refused) 项没关掉，跟着旁边的小窗关掉。", "\(refused) could not be turned off. Follow the small window to turn them off.")
                                 : L10n.t("有 \(refused) 项没关掉：它们是系统级的，要输一次管理员密码。想关的话再点一次。", "\(refused) not turned off. They run at the system level and need your administrator password once. Try again to turn them off.")
        } else if !showNotice {
        } else if !final.isEmpty, final.allSatisfy({ $0.action == .clean }) {
            notice = L10n.t("留下的启动文件已经移走，要找回来可以在记录里放回。", "The leftover startup files were moved away. You can put them back from History.")
        } else if final.count == 1, let e = final.first {
            notice = L10n.t("\(e.appName) 以后开机不会自己启动。想要的时候可以在这一页开回来。", "\(e.appName) no longer starts by itself. You can turn it back on here.")
        }
        return (keys, final.filter { $0.action == .clean })
    }

    /// 开回来。只恢复设置、下次开机生效，不当场把它拉起来
    /// keys：只开这几项（撤销用）。不给时，常新关过的只开关过的那几项，它自己本来就关着的不碰
    func turnOnStartup(_ l: [StartupOwner], keys: Set<String>? = nil) async {
        guard let f = l.first else { return }
        rememberStartup(Set(l.map(\.id)))
        let ours = StartupLog.turnedOff(startupLog).labels
        let items = l.flatMap { w -> [StartupItem] in
            if let keys { return w.reopenable.filter { keys.contains($0.key) } }
            let mine = w.reopenable.filter { ours.contains($0.label) }
            return mine.isEmpty ? w.reopenable : mine
        }
        await turnOnStartup(labels: Set(items.map(\.label)), name: startupName(f), path: f.path ?? "", owners: l)
    }

    func turnOnStartup(labels: Set<String>, name: String, path: String, owners: [StartupOwner] = []) async {
        guard !startupBusy else { return }
        startupBusy = true
        defer { startupBusy = false }
        let items = startup.items.filter { $0.reopenable && labels.contains($0.label) }
        // 已经在别处开回了的：把记录对上，不说「没开成」
        let already = labels.intersection(startup.onLabels)
        if !already.isEmpty { StartupLog.shared.markUndone(labels: already); startupLog = StartupLog.shared.all() }
        let ops = StartupStore.systemOps(items, on: true)
        await Task.detached(priority: .userInitiated) {
            for i in items where !i.system { _ = StartupStore.turnOn(i, loadNow: false) }
            if !ops.isEmpty { _ = PasswordFree.quiet(ops) }
        }.value
        await refreshStartupAgain()
        // 随 App 带着的开回后要到下次登录才登记，这时读不到「开着」，不再是「常新关着」就算成了
        let still = Set(startup.items.filter { $0.state == .offHere }.map(\.key))
        let doneItems = items.filter { startup.onKeys.contains($0.key) || ($0.kind == .embedded && !still.contains($0.key)) }
        let failed = Set(items.map(\.key)).subtracting(doneItems.map(\.key))
        // 同名的几项里还有没开成的，记录先不销
        let done = Set(doneItems.map(\.label)).subtracting(items.filter { failed.contains($0.key) }.map(\.label))
        if !done.isEmpty {
            StartupLog.shared.markUndone(labels: done)
            let each = owners.isEmpty ? [(name, path, Array(done))] : owners.map { w in (startupName(w), w.path ?? "", w.reopenable.map(\.label).filter(done.contains)) }
            StartupLog.shared.add(each.filter { !$0.2.isEmpty }.map { StartupEntry(action: .on, appName: $0.0, path: $0.1, labels: $0.2) })
            startupLog = StartupLog.shared.all()
        }
        startupBack = StartupLog.cameBack(startupLog, on: startup.onLabels)
        Telemetry.shared.track(.startupChange(action: "on", apps: done.isEmpty ? 0 : max(1, owners.count), items: doneItems.count, refused: items.count - doneItems.count, atLoginLeft: atLoginCount))
        notice = !failed.isEmpty && !doneItems.isEmpty
            ? L10n.t("有 \(failed.count) 项没开回来，其余的下次开机生效。系统级的要输一次管理员密码。", "\(failed.count) couldn’t be turned back on; the rest take effect the next time you log in. System-level items need your administrator password once.")
            : done.isEmpty && already.isEmpty
            ? L10n.t("没开成。可以到系统设置的「\(StartupNames.pane)」里看它的开关。", "Couldn’t turn it on. Check its switch in System Settings under \(StartupNames.pane).")
            : owners.count > 1 ? L10n.t("\(owners.count) 个 App 都开回了，下次开机会自己启动。", "\(owners.count) apps are back on and start by themselves the next time you log in.")
            : L10n.t("\(name) 下次开机会自己启动。", "\(name) starts by itself the next time you log in.")
    }

    /// 记录里的「开回」「放回」
    func undoStartup(_ e: StartupEntry) async {
        if e.action == .clean {
            let moved = e.moved
            let ok = await Task.detached { StartupStore.putBack(moved) }.value
            if ok { StartupLog.shared.markUndone(labels: Set(e.labels)); startupLog = StartupLog.shared.all() }
            await refreshStartupAgain()
            notice = ok ? L10n.t("\(e.appName) 的启动文件已放回原处，下次开机生效。", "\(e.appName)’s startup file is back and takes effect the next time you log in.")
                        : L10n.t("没放回：原处已经有同名的文件，或者备份不在了。", "Not put back: a file with that name is already there, or the backup is gone.")
        } else {
            await refreshStartupAgain()
            await turnOnStartup(labels: Set(e.labels), name: e.appName, path: e.path)
        }
    }

    /// 动作做完要的是最新状态：正好有一次在读的，等它读完再读一遍
    private func refreshStartupAgain() async {
        while loadingStartup { try? await Task.sleep(nanoseconds: 50_000_000) }
        await refreshStartup()
    }

    /// 显示名：认得出是哪个 App 的用本地化名字
    func startupName(_ w: StartupOwner) -> String {
        guard w.kind == .app, let p = w.path else { return w.title }
        return results.first { $0.app.path == p }.map { displayName($0.app) } ?? PermissionsPage.fileName(p)
    }

    /// 出图核对用：把前几个能关的说成很久没打开，再加一个 App 已经不在的
    static func fakeStartup(_ o: StartupOverview, _ used: [String: Date]) -> (StartupOverview, [String: Date]) {
        var o = o, used = used
        let picks = o.owners.filter { $0.kind == .app && $0.caution == nil && $0.startsAtLogin && !$0.title.contains("Freshen") }.prefix(6)
        for (n, w) in picks.enumerated() {
            guard let p = w.path, let k = o.owners.firstIndex(where: { $0.id == w.id }) else { continue }
            used[p] = Date().addingTimeInterval(-Double(45 + n * 70) * 86400)
            o.owners[k].items = [StartupItem(label: "sample.\(n)", kind: .agent, when: .login, state: .on, plist: "/x", pid: n == 1 ? 9 : nil)]
        }
        o.owners.append(StartupOwner(id: "gone:sample", kind: .gone, path: nil, title: "Old Notes",
                                     items: [StartupItem(label: "com.oldnotes.helper", kind: .agent, when: .login, state: .on, plist: NSHomeDirectory() + "/Library/LaunchAgents/com.oldnotes.helper.plist", broken: true)]))
        return (o, used)
    }
}
