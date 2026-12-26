import SwiftUI
import AppKit
import UpkeepCore

// 「一键加速」（第三十六轮，12-26 作者「一键加速这样的功能也用上，让用户有一些爽感」）。
// 按一下做四件真会让 Mac 变快的事：退出开着没在用的 App，请后台忙着的让出快核心，关掉建议关的开机启动，磁盘快满时清掉会再生成的缓存。
// 不放「释放内存」、修权限、重建搜索索引：依据写在 docs/product-thinking.md 第三十六轮。
// 爽感来自真的发生了：每退出一个，它的图标才被吸进圆盘，数字才往上走。

struct BoostRun: Equatable {
    struct App: Equatable { let path: String, name: String, bytes: Int64 }
    var apps: [App] = []
    /// 要关几个开机启动、要清多少缓存
    var startup = 0, room: Int64 = 0
    /// 请去让路的，和它们原来占着几个核心
    var busy: [String] = [], cores = 0.0, moved = false
    var gone: Set<String> = [], startupDone = 0, roomDone: Int64 = 0
    var stuck: [String] = []
    var working = true
    /// 原来内存偏紧，做完以后够用了
    var wasTight = false, eased = false

    var freed: Int64 { apps.filter { gone.contains($0.path) }.reduce(0) { $0 + $1.bytes } }
    var won: Bool { !working && (!gone.isEmpty || moved || startupDone > 0 || roomDone > 0) }
    var progress: Double {
        guard working else { return 1 }
        let all = apps.count + (startup > 0 ? 1 : 0) + (room > 0 ? 1 : 0) + busy.count
        return all == 0 ? 0 : Double(gone.count + (startupDone > 0 ? 1 : 0) + (roomDone > 0 ? 1 : 0) + (moved ? busy.count : 0)) / Double(all)
    }
}

extension Model {
    /// 一键加速里顺手关的开机启动：建议关的，而且不用输密码
    var boostStartup: [StartupOwner] { startupToOffer.filter { w in startupOff(w) && (PasswordFree.isOn || !startupTodo(w).contains(where: \.system)) } }
    /// 磁盘不紧时清缓存不会变快，就不算进加速里
    var boostRoom: [Space.Item] { speed?.machine.diskTight == true ? spaceOffer : [] }

