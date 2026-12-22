import Foundation

/// 菜单栏状态下面那一行：手上正在装的是谁、到哪一步。
/// 0.8.18：一个大安装包下得慢时，菜单只写「正在更新 26 / 27」，看不出在等谁、还在不在动
/// （12-22 作者 本机：Gemini 走代理 40 分钟下了 200 MB，菜单一直停在 26 / 27）。
public enum BatchLine {
    public struct Item: Sendable, Equatable {
        public let name: String
        public let stage: Installer.Stage
        public let fraction: Double
        public init(name: String, stage: Installer.Stage, fraction: Double) {
            self.name = name; self.stage = stage; self.fraction = fraction
        }
    }

    /// 只有一个在装：「Gemini · 下载中 78%」；有几个：「Gemini 等 3 个 · 下载中 12%」，写进度最慢的那个下载。
    /// 没有在装的返回 nil。
    public static func text(_ items: [Item]) -> String? {
        guard !items.isEmpty else { return nil }
        // 下载排前面（它最花时间），同是下载的进度小的排前面
        let lead = items.min { a, b in
            let da = a.stage == .downloading, db = b.stage == .downloading
            if da != db { return da }
            return a.fraction < b.fraction
        }!
        let step = stepText(lead)
        // 名字那半句和进度那半句分开翻译再拼：译文表按模板反解插值，两段套在一句里遇到带「·」的 App 名会解错
        let who = items.count == 1 ? lead.name
            : L10n.t("\(lead.name) 等 \(items.count) 个", "\(lead.name) and \(items.count - 1) more")
        return "\(who) · \(step)"
    }

    static func stepText(_ i: Item) -> String {
        switch i.stage {
        case .downloading:
            let p = Int((min(max(i.fraction, 0), 1) * 100).rounded(.down))
            return L10n.t("下载中 \(p)%", "Downloading \(p)%")
        case .verifying: return L10n.t("核对中", "Checking")
        case .installing: return L10n.t("安装中", "Installing")
        case .waiting: return L10n.t("等退出", "Waiting")
        }
    }
}
