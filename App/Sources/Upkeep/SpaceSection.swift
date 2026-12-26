import SwiftUI
import AppKit
import UpkeepCore

// 腾空间和 macOS 自己的状态（第三十二轮，12-26 作者「我们要一个更简单的 Clean My Mac，Clean My Mac 太难用了」）。
// 清了没坏处的并进「焕新这台 Mac」那一个按钮，用户不点进来也做得完；点进来只有两组：已经勾好的，和由他挑的。
// macOS 那页左边是查到正常的，右边是要留意的，一条一张卡。

/// 清完报给用户看的
struct SpaceResult: Equatable { var freed: Int64 = 0, later: Int64 = 0, trashed = 0, failed = 0 }

extension Model {
    static let spaceSkipKey = "spaceSkip", spaceDownloadsKey = "spaceDownloads", issueSkipKey = "systemIssueSkip"

    /// 清了没坏处、现在能清的（开着的 App 不动）
    var spaceSafe: [Space.Item] { spaceItems.filter(\.harmless) }
    var spacePicked: [Space.Item] { spaceSafe.filter { !spaceSkip.contains($0.id) } }
    /// 首页那一个按钮要一起腾的：满 1 GB 才提
    var spaceOffer: [Space.Item] {
        let l = spacePicked
        return l.reduce(0) { $0 + $1.bytes } >= Space.worthIt ? l : []
    }
    var spaceOfferBytes: Int64 { spaceOffer.reduce(0) { $0 + $1.bytes } }
    func skipSpace(_ ids: [String], _ skip: Bool) {
        if skip { spaceSkip.formUnion(ids) } else { spaceSkip.subtract(ids) }
        UserDefaults.standard.set(Array(spaceSkip), forKey: Model.spaceSkipKey)
    }

    /// all：连要用户挑的也找出来（点进空间那页才做）
    func loadSpace(all: Bool) async {
        if all, spaceLooking { spaceWantsAll = true; return }
        guard !spaceLooking, !spaceBusy, !results.isEmpty else { return }
        if !all, let t = spaceSeen, Date().timeIntervalSince(t) < 3600 { return }
        spaceLooking = true
        let apps = results.map(\.app), downloads = all && spaceDownloads
        let r = await Task.detached(priority: .utility) { () -> ([Space.Item], AppLoad.Machine) in
            var l = Space.caches(apps) + Space.dev()
            let run = Space.Running.now()
            l = l.filter { !run.blocks($0) }.sorted { $0.bytes > $1.bytes }
            if all {
                // 上次查完以后删掉的，名单里还有它，得看它还在不在
                let here = Set(apps.filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.bundleID)), mine = Set(apps.filter { here.contains($0.bundleID) && !$0.path.hasPrefix("/Volumes/") }.map(\.bundleID))
                l += Space.leftovers(installed: here.union(Space.pluginIDs()), gone: Space.removed(now: mine))
                if downloads { l += Space.installers() }
            }
            return (l, AppLoad.machine())
        }.value
        spaceLooking = false
        defer { if spaceWantsAll { spaceWantsAll = false; Task { await loadSpace(all: true) } } }
        guard !spaceBusy else { return }
        spaceSeen = Date()
        withAnimation(.snappy(duration: 0.3)) {
            spaceItems = all ? r.0 : r.0 + spaceItems.filter { !$0.harmless }
            spaceFree = r.1.free; spaceDisk = r.1.disk
            if all { spaceSorted = true }
        }
    }

    /// 清一批。缓存直接清，留下的文件进备份，安装包进废纸篓
    @discardableResult
    func clearSpace(_ l: [Space.Item]) async -> SpaceResult {
        guard !spaceBusy, !l.isEmpty else { return SpaceResult() }
        spaceBusy = true
        let r = await Task.detached(priority: .userInitiated) { () -> (SpaceResult, Set<String>, Int64?) in
            var out = SpaceResult(), gone = Set<String>()
            for i in l {
                switch i.kind {
                case .cache, .dev:
                    // 每清一个之前再看一遍，别处刚打开的不动
                    let n = Space.clear(i, running: .now())
                    if n > 0 { out.freed += n; gone.insert(i.id) } else { out.failed += 1 }
                case .leftover:
                    if let rec = try? Installer.shared.clearLeftover(i) { out.later += rec.dataSnapshotBytes ?? 0; gone.insert(i.id) } else { out.failed += 1 }
                case .installer:
                    if Space.trash(i) { out.trashed += 1; out.later += i.bytes; gone.insert(i.id) } else { out.failed += 1 }
                }
            }
            return (out, gone, AppLoad.machine().free)
        }.value
        spaceBusy = false
        withAnimation(.snappy(duration: 0.3)) { spaceItems.removeAll { r.1.contains($0.id) }; spaceFree = r.2 }
        if r.0.later > 0 { reloadRecords(); refreshBackupSize() }
        return r.0
    }

    // MARK: macOS 自己

    func loadIssues() async {
        let raw = await SystemHealth.read()
        let l = SystemHealth.issues(raw)
        withAnimation(.snappy(duration: 0.3)) { if l != issues { issues = l }; fine = SystemHealth.fine(raw); macVersion = raw.os }
    }
    var issuesShown: [SystemHealth.Issue] { issues.filter { !issueSkip.contains($0.key) } }
    func skipIssue(_ i: SystemHealth.Issue) {
        issueSkip.insert(i.key)
        UserDefaults.standard.set(Array(issueSkip), forKey: Model.issueSkipKey)
    }
}