    /// 请它们自己退出，不强制：有没保存内容的会先问用户
    func runBoost(_ l: [SpeedItem], busy: [SpeedItem], off: [StartupOwner], room: [Space.Item]) async {
        guard !speedQuitting, !freshBusy, !startupBusy, !l.isEmpty || !busy.isEmpty || !off.isEmpty || !room.isEmpty else { return }
        ui(.speed_boost)
        speedQuitting = true
        var run = BoostRun(apps: l.map { .init(path: $0.path, name: $0.name, bytes: $0.bytes) }, startup: off.count, room: room.reduce(0) { $0 + $1.bytes }, wasTight: memoryTight)
        run.busy = busy.map(\.path); run.cores = busy.reduce(0) { $0 + $1.cores }
        func show() { withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { boost = run } }
        show()
        if !busy.isEmpty {
            // 先记下来再挪：常新中途没了，下次打开也放得回去
            let paths = Set(run.busy)
            AppAside.saved = aside.union(paths)
            let ok = await Task.detached { AppAside.move(paths, aside: true) }.value
            aside.formUnion(ok); AppAside.saved = aside
            run.busy.removeAll { !ok.contains($0) }
            run.moved = !ok.isEmpty
            speedBusy.subtract(ok)
            show()
        }
        // 先关开机启动：系统还看着它的后台部分时，退出后又会被拉起来
        if !off.isEmpty {
            let (keys, moved) = await turnOffStartup(off, showNotice: false)
            run.startupDone = keys.isEmpty && moved.isEmpty ? 0 : off.count
            show()
        }
        let paths = Set(l.map(\.path))
        let before = await Task.detached { AppLoad.processes().filter { paths.contains($0.app) } }.value
        for a in NSWorkspace.shared.runningApplications { if let p = a.bundleURL?.path, paths.contains(p) { a.terminate() } }
        var left = before, waiting = paths
        let end = Date().addingTimeInterval(10)
        while !waiting.isEmpty, Date() < end {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let now = left
            left = await Task.detached { now.filter(AppLoad.alive) }.value
            let open = Set(NSWorkspace.shared.runningApplications.compactMap { $0.isTerminated ? nil : $0.bundleURL?.path })
            // 真退出了才算；几个一起退出的，一个一个收进去，看得清
            for i in l where waiting.contains(i.path) && !open.contains(i.path) && !left.contains(where: { $0.app == i.path }) {
                waiting.remove(i.path); run.gone.insert(i.path); show()
                try? await Task.sleep(nanoseconds: 220_000_000)
            }
        }
        run.stuck = l.filter { waiting.contains($0.path) }.map(\.name)
        if !room.isEmpty { run.roomDone = await clearSpace(room).freed; show() }
        let tight = await Task.detached { AppLoad.machine().pressure != .normal }.value
        run.eased = run.wasTight && !tight
        run.working = false
        speedQuitting = false
        speedIdle.subtract(run.gone)
        show()
        if run.won { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        await lookSpeed()
    }

    /// 放回全速。不给名单就是全部
    func restoreAside(_ only: Set<String>? = nil) {
        let l = only ?? aside
        withAnimation(.snappy(duration: 0.3)) { aside.subtract(l) }
        AppAside.saved = aside
        Task.detached(priority: .userInitiated) { _ = AppAside.move(l, aside: false) }
    }

    /// 后悔了：把刚退出的几个在后台打开
    func reopenBoost() {
        guard let r = boost, !r.working else { return }
        ui(.speed_reopen)
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        for p in r.gone { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: p), configuration: c) }
        withAnimation(.snappy(duration: 0.3)) { boost = nil }
        Task { try? await Task.sleep(nanoseconds: 2_000_000_000); await lookSpeed() }
    }
}

extension MacDetail {
    var speedPicked: [SpeedItem] { model.speedItems.filter { $0.quits && picks.speed.contains($0.path) }.sorted { $0.bytes > $1.bytes } }
    var speedChoice: Binding<Set<String>> {
        Binding(get: { picks.speed }, set: { new in
            picks.speedKept.formUnion(picks.speed.subtracting(new)); picks.speedKept.subtract(new)
            picks.speed = new
            // 上一次的结果看过了，又开始挑：回到能按的样子
            if model.boost?.working == false { model.boost = nil }
        })
    }
    func seedSpeed() { picks.speed.formUnion(model.speedIdle.subtracting(picks.speedKept)) }

    var boostBusy: [SpeedItem] { model.speedItems.filter { model.speedBusy.contains($0.path) && !picks.speed.contains($0.path) } }

