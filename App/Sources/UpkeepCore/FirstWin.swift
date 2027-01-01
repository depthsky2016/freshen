import Foundation

/// 做成第一件事：记录里第一次出现装成、卸成或还原成。活动位要等它之后才出。
/// 第一次看记录时就已经有成功的（老用户），直接算做成过，不报事件。
public struct FirstWin: Codable, Equatable, Sendable {
    public private(set) var looked = false
    public private(set) var won = false
    public init() {}

    /// 返回这次要上报的那一种；不用报是 nil
    public mutating func see(_ records: [Record]) -> Record.Kind? {
        let first = !looked
        looked = true
        guard !won, let r = records.last(where: { $0.outcome == .installed }) else { return nil }
        won = true
        return first ? nil : r.kind
    }
}
