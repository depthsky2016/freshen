import SwiftUI
import AppKit
import UpkeepCore

// 侧栏里点开一个模块以后（第三十三轮 A，12-26 作者「你要让用户看起来能够有一个比较完整的功能模块体验」）。
// 七个模块同一副骨架：左上模块图标和一句说清现状的话，右上一个按钮和一句让人放心的话，这一条不跟着滚；下面是各自的画面，看形状就知道在讲哪一件事。
// 启动、权限、卸载、运行、空间同一个手势：点一下打勾，右上角的按钮一次做完。

struct MacDetail: View {
    @EnvironmentObject var model: Model
    let part: HomePage
    @Binding var picks: MacPicks
    /// 窗口矮：标题小一号，画面压低
    let compact: Bool
    /// 窗口窄：外语句子长，横着放不下的改成上下放
    let narrow: Bool
    let go: (HomePage) -> Void
    let ask: (Update) -> Void
    let allow: (Update) -> Void
    /// 点了「还有 N 个」、在下面展开的那几组
    @State var expanded: Set<String> = Set([Env.snapshotOpen].compactMap { $0 })

    var body: some View {
        Group {
            switch part {
            case .startup: startup
            case .permissions: permissions
            case .uninstall: uninstall
            case .speed: speed
            case .space: space
            case .system: system
            case .tools: tools
            case .addons: addonsPage
            default: updates
            }
        }
        .sheet(item: $model.uninstallBatch) { b in BatchUninstallSheet(batch: b, onDone: { picks.apps.subtract($0) }).environmentObject(model) }
        // 收回了的勾一起去掉，以后再允许时不会自己带着勾
        .onChange(of: model.permissions.apps) { _, _ in
            if model.permissionAccess == .ready { picks.caps = Dictionary(revoking.map { ($0.path, $0.caps) }, uniquingKeysWith: { a, _ in a }); dropWoken() }
        }
        .onChange(of: model.runningApps) { _, _ in dropWoken() }
        // 清单还没算好就走开了，不在别处突然弹出来
        .onDisappear { model.uninstallAsk?.cancel(); model.uninstallAsk = nil }
    }

    // MARK: 骨架

    /// title 一个数或一句结论；links 跟在副句后面的小字入口；act 右上角
    func stage<L: View, A: View, C: View>(_ title: String, _ sub: String?, @ViewBuilder links: () -> L, @ViewBuilder act: () -> A, @ViewBuilder content: @escaping (ScrollViewProxy) -> C) -> some View {
        let l = links(), a = act()
        let head = HStack(alignment: .center, spacing: 28) {
            HStack(alignment: .center, spacing: compact ? 12 : 16) {
                ModuleTile(part: part, size: part.object != nil ? (compact ? 64 : 104) : compact ? 44 : 60)
                VStack(alignment: .leading, spacing: compact ? 2 : 5) {
                    Text(title).font(.system(size: compact ? 25 : 32, weight: .bold)).tracking(-0.5).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
                        .accessibilityAddTraits(.isHeader)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        if let sub { Text(sub).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit().lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                        l
                    }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            a
        }
        .padding(.horizontal, 36).padding(.top, compact ? 8 : 26).padding(.bottom, 8)
        .frame(maxWidth: 1068, alignment: .leading).frame(maxWidth: .infinity)
        return ScrollViewReader { to in
          VStack(spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 26) { content(to) }
                    .padding(.horizontal, 36).padding(.top, compact ? 12 : 20).padding(.bottom, 24)
                    .frame(maxWidth: 1068, alignment: .leading).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)   // 一直显示滚动条的 Mac 上，它会把内容挤得和标题对不齐
            .fadesOut()
          }
        }
    }