    @ViewBuilder var boostHero: some View {
        let l = speedPicked, off = picks.boostStartup ? model.boostStartup : [], room = picks.boostSpace ? model.boostRoom : []
        let busy = picks.boostAside ? boostBusy : []
        let tiles: [HomePage] = (off.isEmpty ? [] : [.startup]) + (room.isEmpty ? [] : [.space])
        HStack(alignment: .center, spacing: narrow ? 22 : 44) {
            BoostDial(icons: l.map(\.path) + busy.map(\.path), tiles: tiles, run: model.boost, size: compact ? 216 : 260) {
                Task {
                    await model.runBoost(l, busy: busy, off: off, room: room)
                    if let g = model.boost?.gone { picks.speed.subtract(g) }
                }
            }
            Group {
                if let r = model.boost, !r.working { boostDone(r) } else { boostList(l) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, compact ? 0 : 4)
    }

    /// 按下去会做什么，一行一件；后两件点了可以不做
    @ViewBuilder func boostList(_ l: [SpeedItem]) -> some View {
        let r = model.boost, off = model.boostStartup, room = model.boostRoom.reduce(Int64(0)) { $0 + $1.bytes }
        VStack(alignment: .leading, spacing: compact ? 14 : 20) {
            if let r, r.working {
                if !r.apps.isEmpty { boostRow(.speed, L10n.t("退出了 \(r.gone.count) / \(r.apps.count) 个 App", "Quit \(r.gone.count) of \(r.apps.count) apps"), L10n.t("有没保存的，会先问你", "Apps with unsaved work will ask you first"), r.gone.count == r.apps.count) }
                if !r.busy.isEmpty { boostRow(.speed, L10n.t("让 \(r.busy.count) 个后台 App 让路", "Background apps to slow down: \(r.busy.count)"), nil, r.moved, icon: "tortoise.fill") }
                if r.startup > 0 { boostRow(.startup, L10n.t("关掉 \(r.startup) 个开机启动", "Startup apps to turn off: \(r.startup)"), nil, r.startupDone > 0) }
                if r.room > 0 { boostRow(.space, L10n.t("清掉 \(Fmt.bytes(r.room)) 缓存", "Caches to clear: \(Fmt.bytes(r.room))"), nil, r.roomDone > 0) }
            } else {
                boostRow(.speed, l.isEmpty ? L10n.t("没有闲着的 App", "No idle apps") : L10n.t("退出 \(l.count) 个 App", "Apps to quit: \(l.count)"),
                         l.isEmpty ? L10n.t("想退出哪个，点下面的柱子", "To quit one anyway, click its bar below")
                            : l.contains { $0.caution != nil } ? L10n.t("里面有安全、网络或同步一类的，退出后要自己打开才能用。", "Includes security, network or sync apps. After quitting, you’ll have to open those yourself.")
                            : L10n.t("能腾出 \(StartupPage.memory(l.reduce(0) { $0 + $1.bytes })) 内存，没保存的会先问你", "Frees \(StartupPage.memory(l.reduce(0) { $0 + $1.bytes })) of memory. Unsaved work asks first"), nil)
                if !boostBusy.isEmpty { boostRow(.speed, L10n.t("让 \(boostBusy.count) 个后台 App 让路", "Background apps to slow down: \(boostBusy.count)"), L10n.t("\(boostBusy.map(\.name).joined(separator: "、"))占着处理器。让它慢点跑，切过去就恢复全速", "\(boostBusy.map(\.name).joined(separator: ", ")): busy in the background. Full speed returns when you switch back"), nil, $picks.boostAside, icon: "tortoise.fill") }
                if !off.isEmpty { boostRow(.startup, L10n.t("关掉 \(off.count) 个开机启动", "Startup apps to turn off: \(off.count)"), L10n.t("下次开机更快，随时能开回来", "Faster next startup. You can turn them back on"), nil, $picks.boostStartup) }
                if room > 0 { boostRow(.space, L10n.t("清掉 \(Fmt.bytes(room)) 缓存", "Caches to clear: \(Fmt.bytes(room))"), L10n.t("磁盘快满了，会拖慢整台 Mac", "The disk is almost full, which slows the whole Mac"), nil, $picks.boostSpace) }
            }
        }
    }

    func boostRow(_ p: HomePage, _ t: String, _ sub: String?, _ done: Bool?, _ on: Binding<Bool>? = nil, icon: String? = nil) -> some View {
        let row = HStack(spacing: 13) {
            if let icon { Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(UP.accent).frame(width: 34, height: 34).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(UP.accentSoft)) } else { ModuleTile(part: p, size: 34, soft: true) }
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(.system(size: 16, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                if let sub { Text(sub).font(UP.small).foregroundStyle(.secondary).monospacedDigit() }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let on { if on.wrappedValue { Tick() } else { Untick() } }
            if let done { if done { Tick().transition(.scale(scale: 0.3).combined(with: .opacity)) } else { ProgressView().controlSize(.small) } }
        }
        .opacity(on?.wrappedValue == false ? 0.5 : 1).contentShape(Rectangle())
        return Group {
            if let on { Button { withAnimation(.snappy(duration: 0.25)) { on.wrappedValue.toggle() } } label: { row }.buttonStyle(.plain).accessibilityAddTraits(on.wrappedValue ? .isSelected : []) } else { row }
        }
        .frame(maxWidth: 440, alignment: .leading)
    }

    func boostDone(_ r: BoostRun) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(!r.won ? L10n.t("都没有退出", "Nothing quit") : r.eased ? L10n.t("内存松下来了", "Memory has eased up") : L10n.t("加速好了", "All sped up"))
                .font(.system(size: compact ? 26 : 32, weight: .bold)).tracking(-0.4)
            VStack(alignment: .leading, spacing: 6) {
                if !r.gone.isEmpty { Text(L10n.t("退出了 \(r.gone.count) 个 App，它们原来占着 \(StartupPage.memory(r.freed)) 内存", "Apps quit: \(r.gone.count). They were using \(StartupPage.memory(r.freed)) of memory")) }
                if r.moved { Text(L10n.t("\(r.busy.count) 个后台 App 让出了快核心，切过去就恢复全速", "Background apps slowed down: \(r.busy.count). They return to full speed when you switch to them")) }
                if r.startupDone > 0 { Text(L10n.t("关掉了 \(r.startupDone) 个开机启动，下次开机见效", "Startup apps turned off: \(r.startupDone). You’ll notice at the next startup")) }
                if r.roomDone > 0 { Text(L10n.t("清掉了 \(Fmt.bytes(r.roomDone)) 缓存", "Caches cleared: \(Fmt.bytes(r.roomDone))")) }
                if !r.stuck.isEmpty { Text(L10n.t("\(r.stuck.joined(separator: "、")) 没有退出，可能有没保存的内容。", "\(r.stuck.joined(separator: ", ")) didn’t quit, maybe because of unsaved work.")).foregroundStyle(.secondary) }
            }
            .font(.system(size: 15)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18) {
            if r.moved, !model.aside.isEmpty { link(L10n.t("让它们恢复全速", "Restore Full Speed")) { model.restoreAside() } }
            if !r.gone.isEmpty { link(L10n.t("重新打开刚退出的", "Reopen Them")) { model.reopenBoost() } }
            }
            .padding(.top, 4)
        }
        .transition(.opacity)
    }
}

/// 中间一个大圆按钮，要退出的 App 围着它。按下去，退出一个收进来一个，外圈走一截
struct BoostDial: View {
    let icons: [String]
    let tiles: [HomePage]
    let run: BoostRun?
    let size: CGFloat
    let tap: () -> Void
    @State private var hover = false
    @State private var wave: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var still