extension SystemHealth.Issue {
    /// 「不再提」记的是哪一条。新版 macOS 按版本记，下一版还会提
    var key: String {
        switch self {
        case .macUpdate(let v): return "update:" + v
        case .securityUpdatesOff: return "security"
        case .diskNotEncrypted: return "filevault"
        case .gatekeeperOff: return "gatekeeper"
        case .sipOff: return "sip"
        case .noBackup: return "backup"
        case .backupOld: return "backup-old"
        case .battery: return "battery"
        case .diskFailing: return "disk"
        case .restart: return "restart"
        }
    }
    var icon: String {
        switch self {
        case .macUpdate: return "arrow.down.circle"
        case .securityUpdatesOff: return "shield"
        case .diskNotEncrypted: return "lock.open"
        case .gatekeeperOff: return "app.badge"
        case .sipOff: return "gearshape"
        case .noBackup, .backupOld: return "clock.arrow.circlepath"
        case .battery: return "battery.50percent"
        case .diskFailing: return "internaldrive"
        case .restart: return "power"
        }
    }
    var title: String {
        switch self {
        case .macUpdate(let v): return L10n.t("\(v) 可以装了", "\(v) is ready to install")
        case .securityUpdatesOff: return L10n.t("安全更新不会自动装", "Security updates aren’t installed automatically")
        case .diskNotEncrypted: return L10n.t("磁盘没有加密", "The disk isn’t encrypted")
        case .gatekeeperOff: return L10n.t("来路不明的 App 不会被拦下", "Unverified apps aren’t blocked")
        case .sipOff: return L10n.t("系统文件的保护关着", "Protection for system files is off")
        case .noBackup: return L10n.t("没有设时间机器备份", "Time Machine isn’t set up")
        case .backupOld(let d): return L10n.t("\(d) 天没有备份了", "\(d) days since the last backup")
        case .battery(let p): return p.map { "\($0)%" }.map { L10n.t("电池最多只能充到新的时候的 \($0)", "The battery now holds \($0) of its original charge") } ?? L10n.t("电池该检修了", "The battery needs service")
        case .diskFailing: return L10n.t("磁盘自检没有通过", "The disk failed its self-check")
        case .restart(let d): return L10n.t("\(d) 天没有重启了", "\(d) days since the last restart")
        }
    }
    var detail: String {
        switch self {
        case .macUpdate: return L10n.t("在系统设置里装，中间会重启。", "Install it in System Settings. This Mac will restart.")
        case .securityUpdatesOff: return L10n.t("苹果补上漏洞以后，这台 Mac 要等你自己去装。", "When Apple fixes a security hole, this Mac waits for you to install the fix.")
        case .diskNotEncrypted: return L10n.t("打开 FileVault 以后，没有你的密码就读不到里面的文件。", "With FileVault on, nobody can read your files without your password.")
        case .gatekeeperOff: return L10n.t("macOS 平时会先核对开发者，再让新 App 打开，现在这一步关着。", "macOS normally checks who made a new app before it opens. That check is off.")
        case .sipOff: return L10n.t("要重启进恢复模式才能打开。", "You can turn it back on only from macOS Recovery.")
        case .noBackup: return L10n.t("硬盘坏了或者误删了文件，会找不回来。用别的办法备份的，点「不再提」。", "If the disk fails or a file is deleted by mistake, it can’t be recovered. If you back up another way, click Don’t Show Again.")
        case .backupOld: return L10n.t("接上备份盘，它会自己接着备份。", "Connect your backup disk and it will pick up where it left off.")
        case .battery: return L10n.t("用不了多久就要充电的话，可以换一块电池。", "If it no longer lasts long enough, the battery can be replaced.")
        case .diskFailing: return L10n.t("尽快把重要的文件拷出来，再拿去检修。", "Copy your important files somewhere else soon, then have it checked.")
        case .restart: return L10n.t("重启一次，积下来的临时文件和内存都会清掉。", "Restarting clears out temporary files and memory that have built up.")
        }
    }
    /// 带去系统设置的哪一页；常新不替用户改这些
    var settings: String? {
        switch self {
        case .macUpdate, .securityUpdatesOff: return "com.apple.Software-Update-Settings.extension"
        case .diskNotEncrypted: return "com.apple.settings.PrivacySecurity.extension?FileVault"
        case .gatekeeperOff: return "com.apple.settings.PrivacySecurity.extension?Security"
        case .noBackup, .backupOld: return "com.apple.Time-Machine-Settings.extension"
        case .battery: return "com.apple.Battery-Settings.extension"
        case .sipOff, .diskFailing, .restart: return nil
        }
    }
}