    /// 右上角：一个按钮，底下一句让人放心的话。还没勾的时候按钮是淡的，那句话说怎么挑
    func act(_ button: String, _ note: String, on: Bool = true, busy: Bool = false, extra: (String, () -> Void)? = nil, clear: (() -> Void)? = nil, fill: (() -> Void)? = nil, _ run: @escaping () -> Void) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small).padding(.trailing, 4) }
                if let extra, on { Button(action: extra.1) { Text(extra.0).padding(.vertical, 8) }.buttonStyle(PillStyle()).fixedSize().disabled(busy) }
                Button(action: run) { Text(button).font(.system(size: 15.5, weight: .semibold)).monospacedDigit().padding(.horizontal, 6).padding(.vertical, compact ? 6 : 9).contentTransition(.numericText()) }
                    .buttonStyle(PillStyle(prominent: true)).fixedSize().disabled(!on || busy)
            }
            let foot = narrow && note.count > 24 ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 3)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            foot {
                if !note.isEmpty { Text(note).font(UP.small).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(4).fixedSize(horizontal: false, vertical: true) }
                if let fill, !busy { link(L10n.t("全选", "Select All")) { withAnimation(.snappy(duration: 0.2)) { fill() } } }
                if let clear, on, !busy { link(L10n.t("全不选", "Deselect All")) { withAnimation(.snappy(duration: 0.2)) { clear() } } }
            }
            .frame(minWidth: note.count > 24 ? (narrow ? 200 : 330) : nil, maxWidth: narrow ? 250 : 380, alignment: .trailing)   // 外语句子长，不让左边的副句把它挤没
        }
    }

    /// 浅灰底的一块
    func block<C: View>(_ pad: CGFloat = 24, @ViewBuilder _ c: () -> C) -> some View {
        c().padding(pad).frame(maxWidth: .infinity, alignment: .topLeading).plate(22)
    }

    /// 在下面展开一组，并滚过去；再点一下收起
    func toggle(_ key: String, _ to: ScrollViewProxy) {
        let on = !expanded.contains(key)
        withAnimation(.snappy(duration: 0.28)) { if on { expanded.insert(key) } else { expanded.remove(key) } }
        if on { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.snappy(duration: 0.35)) { to.scrollTo(key, anchor: UnitPoint(x: 0.5, y: 0.05)) } } }
    }

    /// 查完没有要做的：正中一句话，不留一大片空
    func calm(_ icon: String, _ text: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 38, weight: .regular)).foregroundStyle(UP.accent)
            Text(text).font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.vertical, compact ? 30 : 90)
    }

    // MARK: 更新：能换的一排大图标，由他挑的收在一块里，点哪类展开哪类

    @ViewBuilder var updatesAct: some View {
        let l = model.pickedUpdates, major = l.contains { $0.verdict.kind == .major }
        if model.installingAll, let b = model.batch {
            VStack(alignment: .trailing, spacing: 10) {
                HStack(spacing: 14) {
                    ProgressView(value: Double(b.done), total: Double(max(1, b.total))).frame(width: 170)
                    link(model.stopRequested ? L10n.t("正在停止", "Stopping") : L10n.t("停止", "Stop")) { model.stopRequested = true; model.ui(.stop) }.disabled(model.stopRequested)
                }
                Text(L10n.t("可以先去忙别的，关掉窗口也会接着做完。", "Feel free to do something else. It keeps going even if you close the window.")).font(UP.small).foregroundStyle(.secondary).multilineTextAlignment(.trailing).frame(maxWidth: 320, alignment: .trailing).fixedSize(horizontal: false, vertical: true)
            }
        } else if model.pendingCount + model.toConfirm.count > 0 {
            let left = UpdateBuckets(model, query: "").ready.filter { !model.isPicked($0) }
            act(l.isEmpty ? L10n.t("更新", "Update") : L10n.t("更新 \(l.count) 个", "Update \(l.count)"),
                l.isEmpty ? L10n.t("点图标打勾，一次装完", "Click icons to select, then install them all at once")
                    : major ? L10n.t("旧版本留 3 天，大版本留 14 天，随时退回", "Old versions are kept for 3 days, major ones for 14, so you can go back anytime")
                    : L10n.t("旧版本留 3 天，随时退回", "Old versions are kept for 3 days, so you can go back anytime"),
                on: !l.isEmpty && !model.freshBusy, clear: { model.pick(l, false) }, fill: left.isEmpty || model.freshBusy ? nil : { model.ui(.select_group); model.pick(left, true) }) { Task { await model.installPicked(l) } }
        }
    }

    struct Pile: Identifiable { let id: String, name: String, note: String, paths: [String]; var warn = false
        /// 里面勾了几个：收起来也看得到
        var picked = 0
    }

    @ViewBuilder var updates: some View {
        let b = UpdateBuckets(model, query: ""), bad = b.decide + b.failed
        // 正在装的这一批，装好的先留在原处打勾，整批做完再收走
        let done = model.installingAll ? model.allUpdates.filter { if case .done = model.rowStates[$0.result.id] { return true }; return false } : []
        let ready = b.ready + done.filter { $0.verdict.kind == .safe }, major = b.major + done.filter { $0.verdict.kind == .major }, fresh = b.fresh + done.filter { $0.verdict.kind == .newRelease }, bare = b.unsigned + done.filter { $0.verdict.kind == .unsigned }
        let why = Dictionary(bad.map { ($0.0.result.id, $0.1) }, uniquingKeysWith: { a, _ in a })
        let again = bad.map(\.0).filter { model.failKind($0) == .retry }
        let store = model.appStoreUpdates.map { AppStoreItem(r: $0.0, info: $0.1) }, site = model.siteUpdates.map { AppStoreItem(r: $0.0, info: $0.1) }
        let waiting = model.waitingForQuit
        let checking = model.results.isEmpty || model.lastChecked == nil, n = model.pendingCount
        let piles = [Pile(id: "major", name: L10n.t("大版本", "Major Versions"), note: L10n.t("旧版留 14 天", "Old versions kept 14 days"), paths: major.map(\.result.app.path), picked: major.filter(model.isPicked).count),
                     Pile(id: "fresh", name: L10n.t("刚发布", "Just Released"), note: L10n.t("满 3 天并到上面", "Joins the rest after 3 days"), paths: fresh.map(\.result.app.path), picked: fresh.filter(model.isPicked).count),
                     Pile(id: "unsigned", name: L10n.t("没有签名", "Unsigned"), note: L10n.t("你勾选了才装", "Only the ones you select"), paths: bare.map(\.result.app.path), picked: bare.filter(model.isPicked).count),
                     Pile(id: "site", name: L10n.t("手动更新", "Update by Hand"), note: L10n.t("打开它更新，或去官网", "Open them or get the installer"), paths: site.map(\.r.app.path)),
                     Pile(id: "store", name: "App Store", note: L10n.t("去 App Store 更新", "Update in the App Store"), paths: store.map(\.r.app.path)),
                     Pile(id: "failed", name: L10n.t("没装上", "Couldn’t Update"), note: L10n.t("看原因，换个办法装", "See why and what to do"), paths: bad.map(\.0.result.app.path), warn: true)].filter { !$0.paths.isEmpty }
        // 没有能直接换的，就把第一类打开
        let opened = piles.first { expanded.contains($0.id) }?.id ?? (ready.isEmpty && !expanded.contains("none") ? piles.first?.id : nil)
        stage(checking ? L10n.t("正在检查", "Checking") : model.installingAll ? L10n.t("正在更新 \(model.batch?.done ?? 0) / \(model.batch?.total ?? 0)", "Updating \(model.batch?.done ?? 0) of \(model.batch?.total ?? 0)")
                : n > 0 ? L10n.t("\(n) 个 App 有新版本", "App updates: \(n)") : model.offline ? L10n.t("没连上网", "Offline") : piles.isEmpty && waiting.isEmpty ? L10n.t("都是最新的", "All up to date") : L10n.t("能装的都装好了", "All caught up"),
              model.installingAll ? model.workingLine : checking ? nil : model.offline ? L10n.t("连上以后再查一次，就知道哪些 App 有新版本。", "Check again once you’re online to see which apps have updates.")
                : n > 0 ? L10n.t("装之前逐个核对是同一个开发者", "Each is checked to be from the same developer first") : piles.isEmpty ? L10n.t("有新版本会在这里提出来", "New versions will show up here") : L10n.t("剩下的由你挑", "The rest are up to you")) {
            link(L10n.t("完整清单", "Full List")) { go(.updates) }
        } act: { updatesAct } content: { to in
            if !waiting.isEmpty {
                wall(L10n.t("等你退出", "Waiting for You to Quit"), waiting.count, note: L10n.t("新版本已下载并核对，退出后换上", "Downloaded and checked; replaced after you quit")) {
                    link(L10n.t("全部退出并更新", "Quit All & Update")) { model.ui(.quit_and_install); model.quitPendingAndInstall() }
                } content: {
                    ForEach(waiting) { r in IconPick(path: r.app.path, name: model.displayName(r.app), note: "", hint: L10n.t("退出并更新", "Quit & Update")) { model.ui(.quit_and_install); model.quitAndInstall(r) } }
                }
            }
            if !ready.isEmpty { pickGrid(ready, size: ready.count > 18 ? 64 : 80) }
            else if checking { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 90) }
            else if piles.isEmpty, waiting.isEmpty { calm(model.offline ? "wifi.slash" : "checkmark.circle", model.offline ? L10n.t("这次没连上网络", "Couldn’t Connect") : L10n.t("装着的 App 都是最新的。", "Every app is up to date.")) }
            if !piles.isEmpty {
                block(20) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(L10n.t("由你挑", "Up to You")).font(.system(size: 19, weight: .semibold)).padding(.leading, 6)
                        HStack(alignment: .top, spacing: 6) {
                            ForEach(piles) { p in
                                PileButton(pile: p, among: piles.count, on: opened == p.id) {
                                    withAnimation(.snappy(duration: 0.28)) {
                                        let was = opened == p.id
                                        for q in piles { expanded.remove(q.id) }
                                        if was { expanded.insert("none") } else { expanded.remove("none"); expanded.insert(p.id) }
                                    }
                                    if opened != p.id { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.snappy(duration: 0.35)) { to.scrollTo("pile", anchor: .bottom) } } }
                                }
                            }
                        }
                        if let opened { pile(opened, major: major, fresh: fresh, bare: bare, bad: bad.map(\.0), why: why, again: again, store: store, site: site).padding(.horizontal, 6).padding(.top, 4).id("pile") }
                    }
                }
            }
        }
    }

    @ViewBuilder func pile(_ key: String, major: [Update], fresh: [Update], bare: [Update], bad: [Update], why: [String: String], again: [Update], store: [AppStoreItem], site: [AppStoreItem]) -> some View {
        switch key {
        case "major": VStack(alignment: .leading, spacing: 8) { line(L10n.t("可能要新的许可证，界面也可能变。鼠标停在图标上点 ⓘ 看更新说明。", "May need a new license or look different. Hover over an icon and click ⓘ for release notes.")) { groupLink(major) }; pickGrid(major) }
        case "fresh": VStack(alignment: .leading, spacing: 8) { line(L10n.t("发布不到 3 天。想早点用就勾上，不急的满 3 天会并到上面。", "Out for less than 3 days. Select any you want now; the rest move up after 3 days.")) { groupLink(fresh) }; pickGrid(fresh) }
        case "unsigned": VStack(alignment: .leading, spacing: 8) { line(UpdateCopy.unsignedNote) { groupLink(bare) }; pickGrid(bare) }
        case "site":
            VStack(alignment: .leading, spacing: 8) {
                line(L10n.t("常新拿不到它们的安装包。自己会更新的，点一下打开它；其余的在常新里打开官网，你点下载，剩下的由常新来。", "Freshen can’t get these installers. Click an app that updates itself to open it. For the rest, Freshen opens the site, you click the download, and Freshen does the rest.")) { EmptyView() }
                grid {
                    ForEach(site, id: \.id) { i in
                        IconPick(path: i.r.app.path, name: model.displayName(i.r.app), note: i.info.version, hint: model.handHint(i.r, i.info), state: model.rowStates[i.r.id] ?? .idle) { model.handSite(i.r, i.info) }
                            .contextMenu {
                                if i.info.selfUpdates == true { Button(L10n.t("从官网装…", "Install from Its Site…")) { model.openSite([(i.r, i.info)]) }; Divider() }
                                Button(L10n.t("跳过这一版", "Skip This Version")) { model.ignoreManual(i.r, i.info, .version) }
                                Button(L10n.t("不再更新这个 App", "Never Update This App")) { model.ignoreManual(i.r, i.info, .app) }
                            }
                    }
                }
            }
        case "store":
            VStack(alignment: .leading, spacing: 8) {
                line(L10n.t("这几个是从 App Store 装的，更新也在那里。", "These came from the App Store, so they update there.")) { link(L10n.t("在 App Store 全部更新", "Update All in App Store")) { model.ui(.app_store_all); model.openAppStore(nil) } }
                grid {
                    ForEach(store, id: \.id) { i in
                        IconPick(path: i.r.app.path, name: model.displayName(i.r.app), note: i.info.version, hint: L10n.t("打开", "Open")) { model.ui(.app_store_one); model.openAppStore(i.info.storeURL) }
                    }
                }
            }
        default:
            VStack(alignment: .leading, spacing: 4) {
                if again.count > 1 { link(L10n.t("能重试的全部再试一次", "Retry All That Can Be Retried")) { model.ui(.retry); Task { await model.installPicked(again) } } }
                ForEach(bad, id: \.result.id) { u in UpdateLine(u: u, ask: ask, allow: allow, reason: why[u.result.id], iconSize: 32) }
            }
            .padding(.horizontal, -14)
        }
    }
    func line<T: View>(_ note: String, @ViewBuilder _ trailing: () -> T) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) { Text(note).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 8); trailing() }
    }
    @ViewBuilder func groupLink(_ l: [Update]) -> some View {
        let every = l.allSatisfy(model.isPicked)
        if !(model.installingAll || model.freshBusy), l.count > 1 { group(every) { model.ui(.select_group); model.pick(l, !every) } }
    }

    /// 能装的：点图标打勾
    func pickGrid(_ l: [Update], size: CGFloat = 64) -> some View {
        let l = l.sorted { model.displayName($0.result.app).localizedStandardCompare(model.displayName($1.result.app)) == .orderedAscending }
        return grid(size) { ForEach(l, id: \.result.id) { u in UpdatePick(u: u, busy: model.installingAll || model.freshBusy, size: size) } }
    }

    // MARK: 启动：上面是开机就开着的，下面是这次要关掉的

    func isOn(_ w: StartupOwner) -> Bool { w.kind == .gone || !model.startupHeldOff(w) && (w.startsAtLogin || w.scheduled) }
    func canSwitch(_ w: StartupOwner) -> Bool { isOn(w) ? !model.startupTodo(w).isEmpty : !w.reopenable.isEmpty }
    /// 常新替他勾好的（和首页那个按钮同一批、同一份勾），加上他自己勾的。
    /// 自己勾的记着是要关还是要开；后来在别处已经改过的、改不了的，不再算数，免得「关掉」变成「开回」
    var startupPicked: [StartupOwner] {
        let offer = Set(model.startupToOffer.map(\.id))
        return model.startup.owners.filter { w in offer.contains(w.id) ? model.startupOff(w) : picks.startup[w.id].map { $0 == isOn(w) && canSwitch(w) } ?? false }
    }
    /// 焕新做到一半，不在这里又开回来
    var startupLocked: Bool { model.startupBusy || model.freshBusy }

    @ViewBuilder var startupAct: some View {
        let l = startupPicked, off = l.filter(isOn), on = l.filter { !isOn($0) }
        let gone = off.filter { $0.kind == .gone }.count, shut = off.count - gone
        if model.startupLoaded, !(l.isEmpty && model.startup.owners.isEmpty) {
            act(l.isEmpty ? L10n.t("关掉", "Turn Off")
                    : [shut > 0 ? L10n.t("关掉 \(shut) 个", "Turn Off \(shut)") : nil, on.isEmpty ? nil : L10n.t("开回 \(on.count) 个", "Turn On \(on.count)"), gone > 0 ? L10n.t("清掉 \(gone) 个", "Remove \(gone)") : nil].compactMap { $0 }.joined(separator: L10n.t("，", ", ")),
                l.isEmpty ? L10n.t("点图标打勾，一次改完", "Click icons to select, then change them all at once")
                    : shut + on.count == 0 ? L10n.t("清掉的是启动文件，App 早就不在了。想找回可以在「记录」里放回。", "These are startup files from apps you already deleted. You can put them back from History.")
                    : off.contains { $0.caution != nil } ? L10n.t("里面有安全、网络或同步一类的，关掉后要自己打开才能用。", "Includes security, network or sync apps. You’ll have to open those yourself.")
                    : L10n.t("随时能开回来", "Turn them back on anytime"),
                on: !l.isEmpty && !model.freshBusy, busy: startupLocked,
                clear: { picks.startup = [:]; for w in model.startupToOffer { model.startupChosen[w.id] = false } },
                fill: model.startupToOffer.contains { !model.startupOff($0) } ? { for w in model.startupToOffer { model.startupChosen[w.id] = true } } : nil) {
                Task {
                    var failed: String?
                    if !off.isEmpty {
                        await model.turnOffStartup(off)
                        // 取消了密码的那几个还开着：不算挑过，勾也留着，再点一次就行
                        let left = Set(model.startup.owners.filter { isOn($0) && !model.startupTodo($0).isEmpty }.map(\.id))
                        let done = off.map(\.id).filter { !left.contains($0) }
                        model.rememberStartup(Set(done))
                        withAnimation(.snappy(duration: 0.3)) { for id in done { picks.startup[id] = nil; model.startupChosen[id] = nil } }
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
            }
        }
    }

    @ViewBuilder var startup: some View {
        let all = model.startup.owners.filter { $0.kind != .script && $0.kind != .gone }, offer = model.startupToOffer, asked = Set(offer.map(\.id))
        // 关掉会影响使用的排前面，它们本来就该留着
        let stay = all.filter { $0.startsAtLogin && !asked.contains($0.id) && !model.startupHeldOff($0) }.sorted { ($0.caution != nil ? 1 : 0) > ($1.caution != nil ? 1 : 0) }
        let drop = offer.sorted { rank($0) > rank($1) }, ticked = drop.filter(model.startupOff).count
        // 删掉的 App 留下的、已经不启动但能替用户清走的
        let gone = model.startup.owners.filter { $0.kind == .gone && !asked.contains($0.id) && !model.startupTodo($0).isEmpty }
        // 口径同启动页的「开机不启动」：定时跑的关掉以后也在这里，当场能开回
        let off = all.filter { w in model.startupHeldOff(w) || !w.startsAtLogin && !w.scheduled && w.items.contains { !$0.isOn && $0.when != .onDemand } }
        let timed = all.filter { !$0.startsAtLogin && $0.scheduled && !model.startupHeldOff($0) }
        let folds: [(key: String, text: String, title: String, l: [StartupOwner])] = [
            ("timed", L10n.t("\(timed.count) 个定时在后台运行", "\(timed.count) run on a schedule"), L10n.t("不随开机启动，定时在后台运行", "Runs on a Schedule"), timed),
            ("off", L10n.t("\(off.count) 个已经关掉", "\(off.count) turned off"), L10n.t("已经关掉", "Turned Off"), off),
            ("gone", L10n.t("\(gone.count) 个是删掉的 App 留下的", "\(gone.count) left behind by deleted apps"), L10n.t("删掉的 App 留下的", "Left Behind by Deleted Apps"), gone)].filter { !$0.3.isEmpty }
        let n = model.atLoginCount
        stage(!model.startupLoaded ? L10n.t("正在看", "Checking") : n == 0 ? L10n.t("开机什么都不带", "Nothing at startup") : L10n.t("\(n) 个 App 跟着开机启动", "Apps opening at startup: \(n)"),
              !model.startupLoaded ? L10n.t("正在看开机时会启动什么…", "Checking what starts with this Mac…") : ticked > 0 ? L10n.t("建议关掉 \(ticked) 个，要用的时候再打开就行", "Turn off \(ticked), and open them when you need them") : !drop.isEmpty ? L10n.t("有 \(drop.count) 个可以关掉，点图标选上", "Could be turned off: \(drop.count). Click to select") : n > 0 ? L10n.t("都是你留下的，想关哪个点哪个", "You chose to keep these. Click any you want to turn off") : L10n.t("开机没有 App 跟着启动", "No apps start with this Mac")) {
            link(L10n.t("完整清单", "Full List")) { go(.startup) }
        } act: { startupAct } content: { to in
            if !drop.isEmpty { block { shelf(L10n.t("建议关掉", "Suggested to Turn Off"), L10n.t("已选 \(ticked) 个", "\(ticked) selected"), drop) } }
            if !stay.isEmpty { block { shelf(L10n.t("留着", "Keep"), L10n.t("\(stay.count) 个，想关的点一下", "\(stay.count). Click any to turn it off"), stay) } }
            if model.startupLoaded, stay.isEmpty, drop.isEmpty { calm("power", L10n.t("开机没有 App 跟着启动", "No apps start with this Mac")) }
            if !folds.isEmpty {
                HStack(spacing: 22) {
                    ForEach(folds, id: \.key) { f in
                        Button { toggle(f.key, to) } label: { HStack(spacing: 4) { Text(f.text).monospacedDigit(); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(expanded.contains(f.key) ? 180 : 0)) }.fixedSize() }
                            .buttonStyle(UPLink()).font(.system(size: 13))
                    }
                }
                .padding(.leading, 24)
                ForEach(folds.filter { expanded.contains($0.key) }, id: \.key) { f in
                    wall(f.title, f.l.count, note: f.key == "gone" ? L10n.t("App 已经不在，启动文件还留着，清掉就行。", "The apps are gone, but their startup files are still here. Safe to remove.") : nil) {
                        if f.key == "gone", f.l.count > 1 {
                            let every = f.l.allSatisfy { picks.startup[$0.id] == true }
                            group(every) { for w in f.l { picks.startup[w.id] = every ? nil : true } }
                        }
                    } content: { ForEach(f.l, id: \.id) { starter($0) } }
                    .padding(.horizontal, 24).id(f.key).disabled(startupLocked)
                }
            }
        }
    }

    /// 左边两行字，右边一排图标
    func shelf(_ title: String, _ note: String, _ l: [StartupOwner]) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 19, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Text(note).font(UP.body).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
            }
            .padding(.top, 8).frame(width: 158, alignment: .leading)
            grid(l.count > 12 ? 56 : 72, flush: false) { ForEach(l, id: \.id) { starter($0, size: l.count > 12 ? 56 : 72) } }
        }
        .disabled(startupLocked)
    }

    func starter(_ w: StartupOwner, size: CGFloat = 64) -> some View {
        let on = isOn(w), can = canSwitch(w), offered = model.startupToOffer.contains { $0.id == w.id }
        return IconPick(path: w.path ?? "", name: model.startupName(w), note: startupNote(w, on), kind: w.kind, size: size,
                 warn: on && (model.isStartupBack(w) || model.isStartupIdle(w)), picked: can ? (offered ? model.startupOff(w) : picks.startup[w.id] == on) : nil, fades: false,
                 hint: can ? (w.kind == .gone ? L10n.t("清掉", "Remove") : on ? L10n.t("关掉", "Turn Off") : L10n.t("开回", "Turn On")) : w.kind == .gone ? nil : on ? L10n.t("带我去关", "Show Me How") : L10n.t("带我去开", "Show Me How"), keepsNote: true) {
            if offered { model.startupChosen[w.id] = !model.startupOff(w) }
            else if can { picks.startup[w.id] = picks.startup[w.id] == on ? nil : on } else if w.kind != .gone { model.guideStartup([w], on: !on) }
        }
    }

    /// 关过又自己开的、很久没打开的排前面
    func rank(_ w: StartupOwner) -> Int { model.isStartupBack(w) ? 50_000 : model.isStartupIdle(w) ? model.startupIdleDays(w) ?? 0 : 0 }

    // MARK: 权限：四栏，每栏一样权限

    func isMe(_ path: String) -> Bool { path == Bundle.main.bundlePath || path.hasSuffix("/Freshen.app") }

    /// 勾着而且现在还开着的，按 App 合起来
    var revoking: [(path: String, name: String, caps: Set<Capability>)] {
        picks.caps.compactMap { path, caps in
            let c = caps.intersection(model.permissions.apps[path]?.held ?? [])
            return c.isEmpty ? nil : (path, model.permissionName(path), c)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @ViewBuilder var permissions: some View {
        let ready = model.permissionAccess == .ready, caps = Capability.ordered.filter { ready ? model.permissions.readable.contains($0) : Capability.systemLevel.contains($0) }
        let loading = model.permissionAccess == .unknown && UserDefaults.standard.bool(forKey: Model.permissionsReadyKey)
        let unsure = ready && model.permissions.apps.contains { !$0.value.held.isEmpty && !model.runningApps.contains($0.key) && model.idleDays($0.key) == nil }   // 有查不到上次打开时间的，不说都在用
        let idle = ready ? model.holders(of: Set(caps)).filter { $0.idle >= 0 && !isMe($0.path) } : []
        stage(ready ? L10n.t("\(model.holdingCount) 个 App 有敏感权限", "Apps with sensitive access: \(model.holdingCount)") : loading ? L10n.t("正在看", "Checking") : L10n.t("谁能碰你的 Mac", "Who can access this Mac"),
              !ready ? (loading ? L10n.t("正在读这台 Mac 上的权限…", "Reading permissions on this Mac…") : L10n.t("允许常新读系统的权限清单，就能在这里列出来、直接收回。", "Let Freshen read the system’s permission list to show them here and take them back."))
                : idle.count == 1 ? L10n.t("\(idle[0].name)很久没打开，权限还在", "\(idle[0].name) hasn’t been opened in a while and still has access")
                : idle.count > 1 ? L10n.t("其中 \(idle.count) 个很久没打开，权限还在", "Not opened in a while and still have access: \(idle.count)") : unsure ? L10n.t("不用的点它的图标，权限就能收回", "Click the ones you no longer need to take their access back") : L10n.t("都是最近在用的", "All of them are in regular use")) {
            if ready { link(L10n.t("完整清单", "Full List")) { go(.permissions) } }
        } act: {
            if ready {
                let l = revoking, n = l.reduce(0) { $0 + $1.caps.count }
                act(n > 0 ? L10n.t("收回 \(n) 项…", "Take Back \(n)…") : L10n.t("收回", "Take Back"), n > 0 ? L10n.t("涉及 \(l.count) 个 App。以后真要用，可以再允许。", "Apps affected: \(l.count). You can allow them again later.") : L10n.t("点图标打勾，一次收回", "Click icons to select, then take them back at once"),
                    on: n > 0, clear: { model.capsKept.formUnion(picks.caps.keys); picks.caps = [:]; picks.seeded = [] }) { model.revokeAsk = RevokeAsk(items: l) }
            } else if !loading { act(L10n.t("去允许", "Open Settings"), L10n.t("名单只在这台 Mac 上看，不上传", "The list stays on this Mac")) { go(.permissions) } }
        } content: { to in
            HStack(alignment: .top, spacing: 14) { ForEach(caps, id: \.self) { holders($0, ready, to) } }
            ForEach(caps.filter { expanded.contains("cap-" + $0.rawValue) }, id: \.self) { c in
                let l = model.holders(of: [c])
                wall(c.title, l.count) { EmptyView() } content: { ForEach(l, id: \.path) { holder($0, c) } }.id("cap-" + c.rawValue)
            }
        }
        // 很久没打开还拿着权限的先替他勾上，收回前还会再确认一次
        .onAppear { seedCaps() }
        .onChange(of: ready) { _, _ in seedCaps() }
    }

    func seedCaps() {
        guard model.permissionAccess == .ready else { return }
        for h in model.holders(of: Capability.systemLevel) where h.idle >= 0 && !isMe(h.path) && picks.caps[h.path] == nil && !model.capsKept.contains(h.path) {
            picks.caps[h.path] = model.permissions.apps[h.path]?.held.intersection(Capability.systemLevel) ?? []
            picks.seeded.insert(h.path)
        }
    }
    /// 替他勾上以后又打开过的，勾要收回来；他自己点过的不动
    func dropWoken() {
        guard model.permissionAccess == .ready else { return }
        for p in picks.seeded where !model.isIdle(p) { picks.caps[p] = nil; picks.seeded.remove(p) }
    }

    func holder(_ h: Model.Holder, _ c: Capability, size: CGFloat = 64) -> some View {
        // 常新自己靠「读所有文件」读这张名单，收回会让这一页空掉，不让勾
        let me = isMe(h.path)
        return IconPick(path: h.path, name: h.name, note: model.usedText(h.path), size: size, warn: h.idle >= 0,
                        picked: me ? nil : picks.caps[h.path]?.contains(c) ?? false, fades: false, hint: me ? nil : L10n.t("收回", "Take Back"), tint: UP.accentBright) {
            if me { return }
            picks.caps[h.path, default: []].formSymmetricDifference([c])
            picks.seeded.remove(h.path)
            if picks.caps[h.path]?.contains(c) == true { model.capsKept.remove(h.path) } else { model.capsKept.insert(h.path) }
        }
    }

    /// 一栏先露六个，很久没打开的在前
    func holders(_ c: Capability, _ ready: Bool, _ to: ScrollViewProxy) -> some View {
        let l = ready ? model.holders(of: [c]) : [], key = "cap-" + c.rawValue
        return VStack(alignment: .leading, spacing: 4) {
            // 还没给权限时没有图标可摆，四栏自己讲清楚每样权限是什么
            let row = ready ? (narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9)) : AnyLayout(HStackLayout(alignment: .top, spacing: 11))) : AnyLayout(VStackLayout(alignment: .leading, spacing: 22)), tile: CGFloat = ready ? 36 : compact ? 48 : 64
            row {
                Image(systemName: MacDetail.symbol(c)).font(.system(size: tile * 0.44, weight: .semibold)).foregroundStyle(ready ? AnyShapeStyle(UP.accent) : AnyShapeStyle(Color.white))
                    .frame(width: tile, height: tile).background(RoundedRectangle(cornerRadius: tile * 0.26, style: .continuous).fill(ready ? AnyShapeStyle(UP.accent.opacity(0.13)) : AnyShapeStyle(HomePage.fresh))).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ready ? 2 : 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(c.title).font(.system(size: ready ? 16 : 19, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.75)
                        if ready { Text("\(l.count)").font(.system(size: 16)).foregroundStyle(.secondary).monospacedDigit() }
                    }
                    Text(MacDetail.meaning(c)).font(ready ? UP.small : .system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minHeight: 54, alignment: .top)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2, alignment: .top), count: 2), spacing: 6) {
                ForEach(l.prefix(6), id: \.path) { holder($0, c, size: 58) }
            }
            .padding(.horizontal, -8).padding(.top, 10)
            Spacer(minLength: 0)
            if l.count > 6 { link(expanded.contains(key) ? L10n.t("收起", "Show Less") : L10n.t("还有 \(l.count - 6) 个", "\(l.count - 6) more")) { toggle(key, to) }.padding(.top, 6) }
        }
        .padding(.horizontal, 20).padding(.vertical, 20).frame(maxWidth: .infinity, minHeight: ready ? 0 : compact ? 170 : 236, maxHeight: .infinity, alignment: .topLeading)
        .plate(22)
    }

    static func symbol(_ c: Capability) -> String {
        switch c {
        case .screen: return "display"
        case .control: return "cursorarrow.rays"
        case .allFiles: return "folder"
        default: return "keyboard"
        }
    }

    static func meaning(_ c: Capability) -> String {
        switch c {
        case .screen: return L10n.t("能录下屏幕上的内容", "Can record what’s on your screen")
        case .control: return L10n.t("能替你点按和输入", "Can click and type for you")
        case .allFiles: return L10n.t("能打开你的邮件、信息和文稿", "Can open your mail, messages and documents")
        case .keyboard: return L10n.t("能看到你在键盘上按了什么", "Can see what you type")
        default: return ""
        }
    }

    // MARK: 卸载：图标大小就是它占的地方

    @ViewBuilder var uninstall: some View {
        let old = model.idleApps, looking = model.footprints.isEmpty || (old.isEmpty && model.measuring)   // 没量完不说都在用
        let days = Dictionary(old.map { ($0.id, model.footprints[$0.app.path]?.idleDays() ?? 0) }, uniquingKeysWith: { a, _ in a })
        let year = old.filter { (days[$0.id] ?? 0) >= 365 }, recent = old.filter { (days[$0.id] ?? 0) < 365 }
        let few = year.count < 3   // 一年以上的太少就不单分，合在一起按大小排
        let big = few ? old : year, small = few ? [] : recent
        let restShown = expanded.contains("big") || (small.isEmpty && !compact && big.count <= 40)
        let size = old.reduce(Int64(0)) { $0 + model.appSize($1) }, sel = old.filter { picks.apps.contains($0.id) }
        stage(looking ? L10n.t("正在看", "Checking") : old.isEmpty ? L10n.t("装着的 App 都在用", "Every app is in use") : L10n.t("\(old.count) 个 App 很久没打开", "Apps not opened in months: \(old.count)"),
              looking ? L10n.t("正在看哪些很久没打开…", "Checking which apps you haven’t opened…") : old.isEmpty ? L10n.t("没有很久没打开的 App", "No apps left unopened for months")
                : L10n.t("一共占着 \(Fmt.bytes(size))，不用的可以卸掉", "They take up \(Fmt.bytes(size)). Uninstall the ones you don’t need")) {
            link(L10n.t("完整清单", "Full List")) { go(.uninstall) }
        } act: {
            if let u = model.uninstalling { act(L10n.t("正在卸载 \(u.done) / \(u.total)", "Uninstalling \(u.done) / \(u.total)"), "", busy: true) {} }
            else if !old.isEmpty {
                act(sel.isEmpty ? L10n.t("卸载", "Uninstall") : L10n.t("卸载 \(sel.count) 个…", "Uninstall \(sel.count)…"),
                    sel.isEmpty ? L10n.t("点图标打勾，一次卸掉", "Click icons to select, then uninstall them at once")
                        : L10n.t("能腾出 \(Fmt.bytes(sel.reduce(Int64(0)) { $0 + model.appSize($1) })) 以上。设置和缓存一起移走，3 天内能撤销。", "Frees \(Fmt.bytes(sel.reduce(Int64(0)) { $0 + model.appSize($1) }))+. Settings and caches go too, and you can undo it for 3 days."),
                    on: !sel.isEmpty, busy: updating(sel), clear: { picks.apps = [] }) { model.askUninstall(sel) }
            }
        } content: { to in
            if model.footprints.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 90) }
            else if old.isEmpty { calm("checkmark.circle", L10n.t("装着的 App 最近都打开过。", "You’ve opened every app recently.")) }
            if !big.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    oldHead(few ? L10n.t("3 个月以上没打开", "Not Opened in 3+ Months") : L10n.t("1 年以上没打开", "Not Opened in Over a Year"), big)
                    sized(big, days, to, rest: !restShown)
                    if big.count > 6, restShown { block(18) { oldGrid(Array(big.dropFirst(6)), days) }.id("big")
                        if expanded.contains("big") { link(L10n.t("收起", "Show Less")) { toggle("big", to) } }
                    }
                }
            }
            if !small.isEmpty {
                block(20) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 20) {
                            Text(L10n.t("3 个月以上", "3+ Months")).font(.system(size: 19, weight: .semibold)).fixedSize()
                            if !expanded.contains("small") {
                                HStack(spacing: 6) {
                                    ForEach(small.prefix(8)) { r in
                                        SmallPick(path: r.app.path, name: model.displayName(r.app), note: Fmt.bytes(model.appSize(r)), on: picks.apps.contains(r.id)) { picks.apps.formSymmetricDifference([r.id]) }
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                            link(expanded.contains("small") ? L10n.t("收起", "Show Less") : small.count > 8 ? L10n.t("还有 \(small.count - 8) 个", "\(small.count - 8) more") : L10n.t("全部显示", "Show All")) { toggle("small", to) }
                        }
                        if expanded.contains("small") { oldHead(nil, small); oldGrid(small, days) }
                    }
                }
                .id("small")
            }
        }
    }

    func oldHead(_ title: String?, _ l: [CheckResult]) -> some View {
        let ids = Set(l.map(\.id)), all = ids.isSubset(of: picks.apps)
        return HStack(alignment: .firstTextBaseline, spacing: 7) {
            if let title { Text(title).font(.system(size: 19, weight: .semibold)); Text("\(l.count)").font(.system(size: 19)).foregroundStyle(.secondary).monospacedDigit() }
            Spacer(minLength: 8)
            if l.count > 1 { group(all) { if all { picks.apps.subtract(ids) } else { picks.apps.formUnion(ids) } } }
        }
    }
    func oldPick(_ r: CheckResult, _ days: [String: Int], size: CGFloat = 64) -> some View {
        IconPick(path: r.app.path, name: model.displayName(r.app), note: Fmt.bytes(model.appSize(r)), size: size, picked: picks.apps.contains(r.id), hint: UninstallPage.lastUsedText(days[r.id])) { picks.apps.formSymmetricDifference([r.id]) }
    }
    func oldGrid(_ l: [CheckResult], _ days: [String: Int]) -> some View { grid { ForEach(l) { oldPick($0, days) } } }

    /// 前六个按占的地方画大小，最大的 148，再小也看得清
    /// 放得下就大一点，窄窗口小一号
    func sized(_ l: [CheckResult], _ days: [String: Int], _ to: ScrollViewProxy, rest: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            if !compact { sized(l, days, to, rest: rest, most: 148, least: 80); sized(l, days, to, rest: rest, most: 118, least: 70) }
            sized(l, days, to, rest: rest, most: 92, least: 58)
        }
    }
    func sized(_ l: [CheckResult], _ days: [String: Int], _ to: ScrollViewProxy, rest: Bool, most: CGFloat, least: CGFloat) -> some View {
        let shown = Array(l.prefix(6)), top = Double(max(1, shown.map(model.appSize).max() ?? 1))
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(shown) { r in oldPick(r, days, size: least + (most - least) * CGFloat((Double(model.appSize(r)) / top).squareRoot())).frame(maxWidth: 190) }
            if l.count > 6, rest {
                Button { toggle("big", to) } label: { Text("+\(l.count - 6)").font(.system(size: 20, weight: .semibold)).monospacedDigit().frame(width: 76, height: 76).plate(18) }
                    .buttonStyle(UPLink()).padding(.bottom, 48).accessibilityLabel(L10n.t("还有 \(l.count - 6) 个", "\(l.count - 6) more"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 正在换新版本的不能同时卸
    func updating(_ sel: [CheckResult]) -> Bool {
        model.freshBusy || model.installingAll || sel.contains { if case .working = model.rowStates[$0.id] { return true } else { return false } }
    }

    // MARK: 图标墙、行

    /// 一排排的图标。flush：第一个和标题对齐
    func grid<C: View>(_ size: CGFloat = 64, flush: Bool = true, @ViewBuilder _ content: () -> C) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: size + 28, maximum: size + 66), spacing: 4, alignment: .top)], alignment: .leading, spacing: 8, content: content).padding(.horizontal, flush ? -18 : 0)
    }

    func wall<H: View, C: View>(_ title: String, _ n: Int?, note: String? = nil, @ViewBuilder _ trailing: () -> H, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(title).font(.system(size: 18, weight: .semibold))
                if let n { Text("\(n)").font(.system(size: 18)).foregroundStyle(.secondary).monospacedDigit() }
                Spacer(minLength: 8)
                HStack(spacing: 16) { trailing() }
            }
            if let note { Text(note).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, -4) }
            grid(64, content)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    func group(_ all: Bool, _ act: @escaping () -> Void) -> some View {
        link(all ? L10n.t("这组不选", "Deselect Group") : L10n.t("这组全选", "Select Group")) { withAnimation(.snappy(duration: 0.2)) { act() } }
    }

    /// 图标底下那行：还会启动的说占着什么、多久没开；已经关掉的只说多久没开，不说「正在运行」，免得看着像没关成
    func startupNote(_ w: StartupOwner, _ on: Bool) -> String {
        if w.kind == .gone { return w.isOn ? L10n.t("每次开机都在找它", "Still looked for at startup") : "" }
        if on { return StartupPage.note(w, model) }
        return model.startupIdleDays(w).map { UninstallPage.lastUsedText($0) } ?? ""
    }

    func link(_ t: String, _ act: @escaping () -> Void) -> some View { Button(t, action: act).buttonStyle(UPLink()).font(UP.small).fixedSize() }
}

