import SwiftUI

/// 跟着宿主的配色走；不传就是系统默认
public struct FamilySpotTheme {
    public var accent: Color, onAccent: Color, ink: Color, secondary: Color, background: Color, cornerRadius: CGFloat
    public init(accent: Color = .accentColor, onAccent: Color = .white, ink: Color = .primary, secondary: Color = .secondary, background: Color = Color.gray.opacity(0.12), cornerRadius: CGFloat = 16) {
        self.accent = accent; self.onAccent = onAccent; self.ink = ink; self.secondary = secondary; self.background = background; self.cornerRadius = cornerRadius
    }
}

/// 活动位的标准样子：图标、名字、标签、一句亮点、还剩几天、关掉。没有可说的时候什么都不画，也不占地方。
/// 外边距请加在宿主容器上并留意：没有内容时这里是 EmptyView，别再套固定高度。
public struct FamilySpotView: View {
    @ObservedObject var model: FamilySpotModel
    let place: FamilySpotPlace
    let theme: FamilySpotTheme
    public init(model: FamilySpotModel, place: FamilySpotPlace, theme: FamilySpotTheme = .init()) { self.model = model; self.place = place; self.theme = theme }

    public var body: some View {
        if let i = model.item(for: place) {
            FamilySpotCard(item: i, icon: model.iconFile(i.target), language: model.language, theme: theme,
                           open: { withAnimation(.snappy) { model.open(i, at: place) } }, close: { withAnimation(.snappy) { model.close(i, at: place) } })
                .background(SeenProbe { model.noteSeen(i, at: place) }.id(i.id))
                .transition(.opacity)
                .onAppear { assert(FamilySpotDeclaration.places.contains(place.rawValue), "Info.plist 的 GatheonFamilySpot 里没写 \(place.rawValue)，提审会被拦") }
        }
    }
}

/// 宿主 Info.plist 里写明接了哪几处，例如 GatheonFamilySpot = "home,claimed"；提审检查读的就是它
enum FamilySpotDeclaration {
    static var places: [String] { ((Bundle.main.infoDictionary?["GatheonFamilySpot"] as? String) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
}

/// 露出一半以上才算见过；不在滚动区里的，出现即见过
struct SeenProbe: View {
    let seen: () -> Void
    var body: some View {
        GeometryReader { g in
            let v = Self.isVisible(size: g.size, viewport: g.bounds(of: .scrollView))
            Color.clear.onAppear { if v { seen() } }.onChange(of: v) { _, now in if now { seen() } }
        }
    }
    static func isVisible(size: CGSize, viewport: CGRect?) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        guard let viewport else { return true }
        let r = CGRect(origin: .zero, size: size).intersection(viewport)
        return !r.isNull && r.width * r.height >= size.width * size.height * 0.5
    }
}

public struct FamilySpotCard: View {
    let item: FamilySpotItem, icon: URL, language: String, theme: FamilySpotTheme
    let open: () -> Void, close: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    public init(item: FamilySpotItem, icon: URL, language: String, theme: FamilySpotTheme = .init(), open: @escaping () -> Void, close: @escaping () -> Void) {
        self.item = item; self.icon = icon; self.language = language; self.theme = theme; self.open = open; self.close = close
    }
    private var zh: Bool { familyLanguageClass(language) == "zh" }

    public var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 12) {
                    if !type.isAccessibilitySize { picture }
                    VStack(alignment: .leading, spacing: 4) {
                        let head = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
                        head {
                            Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                            if let b = item.badge {
                                Text(b).font(.caption2.weight(.bold)).foregroundStyle(theme.onAccent).padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(theme.accent, in: Capsule()).fixedSize()
                            }
                        }
                        Text(item.line).font(.footnote).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                        if let c = item.countdown { Text(c).font(.caption.weight(.medium)).foregroundStyle(theme.accent) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 14).padding(.vertical, 12).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityIdentifier("familySpot")
            Button(action: close) {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(theme.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(zh ? "关掉" : "Dismiss").accessibilityIdentifier("familySpotClose")
        }
        .background(theme.background, in: RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous))
    }

    @ViewBuilder private var picture: some View {
        if item.kind == .family, let i = Self.image(icon) {
            i.resizable().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityHidden(true)
        } else {
            Image(systemName: item.kind == .own ? "tag.fill" : "gift.fill").font(.title3).foregroundStyle(theme.accent).frame(width: 44, height: 44)
                .background(theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityHidden(true)
        }
    }
    static func image(_ u: URL) -> Image? {
        #if canImport(UIKit)
        UIImage(contentsOfFile: u.path).map { Image(uiImage: $0) }
        #else
        NSImage(contentsOf: u).map { Image(nsImage: $0) }
        #endif
    }
}
