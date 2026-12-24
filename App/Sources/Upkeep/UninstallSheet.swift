import SwiftUI
import AppKit
import UpkeepCore

// 卸载确认框：列出要移走的每一项和总大小，说清 3 天内能撤销。
// 入口：「卸载」标签页（12-08 起），以及「我的 App」的右键菜单、简介小窗、页头「批量卸载」。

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
                fact(L10n.t("它的系统权限（看屏幕、控制电脑、用麦克风这些）一并收回。撤销卸载后，它要用时系统会重新问。", "Its permissions (seeing the screen, controlling this Mac, the microphone and the like) are taken back too. If you undo, macOS asks again when the app needs them."))
                fact(L10n.t("文稿、桌面和你自己建的文件不动。", "Your documents and files are not touched."))
                if !plan.systemStartup.isEmpty {
                    fact(L10n.t("它装在系统文件夹里的 \(plan.systemStartup.count) 个启动文件要管理员才能删，常新不动。", "\(plan.systemStartup.count) startup files it put in system folders need an administrator to remove, so Freshen leaves them."))
                }
                if running { fact(L10n.t("\(plan.app.title) 正在运行，会先退出。", "\(plan.app.title) is running and will quit first.")) }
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

// MARK: - 一次卸载多个（12-05 作者「卸载模块能不能支持多选，以便同时卸载很多 APP」）
// 一行一个 App：图标、名字、带走几项设置和缓存、大小；说明和单个卸载一样，按钮写清个数。

struct BatchUninstallSheet: View {
    @EnvironmentObject var model: Model
    let batch: UninstallBatch
    var onDone: (Set<String>) -> Void = { _ in }

    var running: [String] { batch.plans.filter { Installer.isRunning($0.app.bundleID) }.map { model.displayName($0.app) } }
    var noCatalog: Int { batch.plans.filter { !$0.fromCatalog }.count }
    var systemStartup: Int { batch.plans.reduce(0) { $0 + $1.systemStartup.count } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.t("卸载这 \(batch.plans.count) 个 App？", "Uninstall these \(batch.plans.count) apps?"))
                    .font(.system(size: 16, weight: .semibold))
                Text(summary).font(UP.small).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(batch.plans.enumerated()), id: \.element.id) { i, plan in
                        if i > 0 { Divider().overlay(UP.hairline) }
                        HStack(spacing: 10) {
                            AppIcon(path: plan.app.path, size: 24)
                            Text(model.displayName(plan.app)).font(UP.small).lineLimit(1)
                            if !plan.leftovers.isEmpty {
                                Text(L10n.t("和 \(plan.leftovers.count) 项设置、缓存", "+ \(plan.leftovers.count) leftovers"))
                                    .font(UP.tiny).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Text(Fmt.bytes(plan.total)).font(UP.small).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(.horizontal, 10).frame(height: 36)
                    }
                }
            }
            .frame(maxHeight: 290)
            .fixedSize(horizontal: false, vertical: true)
            .background(UP.window.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(UP.hairline))
            .padding(.top, 16)

            VStack(alignment: .leading, spacing: 6) {
                fact(L10n.t("全部先移进常新的备份，3 天内在「更新」页底部逐个撤销，原样放回。", "Everything goes into Freshen’s backup first. Undo any of them at the bottom of Updates within 3 days."))
                if noCatalog > 0 {
                    fact(L10n.t("其中 \(noCatalog) 个没有公开的残留清单，只找了以它标识命名的设置和缓存。", "\(noCatalog) of them have no public leftover list; only settings and caches named after them were found."))
                }
                fact(L10n.t("它们的系统权限（看屏幕、控制电脑、用麦克风这些）一并收回。撤销卸载后，App 要用时系统会重新问。", "Their permissions (seeing the screen, controlling this Mac, the microphone and the like) are taken back too. If you undo, macOS asks again when an app needs them."))
                fact(L10n.t("文稿、桌面和你自己建的文件不动。", "Your documents and files are not touched."))
                if systemStartup > 0 {
                    fact(L10n.t("它们装在系统文件夹里的 \(systemStartup) 个启动文件要管理员才能删，常新不动。", "\(systemStartup) startup files they put in system folders need an administrator to remove, so Freshen leaves them."))
                }
                if !running.isEmpty {
                    fact(L10n.t("\(running.joined(separator: "、")) 正在运行，会先退出；退不掉的跳过。", "\(running.joined(separator: ", ")) will quit first; any that won’t quit are skipped."))
                }
            }
            .padding(.top, 14)

            HStack {
                Spacer()
                Button(L10n.t("取消", "Cancel")) { model.ui(.cancel_uninstall); model.uninstallBatch = nil }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.t("卸载 \(batch.plans.count) 个", "Uninstall \(batch.plans.count)")) {
                    Task { onDone(await model.uninstall(batch)) }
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
        let n = batch.leftoverCount
        return n == 0
            ? L10n.t("移走 \(batch.plans.count) 个 App，共 \(Fmt.bytes(batch.total))", "Moves \(batch.plans.count) apps, \(Fmt.bytes(batch.total))")
            : L10n.t("移走 \(batch.plans.count) 个 App 和 \(n) 项设置、缓存，共 \(Fmt.bytes(batch.total))", "Moves \(batch.plans.count) apps and \(n) leftovers, \(Fmt.bytes(batch.total))")
    }

    func fact(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(Color.secondary.opacity(0.5)).frame(width: 3.5, height: 3.5).offset(y: -2)
            Text(s).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