/// 点开的几页里勾了哪些；在侧栏的各行之间来回，勾选还在
struct MacPicks {
    /// 值是勾的那一刻它开着没有
    var startup: [String: Bool] = [:]
    var apps: Set<String> = []
    var caps: [String: Set<Capability>] = [:]
    /// 权限里替他勾上、他还没碰过的那几个
    var seeded: Set<String> = []
    var speed: Set<String> = []
    /// 加速替他勾上、他又去掉的，不再勾回来
    var speedKept: Set<String> = []
    var boostStartup = true, boostSpace = true, boostAside = true
    var space: Set<String> = []
}

/// 「由你挑」里的一类：几个图标、名字、一句怎么办。点开在下面展开
struct PileButton: View {
    let pile: MacDetail.Pile
    /// 一共几类：类别多了图标小一点、少摆一个，最小的窗口也放得下
    let among: Int
    let on: Bool
    let tap: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: -7) { ForEach(pile.paths.prefix(among > 5 ? 2 : 3), id: \.self) { AppIcon(path: $0, size: among > 4 ? 40 : 48) } }.padding(.leading, -4)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) { Text(pile.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8); Text("\(pile.paths.count)").font(.system(size: 13.5)).foregroundStyle(.secondary).monospacedDigit() }
                    Text(pile.picked > 0 ? L10n.t("勾了 \(pile.picked) 个", "\(pile.picked) selected") : pile.note).font(UP.small).foregroundStyle(pile.picked > 0 ? UP.accent : pile.warn ? UP.warning : .secondary).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(on ? AnyShapeStyle(UP.dynamic(light: 0xFFFFFF, dark: 0x434745)) : AnyShapeStyle(Color.primary.opacity(hover ? 0.045 : 0))))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 只有图标的小号，名字和大小停上去看