extension MacDetail {
    // MARK: 空间

    var spaceAll: [Space.Item] { model.spacePicked + model.spaceItems.filter { !$0.harmless && picks.space.contains($0.id) } }

    @ViewBuilder var spaceAct: some View {
        let l = spaceAll, kept = l.contains { $0.kind == .leftover }, trash = l.contains { $0.kind == .installer }, size = Fmt.bytes(l.reduce(0) { $0 + $1.bytes })
        if model.spaceBusy { act(L10n.t("正在清…", "Clearing…"), "", busy: true) {} }
        else if !model.spaceItems.isEmpty {
            act(l.isEmpty ? L10n.t("腾出空间", "Free Up Space") : L10n.t("腾出 \(size)", "Free Up \(size)"),
                l.isEmpty ? L10n.t("点哪块就清哪块", "Click the blocks you want to clear")
                    : l.contains(where: \.isDevices) ? L10n.t("iPhone 调试文件清掉以后，接上同版本的手机才会再有。", " iPhone debugging files come back only when you connect a phone on the same version.").trimmingCharacters(in: .whitespaces)
                    : kept && trash ? L10n.t("留下的文件先在备份里放 3 天，能放回；安装包进废纸篓。", "Leftover files are kept for 3 days so you can put them back. Installers go to the Trash.")
                    : kept ? L10n.t("留下的文件先在备份里放 3 天，能放回，之后才真正腾出来。", "Leftover files are kept for 3 days so you can put them back. The space is freed after that.")
                    : trash ? L10n.t("安装包进废纸篓，清倒以后才真正腾出来。", "Installers go to the Trash. The space is freed when you empty it.")
                    : L10n.t("都是缓存，用到时会自己再生成", "Only caches, which rebuild themselves when needed"),
                on: !l.isEmpty && !model.freshBusy, clear: { model.skipSpace(model.spaceSafe.map(\.id), true); picks.space = [] },
                fill: model.spaceSafe.contains { model.spaceSkip.contains($0.id) } ? { model.skipSpace(model.spaceSafe.map(\.id), false) } : nil) {
                model.ui(.space_clear)
                Task {
                    let r = await model.clearSpace(l)
                    withAnimation(.snappy(duration: 0.3)) { picks.space = []; model.spaceResult = r }
                }
            }
        }
    }

