import SwiftUI
import AppKit
import UpkeepCore

// 「这台 Mac」点开一张大卡以后（第二十七轮，12-24 作者「功能是对的，但是设计和交互还要再改一改」
// 「你现在横平的排列在这里，既不美观也不有用」）：整页只讲这一类，全是真实图标，不出一行行的「收回…」。
// 启动、权限、卸载同一个手势：点图标打勾，底下一个按钮一次做完。更新里没装上的要讲原因，仍是一行一个。

struct MacDetail: View {
    @EnvironmentObject var model: Model
    let part: HomePage
    @Binding var picks: MacPicks
    let go: (HomePage) -> Void
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    /// 点了「还有 N 个」、就地展开的那几张卡
    @State private var expanded: Set<String> = []

    var body: some View {
        ScrollView {
            Group {
                switch part {
                case .startup: startup
                case .permissions: permissions
                case .uninstall: uninstall
                default: updates
                }
            }
            .padding(.horizontal, 44).padding(.top, 14).padding(.bottom, 32)
            .frame(maxWidth: 1200, alignment: .leading).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        .sheet(item: $model.uninstallBatch) { b in BatchUninstallSheet(batch: b, onDone: { picks.apps.subtract($0) }).environmentObject(model) }
        // 收回了的勾一起去掉，以后再允许时不会自己带着勾
        .onChange(of: model.permissions.apps) { _, _ in
            if model.permissionAccess == .ready { picks.caps = Dictionary(revoking.map { ($0.path, $0.caps) }, uniquingKeysWith: { a, _ in a }) }
        }
        // 清单还没算好就走开了，不在别处突然弹出来
        .onDisappear { model.uninstallAsk?.cancel(); model.uninstallAsk = nil }
    }

    // MARK: 底下那一条：勾了几个，一次做完

    @ViewBuilder var bar: some View {
        switch part {
        case .startup:
            let l = startupPicked, off = l.filter(isOn), on = l.filter { !isOn($0) }
            if l.isEmpty, startupLocked {
                if model.startupBusy, !model.freshBusy { strip(L10n.t("正在改…", "Applying…"), "", busy: true) {} clear: {} }
            } else if !l.isEmpty, !model.freshBusy {
                strip(on.isEmpty ? L10n.t("关掉 \(off.count) 个", "Turn Off \(off.count)") : off.isEmpty ? L10n.t("开回 \(on.count) 个", "Turn On \(on.count)")
                        : L10n.t("关掉 \(off.count) 个，开回 \(on.count) 个", "Turn Off \(off.count), Turn On \(on.count)"),
                      off.contains { $0.caution != nil } ? L10n.t("里面有安全、网络或同步一类的，关掉后要自己打开才能用。", "Includes security, network or sync apps. You’ll have to open those yourself.")
                        : L10n.t("关掉的要用时照常打开，随时能开回来。", "Open them whenever you need to, and turn them back on anytime."),
                      busy: startupLocked) {
                    Task {
                        var failed: String?
                        if !off.isEmpty {
                            await model.turnOffStartup(off)
                            // 取消了密码的那几个还开着：不算挑过，勾也留着，再点一次就行
                            let left = Set(model.startup.owners.filter { isOn($0) && !model.startupTodo($0).isEmpty }.map(\.id))
                            let done = off.map(\.id).filter { !left.contains($0) }
                            model.rememberStartup(Set(done))
                            withAnimation(.snappy(duration: 0.3)) { for id in done { picks.startup[id] = nil } }
                            if done.count < off.count { failed = model.notice }
                        }
                        if !on.isEmpty {
                            await model.turnOnStartup(on)
                            withAnimation(.snappy(duration: 0.3)) { 
                                // 没开成的还是「常新关着」，勾留着
                                let held = Set(model.startup.owners.filter { w in !isOn(w) && w.items.contains { $0.state == .offHere } }.map(\.id))
                                for w in on where !held.contains(w.id) { picks.startup[w.id] = nil }
                            }
                            if let failed { model.notice = [failed, model.notice].compactMap { $0 }.joined(separator: "\n") }
                        }
                    }
                } clear: { picks.startup = [:] }
            }
        case .permissions:
            let l = revoking, n = l.reduce(0) { $0 + $1.caps.count }
            if n > 0 {
                strip(L10n.t("收回 \(n) 项…", "Take Back \(n)…"), L10n.t("涉及 \(l.count) 个 App。以后真要用，可以再允许。", "Apps affected: \(l.count). You can allow them again later."), busy: false) { model.revokeAsk = RevokeAsk(items: l) } clear: { picks.caps = [:] }
            }
        case .uninstall:
            let sel = model.idleApps.filter { picks.apps.contains($0.id) }
            if let u = model.uninstalling {
                strip(L10n.t("正在卸载 \(u.done) / \(u.total)", "Uninstalling \(u.done) / \(u.total)"), "", busy: true) {} clear: {}
            } else if !sel.isEmpty {
                let size = Fmt.bytes(sel.reduce(Int64(0)) { $0 + model.appSize($1) })
                strip(L10n.t("卸载 \(sel.count) 个…", "Uninstall \(sel.count)…"), L10n.t("能腾出 \(size) 以上。设置和缓存一起移走，3 天内能撤销。", "Frees \(size)+. Settings and caches go too, and you can undo it for 3 days."), busy: updating(sel)) { model.askUninstall(sel) } clear: { picks.apps = [] }
            }
        default: EmptyView()
        }
    }

    func strip(_ button: String, _ note: String, busy: Bool, _ act: @escaping () -> Void, clear: @escaping () -> Void) -> some View {
        HStack(spacing: 18) {
            if busy { ProgressView().controlSize(.small) }
            if !note.isEmpty { Text(note).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if !busy { link(L10n.t("全不选", "Deselect All")) { withAnimation(.snappy(duration: 0.2)) { clear() } } }
            Button(action: act) { Text(button).monospacedDigit().padding(.vertical, 4) }.buttonStyle(PillStyle(prominent: true)).fixedSize().disabled(busy)
        }
        .padding(.leading, 24).padding(.trailing, 9).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(UP.dynamic(light: 0xFFFFFF, dark: 0x303030)).shadow(color: .black.opacity(0.22), radius: 18, y: 6))
        .padding(.horizontal, 36).padding(.top, 8).padding(.bottom, 20).frame(maxWidth: .infinity)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: 更新

    @ViewBuilder var updates: some View {
        let b = UpdateBuckets(model, query: "")
        let ready = b.ready, bad = b.decide + b.failed, look = b.major + b.fresh
        let why = Dictionary(bad.map { ($0.0.result.id, $0.1) }, uniquingKeysWith: { a, _ in a })
        let store = model.appStoreUpdates.map { AppStoreItem(r: $0.0, info: $0.1) }, site = model.siteUpdates.map { AppStoreItem(r: $0.0, info: $0.1) }
        let waiting = model.waitingForQuit
        section(.updates, L10n.t("更新", "Updates"), updatesState(bad.isEmpty && look.isEmpty && store.isEmpty && site.isEmpty)) {
            if !ready.isEmpty {
                card("ready", L10n.t("可以更新", "Ready"), ready, id: \.result.id, limit: 4) {
                    if ready.count > 1, model.selectedUpdates.count == ready.count, !model.installingAll, !model.freshBusy {
                        link(L10n.t("全部更新", "Update All")) { model.ui(.install_selected); Task { await model.installSafe() } }
                    }
                } row: { u in
                    UpdateLine(u: u, ask: ask, allow: allow, iconSize: 28)
                }
                .padding(.bottom, 14)
            }
            // 原因和按钮都长，自己占一整行
            if !bad.isEmpty {
                card("failed", L10n.t("没装上", "Couldn’t Update"), bad.map(\.0), id: \.result.id, limit: 4) { EmptyView() } row: { u in
                    UpdateLine(u: u, ask: ask, allow: allow, reason: why[u.result.id], iconSize: 28)
                }
                .padding(.bottom, 14)
            }
            cards([
                waiting.isEmpty ? nil : card("waiting", L10n.t("等你退出", "Waiting for You to Quit"), waiting, id: \.id, limit: 4) {
                    link(L10n.t("全部退出并更新", "Quit All & Update")) { model.ui(.quit_and_install); model.quitPendingAndInstall() }
                } row: { r in line(r.app.path, model.displayName(r.app), L10n.t("退出后更新", "Updates after you quit")) { EmptyView() } },
                look.isEmpty ? nil : card("look", L10n.t("要你看一眼", "Needs a Look"), look, id: \.result.id, limit: 4) { EmptyView() } row: { u in
                    UpdateLine(u: u, ask: ask, allow: allow, iconSize: 28)
                },
            ])
            if !store.isEmpty {
                wall(L10n.t("App Store 的更新", "App Store Updates"), store.count) {
                    link(L10n.t("在 App Store 全部更新", "Update All in App Store")) { model.ui(.app_store_all); model.openAppStore(nil) }
                } content: {
                    ForEach(store, id: \.id) { i in
                        IconPick(path: i.r.app.path, name: model.displayName(i.r.app), note: i.info.version, hint: L10n.t("打开", "Open")) { model.ui(.app_store_one); model.openAppStore(i.info.storeURL) }
                    }
                }
                .padding(.top, 14)
            }
            if !site.isEmpty {
                wall(L10n.t("到官网更新", "Update from the Developer’s Site"), site.count) { EmptyView() } content: {
                    ForEach(site, id: \.id) { i in
                        IconPick(path: i.r.app.path, name: model.displayName(i.r.app), note: i.info.version, hint: L10n.t("打开官网", "Open Its Site")) { if let u = i.info.homepage { model.ui(.open_site); NSWorkspace.shared.open(u) } }
                    }
                }
                .padding(.top, 14)
            }
        }
    }

    func updatesState(_ clear: Bool) -> String? {
        if model.results.isEmpty || model.lastChecked == nil { return L10n.t("正在检查…", "Checking…") }
        if model.pendingCount == 0, !clear { return L10n.t("这些要你看过再装", "These need a look from you") }
        return model.pendingCount > 0 ? L10n.t("\(model.pendingCount) 个 App 有新版本", "\(model.pendingCount) apps have updates") : L10n.t("能装的都装好了", "All caught up")
    }

    // MARK: 启动：左边是跟着开机启动的，右边是不启动的

    func isOn(_ w: StartupOwner) -> Bool { !model.startupHeldOff(w) && (w.startsAtLogin || w.scheduled || (w.kind == .gone && w.isOn)) }
    /// 勾的时候记下是要关还是要开；后来在别处已经改过的、改不了的，不再算数，免得「关掉」变成「开回」
    var startupPicked: [StartupOwner] { model.startup.owners.filter { w in picks.startup[w.id].map { $0 == isOn(w) && canSwitch(w) } ?? false } }
    func canSwitch(_ w: StartupOwner) -> Bool { isOn(w) ? !model.startupTodo(w).isEmpty : !w.reopenable.isEmpty }
    /// 焕新做到一半，不在这里又开回来
    var startupLocked: Bool { model.startupBusy || model.freshBusy }

    @ViewBuilder var startup: some View {
        let all = model.startup.owners.filter { $0.kind != .script }
        let on = all.filter { $0.startsAtLogin || ($0.kind == .gone && $0.isOn) }
        let free = on.filter { $0.caution == nil && !model.isSelf($0) }.sorted { rank($0) > rank($1) }
        let keep = on.filter { $0.caution != nil || model.isSelf($0) }
        // 口径同启动页的「开机不启动」：定时跑的关掉以后也在这里，当场能开回
        let off = all.filter { w in (w.kind != .gone || !w.isOn) && (model.startupHeldOff(w) || !w.startsAtLogin && !w.scheduled && w.items.contains { !$0.isOn && $0.when != .onDemand }) }
        let timed = all.filter { $0.kind != .gone && !$0.startsAtLogin && $0.scheduled && !model.startupHeldOff($0) }
        section(.startup, L10n.t("启动", "Startup"), !model.startupLoaded ? L10n.t("正在看开机时会启动什么…", "Checking what starts with this Mac…")
                : model.atLoginCount == 0 ? L10n.t("开机没有 App 跟着启动", "No apps start with this Mac")
                : L10n.t("开机有 \(model.atLoginCount) 个 App 跟着启动。点图标挑几个，底下一次改完。", "Apps that start with this Mac: \(model.atLoginCount). Click icons to choose, then change them all at once.")) {
            VStack(spacing: 30) {
                starters(L10n.t("可以关", "Fine to Turn Off"), free)
                starters(L10n.t("关掉会影响使用", "Turning Off Has Side Effects"), keep)
                starters(L10n.t("已经关掉", "Turned Off"), off)
                starters(L10n.t("不随开机启动，定时在后台运行", "Runs on a Schedule"), timed)
            }
        }
    }

    /// 已经删掉的、关过又自己开的、很久没打开的排前面
    func rank(_ w: StartupOwner) -> Int { w.kind == .gone ? 100_000 : model.isStartupBack(w) ? 50_000 : model.isStartupIdle(w) ? model.startupIdleDays(w) ?? 0 : 0 }

    @ViewBuilder func starters(_ title: String, _ l: [StartupOwner]) -> some View {
        if !l.isEmpty {
            wall(title, l.count) { EmptyView() } content: {
                ForEach(l, id: \.id) { w in
                    let on = isOn(w), can = canSwitch(w)
                    IconPick(path: w.path ?? "", name: model.startupName(w), note: StartupPage.note(w, model), kind: w.kind,
                             warn: w.kind == .gone || model.isStartupBack(w) || model.isStartupIdle(w), picked: can ? picks.startup[w.id] == on : nil, fades: on,
                             hint: can ? (on ? L10n.t("关掉", "Turn Off") : L10n.t("开回", "Turn On")) : w.kind == .gone ? nil : L10n.t("去系统设置", "Open Settings")) {
                        if can { picks.startup[w.id] = picks.startup[w.id] == on ? nil : on } else if w.kind != .gone { model.openLoginSettings() }
                    }
                }
            }
            .disabled(startupLocked)
        }
    }

    // MARK: 权限：四样各一面图标

    /// 勾着而且现在还开着的，按 App 合起来
    var revoking: [(path: String, name: String, caps: Set<Capability>)] {
        picks.caps.compactMap { path, caps in
            let c = caps.intersection(model.permissions.apps[path]?.held ?? [])
            return c.isEmpty ? nil : (path, model.permissionName(path), c)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @ViewBuilder var permissions: some View {
        let ready = model.permissionAccess == .ready
        section(.permissions, L10n.t("权限", "Permissions"), !ready ? nil
                : L10n.t("\(model.holdingCount) 个 App 有这几样权限。点图标挑出不该有的，底下一次收回。", "Apps with these permissions: \(model.holdingCount). Click the ones that shouldn’t have them, then take them back at once.")) {
            if ready {
                VStack(spacing: 30) {
                    ForEach(Capability.ordered.filter(model.permissions.readable.contains), id: \.self) { c in holders(c) }
                }
            } else if model.permissionAccess == .unknown, UserDefaults.standard.bool(forKey: Model.permissionsReadyKey) {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L10n.t("正在读这台 Mac 上的权限…", "Reading permissions on this Mac…")).font(UP.body).foregroundStyle(.secondary) }
            } else {
                HStack(spacing: 16) {
                    Text(L10n.t("看屏幕、控制电脑、读所有文件、记录键盘，各有哪些 App。允许常新读系统的权限清单，就能在这里列出来、直接收回。", "See which apps can view the screen, control this Mac, read all files or record keystrokes. Let Freshen read the system’s permission list to show them here and take them back."))
                        .font(UP.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Button(L10n.t("去允许", "Open Settings")) { go(.permissions) }.buttonStyle(PillStyle()).fixedSize()
                }
                .padding(16).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
            }
        }
    }

    func holders(_ c: Capability) -> some View {
        let l = model.holders(of: [c])
        return wall(c.title, l.count) { EmptyView() } content: {
            ForEach(l, id: \.path) { h in
                // 常新自己靠「读所有文件」读这张名单，收回会让这一页空掉，不让勾
                let me = h.path == Bundle.main.bundlePath || h.path.hasSuffix("/Freshen.app")
                IconPick(path: h.path, name: h.name, note: model.usedText(h.path), warn: h.idle >= 0,
                         picked: me ? nil : picks.caps[h.path]?.contains(c) ?? false, hint: me ? nil : L10n.t("收回", "Take Back")) {
                    if !me { picks.caps[h.path, default: []].formSymmetricDifference([c]) }
                }
            }
        }
    }

    // MARK: 卸载

    @ViewBuilder var uninstall: some View {
        let old = model.idleApps
        let days = Dictionary(old.map { ($0.id, model.footprints[$0.app.path]?.idleDays() ?? 0) }, uniquingKeysWith: { a, _ in a })
        let size = Fmt.bytes(old.reduce(Int64(0)) { $0 + model.appSize($1) })
        section(.uninstall, L10n.t("卸载", "Uninstall"), model.footprints.isEmpty ? L10n.t("正在看哪些很久没打开…", "Checking which apps you haven’t opened…")
                : old.isEmpty ? L10n.t("没有很久没打开的 App", "No apps left unopened for months")
                : L10n.t("\(old.count) 个 App 3 个月以上没打开，占着 \(size)。点图标挑几个，底下一次卸掉。", "Apps not opened in 3+ months: \(old.count), taking up \(size). Click icons to choose, then uninstall them at once.")) {
            VStack(spacing: 30) {
                olds(L10n.t("1 年以上没打开", "Not Opened in Over a Year"), old.filter { (days[$0.id] ?? 0) >= 365 }, days)
                olds(L10n.t("3 个月以上没打开", "Not Opened in 3+ Months"), old.filter { (days[$0.id] ?? 0) < 365 }, days)
            }
        }
    }

    @ViewBuilder func olds(_ title: String, _ l: [CheckResult], _ days: [String: Int]) -> some View {
        let ids = Set(l.map(\.id)), all = ids.isSubset(of: picks.apps)
        if !l.isEmpty {
            wall(title, l.count) {
                link(all ? L10n.t("这组不选", "Deselect Group") : L10n.t("这组全选", "Select Group")) { withAnimation(.snappy(duration: 0.2)) { if all { picks.apps.subtract(ids) } else { picks.apps.formUnion(ids) } } }
            } content: {
                ForEach(l) { r in
                    IconPick(path: r.app.path, name: model.displayName(r.app), note: Fmt.bytes(model.appSize(r)), picked: picks.apps.contains(r.id), hint: UninstallPage.lastUsedText(days[r.id])) { picks.apps.formSymmetricDifference([r.id]) }
                }
            }
        }
    }

    /// 正在换新版本的不能同时卸
    func updating(_ sel: [CheckResult]) -> Bool {
        model.freshBusy || model.installingAll || sel.contains { if case .working = model.rowStates[$0.id] { return true } else { return false } }
    }

    // MARK: 标题、图标墙、卡、行

    func section<C: View>(_ page: HomePage, _ name: String, _ state: String?, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(name).font(.system(size: 40, weight: .semibold)).tracking(-0.6)
                    if let state { Text(state).font(.system(size: 15)).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
                    link(L10n.t("完整清单", "Full List")) { go(page) }
                }
                Spacer(minLength: 12)
                MacPicture().frame(width: 210, height: 126)
            }
            VStack(alignment: .leading, spacing: 0) { content() }.padding(.top, 22)
        }
    }

    func wall<H: View, C: View>(_ title: String, _ n: Int, @ViewBuilder _ trailing: () -> H, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(title).font(.system(size: 18, weight: .semibold))
                Text("\(n)").font(.system(size: 18)).foregroundStyle(.secondary).monospacedDigit()
                Spacer(minLength: 8)
                trailing()
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 130), spacing: 6, alignment: .top)], alignment: .leading, spacing: 8, content: content)
                .padding(.horizontal, -18)   // 图标在格子里居中，往外挪一点，第一个和标题对齐
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// 两列，同一行的两张一样高
    @ViewBuilder func cards(_ l: [AnyView?]) -> some View {
        let l = l.compactMap { $0 }
        VStack(spacing: 30) {
            ForEach(Array(stride(from: 0, to: l.count, by: 2)), id: \.self) { i in
                HStack(alignment: .top, spacing: 14) {
                    l[i]
                    if i + 1 < l.count { l[i + 1] } else if l.count > 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func card<T, H: View, R: View>(_ key: String, _ title: String, _ items: [T], id: KeyPath<T, String>, limit: Int, keep: Set<String> = [], empty: String? = nil,
                                   @ViewBuilder _ trailing: () -> H, @ViewBuilder row: @escaping (T) -> R) -> AnyView {
        let shown = expanded.contains(key) || items.count <= limit + 1 ? items
            : items.enumerated().filter { $0.offset < limit || keep.contains($0.element[keyPath: id]) }.map(\.element)   // 勾上的一直看得到
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                if !items.isEmpty { Text("\(items.count)").font(.system(size: 13.5)).foregroundStyle(.secondary).monospacedDigit() }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 5)
            if items.isEmpty, let empty { Text(empty).font(UP.small).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 8) }
            ForEach(shown.indices.map { (key: shown[$0][keyPath: id], i: $0) }, id: \.key) { k in row(shown[k.i]) }
            if shown.count < items.count {
                link(L10n.t("还有 \(items.count - shown.count) 个", "\(items.count - shown.count) more")) { withAnimation(.snappy(duration: 0.25)) { _ = expanded.insert(key) } }
                    .padding(.horizontal, 14).padding(.vertical, 8)
            }
            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035))))
    }

    func line<A: View>(_ path: String, _ name: String, _ note: String, warn: Bool = false, kind: StartupOwner.Kind = .app, @ViewBuilder _ action: () -> A) -> some View {
        HStack(spacing: 11) {
            StartupIcon(path: path, size: 28, kind: kind)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                if !note.isEmpty { Text(note).font(UP.tiny).foregroundStyle(warn ? UP.warning : .secondary).lineLimit(1).monospacedDigit() }
            }
            Spacer(minLength: 10)
            action()
        }
        .frame(minHeight: 32).padding(.horizontal, 14).padding(.vertical, 5)
    }

    func link(_ t: String, _ act: @escaping () -> Void) -> some View { Button(t, action: act).buttonStyle(UPLink()).font(UP.small).fixedSize() }
}

