import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Photos) && canImport(UIKit) && !os(watchOS)
import Photos
#endif
#if canImport(AppKit)
import AppKit
#endif

/// 加微信全程的六个动作。小包不带遥测，由宿主把它接到自己的埋点上。
public enum FamilyWeChatEvent: String, CaseIterable, Sendable {
    case shown = "wx_entry_shown"
    case click = "wx_entry_click"
    case copied = "wx_id_copied"
    case opened = "wx_open_tapped"
    case added = "wx_added_yes"
    case notFound = "wx_added_no"
    case qrSaved = "wx_qr_saved"
}

/// 主动入口「关掉 / 已经加上」的本机记忆。
public enum FamilyWeChatMemory {
    static let dismissedKey = "family.wechat.dismissedAt"
    static let addedKey = "family.wechat.added"
    public static func dismissedAt(_ d: UserDefaults = .standard) -> Date? { d.object(forKey: dismissedKey) as? Date }
    public static func dismiss(_ d: UserDefaults = .standard, now: Date = Date()) { d.set(now, forKey: dismissedKey) }
    /// 说过「加上了」的人，主动入口不再出现；设置和反馈里仍在。
    public static func hasAdded(_ d: UserDefaults = .standard) -> Bool { d.bool(forKey: addedKey) }
    public static func markAdded(_ d: UserDefaults = .standard) { d.set(true, forKey: addedKey) }
}

extension FamilyWeChat {
    /// 带上本机记忆的判断，宿主直接用这个。说过「加上了」的人不再看到主动入口。
    public func shouldShowNow(_ m: FamilyWeChatMoment, productKey: String, uiLanguage: String, defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        if m.isProactive, FamilyWeChatMemory.hasAdded(defaults) { return false }
        return shouldShow(m, productKey: productKey, uiLanguage: uiLanguage, dismissedAt: FamilyWeChatMemory.dismissedAt(defaults), now: now)
    }
}

/// 引导页走到哪一步。纯状态机，便于单测。
public enum FamilyWeChatGuideStep: Equatable, Sendable {
    case steps      // 三步怎么加
    case ask        // 从微信回来：加上了吗
    case fallback   // 没找到 / 没装微信：二维码
    case done       // 加上了

    public enum Input: Sendable { case returnedFromWeChat, openFailed, answeredYes, answeredNo, wantsQR }

    public func next(_ i: Input) -> FamilyWeChatGuideStep {
        switch (self, i) {
        case (.done, _): return .done
        case (.steps, .returnedFromWeChat): return .ask
        case (_, .returnedFromWeChat): return self
        case (_, .openFailed), (_, .answeredNo), (_, .wantsQR): return .fallback
        case (_, .answeredYes): return .done
        }
    }
}

/// 复制微信号之后的引导页。用户点「打开微信」才跳走，回来时还在这一页。
/// 出现即把微信号写进剪贴板（由用户点入口触发，不在用户没操作时写）。
public struct FamilyWeChatGuide: View {
    private let contact: FamilyWeChat
    private let ui: String
    private let track: (FamilyWeChatEvent) -> Void
    private let close: () -> Void
    @State private var step: FamilyWeChatGuideStep
    @State private var leftForWeChat = false
    @State private var wentBackground = false
    @State private var qrSaving = false
    @Environment(\.scenePhase) private var phase

    public init(contact: FamilyWeChat, uiLanguage: String, track: @escaping (FamilyWeChatEvent) -> Void, close: @escaping () -> Void) {
        self.init(contact: contact, uiLanguage: uiLanguage, step: .steps, track: track, close: close)
    }
    init(contact: FamilyWeChat, uiLanguage: String, step: FamilyWeChatGuideStep, track: @escaping (FamilyWeChatEvent) -> Void, close: @escaping () -> Void) {
        self.contact = contact; self.ui = uiLanguage; self.track = track; self.close = close
        _step = State(initialValue: step)
    }