    private struct Bit: Identifiable { let id: String, path: String?, tile: HomePage?, gone: Bool }
    private var bits: [Bit] {
        let paths = run.map { $0.apps.map(\.path) + $0.busy } ?? icons
        var t = tiles
        if let r = run { t = (r.startup > 0 ? [.startup] : []) + (r.room > 0 ? [.space] : []) }
        let l = paths.prefix(10 - t.count).map { p in Bit(id: p, path: p, tile: nil, gone: run.map { $0.gone.contains(p) || ($0.moved && $0.busy.contains(p)) } ?? false) }
        return l + t.map { p in Bit(id: "\(p)", path: nil, tile: p, gone: p == .startup ? (run?.startupDone ?? 0) > 0 : (run?.roomDone ?? 0) > 0) }
    }

    var body: some View {
        let core = size * 0.56, orbit = size * 0.405, l = bits, idle = run == nil, can = !l.isEmpty && idle
        ZStack {
            // 做完那一下，一圈往外散开
            Circle().stroke(UP.accent.opacity(0.5), lineWidth: 3).frame(width: core, height: core).scaleEffect(wave).opacity(wave > 1 ? Double(max(0, 1.75 - wave)) : 0)
            Circle().fill(Color.primary.opacity(0.045)).frame(width: size, height: size)
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 5).frame(width: core + 16, height: core + 16)
            Circle().trim(from: 0, to: run?.progress ?? 0).stroke(UP.accent, style: .init(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90)).frame(width: core + 16, height: core + 16)
            ForEach(Array(l.enumerated()), id: \.element.id) { n, b in
                let a = Double(n) / Double(max(1, l.count)) * 2 * .pi - .pi / 2
                Group { if let p = b.path { AppIcon(path: p, size: 40) } else if let t = b.tile { ModuleTile(part: t, size: 34, soft: true) } }
                    .scaleEffect(b.gone ? 0.15 : 1).opacity(b.gone || run?.working == false ? 0 : 1)
                    .offset(x: b.gone && !still ? 0 : cos(a) * orbit, y: b.gone && !still ? 0 : sin(a) * orbit)
                    .animation(.easeIn(duration: 0.42), value: b.gone)
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
            }
            Button(action: tap) {
                ZStack {
                    if let d = Objects.image("dial") {
                        Image(nsImage: d).resizable().interpolation(.high).frame(width: core * 1.2, height: core * 1.2).saturation(can || !idle ? 1 : 0.1).brightness(hover && can ? 0.04 : 0)
                            .shadow(color: UP.dynamic(light: 0x26383C, dark: 0x000000, lightAlpha: 0.28, darkAlpha: 0.5), radius: hover && can ? 18 : 12, y: 8)
                    } else {
                    Circle().fill(LinearGradient(colors: can || !idle ? [UP.dynamic(light: 0x25B890, dark: 0x2BBB95), UP.dynamic(light: 0x0E8F6E, dark: 0x14916F)] : [Color.secondary.opacity(0.35), Color.secondary.opacity(0.5)], startPoint: .top, endPoint: .bottom))
                        .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
                        .shadow(color: UP.dynamic(light: 0x0B705C, dark: 0x000000, lightAlpha: can || !idle ? 0.35 : 0, darkAlpha: 0.4), radius: hover && can ? 20 : 13, y: 7)
                    }
                    face.scaleEffect(0.86).shadow(color: .black.opacity(0.25), radius: 2, y: 1).foregroundStyle(.white)
                }
                .contentShape(Circle())
            }
            .buttonStyle(Press()).frame(width: core, height: core).disabled(!can)
            .scaleEffect(hover && can && !still ? 1.035 : 1).animation(.spring(response: 0.3, dampingFraction: 0.6), value: hover)
            .onHover { hover = $0 }
        }
        .frame(width: size, height: size)
        .onChange(of: run?.won ?? false) { _, w in
            guard w, !still else { return }
            wave = 1.001
            withAnimation(.easeOut(duration: 0.8)) { wave = 1.75 }
        }
    }

