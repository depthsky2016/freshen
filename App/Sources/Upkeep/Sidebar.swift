import SwiftUI
import AppKit
import UpkeepCore

// 侧边栏（第三十五轮，12-26 作者「有没有可能就是把它变成一个侧边栏那种，点不同的栏切换不同的模块呢」）。
// 整个窗口只有这一处导航：这台 Mac、七个模块、严选和我的 App。每项一个图标、一个名字、一句现在的情况。
// 12-04 那版侧栏被说奇怪，是因为里面一半是平时用不到的状态、蓝绿两套颜色、三栏三种底色。
// 这次一项就是一件事，侧栏浮在和内容同一片底色上，选中的颜色就是那个模块的颜色。

/// 模块的方图标：macOS 那格是用户自己的壁纸和系统版本，其余一种颜色一个白符号
struct ModuleTile: View {
    @ObservedObject private var scene = MacScene.shared
    let part: HomePage
    var size: CGFloat = 56
    /// 页头那个是实心的，一页只有一个；列在内容里的用淡的
    var soft = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        if let n = part.object, let i = Objects.image(n) {
            Image(nsImage: i).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: size, height: size)
                .shadow(color: UP.dynamic(light: 0x26383C, dark: 0x000000, lightAlpha: 0.22, darkAlpha: 0.5), radius: size * 0.07, x: size * 0.02, y: size * 0.06)
        } else { ZStack {
            if part == .system, !soft {
                if let w = scene.wall { Image(nsImage: w).resizable().aspectRatio(contentMode: .fill).frame(width: size, height: size) } else { HomePage.fresh }
                Text("\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)").font(.system(size: size * 0.43, weight: .semibold)).foregroundStyle(.white).shadow(color: .black.opacity(0.45), radius: size * 0.05, y: 1)
            } else {
                if soft { UP.accentSoft } else { HomePage.fresh }
                Image(systemName: part.glyph).font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(soft ? UP.accent : .white)
            }
        }
        .frame(width: size, height: size).clipShape(shape) }
    }
}