    func tapSafe(_ i: Space.Item) { model.skipSpace([i.id], !model.spaceSkip.contains(i.id)) }
    func tapAsk(_ i: Space.Item) { picks.space.formSymmetricDifference([i.id]) }

    @ViewBuilder var space: some View {
        let safe = model.spaceSafe, ask = model.spaceItems.filter { !$0.harmless }.sorted { $0.bytes > $1.bytes }, hunt = model.spaceSorted && !model.spaceDownloads
        // 右边一列最多放三块：两块加「旧安装包」时要高一些
        let tall: CGFloat = ask.count >= 2 && hunt ? (compact ? 230 : 250) : compact ? 176 : safe.count > 2 || ask.count >= 2 ? 250 : 200
        let can = safe.reduce(Int64(0)) { $0 + $1.bytes }, chosen = spaceAll.reduce(Int64(0)) { $0 + $1.bytes }   // 标题和按钮说同一个数
        stage(chosen > 0 ? L10n.t("能腾出 \(Fmt.bytes(chosen))", "You can free up \(Fmt.bytes(chosen))") : model.spaceFree.map { L10n.t("还剩 \(Fmt.bytes($0))", "\(Fmt.bytes($0)) free") } ?? L10n.t("正在看", "Checking"),
              model.spaceFree.flatMap { f in model.spaceDisk.map { L10n.t("磁盘一共 \(Fmt.bytes($0))，现在剩 \(Fmt.bytes(f))", "\(Fmt.bytes(f)) free of \(Fmt.bytes($0)) right now") } }) {
            if !model.spaceSorted { ProgressView().controlSize(.mini) }
            // 每一项放在哪、能在访达里看的那张单子
            if !model.spaceItems.isEmpty {
                let all = expanded.contains("space-safe") && expanded.contains("space-ask")
                link(all ? L10n.t("收起", "Show Less") : L10n.t("完整清单", "Full List")) { withAnimation(.snappy(duration: 0.28)) { if all { expanded.subtract(["space-safe", "space-ask"]) } else { expanded.formUnion(["space-safe", "space-ask"]) } } }
            }
        } act: { spaceAct } content: { to in
            if let r = model.spaceResult { spaceDone(r) }
            if let f = model.spaceFree, let d = model.spaceDisk, d > 0 {
                let own = ask.reduce(Int64(0)) { $0 + $1.bytes }
                VStack(alignment: .leading, spacing: 9) {
                    DiskBar(used: max(0, d - f), ask: own, safe: can, disk: d)
                    HStack(spacing: 20) {
                        key(AnyShapeStyle(DiskBar.usedInk), L10n.t("在用", "In use"), max(0, d - f - own - can))
                        if own > 0 { key(AnyShapeStyle(DiskBar.askInk), L10n.t("你来定", "Up to You"), own) }
                        if can > 0 { key(AnyShapeStyle(UP.accentBright), L10n.t("清了没坏处", "Safe to Clear"), can) }
                        key(AnyShapeStyle(Color.primary.opacity(0.10)), L10n.t("空着", "Free space"), f)
                    }
                }
            }
            HStack(alignment: .top, spacing: 26) {
                if !safe.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        blockHead(L10n.t("清了没坏处", "Safe to Clear"), L10n.t("正开着的 App 不动", "Open apps are left alone"))
                        SpaceBlocks(items: safe, tall: tall, on: { !model.spaceSkip.contains($0.id) }, tap: tapSafe) { toggle("space-safe", to) }
                    }
                }
                if !ask.isEmpty || hunt {
                    VStack(alignment: .leading, spacing: 12) {
                        blockHead(L10n.t("你来定", "Up to You"), nil)
                        if safe.isEmpty, !ask.isEmpty { SpaceBlocks(items: ask, tall: tall, on: { picks.space.contains($0.id) }, tap: tapAsk) { toggle("space-ask", to) } }
                        else {
                            VStack(spacing: 12) {
                                if let i = ask.first { SpaceBlock(i: i, on: picks.space.contains(i.id), big: false) { tapAsk(i) } }
                                if ask.count == 2, !hunt { SpaceBlock(i: ask[1], on: picks.space.contains(ask[1].id), big: false) { tapAsk(ask[1]) } }
                                else if ask.count >= 2 { side(L10n.t("还有 \(ask.count - 1) 个", "\(ask.count - 1) more"), L10n.t("看看", "Show")) { toggle("space-ask", to) } }
                                if hunt { huntCard }
                            }
                            .frame(height: tall)
                        }
                    }
                    .frame(maxWidth: safe.isEmpty ? .infinity : compact ? 170 : 210)
                }
            }
            .disabled(model.spaceBusy || model.freshBusy)
            if safe.isEmpty, ask.isEmpty { if model.spaceSorted { calm("checkmark.circle", L10n.t("没有值得清的缓存。", "No caches worth clearing.")) } else { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 70) } }
            if safe.isEmpty, !ask.isEmpty, hunt { huntCard.frame(maxWidth: 260).frame(height: 74) }
            if expanded.contains("space-safe"), !safe.isEmpty { spaceWall(L10n.t("清了没坏处", "Safe to Clear"), safe, note: L10n.t("都是缓存，用到时会自己再生成。正开着的 App 不动。", "These are caches that rebuild themselves. Apps that are open are left alone."), on: { !model.spaceSkip.contains($0.id) }) { l, on in model.skipSpace(l.map(\.id), !on) }.id("space-safe") }
            if expanded.contains("space-ask"), !ask.isEmpty {
                spaceWall(L10n.t("你来定", "Up to You"), ask, note: L10n.t("删掉的 App 留下的文件，和放了一个星期以上的安装包。", "Files left behind by deleted apps, and installers more than a week old.")
                          + (ask.contains(where: \.isDevices) ? L10n.t("iPhone 调试文件清掉以后，接上同版本的手机才会再有。", " iPhone debugging files come back only when you connect a phone on the same version.") : ""), on: { picks.space.contains($0.id) }) { l, on in
                    if on { picks.space.formUnion(l.map(\.id)) } else { picks.space.subtract(l.map(\.id)) }
                }
                .id("space-ask")
            }
            if !model.finds.isEmpty { FindsBlock(compact: compact) }
        }
        .task { if !Env.snapshot { model.spaceResult = nil; async let f: Void = model.lookFinds(); await model.loadSpace(all: true); await f } }
    }

    /// 磁盘条的图例
    func key(_ c: AnyShapeStyle, _ t: String, _ n: Int64) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 11, height: 11)
            Text(t).foregroundStyle(.secondary); Text(Fmt.bytes(n)).fontWeight(.medium).monospacedDigit()
        }
        .font(UP.small).lineLimit(1)
    }

    func blockHead(_ t: String, _ note: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) { Text(t).font(.system(size: 19, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8); if let note { Text(note).font(UP.small).foregroundStyle(.secondary).lineLimit(1) } }
    }
    func side(_ t: String, _ say: String, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 2) { Text(t).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Color.primary).monospacedDigit(); Text(say).font(UP.small).foregroundStyle(UP.accent) }
                .lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 58, maxHeight: 74, alignment: .leading)
                .plate(18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    /// 读「下载」系统会问一次，等用户自己点了再读
    var huntCard: some View {
        side(L10n.t("旧安装包", "Old Installers"), L10n.t("去「下载」里找", "Look in Downloads")) {
            model.ui(.space_downloads)
            model.spaceDownloads = true
            UserDefaults.standard.set(true, forKey: Model.spaceDownloadsKey)
            Task { await model.loadSpace(all: true); await model.lookFinds() }
        }
    }

    func spaceWall(_ title: String, _ l: [Space.Item], note: String, on: @escaping (Space.Item) -> Bool, set: @escaping ([Space.Item], Bool) -> Void) -> some View {
        let every = l.allSatisfy(on)
        return wall(title, l.count, note: note) { if l.count > 1 { group(every) { set(l, !every) } } } content: {
            ForEach(l) { i in
                IconPick(path: i.icon, name: i.name, note: Fmt.bytes(i.bytes), kind: i.kind == .leftover ? .gone : i.icon.isEmpty ? .script : .app, picked: on(i),
                         hint: i.kind == .installer ? L10n.t("进废纸篓", "Move to Trash") : i.kind == .leftover || i.isDevices ? L10n.t("清掉", "Remove") : L10n.t("清 \(Fmt.bytes(i.bytes))", "Clear \(Fmt.bytes(i.bytes))")) { set([i], !on(i)) }
                    .modifier(SpaceWhere(i: i))
            }
        }
        .disabled(model.spaceBusy || model.freshBusy)
    }

    func spaceDone(_ r: SpaceResult) -> some View {
        let ok = r.freed + r.later > 0
        return HStack(spacing: 14) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle").font(.system(size: 24)).foregroundStyle(ok ? UP.accent : UP.warning)
            VStack(alignment: .leading, spacing: 3) {
                if r.freed > 0 { Text(L10n.t("腾出了 \(Fmt.bytes(r.freed))", "Freed \(Fmt.bytes(r.freed))")).font(.system(size: 15, weight: .semibold)).monospacedDigit() }
                if r.later > 0 { Text(L10n.t("还有 \(Fmt.bytes(r.later)) 在备份或废纸篓里，过了 3 天或清倒以后腾出来。", "Another \(Fmt.bytes(r.later)) is in the backup or Trash. It’s freed after 3 days or when you empty the Trash.")).font(UP.small).foregroundStyle(.secondary) }
                if r.failed > 0 { Text(L10n.t("\(r.failed) 个没清，可能刚被打开，或者没有权限动它。", "Not cleared: \(r.failed). They may have just been opened, or Freshen isn’t allowed to change them.")).font(UP.small).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if r.later > 0 { link(L10n.t("看记录", "History")) { go(.history) } }
        }
        .padding(16).plate(18)
    }

    // MARK: macOS：左边是查到正常的，右边一条要留意的一张卡

    @ViewBuilder var system: some View {
        let l = model.issuesShown, latest = model.fine.contains(.upToDate), n = l.count
        stage("macOS" + (model.macVersion.map { " " + $0 } ?? ""),
              model.macVersion == nil ? L10n.t("正在看", "Checking") : n == 0 ? (latest ? L10n.t("已经是最新的，没有要留意的", "Up to date, and nothing needs your attention") : L10n.t("没有要留意的", "Nothing needs your attention"))
                : latest ? L10n.t("已经是最新的，有 \(n) 处要留意", "Up to date. Worth a look: \(n)") : L10n.t("有 \(n) 处要留意", "Worth a look: \(n)")) { EmptyView() } act: { EmptyView() } content: { _ in
            HStack(alignment: .top, spacing: narrow ? 18 : 26) {
                FineCard(fine: model.fine.filter { $0 != .upToDate }, tall: compact ? 230 : 400).frame(maxWidth: n == 0 ? .infinity : narrow ? 300 : 370)
                if n > 0 { VStack(spacing: 14) { ForEach(l, id: \.self) { issue($0) } }.frame(maxWidth: .infinity) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await model.loadIssues() } }
    }

    func issue(_ i: SystemHealth.Issue) -> some View {
        block(22) {
            let row = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
            row {
                VStack(alignment: .leading, spacing: 5) {
                    Text(i.title).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(i == .diskFailing ? UP.warning : .primary)
                    Text(i.detail).font(.system(size: 13.5)).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                if !narrow { Spacer(minLength: 8) }
                let side = narrow ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .trailing, spacing: 9))
                side {
                    if let s = i.settings, let u = URL(string: "x-apple.systempreferences:" + s) {
                        Button(L10n.t("去设置", "Open Settings")) { model.ui(.system_fix); NSWorkspace.shared.open(u) }.buttonStyle(PillStyle()).fixedSize()
                    }
                    link(L10n.t("不再提", "Don’t Show Again")) { withAnimation(.snappy(duration: 0.25)) { model.skipIssue(i) } }
                }
            }
        }
    }
}

extension SystemHealth.Fine {
    var title: String {
        switch self {
        case .upToDate: return L10n.t("系统是最新的", "macOS is up to date")
        case .securityUpdates: return L10n.t("安全更新会自动装", "Security updates install automatically")
        case .diskEncrypted: return L10n.t("磁盘已加密", "The disk is encrypted")
        case .gatekeeper: return L10n.t("来路不明的 App 会被拦下", "Unverified apps are blocked")
        case .sip: return L10n.t("系统文件受保护", "System files are protected")
        case .backup: return L10n.t("时间机器最近备份过", "Time Machine backed up recently")
        case .battery(let p): return p.map { "\($0)%" }.map { L10n.t("电池正常，能充到新的时候的 \($0)", "The battery is fine and holds \($0) of its original charge") } ?? L10n.t("电池正常", "The battery is fine")
        case .disk: return L10n.t("磁盘自检通过", "The disk passed its self-check")
        }
    }
}

/// 用户自己的壁纸，底下列着查到正常的几项
struct FineCard: View {
    @ObservedObject private var scene = MacScene.shared
    let fine: [SystemHealth.Fine]
    let tall: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: tall > 300 ? 11 : 6) {
            Spacer(minLength: 0)
            ForEach(fine, id: \.self) { f in
                HStack(alignment: .firstTextBaseline, spacing: 9) { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)); Text(f.title).font(.system(size: 14, weight: .medium)).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
            }
        }
        .foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        .padding(24).frame(maxWidth: .infinity, minHeight: tall, alignment: .bottomLeading)
        .background {
            ZStack {
                if let w = scene.wall { Image(nsImage: w).resizable().aspectRatio(contentMode: .fill) } else { Color.gray }
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.62)], startPoint: UnitPoint(x: 0.5, y: 0.25), endPoint: .bottom)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

