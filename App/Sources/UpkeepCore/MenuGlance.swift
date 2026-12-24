import Foundation

/// 菜单栏图标和面板现在该是哪个样子（界面只照着画，判断都在这里，好写单测）
public enum MenuGlance {
    public enum Phase: Equatable, Sendable { case ready, working, finished, clean }

    /// installing：这一批在装，或者常新在换自己；batch：这一批有哪几个（看过结果收起后清空）
    public static func phase(installing: Bool, pending: Int, batch: Int, hasResult: Bool) -> Phase {
        if installing { return .working }
        if hasResult, batch > 0 { return .finished }
        return pending > 0 ? .ready : .clean
    }

    public struct Icon: Equatable, Sendable { public let symbol: String; public let text: String? }

    /// 平时打勾的方块；有能装的，方块带个点加数字；真在装才是向下的箭头加进度。
    /// 原来一直是两个转圈的箭头，平时也像在更新（12-24 作者）。
    /// checkmark.app 要 macOS 26 才有，老系统上会是一片空白，用 checkmark.square
    public static func icon(phase: Phase, pending: Int, done: Int, total: Int, modern: Bool) -> Icon {
        if phase == .working { return Icon(symbol: "arrow.down.app", text: total > 0 ? "\(done)/\(total)" : nil) }
        if pending > 0 { return Icon(symbol: "app.badge", text: "\(pending)") }
        return Icon(symbol: modern ? "checkmark.app" : "checkmark.square", text: nil)
    }
}