struct SmallPick: View {
    let path: String, name: String, note: String
    let on: Bool
    let tap: () -> Void
    var body: some View {
        Button { withAnimation(.snappy(duration: 0.18)) { tap() } } label: {
            AppIcon(path: path, size: 46).opacity(on ? 0.42 : 1).overlay(alignment: .topTrailing) { if on { Tick().scaleEffect(0.8).offset(x: 6, y: -5) } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(name + "  " + note).accessibilityLabel(name).accessibilityValue(note).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 一个图标加名字。picked 有值就能勾；鼠标放上去，小字换成点下去会怎样
struct IconPick: View {
    let path: String, name: String, note: String
    var kind: StartupOwner.Kind = .app
    var size: CGFloat = 64
    var warn = false
    var picked: Bool?
    /// 勾上是要拿掉的，图标变淡；要开回来的不变
    var fades = true
    var hint: String?
    /// 勾上以后小字不换成「会怎样」，还说它自己的情况
    var keepsNote = false
    var tint = UP.accent
    /// 正在装、装好了：图标上转圈、打勾
    var state: RowState = .idle
    /// 有更新说明一类要看的，鼠标放上去左上角出一个 ⓘ
    var info: (() -> Void)?
    var tap: () -> Void
    @State private var hover = false

    var body: some View {
        let on = picked == true, say = (hover || on && !keepsNote) && hint != nil
        Button { withAnimation(.snappy(duration: 0.18)) { tap() } } label: {
            VStack(spacing: 5) {
                Group { if state == .idle { StartupIcon(path: path, size: size, kind: kind) } else { MenuTile(path: path, state: state, size: size) } }.opacity(on && fades ? 0.42 : 1).scaleEffect(hover && hint != nil ? 1.05 : 1)
                    .overlay(alignment: .topTrailing) {
                        if on {
                            Tick(color: tint).offset(x: 5, y: -4)
                                .transition(.scale(scale: 0.3).combined(with: .opacity))
                        } else if picked == false { Untick().offset(x: 5, y: -4).opacity(hover ? 1 : 0.85) }
                    }
                Text(name).font(UP.small).lineLimit(2).multilineTextAlignment(.center)
                Text(say ? hint! : note.isEmpty ? " " : note).font(UP.tiny).lineLimit(1)
                    .foregroundStyle(say ? tint : warn ? UP.warning : .secondary)
            }
            .padding(.vertical, 8).padding(.horizontal, 4).frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) {
            if let info, hover {
                Button(action: info) { Image(systemName: "info.circle.fill").font(.system(size: 19)).symbolRenderingMode(.palette).foregroundStyle(.white, Color.black.opacity(0.62)).padding(4).contentShape(Rectangle()) }
                    .buttonStyle(.plain).offset(x: -size / 2 + 1, y: -1).accessibilityLabel(L10n.t("更新说明", "Release Notes")).transition(.opacity)
            }
        }
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .accessibilityLabel(name).accessibilityValue(note).accessibilityHint(hint ?? "").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 更新里的一个：点一下打勾；ⓘ 里是版本、更新说明和「只装这个」「跳过」
struct UpdatePick: View {
    @EnvironmentObject var model: Model
    @ObservedObject var notes = NotesStore.shared
    let u: Update
    let busy: Bool
    var size: CGFloat = 64
    @State private var open = false

    var body: some View {
        let state = model.rowStates[u.result.id] ?? .idle, on = model.isPicked(u)
        IconPick(path: u.result.app.path, name: model.displayName(u.result.app), note: u.verdict.kind == .major ? Verdict.versions(u.result.app, u.info) : u.info.version, size: size,
                 picked: busy ? nil : on, fades: false, hint: busy ? nil : on ? L10n.t("这次不更新", "Skip for Now") : L10n.t("更新", "Update"), keepsNote: true, state: state, info: { open = true }) { if !busy { model.pick([u], !on) } }
            .contextMenu { UpdateMenu(u: u) }
            .popover(isPresented: $open, arrowEdge: .bottom) { card }
    }

    var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.displayName(u.result.app)).font(.system(size: 15, weight: .semibold))
            Text([Verdict.versions(u.result.app, u.info), u.info.releaseDate.map(Fmt.day)].compactMap { $0 }.joined(separator: " · ")).font(UP.small).foregroundStyle(.secondary).monospacedDigit()
            if u.verdict.kind != .safe { Text(u.verdict.fact).font(UP.small).foregroundStyle(UP.warning).fixedSize(horizontal: false, vertical: true) }
            if let t = notes.text(u) {
                ScrollView { Text(t).font(.system(size: 12.5)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
            } else if let n = u.info.releaseNotesURL {
                Button(L10n.t("在网页上看更新说明", "Read the Release Notes Online")) { model.ui(.open_release_notes); NSWorkspace.shared.open(n) }.buttonStyle(UPLink()).font(UP.small)
            } else { Text(L10n.t("开发者没有附更新说明。", "The developer didn’t include release notes.")).font(UP.small).foregroundStyle(.secondary) }
            HStack(spacing: 10) {
                PillButton(title: L10n.t("只更新这个", "Update Just This")) { open = false; Task { await model.installPicked([u]) } }.disabled(busy)
                Button(L10n.t("跳过这一版", "Skip This Version")) { open = false; model.ignore(u, .version) }.buttonStyle(UPLink()).font(UP.small).disabled(busy)
            }
            .padding(.top, 2)
        }
        .padding(16).frame(width: 330, alignment: .leading)
        .task { await notes.load(u) }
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