    @ViewBuilder private var face: some View {
        if let r = run {
            VStack(spacing: 2) {
                if !r.working { Image(systemName: r.won ? "checkmark" : "exclamationmark").font(.system(size: 20, weight: .bold)).transition(.scale.combined(with: .opacity)) }
                if r.freed > 0 {
                    Text(StartupPage.memory(r.freed)).font(.system(size: size * 0.098, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText(countsDown: false))
                    Text(L10n.t("内存腾了出来", "of memory freed")).font(.system(size: 11.5, weight: .medium)).opacity(0.85).lineLimit(2).multilineTextAlignment(.center)
                } else if r.moved {
                    Text(String(format: "%.1f", r.cores)).font(.system(size: size * 0.115, weight: .bold)).monospacedDigit()
                    Text(L10n.t("个核心让了出来", "cores freed up")).font(.system(size: 11.5, weight: .medium)).opacity(0.85).lineLimit(2).multilineTextAlignment(.center)
                } else if r.working { ProgressView().controlSize(.small).tint(.white) }
            }
            .padding(.horizontal, 14)
        } else if bits.isEmpty {
            Text(L10n.t("先挑几个", "Pick Some First")).font(.system(size: 16, weight: .semibold)).multilineTextAlignment(.center).padding(.horizontal, 14)
        } else {
            VStack(spacing: 5) {
                Image(systemName: "bolt.fill").font(.system(size: size * 0.115, weight: .semibold))
                Text(L10n.t("一键加速", "Speed Up")).font(.system(size: size * 0.078, weight: .bold)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 12)
        }
    }

    private struct Press: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.scaleEffect(configuration.isPressed ? 0.93 : 1).animation(.spring(response: 0.22, dampingFraction: 0.55), value: configuration.isPressed)
        }
    }
}
