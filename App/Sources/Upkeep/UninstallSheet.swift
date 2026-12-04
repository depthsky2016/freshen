import SwiftUI
import AppKit
import UpkeepCore

// 卸载确认框：列出要移走的每一项和总大小，说清 3 天内能撤销。
// 入口只在「我的 App」的右键菜单和简介小窗里，首页和标签栏不加入口。

struct UninstallSheet: View {
    @EnvironmentObject var model: Model
    let plan: UninstallPlan

    var running: Bool { Installer.isRunning(plan.app.bundleID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                AppIcon(path: plan.app.path, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.t("卸载 \(model.displayName(plan.app))？", "Uninstall \(model.displayName(plan.app))?"))
                        .font(.system(size: 16, weight: .semibold))
                    Text(summary).font(UP.small).foregroundStyle(.secondary)
                }
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(plan.items.enumerated()), id: \.element) { i, item in
                        if i > 0 { Divider().overlay(UP.hairline) }
                        HStack(spacing: 10) {
                            if item.isApp { AppIcon(path: item.url.path, size: 18) }
                            else { Image(systemName: item.url.hasDirectoryPath || item.url.pathExtension.isEmpty ? "folder" : "doc").font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18) }
                            Text(item.isApp ? item.url.lastPathComponent : item.display)
                                .font(UP.small).lineLimit(1).truncationMode(.middle)
                                .help(item.display)
                            Spacer(minLength: 8)
                            Text(item.bytes == 0 ? L10n.t("空", "Empty") : Fmt.bytes(item.bytes)).font(UP.small).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(.horizontal, 10).frame(height: 30)
                    }
                }
            }
            .frame(maxHeight: 210)
            .fixedSize(horizontal: false, vertical: true)
            .background(UP.window.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(UP.hairline))
            .padding(.top, 16)

            VStack(alignment: .leading, spacing: 6) {
                fact(L10n.t("全部先移进常新的备份，3 天内在「更新」页底部点「撤销」，原样放回。", "Everything goes into Freshen’s backup first. Undo it at the bottom of Updates within 3 days."))
                if !plan.fromCatalog {
                    fact(L10n.t("这个 App 没有公开的残留清单，只找了以它标识命名的设置和缓存，可能还有别的残留。", "No public leftover list for this app; only settings and caches named after it were found."))
                }
                fact(L10n.t("文稿、桌面和你自己建的文件不动。", "Your documents and files are not touched."))
                if running { fact(L10n.t("\(plan.app.name) 正在运行，会先退出。", "\(plan.app.name) is running and will quit first.")) }
            }
            .padding(.top, 14)

            HStack {
                Spacer()
                Button(L10n.t("取消", "Cancel")) { model.ui(.cancel_uninstall); model.uninstallPlan = nil }
                    .keyboardShortcut(.cancelAction)
                Button(running ? L10n.t("退出并卸载", "Quit and Uninstall") : L10n.t("卸载", "Uninstall")) {
                    Task { await model.uninstall(plan) }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(UP.danger)
            }
            .controlSize(.large)
            .padding(.top, 20)
        }
        .padding(22)
        .frame(width: 480)
    }

    var summary: String {
        let n = plan.leftovers.count
        return n == 0
            ? L10n.t("移走 App 本体，共 \(Fmt.bytes(plan.total))", "Moves the app, \(Fmt.bytes(plan.total))")
            : L10n.t("移走 App 和 \(n) 项设置、缓存，共 \(Fmt.bytes(plan.total))", "Moves the app and \(n) leftovers, \(Fmt.bytes(plan.total))")
    }

    func fact(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(Color.secondary.opacity(0.5)).frame(width: 3.5, height: 3.5).offset(y: -2)
            Text(s).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