/// 点开的几页里勾了哪些；在「这台 Mac」和里面几页之间来回，勾选还在
struct MacPicks {
    /// 值是勾的那一刻它开着没有
    var startup: [String: Bool] = [:]
    var apps: Set<String> = []
    var caps: [String: Set<Capability>] = [:]
}

/// 一个图标加名字。picked 有值就能勾；鼠标放上去，小字换成点下去会怎样
struct IconPick: View {
    let path: String, name: String, note: String
    var kind: StartupOwner.Kind = .app
    var warn = false
    var picked: Bool?
    /// 勾上是要拿掉的，图标变淡；要开回来的不变
    var fades = true
    var hint: String?
    var tap: () -> Void
    @State private var hover = false

    var body: some View {
        let on = picked == true
        Button { withAnimation(.snappy(duration: 0.18)) { tap() } } label: {
            VStack(spacing: 5) {
                StartupIcon(path: path, size: 64, kind: kind).opacity(on && fades ? 0.42 : 1).scaleEffect(hover && hint != nil ? 1.05 : 1)
                    .overlay(alignment: .topTrailing) {
                        if on {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 22, height: 22).background(Circle().fill(UP.accent)).overlay(Circle().strokeBorder(UP.panel, lineWidth: 1.5)).offset(x: 6, y: -5)
                                .transition(.scale(scale: 0.3).combined(with: .opacity))
                        }
                    }
                Text(name).font(UP.small).lineLimit(1).truncationMode(.middle)
                Text((hover || on) && hint != nil ? hint! : note.isEmpty ? " " : note).font(UP.tiny).lineLimit(1)
                    .foregroundStyle((hover || on) && hint != nil ? UP.accent : warn ? UP.warning : .secondary)
            }
            .padding(.vertical, 8).padding(.horizontal, 4).frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }.help(name + (note.isEmpty ? "" : "\n" + note))
        .accessibilityLabel(name).accessibilityValue(note).accessibilityHint(hint ?? "").accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - 首页大卡和点开的几页共用的口径

extension Model {
    /// 很久没打开、能卸的，占得多的在前
    var idleApps: [CheckResult] {
        libraryApps.filter { Installer.canUninstall($0.app) && !runningApps.contains($0.app.path) && (footprints[$0.app.path]?.idleDays() ?? 0) >= AppFootprint.idleThreshold }
            .sorted { appSize($0) > appSize($1) }
    }
    func appSize(_ r: CheckResult) -> Int64 { footprints[r.app.path]?.bytes ?? 0 }
    func permissionName(_ path: String) -> String { results.first { $0.app.path == path }.map { displayName($0.app) } ?? PermissionsPage.fileName(path) }
    func usedText(_ path: String) -> String { runningApps.contains(path) ? L10n.t("正在运行", "Running") : UninstallPage.lastUsedText(idleDays(path)) }

    struct Holder { let path: String, name: String, idle: Int, caps: Int }
    /// 有这几样权限的 App，很久没打开的排前面，其余按名字
    func holders(of caps: Set<Capability>) -> [Holder] {
        let names = Dictionary(results.map { ($0.app.path, $0.app) }, uniquingKeysWith: { a, _ in a })
        var l: [Holder] = []
        for (path, p) in permissions.apps {
            let n = p.held.intersection(caps).count
            guard n > 0 else { continue }
            l.append(Holder(path: path, name: names[path].map { displayName($0) } ?? PermissionsPage.fileName(path), idle: isIdle(path) ? idleDays(path) ?? 0 : -1, caps: n))
        }
        return l.sorted { a, b in a.idle == b.idle ? a.name.localizedStandardCompare(b.name) == .orderedAscending : a.idle > b.idle }
    }
}