struct Sidebar: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var scene = MacScene.shared
    @ObservedObject private var box = ToolBox.shared
    static let parts: [HomePage] = [.updates, .startup, .space, .speed, .permissions, .uninstall, .addons, .system, .tools]
    /// 从上到下，⌘1 到 ⌘0
    static let all: [HomePage] = [.mac] + parts + [.discover, .home]
    static let width: CGFloat = 208
    let on: HomePage?
    /// 开场时收着，落定了一行行出来
    var shown = true
    let open: (HomePage) -> Void
    enum Mark { case none, busy, done }

    var body: some View {
        GeometryReader { g in
            let tight = g.size.height < 660
            VStack(spacing: tight ? 1 : 3) {
                row(.mac, tight)
                Color.clear.frame(height: tight ? 4 : 10)
                ForEach(Sidebar.parts, id: \.self) { row($0, tight) }
                Spacer(minLength: 6)
                row(.discover, tight)
                row(.home, tight)
            }
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 8)
        }
        .frame(width: Sidebar.width)
        .background {
            let s = RoundedRectangle(cornerRadius: 18, style: .continuous)
            Color.clear.plate(18).clipShape(s)
                .padding(.top, 8).ignoresSafeArea(edges: .top).opacity(shown ? 1 : 0)
                .animation(shown && model.showIntro && !Env.snapshot ? .easeOut(duration: 0.45).delay(0.75) : nil, value: shown)
        }
        .padding(.leading, 8).padding(.bottom, 8)
        .accessibilityElement(children: .contain).accessibilityLabel(L10n.t("侧边栏", "Sidebar"))
    }

    func row(_ p: HomePage, _ tight: Bool) -> some View {
        SideRow(part: p, name: Sidebar.name(p), line: [.discover, .home].contains(p) ? nil : line(p), calls: calls(p), mark: mark(p), on: on == p, tight: tight, mac: p == .mac ? scene.image : nil) { open(p) }
            .opacity(shown ? 1 : 0).offset(x: shown ? 0 : -18)
            .animation(shown && model.showIntro && !Env.snapshot ? .snappy(duration: 0.4).delay(0.6 + Double(Sidebar.all.firstIndex(of: p) ?? 0) * 0.05) : nil, value: shown)
    }

    static func name(_ p: HomePage) -> String {
        switch p {
        case .mac: return L10n.t("这台 Mac", "This Mac")
        case .discover: return L10n.t("严选", "Picks")
        case .home: return L10n.t("我的 App", "My Apps")
        case .updates: return L10n.t("更新", "Updates")
        case .startup: return L10n.t("开机启动", "Startup")
        case .space: return L10n.t("磁盘空间", "Storage")
        case .speed: return L10n.t("运行速度", "Activity")
        case .permissions: return L10n.t("隐私权限", "Permissions")
        case .uninstall: return L10n.t("卸载 App", "Uninstall")
        case .tools: return L10n.t("常用工具", "Quick Tools")
        case .addons: return L10n.t("系统插件", "Add-ons")
        default: return "macOS"
        }
    }

    /// 焕新正在做的那一格转，做完的打勾
    func mark(_ p: HomePage) -> Mark {
        let run = model.freshRun
        switch p {
        case .mac: return model.freshBusy ? .busy : .none
        case .updates: return model.installingAll ? .busy : run != nil && !model.freshBusy && run!.updated > 0 ? .done : .none
        case .startup: return model.freshBusy && model.startupBusy ? .busy : (run?.startup ?? 0) > 0 ? .done : .none
        case .space: return model.spaceBusy ? .busy : (run?.freed ?? 0) > 0 ? .done : .none
        case .speed: return model.speedQuitting ? .busy : model.boost?.won == true ? .done : .none
        case .addons: return model.addonsBusy ? .busy : .none
        case .uninstall: return model.uninstalling != nil ? .busy : .none
        default: return .none
        }
    }

    /// 有事要他看的，那行字上模块自己的颜色；没事的是灰的
    func calls(_ p: HomePage) -> Bool {
        switch p {
        case .mac: return !model.freshBusy && model.macPhase != .looking && !model.freshJobs.isEmpty
        case .discover, .home: return false
        case .updates: return !model.offline && model.pendingCount > 0
        case .startup: return model.startupLoaded && model.startupToOffer.contains(where: model.startupOff)
        case .space: return model.spaceOfferBytes > 0
        case .speed: return model.speedTop != nil && (model.memoryTight || !model.speedIdle.isEmpty || !model.speedBusy.isEmpty)
        case .permissions: return model.permissionAccess == .ready && model.idleHolding > 0
        case .uninstall, .tools: return false
        case .addons: return (model.addons?.goneCount ?? 0) > 0
        default: return !model.issuesShown.isEmpty
        }
    }

    /// 一句现在的情况，越短越好
    func line(_ p: HomePage) -> String {
        let look = L10n.t("正在看", "Checking")
        switch p {
        case .mac:
            if model.freshBusy { return L10n.t("正在焕新", "Freshening") }
            if model.macPhase == .looking { return look }
            let n = model.freshJobs.count
            return n > 0 ? L10n.t("\(n) 件事可做", "\(n) to do") : model.offline ? L10n.t("没连上网", "Offline") : L10n.t("清爽如新", "Like new")
        case .updates:
            if model.installingAll, let b = model.batch { return "\(b.done) / \(b.total)" }
            if let n = model.freshRun?.updated, n > 0, !model.freshBusy { return L10n.t("换好 \(n) 个", "\(n) updated") }
            if model.offline { return L10n.t("没连上网", "Offline") }
            if model.lastChecked == nil || model.results.isEmpty { return look }
            if model.pendingCount > 0 { return L10n.t("\(model.pendingCount) 个可更新", "\(model.pendingCount) ready") }
            let b = UpdateBuckets(model, query: ""), bad = b.failed.count + b.decide.count
            if bad > 0 { return L10n.t("\(bad) 个没装上", "\(bad) failed") }
            let n = b.major.count + b.fresh.count + b.unsigned.count + model.appStoreUpdates.count + model.siteUpdates.count + model.waitingForQuit.count
            return n > 0 ? L10n.t("\(n) 个由你挑", "\(n) to choose") : L10n.t("都是最新", "All done")
        case .startup:
            if model.freshBusy, model.startupBusy { return L10n.t("正在关", "Turning off") }
            if let n = model.freshRun?.startup, n > 0 { return L10n.t("关了 \(n) 个", "\(n) turned off") }
            if !model.startupLoaded { return look }
            let off = model.startupToOffer.filter(model.startupOff).count
            return off > 0 ? L10n.t("建议关 \(off) 个", "\(off) to turn off") : L10n.t("开机带 \(model.atLoginCount) 个", "\(model.atLoginCount) at login")
        case .space:
            if model.spaceBusy { return L10n.t("正在清", "Clearing") }
            if let n = model.freshRun?.freed, n > 0 { return L10n.t("腾了 \(Fmt.bytes(n))", "\(Fmt.bytes(n)) freed") }
            if model.spaceOfferBytes > 0 { return L10n.t("可清 \(Fmt.bytes(model.spaceOfferBytes))", "\(Fmt.bytes(model.spaceOfferBytes)) to free") }
            return model.spaceFree.map { L10n.t("剩 \(Fmt.bytes($0))", "\(Fmt.bytes($0)) free") } ?? look
        case .speed:
            guard model.speedTop != nil else { return look }
            if model.speedQuitting { return L10n.t("正在加速", "Speeding up") }
            if model.boost?.won == true { return L10n.t("已加速", "Sped up") }
            if !model.speedIdle.isEmpty || !model.speedBusy.isEmpty { return L10n.t("可以加速", "Can be faster") }
            return model.memoryTight ? L10n.t("内存偏紧", "Memory is tight") : L10n.t("内存够用", "Memory is fine")
        case .permissions:
            if model.permissionAccess != .ready { return model.permissionAccess == .unknown && UserDefaults.standard.bool(forKey: Model.permissionsReadyKey) ? look : L10n.t("去允许", "Not set up") }
            return model.idleHolding > 0 ? L10n.t("建议收回 \(model.idleHolding) 个", "\(model.idleHolding) idle") : L10n.t("\(model.holdingCount) 个 App", "\(model.holdingCount) apps")
        case .uninstall:
            let n = model.idleApps.count
            if model.footprints.isEmpty || (n == 0 && model.measuring) { return look }
            return n > 0 ? L10n.t("\(n) 个久未打开", "\(n) unused") : L10n.t("都在用", "All in use")
        case .tools: return ToolBox.shared.line
        case .addons:
            guard let a = model.addons else { return look }
            if model.addonsBusy { return L10n.t("正在拿掉", "Removing") }
            let n = a.goneCount + a.clear.filter { $0.why == .dead }.count
            return n > 0 ? L10n.t("\(n) 个没用了", "\(n) left behind") : L10n.t("没有多余的", "Nothing extra")
        default:
            guard model.macVersion != nil else { return look }
            let n = model.issuesShown.count
            if n == 0, model.fine.isEmpty { return model.macVersion ?? look }   // 一样都没读到，只报版本
            return n > 0 ? L10n.t("\(n) 项建议", "\(n) to look at") : L10n.t("都正常", "All good")
        }
    }
}

