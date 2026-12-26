import SwiftUI
import AppKit
import UpkeepCore

// 磁盘空间页下半截：缓存以外，用户自己的文件里能腾的（第三十九轮）。一行一件，找得到才出现。
// 都不替他勾。移走的先进废纸篓，只有「清空」找不回来，按下去先问一次。

enum FindsAsk: Identifiable {
    case shots, twice, trash
    var id: Int { switch self { case .shots: 0; case .twice: 1; case .trash: 2 } }
}

extension Model {
    func lookFinds() async {
        guard !Env.snapshot, !findsBusy, !results.isEmpty else { return }
        let apps = results.map(\.app), dl = spaceDownloads
        let r = await Task.detached(priority: .utility) { Finds.look(apps: apps, downloads: dl) }.value
        guard !findsBusy, r != finds else { return }
        withAnimation(.snappy(duration: 0.3)) { finds = r }
    }
    func discard(_ l: [Finds.File]) async {
        guard !findsBusy, !l.isEmpty else { return }
        findsBusy = true
        let gone = await Task.detached(priority: .userInitiated) { Finds.discard(l) }.value
        findsBusy = false
        let n = gone.reduce(Int64(0)) { $0 + $1.bytes }, left = l.count - gone.count
        if gone.isEmpty { notice = L10n.t("没有移走，可能正被别的 App 用着，或者常新没有权限动它。", "Nothing was moved. The files may be in use, or Freshen may not have permission to move them.") }
        else {
            notice = L10n.t("\(Fmt.bytes(n)) 进了废纸篓，清空废纸篓以后才真正腾出来。", "\(Fmt.bytes(n)) moved to the Trash. The space is freed when you empty it.")
                + (left > 0 ? L10n.t("还有 \(left) 个没有移走。", " Not moved: \(left).") : "")
        }
        await lookFinds()
    }
    func emptyTrash() async {
        guard let t = finds.trash, !findsBusy else { return }
        findsBusy = true
        let left = await Task.detached(priority: .userInitiated) { Finds.empty(t) }.value
        let m = await Task.detached { AppLoad.machine() }.value
        findsBusy = false
        withAnimation(.snappy(duration: 0.3)) { spaceFree = m.free }
        notice = left == 0 ? L10n.t("废纸篓清空了，腾出 \(Fmt.bytes(t.bytes))。", "Trash emptied. \(Fmt.bytes(t.bytes)) freed.") : L10n.t("有 \(left) 样没清掉，可能还被别的 App 用着。", "Items that couldn’t be deleted: \(left). They may still be in use.")
        await lookFinds()
    }
}

struct FindsBlock: View {
    @EnvironmentObject var model: Model
    let compact: Bool
    @State private var open = false
    @State private var picks = Set<String>()

    private func sum(_ l: [Finds.File]) -> String { Fmt.bytes(l.reduce(0) { $0 + $1.bytes }) }
    private func reveal(_ l: [String]) { NSWorkspace.shared.activateFileViewerSelecting(l.map { URL(fileURLWithPath: $0) }) }

