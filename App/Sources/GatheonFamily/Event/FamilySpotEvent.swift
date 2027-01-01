/// 见过、点击、关闭。字段都是登记表里的键，不含用户内容。
public struct FamilySpotEvent: Equatable, Sendable {
    public enum Action: String, Sendable { case impression, click, close }
    public let action: Action
    public let host: String, target: String, slot: String, kind: String, tag: String, campaign: String
    public init(action: Action, host: String, target: String, slot: String, kind: String, tag: String, campaign: String) {
        self.action = action; self.host = host; self.target = target; self.slot = slot; self.kind = kind; self.tag = tag; self.campaign = campaign
    }
    public var name: String { "family_\(action.rawValue)" }
    public var properties: [String: String] { ["host": host, "target": target, "slot": slot, "kind": kind, "tag": tag, "campaign": campaign] }
}