struct SideRow: View {
    let part: HomePage, name: String, line: String?, calls: Bool
    let mark: Sidebar.Mark, on: Bool, tight: Bool
    /// 「这台 Mac」那一行：用户自己的电脑
    let mac: NSImage?
    let tap: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 11) {
                icon.frame(width: 34)
                    .opacity(mark == .busy ? 0.4 : 1)
                    .overlay { if mark == .busy { Spinner(line: 2.5).frame(width: 20, height: 20) } }
                    .overlay(alignment: .topTrailing) {
                        if mark == .done { Tick().scaleEffect(0.68).offset(x: 6, y: -7).transition(.scale(scale: 0.3).combined(with: .opacity)) }
                    }
                    .landing(LandingKey.dock(part), true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 13.5, weight: on || line != nil ? .semibold : .medium)).foregroundStyle(on ? UP.accent : Color.primary).lineLimit(1).minimumScaleFactor(0.8)
                    if let line {
                        Text(line).font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).contentTransition(.numericText())
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: line == nil ? (tight ? 30 : 36) : tight ? 42 : 50)
            .background {
                let s = RoundedRectangle(cornerRadius: 12, style: .continuous)
                if on { s.fill(UP.accentSoft) }
                else if hover { s.fill(Color.primary.opacity(0.05)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .onHover { hover = $0 }
        .accessibilityLabel(name).accessibilityValue(line ?? "").accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder var icon: some View {
        switch part {
        case .mac:
            if let mac { Image(nsImage: mac).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: 38) } else { Image(systemName: "laptopcomputer").font(.system(size: 19)).foregroundStyle(.secondary) }
        case .discover, .home:
            Image(systemName: part == .discover ? "star" : "square.grid.2x2").font(.system(size: 16, weight: .regular)).foregroundStyle(on ? AnyShapeStyle(UP.accent) : AnyShapeStyle(Color.primary.opacity(0.72)))
        default: ModuleTile(part: part, size: part == .system ? 28 : tight ? 30 : 36)
        }
    }
}

/// 转着的一小段弧
struct Spinner: View {
    var line: CGFloat = 4
    @State private var turn = false
    var body: some View {
        Circle().trim(from: 0, to: 0.28).stroke(UP.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
            .rotationEffect(.degrees(turn ? 360 : 0)).animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: turn)
            .onAppear { turn = true }
    }
}

/// 图标角上的勾
struct Tick: View {
    var color = UP.accentBright
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(UP.onAccent)
            .frame(width: 22, height: 22).background(Circle().fill(color)).overlay(Circle().strokeBorder(.white, lineWidth: 1.5)).shadow(color: .black.opacity(0.14), radius: 1.5, y: 1)
    }
}

/// 还没勾的：一个空圈，看得出能点
struct Untick: View {
    var body: some View {
        Circle().fill(UP.dynamic(light: 0xFFFFFF, dark: 0x202322, darkAlpha: 0.85)).frame(width: 20, height: 20).overlay(Circle().strokeBorder(UP.dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.26, darkAlpha: 0.55), lineWidth: 1.5)).padding(1)
    }
}