    private func t(_ hans: String, _ hant: String) -> String { FamilyWeChatDefaults.isTraditional(ui) ? hant : hans }
    private var displayName: String { contact.name.isEmpty ? contact.id : contact.name }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            switch step {
            case .steps: stepsView
            case .ask: askView
            case .fallback: fallbackView
            case .done: doneView
            }
        }
        .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 20)
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity)
        .onAppear { if step == .steps { copy() } }
        .onChange(of: phase) { _, p in
            // 系统的「要打开微信吗」确认框只会让 App 短暂失活；真进过后台才算去过微信
            if p == .background, leftForWeChat { wentBackground = true }
            if p == .active, wentBackground { wentBackground = false; leftForWeChat = false; step = step.next(.returnedFromWeChat) }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Button(action: close) {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.trailing, -12)
            .accessibilityLabel(t("关闭", "關閉"))
        }
    }
    private var title: String {
        switch step {
        case .steps: return t("微信号已复制：", "微信號已複製：") + contact.id
        case .ask: return t("加上了吗？", "加上了嗎？")
        case .fallback: return t("换个办法加", "換個辦法加")
        case .done: return t("好，微信里见", "好，微信裡見")
        }
    }

    private var stepsView: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                line(1, t("打开微信，点右上角的 ＋", "打開微信，點右上角的 ＋"))
                line(2, t("选「添加朋友」，在搜索框里粘贴", "選「新增朋友」，在搜尋框裡貼上"))
                line(3, t("看到「\(displayName)」，点添加", "看到「\(displayName)」，點新增"))
            }
            primary(t("打开微信", "打開微信"), action: openWeChat)
            if canSaveQR {
                secondary(qrSaving ? t("正在存…", "正在存…") : t("存二维码到相册，用微信扫一扫", "存 QR Code 到相簿，用微信掃一掃")) { saveQRThenScan() }
                    .disabled(qrSaving)
                hint(t("存好会直接打开扫一扫，点右上角「相册」选最新一张。", "存好會直接打開掃一掃，點右上角「相簿」選最新一張。"))
                    .frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center)
            } else {
                secondary(t("用二维码加", "用 QR Code 加")) { step = step.next(.wantsQR) }
            }
        }
    }
    private var askView: some View {
        VStack(alignment: .leading, spacing: 12) {
            primary(t("加上了", "加上了")) { track(.added); FamilyWeChatMemory.markAdded(); step = step.next(.answeredYes) }
            secondary(t("没找到", "沒找到")) { track(.notFound); step = step.next(.answeredNo) }
        }
    }
    private var fallbackView: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 12-16 作者：同时加的人多了，微信可能拦一下，要让人知道错开时间就行
            hint(t("同一时间加的人多时，微信偶尔会提示「操作过于频繁」，过一两个小时再加就好，我都会通过。",
                   "同一時間加的人多時，微信偶爾會提示「操作過於頻繁」，過一兩個小時再加就好，我都會通過。"))
            if let u = URL(string: contact.qr), u.scheme == "https" {
                AsyncImage(url: u) { p in
                    if p.error != nil {     // 没网：只留微信号，不留一块灰
                        hint(t("二维码没加载出来，用下面的微信号搜索也一样。", "QR Code 沒載入出來，用下面的微信號搜尋也一樣。"))
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            Group { if let i = p.image { i.resizable().interpolation(.none).scaledToFit() } else { Color.secondary.opacity(0.12) } }
                                .frame(width: 188, height: 188)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .frame(maxWidth: .infinity)
                                .accessibilityLabel(t("微信二维码", "微信 QR Code"))
                            hint(t("截一张图，打开微信「扫一扫」，从相册里选它。", "截一張圖，打開微信「掃一掃」，從相簿裡選它。"))
                        }
                    }
                }
            }
            HStack {
                Text(t("微信号 ", "微信號 ") + contact.id).font(.subheadline).textSelection(.enabled)
                Spacer()
                Button(t("再复制一次", "再複製一次")) { copy() }.font(.subheadline)
            }
            secondary(t("已经加上了", "已經加上了")) { track(.added); FamilyWeChatMemory.markAdded(); step = step.next(.answeredYes) }
        }
    }
    private var doneView: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(t("告诉我你在用哪款 App，我当天回。", "告訴我你在用哪款 App，我當天回。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            primary(t("完成", "完成"), action: close)
        }
    }

    private func hint(_ s: String) -> some View {
        Text(s).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func line(_ n: Int, _ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.body.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary).frame(width: 14, alignment: .leading)
            Text(s).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
    private func primary(_ s: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).font(.body.weight(.semibold)).foregroundStyle(familyWeChatPage)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(familyWeChatInk, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private func secondary(_ s: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func copy() {
        #if canImport(UIKit) && !os(watchOS)
        UIPasteboard.general.string = contact.id
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(contact.id, forType: .string)
        #endif
        track(.copied)
    }
    /// v0.10.3：宿主声明了「存到相册」权限、且二维码地址可用时，复制微信号之外再给一条更短的路：
    /// 二维码存进相册 → 直接打开微信扫一扫 → 右上角相册选最新一张。12-16 象记漏斗：复制微信号 576 人只有约 64 人加上。
    private var canSaveQR: Bool {
        #if canImport(Photos) && canImport(UIKit) && !os(watchOS)
        guard let u = URL(string: contact.qr), u.scheme == "https" else { return false }
        return Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") != nil
        #else
        return false
        #endif
    }
    private func saveQRThenScan() {
        #if canImport(Photos) && canImport(UIKit) && !os(watchOS)
        guard let u = URL(string: contact.qr) else { return }
        qrSaving = true
        Task { @MainActor in
            defer { qrSaving = false }
            guard let (d, _) = try? await URLSession.shared.data(from: u), let img = UIImage(data: d) else {
                step = step.next(.wantsQR); return      // 没取到图：退回原来的二维码页
            }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else { step = step.next(.wantsQR); return }
            let ok: Bool = await withCheckedContinuation { c in
                PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.creationRequestForAsset(from: img) }) { ok, _ in c.resume(returning: ok) }
            }
            guard ok else { step = step.next(.wantsQR); return }
            track(.qrSaved)
            leftForWeChat = true
            let scan = URL(string: "weixin://scanqrcode")!, plain = URL(string: "weixin://")!
            UIApplication.shared.open(scan, options: [:]) { opened in
                if opened { return }
                UIApplication.shared.open(plain, options: [:]) { ok2 in if !ok2 { leftForWeChat = false; step = step.next(.openFailed) } }
            }
        }
        #endif
    }

    private func openWeChat() {
        track(.opened)
        guard let u = URL(string: "weixin://") else { return }
        #if canImport(UIKit) && !os(watchOS)
        leftForWeChat = true
        UIApplication.shared.open(u, options: [:]) { ok in
            if !ok { leftForWeChat = false; step = step.next(.openFailed) }     // 没装微信
        }
        #elseif canImport(AppKit)
        if !NSWorkspace.shared.open(u) { step = step.next(.openFailed) } else { leftForWeChat = true }
        #endif
    }
}