    var body: some View {
        let r = model.finds, chosen = r.big.filter { picks.contains($0.path) }
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("还能再腾一些", "More Space to Free Up")).font(.system(size: 19, weight: .semibold))
            VStack(alignment: .leading, spacing: 0) {
                if let t = r.trash {
                    row("trash", L10n.t("废纸篓里还有 \(Fmt.bytes(t.bytes))", "\(Fmt.bytes(t.bytes)) in the Trash"), L10n.t("扔进去的东西还占着磁盘，清空才算腾出来", "Items in the Trash still take up space until you empty it")) {
                        go(L10n.t("清空…", "Empty…")) { model.findsAsk = .trash }
                    }
                }
                if !r.big.isEmpty {
                    row("doc.zipper", L10n.t("\(r.big.count) 个大文件半年没动过，一共 \(sum(r.big))", "Large files untouched for six months: \(r.big.count), \(sum(r.big))"), L10n.t("看看还要不要，挑出不要的", "Pick the ones you no longer need")) {
                        go(open ? L10n.t("收起", "Show Less") : L10n.t("挑一挑", "Choose")) { if !open { model.ui(.space_big) }; withAnimation(.snappy(duration: 0.28)) { open.toggle() } }
                    }
                    if open {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(r.big.prefix(40)) { f in file(f) }
                            HStack {
                                Text(L10n.t("先进废纸篓，反悔了能拿回来", "They go to the Trash first, so you can still get them back")).font(UP.small).foregroundStyle(.secondary)
                                Spacer(minLength: 12)
                                Button(chosen.isEmpty ? L10n.t("移进废纸篓", "Move to Trash") : L10n.t("移走 \(sum(chosen))", "Move \(sum(chosen)) to Trash")) { let l = chosen; picks = []; Task { await model.discard(l) } }
                                    .buttonStyle(PillStyle(prominent: true)).disabled(chosen.isEmpty)
                            }
                            .padding(.top, 10).padding(.bottom, 8)
                        }
                        .padding(.leading, 40).transition(.opacity)
                    }
                }
                if !r.shots.isEmpty {
                    row("camera.viewfinder", L10n.t("\(r.shots.count) 张半年前的截图，一共 \(sum(r.shots))", "Screenshots older than six months: \(r.shots.count), \(sum(r.shots))"), L10n.t("只算散在桌面、下载和图片里的，你归好类的不动", "Only loose ones on the Desktop, in Downloads, and in Pictures. Ones you’ve filed away are left alone")) {
                        go(L10n.t("看看", "Show")) { reveal(Array(r.shots.prefix(60).map(\.path))) }
                        go(L10n.t("移走…", "Move to Trash…")) { model.findsAsk = .shots }
                    }
                }
                if !r.twice.isEmpty {
                    row("doc.on.doc", L10n.t("「下载」里有 \(r.twice.count) 个文件下重了，多占 \(sum(r.twice))", "Duplicate files in Downloads: \(r.twice.count), \(sum(r.twice))"), L10n.t("内容一模一样，最早那份留着", "Identical copies. The earliest one is kept")) {
                        go(L10n.t("看看", "Show")) { reveal(r.twice.map(\.path)) }
                        go(L10n.t("移走…", "Move to Trash…")) { model.findsAsk = .twice }
                    }
                }
                ForEach(r.installers) { f in
                    row("shippingbox", L10n.t("「\((f.name as NSString).deletingPathExtension)」占着 \(Fmt.bytes(f.bytes))", "“\((f.name as NSString).deletingPathExtension)” takes up \(Fmt.bytes(f.bytes))"), L10n.t("系统装好以后就用不上了，在访达里拖进废纸篓", "You don’t need it once macOS is installed. Drag it to the Trash in Finder")) {
                        go(L10n.t("在访达里看", "Show in Finder")) { model.ui(.space_mac_installer); reveal([f.path]) }
                    }
                }
                ForEach(r.twins) { t in
                    row("square.on.square", L10n.t("\(t.name) 装了 \(t.paths.count) 份", "\(t.name) is installed \(t.paths.count) times"), t.paths.map { ($0 as NSString).deletingLastPathComponent }.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: L10n.t("、", ", "))) {
                        go(L10n.t("在访达里看", "Show in Finder")) { model.ui(.space_twins); reveal(t.paths) }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 8).plate(18)
        }
        .disabled(model.findsBusy || model.spaceBusy)
        .onAppear { if ProcessInfo.processInfo.environment["UPKEEP_SNAPSHOT_FINDS"] == "open" { open = true; picks = Set(model.finds.big.prefix(1).map(\.path)) } }
        .alert(askTitle, isPresented: Binding(get: { model.findsAsk != nil }, set: { if !$0 { model.findsAsk = nil } }), presenting: model.findsAsk) { a in
            Button(a.id == 2 ? L10n.t("清空", "Empty Trash") : L10n.t("移进废纸篓", "Move to Trash"), role: .destructive) {
                switch a {
                case .trash: model.ui(.space_trash_empty); Task { await model.emptyTrash() }
                case .shots: model.ui(.space_shots); let l = model.finds.shots; Task { await model.discard(l) }
                case .twice: model.ui(.space_twice); let l = model.finds.twice; Task { await model.discard(l) }
                }
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: { a in
            Text(a.id == 2 ? L10n.t("清掉就找不回来了。", "You can’t undo this.") : L10n.t("反悔了可以从废纸篓里拿回来。", "You can still get them back from the Trash."))
        }
    }

    private var askTitle: String {
        let r = model.finds
        switch model.findsAsk {
        case .trash: return L10n.t("清空废纸篓里的 \(Fmt.bytes(r.trash?.bytes ?? 0))？", "Permanently delete \(Fmt.bytes(r.trash?.bytes ?? 0)) from the Trash?")
        case .shots: return L10n.t("把 \(r.shots.count) 张截图移进废纸篓？", "Move screenshots to the Trash (\(r.shots.count))?")
        case .twice: return L10n.t("把下重的 \(r.twice.count) 个文件移进废纸篓？", "Move duplicates to the Trash (\(r.twice.count))?")
        case nil: return ""
        }
    }

    private func go(_ t: String, _ tap: @escaping () -> Void) -> some View { Button(t, action: tap).buttonStyle(UPLink()).font(UP.body) }

    private func row<A: View>(_ icon: String, _ t: String, _ note: String, @ViewBuilder _ act: () -> A) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(UP.body.weight(.medium)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                Text(note).font(UP.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            HStack(spacing: 16) { act() }.fixedSize()
        }
        .padding(.vertical, 9)
    }

    static func months(_ d: Date) -> Int { max(6, Calendar.current.dateComponents([.month], from: d, to: Date()).month ?? 6) }

    private func file(_ f: Finds.File) -> some View {
        let on = picks.contains(f.path)
        return Button { withAnimation(.snappy(duration: 0.18)) { picks.formSymmetricDifference([f.path]) } } label: {
            HStack(spacing: 11) {
                Group { if on { Tick() } else { Untick() } }.scaleEffect(0.86)
                Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: (f.path as NSString).pathExtension) ?? .data)).resizable().frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(f.name).font(UP.body).lineLimit(1).truncationMode(.middle)
                    Text(((f.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath).font(UP.small).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 16)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Fmt.bytes(f.bytes)).font(UP.body.weight(.medium)).monospacedDigit()
                    Text(L10n.t("\(Self.months(f.last)) 个月没动过", "\(Self.months(f.last)) months untouched")).font(UP.small).foregroundStyle(.secondary).monospacedDigit()
                }
                .fixedSize()
            }
            .padding(.vertical, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(f.path).accessibilityLabel(f.name).accessibilityValue(Fmt.bytes(f.bytes)).accessibilityAddTraits(on ? .isSelected : [])
        .contextMenu { Button(L10n.t("在访达里看", "Show in Finder")) { reveal([f.path]) } }
    }
}
