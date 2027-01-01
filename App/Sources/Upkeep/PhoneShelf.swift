import SwiftUI
import GatheonFamily
import UpkeepCore

/// 严选里「我们做的 iPhone App」一排。Mac 上装不了，点开给一个码，手机一扫就到 App Store
struct PhoneShelf: View {
    let items: [DiscoverItem]
    @State private var lead: String?
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(L10n.t("我们做的 iPhone App", "Our iPhone apps")).font(.system(size: 17, weight: .bold))
                    Text(L10n.t("用手机扫码下载", "Scan with your iPhone to download")).font(UP.small).foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    ShelfArrows(ids: items.map(\.id), lead: $lead)
                }
                .padding(.top, 32).padding(.bottom, 12)
                ShelfRow(items: items, lead: $lead) { PhoneCard(item: $0) }
            }
        }
    }
}

private struct PhoneCard: View {
    let item: DiscoverItem
    @State private var hover = false
    @State private var code = false
    @MainActor private static var seen = Set<String>()
    var body: some View {
        Button { Telemetry.shared.track(.familyClick(target: item.id, slot: "discover", primary: false)); code = true } label: {
            HStack(alignment: .top, spacing: 14) {
                ProductIcon(item: item, size: 56, phone: true).padding(4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(item.tagline).font(UP.small).foregroundStyle(.secondary).multilineTextAlignment(.leading).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Label(L10n.t("扫码", "Scan"), systemImage: "qrcode").font(.system(size: 12, weight: .semibold)).foregroundStyle(UP.accent)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 128, maxHeight: 128, alignment: .topLeading)
            .background(Color.primary.opacity(hover ? 0.065 : 0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .popover(isPresented: $code, arrowEdge: .bottom) { PhoneCode(item: item) }
        .onAppear { if !Env.snapshot, Self.seen.insert(item.id).inserted { Telemetry.shared.track(.familyImpression(target: item.id, slot: "discover", primary: false)) } }
    }
}

struct PhoneCode: View {
    let item: DiscoverItem
    /// 从码来的单独记一个来源，看得出扫码有没有人用
    var scan: URL? { FamilyLink.url(host: FamilyCard.host, hostPlatform: .mac, target: item.product, uiLanguage: L10n.isChinese ? "zh-Hans" : "en", slot: "qr") }
    var body: some View {
        VStack(spacing: 14) {
            if let s = scan?.absoluteString, let c = QRCode.make(s) {
                Image(decorative: c, scale: 1).interpolation(.none).resizable().frame(width: 168, height: 168).padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white)).accessibilityElement().accessibilityLabel(L10n.t("\(item.name) 的下载二维码", "QR code for \(item.name)"))
            }
            HStack(spacing: 10) {
                ProductIcon(item: item, size: 32, phone: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(L10n.t("用 iPhone 相机扫一下", "Scan with your iPhone camera")).font(UP.small).foregroundStyle(.secondary)
                }
            }
            if let u = item.link { Button(L10n.t("在 App Store 查看", "View in App Store")) { NSWorkspace.shared.open(u) }.buttonStyle(UPLink()).font(UP.body) }
        }
        .padding(20).fixedSize()
    }
}