private var familyWeChatPage: Color {
    #if canImport(UIKit) && !os(watchOS)
    return Color(uiColor: .systemBackground)
    #elseif canImport(AppKit)
    return Color(nsColor: .windowBackgroundColor)
    #else
    return .black
    #endif
}

/// 主按钮底色。不用 `Color.primary`：它在系统半透明面板上会被冲淡成灰色，看着像不能点（12-10 模拟器实测）。
private var familyWeChatInk: Color {
    #if canImport(UIKit) && !os(watchOS)
    return Color(uiColor: .label)
    #elseif canImport(AppKit)
    return Color(nsColor: .labelColor)
    #else
    return .white
    #endif
}

/// 领取成功、没做成、用顺了这几刻的入口：一句话、一个按钮、可关。`feedback` 也用它，没有关闭键。
/// 宿主先用 `contact.shouldShow(...)` 判断再放进界面；颜色跟宿主的 `tint` 走，底色由宿主给。
public struct FamilyWeChatMomentCard: View {
    private let contact: FamilyWeChat
    private let moment: FamilyWeChatMoment
    private let ui: String
    private let track: (FamilyWeChatEvent) -> Void
    private let onDismiss: () -> Void
    @State private var guide = false
    @State private var shown = false

    public init(contact: FamilyWeChat, moment: FamilyWeChatMoment, uiLanguage: String,
                track: @escaping (FamilyWeChatEvent) -> Void, onDismiss: @escaping () -> Void = {}) {
        self.contact = contact; self.moment = moment; self.ui = uiLanguage; self.track = track; self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(contact.momentLine(moment, uiLanguage: ui)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                Button { track(.click); guide = true } label: {
                    Text("加作者微信").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                        .frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            if moment.isProactive {
                Button { FamilyWeChatMemory.dismiss(); onDismiss() } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.trailing, -10)
                .accessibilityLabel(FamilyWeChatDefaults.isTraditional(ui) ? "關閉" : "关闭")
            }
        }
        .onAppear { if !shown { shown = true; track(.shown) } }
        .familyWeChatGuide(isPresented: $guide, contact: contact, uiLanguage: ui, track: track)
    }
}

extension View {
    /// 半屏引导页。大字号时可拉满。
    public func familyWeChatGuide(isPresented: Binding<Bool>, contact: FamilyWeChat, uiLanguage: String, track: @escaping (FamilyWeChatEvent) -> Void) -> some View {
        sheet(isPresented: isPresented) {
            ScrollView { FamilyWeChatGuide(contact: contact, uiLanguage: uiLanguage, track: track) { isPresented.wrappedValue = false } }
                .scrollBounceBehavior(.basedOnSize)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(familyWeChatPage)   // 不透明：字和按钮不受后面内容影响
        }
    }
}
