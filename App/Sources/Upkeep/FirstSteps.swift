import SwiftUI
import UpkeepCore

// 第一次用的三件事（第四十五轮，12-26 作者「做好新用户的启动引导」）。
// 不另起欢迎页、不连着弹框：开场落定以后，首页底下多一条，三件都是真的去做，做成了自己打勾。
// 哪件先做都行，关掉就不再出现；三件都做完，说一句以后去哪找它，再收走。
// 以前「要不要开机照看」单独弹一条，现在并在第三件里，走过这一条的不再另问。

@MainActor
final class FirstSteps: ObservableObject {
    static let shared = FirstSteps()
    private static let onKey = "firstSteps.on", doneKey = "firstSteps.freshened"
    @Published var on = UserDefaults.standard.bool(forKey: FirstSteps.onKey) { didSet { if sample == nil { UserDefaults.standard.set(on, forKey: Self.onKey) } } }
    @Published var freshened = UserDefaults.standard.bool(forKey: FirstSteps.doneKey) { didSet { if sample == nil { UserDefaults.standard.set(freshened, forKey: Self.doneKey) } } }
    /// 开机照看开了没有：系统那边改了不会通知，回到窗口时看一眼
    @Published var staying = LoginItem.isOn
    @Published var error: String?

    /// 开场走完，摆出来。已经用了很久、从帮助菜单重看的也摆，照实打勾
    func begin() { error = nil; staying = LoginItem.isOn; on = true }
    /// 出图核对用，不写进设置
    private(set) var sample: String?
    func preview(_ v: String) { sample = v; freshened = v != "0"; staying = v == "all"; on = true }
    func close() { on = false; UserDefaults.standard.set(true, forKey: LoginPrompt.askedKey) }
}

struct FirstStepsBar: View {
    @EnvironmentObject var model: Model
    @ObservedObject private var steps = FirstSteps.shared
    let go: (HomePage) -> Void

    private var fresh: Bool { steps.freshened || model.macPhase == .done || (model.macPhase == .fresh && !model.offline) }
    private var seen: Bool { steps.sample.map { $0 == "all" } ?? (model.permissionAccess == .ready || model.permissionAccess == .unknown && UserDefaults.standard.bool(forKey: Model.permissionsReadyKey)) }
    private var all: Bool { fresh && seen && steps.staying }

    var body: some View {
        if steps.on, !model.showIntro, model.macPhase != .working, model.macPhase != .looking {
            HStack(spacing: 0) {
                if all { finished } else {
                    // 放不下说明时，说明收进悬停提示，按钮换到标题下面，字不截断
                    ViewThatFits(in: .horizontal) { three(false); three(true) }
                }
                Button { withAnimation(.snappy) { steps.close() }; model.ui(all ? .steps_done : .steps_close); Reminders.touch(model) } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(L10n.t("收起，不再出现", "Hide for good")).accessibilityLabel(L10n.t("收起，不再出现", "Hide for good")).padding(.leading, 4)
            }
            .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 12)
            .plate(18)
            .frame(maxWidth: 940).padding(.horizontal, 24).padding(.bottom, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .onChange(of: model.macPhase) { _, p in if p == .done { steps.freshened = true } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if !Env.snapshot { steps.staying = LoginItem.isOn } }
        }
    }

    func three(_ small: Bool) -> some View {
        HStack(spacing: 0) {
            cell(small, 1, fresh, L10n.t("焕新一次", "Freshen once"),
                 fresh ? L10n.t("旧版本还留着，想退随时退", "Old versions are kept if you want to go back") : L10n.t("按上面的绿按钮，几件事一起做完", "Click the green button above to do it all at once"), nil) {}
            line
            cell(small, 2, seen, L10n.t("看清谁有权限", "See who has access"),
                 seen ? L10n.t("谁能看屏幕、读文件，都在左边「隐私权限」里", "Who can see your screen and files is under Permissions") : L10n.t("在系统设置里允许一次，常新带你过去", "Allow it once in System Settings. Freshen takes you there"), L10n.t("去允许", "Open Settings")) {
                model.ui(.steps_grant); go(.permissions); model.startGrant()
            }
            line
            cell(small, 3, steps.staying, L10n.t("留在菜单栏", "Keep it in the menu bar"),
                 steps.error ?? (steps.staying ? L10n.t("关掉窗口也会接着查，有新版本告诉你", "Keeps checking after you close the window") : L10n.t("开机就在，关掉窗口也接着查新版本", "Opens with your Mac and keeps checking for updates")), L10n.t("打开", "Turn On")) { stay() }
        }
    }

    var line: some View { Rectangle().fill(Color.primary.opacity(0.09)).frame(width: 1, height: 34).padding(.horizontal, 14) }

    var finished: some View {
        HStack(spacing: 12) {
            tick(0, true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("都设好了", "You’re all set")).font(UP.strong)
                Text(L10n.t("平时点菜单栏上的常新图标：更新、测网速、静音麦克风都在里面。", "Click the Freshen icon in the menu bar any time for updates, a speed test or to mute your mic.")).font(UP.small).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    func tick(_ n: Int, _ done: Bool) -> some View {
        ZStack {
            if done { Circle().fill(UP.accent); Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white) }
            else { Circle().strokeBorder(UP.accent.opacity(0.55), lineWidth: 1.5); Text("\(n)").font(.system(size: 13, weight: .semibold)).foregroundStyle(UP.accent) }
        }
        .frame(width: 26, height: 26).accessibilityHidden(true)
    }

    func cell(_ small: Bool, _ n: Int, _ done: Bool, _ title: String, _ text: String, _ button: String?, _ act: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            tick(n, done)
            VStack(alignment: .leading, spacing: small ? 3 : 2) {
                Text(title).font(UP.strong).lineLimit(small ? 2 : 1).fixedSize(horizontal: !small, vertical: true)
                if !small { Text(text).font(UP.small).foregroundStyle(.secondary).lineLimit(2).frame(minWidth: 0, idealWidth: Self.half(text), maxWidth: .infinity, alignment: .leading) }
                else if !done, let button { Button(button, action: act).buttonStyle(.plain).font(UP.small.weight(.semibold)).foregroundStyle(UP.accent) }
            }
            if !small { Spacer(minLength: 0) }
            if !small, !done, let button { Button(button, action: act).buttonStyle(PillStyle()).fixedSize() }
        }
        .help(small ? text : "")
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityLabel(done ? L10n.t("\(title)，做好了", "\(title), done") : title)
    }

    /// 这句话折成两行要多宽
    static func half(_ t: String) -> CGFloat { (t as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width * 0.6 + 8 }

    func stay() {
        model.ui(.steps_stay)
        steps.error = LoginItem.set(true)
        withAnimation(.snappy) { steps.staying = LoginItem.isOn }
        if steps.staying { UserDefaults.standard.set(true, forKey: LoginPrompt.askedKey) }
        Telemetry.shared.track(.settingChanged(key: "open_at_login", on: LoginItem.isOn))
        Notify.request()
    }
}