// MARK: - 空间的画：一条磁盘、按大小画的块

/// 灰的已经用着，浅绿的由你定，绿的清了没坏处。太细的也留 6 点宽，看得见
struct DiskBar: View {
    let used: Int64, ask: Int64, safe: Int64, disk: Int64
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, at = { (n: Int64) in n > 0 ? max(6, w * CGFloat(Double(n) / Double(disk))) : 0 }
            HStack(spacing: 2) {
                Rectangle().fill(DiskBar.usedInk).frame(width: max(0, min(at(max(0, used - ask - safe)), w - at(ask) - at(safe) - 10)))
                if ask > 0 { Rectangle().fill(DiskBar.askInk).frame(width: at(ask)) }
                if safe > 0 { Rectangle().fill(UP.accentBright).frame(width: at(safe)) }
                Spacer(minLength: 0)
            }
        }
        .overlay(LinearGradient(stops: [.init(color: .white.opacity(0.5), location: 0), .init(color: .white.opacity(0.1), location: 0.45), .init(color: .clear, location: 0.46), .init(color: .black.opacity(0.10), location: 1)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
        .frame(height: 30).clipShape(Capsule()).padding(3)
        .background { Capsule().fill(UP.dynamic(light: 0xD5DDDE, dark: 0x0C0E0F)).overlay(Capsule().strokeBorder(LinearGradient(colors: [.black.opacity(0.16), .white.opacity(0.7)], startPoint: .top, endPoint: .bottom), lineWidth: 1).opacity(0.7)) }
        .accessibilityHidden(true)
    }
    static let usedInk = UP.dynamic(light: 0xC9D1D6, dark: 0x5F6975), askInk = UP.dynamic(light: 0x9BDCC8, dark: 0x2B7F69)
}

/// 最大的两块占满高，后面的两个一列；放不下的收成最后一块
struct SpaceBlocks: View {
    let items: [Space.Item]
    let tall: CGFloat
    let on: (Space.Item) -> Bool
    let tap: (Space.Item) -> Void
    let more: () -> Void
    var body: some View {
        let n = items.count, shown = n <= 6 ? items : Array(items.prefix(5)), small = Array(shown.dropFirst(2))
        let first = Double(shown.first?.bytes ?? 1), second = Double(shown.dropFirst().first?.bytes ?? 0)
        // 第二块按大小走，但不窄到放不下字
        let share = min(1, max(0.62, second / max(1, first)))
        GeometryReader { g in
            let cols = CGFloat((small.count + (n > shown.count ? 1 : 0) + 1) / 2), gap: CGFloat = 12
            let unit = (g.size.width - gap * (cols + (n > 1 ? 1 : 0))) / (cols * 0.86 + (n > 1 ? 1.55 * (1 + share) : 1.55)), one = n == 1 ? min(g.size.width, 380) : unit * 1.55
            HStack(alignment: .top, spacing: gap) {
                if let i = shown.first { SpaceBlock(i: i, on: on(i), big: true) { tap(i) }.frame(width: one) }
                if shown.count > 1 { SpaceBlock(i: shown[1], on: on(shown[1]), big: true) { tap(shown[1]) }.frame(width: n == 2 ? min(unit * 1.55 * share, 380) : unit * 1.55 * share) }
                ForEach(Array(stride(from: 0, to: small.count + (n > shown.count ? 1 : 0), by: 2)), id: \.self) { k in
                    VStack(spacing: gap) {
                        ForEach(k..<min(k + 2, small.count + (n > shown.count ? 1 : 0)), id: \.self) { j in
                            if j < small.count { SpaceBlock(i: small[j], on: on(small[j]), big: false) { tap(small[j]) } }
                            else {
                                Button(action: more) {
                                    VStack(spacing: 3) {
                                        Text("+\(n - shown.count)").font(.system(size: 20, weight: .semibold)).monospacedDigit()
                                        Text(Fmt.bytes(items.dropFirst(shown.count).reduce(0) { $0 + $1.bytes })).font(UP.small).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                    .frame(maxWidth: .infinity, maxHeight: .infinity).plate(20).contentShape(Rectangle())
                                }
                                .buttonStyle(UPLink()).accessibilityLabel(L10n.t("还有 \(n - shown.count) 个", "\(n - shown.count) more"))
                            }
                        }
                    }
                    .frame(width: unit * 0.86)
                }
            }
        }
        .frame(height: tall)
    }
}

struct SpaceBlock: View {
    let i: Space.Item
    let on: Bool
    let big: Bool
    let tap: () -> Void
    @State private var hover = false
    var body: some View {
        Button { withAnimation(.snappy(duration: 0.18)) { tap() } } label: {
            VStack(alignment: .leading, spacing: 2) {
                if i.icon.isEmpty, i.kind != .leftover {
                    // 命令行工具没有图标，给一个终端样子的
                    Text(">_").font(.system(size: big ? 18 : 12, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
                        .frame(width: big ? 48 : 32, height: big ? 48 : 32).background(RoundedRectangle(cornerRadius: big ? 11 : 7.5, style: .continuous).fill(Color(red: 0.11, green: 0.17, blue: 0.15)))
                } else { StartupIcon(path: i.icon, size: big ? 52 : 34, kind: i.kind == .leftover ? .gone : .app)
                    .background { if i.kind == .leftover { RoundedRectangle(cornerRadius: big ? 12 : 8, style: .continuous).fill(UP.dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.7, darkAlpha: 0.12)) } } }
                Spacer(minLength: 2)
                Text(Fmt.bytes(i.bytes)).font(.system(size: big ? 27 : 17, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.7)
                Text(i.kind == .leftover ? L10n.t("\(i.name) 删掉后留下的", "Left behind by \(i.name)") : i.harmless ? L10n.t("\(i.name) 的缓存", "\(i.name) cache") : i.name).font(UP.small).foregroundStyle(.secondary).minimumScaleFactor(0.85)
            }
            .lineLimit(1).padding(.horizontal, big ? 18 : 14).padding(.vertical, big ? 16 : 11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                Slab(radius: 20, lit: on).brightness(hover ? 0.015 : 0)
            }
            .overlay(alignment: .topTrailing) { if !on { Untick().offset(x: -11, y: 11) } }
            .overlay(alignment: .topTrailing) { if on { Tick().offset(x: -11, y: 11).transition(.scale(scale: 0.3).combined(with: .opacity)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .modifier(SpaceWhere(i: i))
        .accessibilityLabel(i.name).accessibilityValue(Fmt.bytes(i.bytes)).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 停上去看路径，右键在访达里看
struct SpaceWhere: ViewModifier {
    let i: Space.Item
    func body(content: Content) -> some View {
        content.help(i.name + "\n" + i.urls.map { $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }.joined(separator: "\n"))
            .contextMenu { Button(L10n.t("在访达中显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting(i.urls) } }
    }
}
