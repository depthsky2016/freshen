import SwiftUI
import AppKit
import UpkeepCore

// 系统插件（第四十二轮，12-26 作者 给 KnockKnock 的截图「让用户一眼就知道这是解决什么问题」）。
// 标题直接说问题：几个 App 删了、东西还在系统里。能拿掉的一次拿掉，只能用户自己关的带到系统设置，还在用的按「能做什么」列出来。

struct AddonResult: Equatable { var names: [String] = []; var failed = 0; var restart = false }

extension Model {
    func nameFor(_ path: String) -> String {
        results.first { $0.app.path == path }.map { $0.app.title } ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
    var addonsPicked: [Addons.Owner] { (addons?.clear ?? []).filter { !addonsKept.contains($0.id) } + (addons?.ask ?? []).filter { addonsAsked.contains($0.id) } + addonsInUse }
    /// 还在用的 App 里他点了要拿掉的那几样：只拿那一栏里能拿的
    var addonsInUse: [Addons.Owner] {
        Addons.Column.allCases.flatMap { c in (addons?.stay ?? []).filter { addonsUsed.contains(Model.addonKey($0, c)) }.map { w in var x = w; x.items = Model.takeable(w, c); return x } }
    }
    static func addonKey(_ w: Addons.Owner, _ c: Addons.Column) -> String { w.id + "#" + c.rawValue }
    /// 在用的内核驱动不碰，外接硬盘可能正靠它
    static func takeable(_ w: Addons.Owner, _ c: Addons.Column) -> [Addons.Item] { w.items.filter { $0.kind.column == c && $0.removable && !$0.path.hasSuffix(".kext") } }
    /// 他说认得、要留的，记住，以后不再问
    func keepAddons(_ l: [Addons.Owner]) {
        ui(.addon_keep)
        withAnimation(.snappy(duration: 0.3)) { addonsFamiliar.formUnion(l.map(\.id)) }
        UserDefaults.standard.set(addonsFamiliar.sorted(), forKey: Model.addonsFamiliarKey)
    }
    func askAddonsAgain() {
        withAnimation(.snappy(duration: 0.3)) { addonsFamiliar = [] }
        UserDefaults.standard.removeObject(forKey: Model.addonsFamiliarKey)
    }

    func loadAddons(force: Bool = false) async {
        guard !addonsLooking, !addonsBusy, !results.isEmpty else { return }
        if !force, let t = addonsSeen, Date().timeIntervalSince(t) < 600 { return }
        addonsLooking = true
        let apps = results.map { ($0.app.bundleID, $0.app.path) }
        let r = await Task.detached(priority: .utility) { () -> (Addons.Overview, [BrowserAddons]) in
            // 上次查完以后删掉的，名单里还有它，得看它还在不在
            let here = apps.filter { FileManager.default.fileExists(atPath: $0.1) }.map { (bundleID: $0.0, path: $0.1) }
            return (Addons.overview(installed: here, removed: Space.removed(now: Set(here.filter { !$0.path.hasPrefix("/Volumes/") }.map(\.bundleID)))), BrowserAddons.read(installed: Set(here.map(\.bundleID))))
        }.value
        addonsLooking = false; addonsSeen = Date()
        withAnimation(.snappy(duration: 0.3)) { addons = r.0; browsers = r.1 }
    }

    func clearAddons(_ l: [Addons.Owner]) async {
        guard !addonsBusy, !l.isEmpty else { return }
        addonsBusy = true
        let done = await Task.detached(priority: .userInitiated) { Installer.shared.stow(l) { Installer.shared.passwordRunner?($0) ?? false } }.value
        addonsBusy = false
        reloadRecords(); refreshBackupSize()
        if !done.isEmpty || l.count > 0 {
            let loud = l.contains { w in w.items.contains { [.sound, .helper, .driver].contains($0.kind) } }
            withAnimation(.snappy(duration: 0.3)) { addonResult = AddonResult(names: done.map(\.appName), failed: l.count - done.count, restart: !done.isEmpty && loud) }
        }
        addonsAsked = []; addonsUsed = []
        await loadAddons(force: true)
        loadStartup(seen: false)
    }
}

extension Addons.Kind {
    var symbol: String {
        switch self {
        case .network: return "network"
        case .security: return "shield"
        case .camera: return "camera"
        case .driver: return "cable.connector"
        case .sound: return "speaker.wave.2"
        case .helper: return "key"
        case .login: return "lock"
        case .preview: return "eye"
        case .search: return "magnifyingglass"
        case .pane: return "gearshape"
        case .web: return "globe"
        case .script: return "terminal"
        case .saver: return "sparkles.tv"
        }
    }
    var title: String {
        switch self {
        case .network: return L10n.t("能看到你上网的流量", "Can see your network traffic")
        case .security: return L10n.t("能看到每个 App 在做什么", "Can see what every app does")
        case .camera: return L10n.t("虚拟摄像头", "Virtual camera")
        case .driver: return L10n.t("硬件驱动", "Hardware driver")
        case .sound: return L10n.t("虚拟声卡", "Virtual audio device")
        case .helper: return L10n.t("有管理员权限的助手", "Helper with admin access")
        case .login: return L10n.t("登录窗口插件", "Login window plug-in")
        case .preview: return L10n.t("快速查看插件", "Quick Look plug-in")
        case .search: return L10n.t("聚焦搜索插件", "Spotlight plug-in")
        case .pane: return L10n.t("系统设置里的一页", "System Settings pane")
        case .web: return L10n.t("老式网页插件", "Old web plug-in")
        case .script: return L10n.t("脚本扩展", "Scripting add-on")
        case .saver: return L10n.t("屏幕保护", "Screen saver")
        }
    }
}
extension Addons.Column {
    var symbol: String { switch self { case .traffic: return "network"; case .media: return "speaker.wave.2"; case .admin: return "key"; case .other: return "puzzlepiece.extension" } }
    var title: String {
        switch self {
        case .traffic: return L10n.t("看网络", "See Your Traffic")
        case .media: return L10n.t("声音和摄像头", "Sound & Camera")
        case .admin: return L10n.t("管理员助手", "Admin Helpers")
        case .other: return L10n.t("驱动和插件", "Drivers & Plug-ins")
        }
    }
    var meaning: String {
        switch self {
        case .traffic: return L10n.t("上网的数据会经过它们", "Your internet traffic passes through them")
        case .media: return L10n.t("在系统里多出来的声卡和摄像头", "Extra audio devices and cameras")
        case .admin: return L10n.t("不用再问你，就能改系统里的东西", "Can change macOS without asking you again")
        case .other: return L10n.t("接硬件，或给系统加功能", "Connect hardware or add features to macOS")
        }
    }
}

extension MacDetail {
    @ViewBuilder var addonsAct: some View {
        let l = model.addonsPicked, locked = l.contains { $0.items.contains { !$0.path.hasPrefix(NSHomeDirectory()) } }
        if model.addonsBusy { act(L10n.t("正在拿掉…", "Removing…"), "", busy: true) {} }
        else if let a = model.addons, !(a.clear.isEmpty && a.ask.allSatisfy { model.addonsFamiliar.contains($0.id) } && l.isEmpty) {
            act(l.isEmpty ? L10n.t("拿掉", "Remove") : L10n.t("拿掉 \(l.count) 个", "Remove \(l.count)"),
                l.isEmpty ? L10n.t("点一下打勾，一次拿掉", "Click to select, then remove them all at once")
                    : !model.addonsInUse.isEmpty ? L10n.t("还在用的 App 需要时会再问你要密码", "Apps you still use will ask for your password again when needed")
                    : locked ? L10n.t("要输一次密码，3 天内能放回", "Needs your password; undo for 3 days") : L10n.t("3 天内能放回", "Undo for 3 days"),
                on: !l.isEmpty, clear: { model.addonsKept = Set(a.clear.map(\.id)); model.addonsAsked = []; model.addonsUsed = [] },
                fill: a.clear.contains { model.addonsKept.contains($0.id) } ? { model.addonsKept = [] } : nil) {
                model.ui(.addon_clear)
                Task { await model.clearAddons(l) }
            }
        }
    }

