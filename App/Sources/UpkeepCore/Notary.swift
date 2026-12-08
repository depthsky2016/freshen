import Foundation

/// 向 Apple 直接查一个 App 有没有公证票据（12-08 作者 另一台 Mac 上 RustDesk、muCommander 被判「没通过公证」）。
/// 很多开发者公证了但没把票据贴进 App（没 staple），这时 spctl 要联网向 Apple 查；那台 Mac 连不上 Apple 的查询服务，
/// spctl 就当成没公证拒掉。这里走常新自己的网络（尊重常新里设的代理），查的是 Gatekeeper 用的同一个票据库：
/// 按 CDHash 查 CloudKit 公共库 com.apple.gk.ticket-delivery，有 DeveloperIDTicket 就是公证过。
public enum Notary {
    public enum Ticket: Equatable, Sendable {
        /// Apple 有这一版的公证票据
        case notarized
        /// Apple 明确说没有
        case notFound
        /// 没查成（网络、拿不到 CDHash、返回看不懂）
        case unknown(String)
    }

    static let endpoint = URL(string: "https://api.apple-cloudkit.com/database/1/com.apple.gk.ticket-delivery/production/public/records/lookup")!

    /// codesign -dvvv 里的 CDHash 和它的算法：sha256 记作 2，sha1 记作 1（票据库的 recordName 是 2/<算法>/<CDHash>）
    public static func cdhash(fromCodesignOutput s: String) -> (hash: String, type: Int)? {
        var hash: String?, type: Int?
        for line in s.split(separator: "\n") {
            if line.hasPrefix("CDHash=") { hash = String(line.dropFirst("CDHash=".count)).lowercased() }
            else if type == nil, line.hasPrefix("Hash type=") {
                type = line.dropFirst("Hash type=".count).hasPrefix("sha256") ? 2 : 1
            }
        }
        guard let h = hash, h.count == 40, h.allSatisfy(\.isHexDigit) else { return nil }
        return (h, type ?? 2)
    }

    public static func cdhash(_ app: URL) -> (hash: String, type: Int)? {
        guard let r = Shell.run("/usr/bin/codesign", ["-dvvv", app.path], timeout: 60) else { return nil }
        return cdhash(fromCodesignOutput: r.stderr + r.stdout)
    }

    /// 解析票据库的返回
    public static func parse(_ data: Data) -> Ticket {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rec = (obj["records"] as? [[String: Any]])?.first else { return .unknown("unreadable response") }
        if (rec["deleted"] as? Bool) == true { return .notFound }
        if let t = rec["recordType"] as? String, t == "DeveloperIDTicket" { return .notarized }
        if let e = rec["serverErrorCode"] as? String { return e == "NOT_FOUND" ? .notFound : .unknown(e) }
        return .unknown("unexpected record")
    }

    public static func lookup(_ app: URL) async -> Ticket {
        guard let c = cdhash(app) else { return .unknown("no CDHash") }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["records": [["recordName": "2/\(c.type)/\(c.hash)"]]])
        // 网络偶尔抖一下，最多查 2 次
        var last = "network"
        for attempt in 0..<2 {
            do {
                let (data, resp) = try await HTTP.session.data(for: req)
                if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { last = "HTTP \(h.statusCode)"; continue }
                return parse(data)
            } catch {
                last = (error as? URLError)?.code.rawValue.description ?? "\(error)"
                if attempt == 0 { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            }
        }
        return .unknown(last)
    }
}