    @ViewBuilder var addonsPage: some View {
        let a = model.addons ?? .init(), gone = a.goneCount, dead = a.clear.filter { $0.why == .dead }.count, looking = model.addons == nil
        stage(looking ? L10n.t("正在看", "Checking")
                : gone > 0 ? L10n.t("\(gone) 个 App 删了，东西还在系统里", "Deleted apps still in macOS: \(gone)")
                : dead > 0 ? L10n.t("\(dead) 个旧插件已经没用了", "Old plug-ins with no use: \(dead)")
                : a.count == 0 ? L10n.t("系统里没有外来的插件", "No add-ons in macOS") : L10n.t("没有删不干净的", "Nothing left behind"),
              L10n.t("有些 App 会往系统里装网络过滤、虚拟声卡和后台助手。App 拖进废纸篓，这些还会留着。", "Some apps add network filters, audio devices and background helpers to macOS. Those stay when you move the app to the Trash.")) {
            EmptyView()
        } act: { addonsAct } content: { to in
            if let r = model.addonResult { addonDone(r) }
            if looking { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 90) }
            else if a.count == 0, model.browsers.isEmpty { calm("checkmark.circle", L10n.t("没有 App 往系统里装过东西。", "No app has added anything to macOS.")) }
            if !a.clear.isEmpty {
                addonGroup(L10n.t("可以拿掉", "Safe to Remove"), a.clear.count, L10n.t("App 已经不在了，或者这台 Mac 早就用不上它了。", "The app is gone, or this Mac can no longer use it.")) {
                    EmptyView()
                } content: {
                    ForEach(a.clear) { w in AddonCard(w: w, on: !model.addonsKept.contains(w.id)) { model.addonsKept.formSymmetricDifference([w.id]) } }
                }
                .disabled(model.addonsBusy)
            }
            if !a.settings.isEmpty {
                addonGroup(L10n.t("要你自己去关", "Turn Off Yourself"), a.settings.count, L10n.t("App 已经删了，它们还开着。macOS 只让你本人关，常新打开那个窗口，在旁边告诉你点哪几个。", "The apps are gone but these are still on. Only you can turn them off, so Freshen opens the right window and shows you what to click.")) {
                    Button(L10n.t("带我去关", "Show Me How")) { model.ui(.addon_settings); SystemGuide.shared.start(.extensions(a.settings, model: model)) }.buttonStyle(PillStyle())
                } content: { ForEach(a.settings) { w in AddonCard(w: w, on: nil) { model.ui(.addon_settings); SystemGuide.shared.start(.extensions([w], model: model)) } } }
            }
            if !a.stay.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        blockHead(L10n.t("还在用的 App 装的", "From Apps You Have"), nil)
                        Text(L10n.t("不想让它有的，点一下。App 还能照常打开。", "Click any you don’t want it to have. The app itself stays.")).font(UP.small).foregroundStyle(.secondary)
                    }
                    let cols = Addons.Column.allCases.map { c in (c, a.stay.filter { w in w.items.contains { $0.kind.column == c } }) }.filter { !$0.1.isEmpty }
                    if narrow, cols.count > 2 {
                        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                            GridRow { ForEach(cols.prefix(2), id: \.0) { c, l in addonColumn(c, l, to) } }
                            GridRow { ForEach(cols.dropFirst(2), id: \.0) { c, l in addonColumn(c, l, to) } }
                        }
                    } else { HStack(alignment: .top, spacing: 14) { ForEach(cols, id: \.0) { c, l in addonColumn(c, l, to) } } }
                    ForEach(cols.filter { expanded.contains("addon-" + $0.0.rawValue) }, id: \.0) { c, l in
                        wall(L10n.t("\(c.title)，另外 \(l.count - 4) 个", "\(c.title): \(l.count - 4) more"), nil) { link(L10n.t("收起", "Show Less")) { toggle("addon-" + c.rawValue, to) } } content: { ForEach(l.dropFirst(4)) { addonApp($0, c) } }.padding(20).plate(22).id("addon-" + c.rawValue)
                    }
                }
            }
            if !model.browsers.isEmpty { browsers(to) }
            let asking = a.ask.filter { !model.addonsFamiliar.contains($0.id) }
            if !asking.isEmpty {
                // 能拿掉的在前
                let l = asking.filter { $0.items.allSatisfy(\.removable) } + asking.filter { !$0.items.allSatisfy(\.removable) }, all = l.count <= 9 || expanded.contains("addon-ask")
                addonGroup(L10n.t("你来定", "Your Call"), l.count, L10n.t("找不到对应的 App。用不着的勾上拿掉，不对劲再放回来；要留的点「都留着」，以后不再问。", "No matching app was found. Select the ones you don’t need and put them back if something stops working. Choose Keep All and you won’t be asked again.")) {
                    HStack(spacing: 16) {
                    if l.count > 9 { link(all ? L10n.t("收起", "Show Less") : L10n.t("还有 \(l.count - 6) 个", "\(l.count - 6) more")) { toggle("addon-ask", to) } }
                    Button(model.addonsAsked.isEmpty ? L10n.t("都留着", "Keep All") : L10n.t("其余都留着", "Keep the Rest")) { model.keepAddons(l.filter { !model.addonsAsked.contains($0.id) }) }.buttonStyle(PillStyle())
                    }
                } content: {
                    ForEach(all ? l : Array(l.prefix(6))) { w in
                        let can = w.items.allSatisfy(\.removable)
                        AddonCard(w: w, on: can ? model.addonsAsked.contains(w.id) : nil) { if can { model.addonsAsked.formSymmetricDifference([w.id]) } else { model.reveal(w.items[0].path) } }
                    }
                }
                .disabled(model.addonsBusy)
            }
            let known = a.ask.count - asking.count
            if known > 0 { HStack(spacing: 10) { Text(L10n.t("你留着的 \(known) 个不再问", "Kept without asking again: \(known)")).font(UP.small).foregroundStyle(.secondary).monospacedDigit(); link(L10n.t("再看一遍", "Review Again")) { model.askAddonsAgain() } } }
        }
        .task { if !Env.snapshot { model.addonResult = nil; await model.loadAddons() } }
        .onChange(of: model.results.count) { _, _ in if !Env.snapshot { Task { await model.loadAddons(force: true) } } }
    }

    func addonGroup<H: View, C: View>(_ title: String, _ n: Int, _ note: String, @ViewBuilder _ trailing: () -> H, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(title).font(.system(size: 19, weight: .semibold))
                        Text("\(n)").font(.system(size: 19)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text(note).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                trailing()
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 226), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12, content: content)
        }
    }

    func addonApp(_ w: Addons.Owner, _ c: Addons.Column) -> some View {
        let i = w.items.first { $0.kind.column == c } ?? w.items[0], key = Model.addonKey(w, c), can = !Model.takeable(w, c).isEmpty, sys = i.system
        return IconPick(path: w.app ?? "", name: w.app.map(model.nameFor) ?? w.name, note: c == .admin || c == .traffic ? "" : i.kind.title, kind: w.app == nil ? .program : .app, size: 58, picked: can ? model.addonsUsed.contains(key) : nil, hint: can ? L10n.t("拿掉", "Remove") : sys ? L10n.t("带我去关", "Show Me How") : L10n.t("在访达中显示", "Show in Finder")) {
            if can { model.addonsUsed.formSymmetricDifference([key]) }
            else if sys { model.ui(.addon_settings); var x = w; x.items = w.items.filter { $0.kind.column == c }; SystemGuide.shared.start(.extensions([x], model: model)) }
            else { model.reveal(i.path) }
        }
        .disabled(model.addonsBusy)
        .contextMenu { Button(L10n.t("在访达中显示", "Show in Finder")) { model.reveal(i.path) } }
    }

    func addonColumn(_ c: Addons.Column, _ l: [Addons.Owner], _ to: ScrollViewProxy) -> some View {
        let key = "addon-" + c.rawValue
        return VStack(alignment: .leading, spacing: 4) {
            Image(systemName: c.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(UP.accent)
                .frame(width: 36, height: 36).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(UP.accent.opacity(0.13))).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(c.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                Text("\(l.count)").font(.system(size: 15)).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.top, 6)
            Text(c.meaning).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(minHeight: 32, alignment: .top)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2, alignment: .top), count: 2), spacing: 6) { ForEach(l.prefix(4)) { addonApp($0, c) } }.padding(.horizontal, -8).padding(.top, 6)
            Spacer(minLength: 0)
            if l.count > 4 { link(expanded.contains(key) ? L10n.t("收起", "Show Less") : L10n.t("还有 \(l.count - 4) 个", "\(l.count - 4) more")) { toggle(key, to) }.padding(.top, 6) }
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).plate(22)
    }

    func browsers(_ to: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                blockHead(L10n.t("浏览器扩展", "Browser Extensions"), nil)
                Text(L10n.t("能看到每个网页的扩展，也看得到你在网页里填的内容。不用的去浏览器里删掉。", "Extensions that can see every page also see what you type there. Remove the ones you don’t use in your browser.")).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(model.browsers) { b in
                    let path = model.results.first { $0.app.bundleID == b.bundleID }?.app.path ?? "", key = "browser-" + b.bundleID
                    Button { toggle(key, to) } label: {
                        HStack(spacing: 14) {
                            AppIcon(path: path, size: 46)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L10n.t("\(b.items.count) 个扩展", "Extensions: \(b.items.count)")).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                                Text(b.watching > 0 ? L10n.t("\(b.watching) 个能看到每个网页", "See every page: \(b.watching)") : L10n.t("没有能看到每个网页的", "None see every page")).font(UP.small).foregroundStyle(.secondary).monospacedDigit()
                            }
                            .lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(expanded.contains(key) ? 180 : 0))
                        }
                        .padding(.horizontal, 16).padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading).plate(18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(model.nameFor(path) + L10n.t("，", ", ") + L10n.t("\(b.items.count) 个扩展", "Extensions: \(b.items.count)"))
                }
            }
            ForEach(model.browsers.filter { expanded.contains("browser-" + $0.bundleID) }) { b in
                let path = model.results.first { $0.app.bundleID == b.bundleID }?.app.path ?? ""
                VStack(alignment: .leading, spacing: 14) {
                    line(model.nameFor(path)) { link(L10n.t("去浏览器里管理", "Manage in Browser")) { model.ui(.addon_browser); MacDetail.open(b, path) } }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 14, alignment: .top)], alignment: .leading, spacing: 12) {
                        ForEach(b.items) { i in
                            HStack(spacing: 10) {
                                ExtensionIcon(path: i.icon)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(i.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    Text(i.everywhere ? L10n.t("能看到每个网页", "Sees every page") : L10n.t("只在部分网页上用", "Only on some pages")).font(UP.tiny).foregroundStyle(i.everywhere ? UP.warning : .secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .help(i.name)
                        }
                    }
                }
                .padding(20).plate(18).id("browser-" + b.bundleID)
            }
        }
    }
    static func open(_ b: BrowserAddons, _ path: String) {
        guard let u = URL(string: b.page), !path.isEmpty else { return }
        NSWorkspace.shared.open([u], withApplicationAt: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
    }

    func addonDone(_ r: AddonResult) -> some View {
        let ok = !r.names.isEmpty
        return HStack(spacing: 14) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle").font(.system(size: 24)).foregroundStyle(ok ? UP.accent : UP.warning)
            VStack(alignment: .leading, spacing: 3) {
                Text(ok ? L10n.t("拿掉了 \(r.names.count) 个", "Removed \(r.names.count)") : L10n.t("没有拿掉", "Nothing was removed")).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                if r.restart { Text(L10n.t("下次重启以后彻底消失。3 天内能在「记录」里放回。", "They’re fully gone after your next restart. You can put them back from History for 3 days.")).font(UP.small).foregroundStyle(.secondary) }
                if r.failed > 0 { Text(L10n.t("\(r.failed) 个还在原处，多半是没有输密码。再点一次就行。", "Still in place: \(r.failed), most likely because no password was entered. Just try again.")).font(UP.small).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if ok { link(L10n.t("看记录", "History")) { go(.history) } }
        }
        .padding(16).plate(18)
    }
}

/// 一个主人一张：名字、它留下的是什么。on 为空时不能勾，点了是去别处
struct AddonCard: View {
    @EnvironmentObject var model: Model
    let w: Addons.Owner
    let on: Bool?
    let tap: () -> Void
    @State private var hover = false
    var body: some View {
        Button { withAnimation(.snappy(duration: 0.18)) { tap() } } label: {
            HStack(spacing: 12) {
                Image(systemName: w.kinds.first?.symbol ?? "puzzlepiece.extension").font(.system(size: 17, weight: .medium)).foregroundStyle(on == true ? UP.accent : .secondary)
                    .frame(width: 38, height: 38).background(RoundedRectangle(cornerRadius: 10.5, style: .continuous).fill(UP.dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.75, darkAlpha: 0.08)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(w.kinds.map(\.title).joined(separator: L10n.t("、", ", "))).font(UP.small).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if on != nil, w.why == .gone || w.why == .dead { Text(w.why == .gone ? L10n.t("App 已经删了", "The app is gone") : w.kinds == [.driver] ? L10n.t("只能在 Intel 芯片上用", "Only works on Intel Macs") : L10n.t("macOS 已经不用它了", "macOS no longer uses it")).font(UP.tiny).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                    if let t = w.about { Text(t).font(UP.tiny).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                    else if let c = w.company { Text(L10n.t("开发者：\(c)", "Developer: \(c)")).font(UP.tiny).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                    else if let m = w.maker { Text(L10n.t("和\(model.nameFor(m))同一个开发者", "Same developer as \(model.nameFor(m))")).font(UP.tiny).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                    if w.unsigned { Text(L10n.t("没有开发者签名", "No developer signature")).font(UP.tiny).foregroundStyle(UP.warning).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
                if let on { if on { Tick() } else { Untick() } }
            }
            .padding(.horizontal, 13).padding(.vertical, 11).frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity, alignment: .leading)
            .background { Slab(radius: 16, lit: on == true).brightness(hover ? 0.015 : 0) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(w.items.flatMap(\.files).joined(separator: "\n"))
        .contextMenu {
            if let p = w.items.first(where: { !$0.system })?.path { Button(L10n.t("在访达中显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } }
        }
        .accessibilityLabel(w.name).accessibilityValue(w.kinds.map(\.title).joined(separator: ", ")).accessibilityAddTraits(on == true ? .isSelected : [])
    }
}

struct ExtensionIcon: View {
    let path: String?
    private static var kept: [String: NSImage] = [:]
    @MainActor static func image(_ p: String) -> NSImage? {
        if let k = kept[p] { return k }
        guard let i = NSImage(contentsOfFile: p) else { return nil }
        kept[p] = i; return i
    }
    var body: some View {
        Group {
            if let path, let i = ExtensionIcon.image(path) { Image(nsImage: i).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
            else { Image(systemName: "puzzlepiece.extension").font(.system(size: 16)).foregroundStyle(.secondary) }
        }
        .frame(width: 28, height: 28).accessibilityHidden(true)
    }
}
