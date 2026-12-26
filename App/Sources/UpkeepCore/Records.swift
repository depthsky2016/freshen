import Foundation

/// 谁发起的这次操作，凭哪条规则。
public struct Initiator: Sendable, Codable, Hashable {
    public let name: String        // 手动 / 自动 / 命令行 / AI 客户端名（Claude Code）
    public let via: String?        // MCP / 命令行
    public let rule: String?       // 依据
    public let isAI: Bool
    public init(name: String, via: String? = nil, rule: String? = nil, isAI: Bool = false) {
        self.name = name; self.via = via; self.rule = rule; self.isAI = isAI
    }
    public static let manual = Initiator(name: L10n.t("手动", "Manual"))
    public static let cli = Initiator(name: L10n.t("命令行", "Command line"), via: "upk")
    public static func auto(_ rule: String) -> Initiator { Initiator(name: L10n.t("自动", "Automatic"), rule: rule) }
    public static func ai(_ client: String, rule: String) -> Initiator { Initiator(name: client, via: "MCP", rule: rule, isAI: true) }
}

/// 一条记录：一次安装或还原的完整来历。装成、等退出、失败都记。
public struct Record: Codable, Identifiable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable { case update, rollback, install, uninstall }
    public enum Outcome: String, Codable, Sendable { case installed, waitingForQuit, failed, openedAppStore, handedToInstaller }

    public var id: UUID = UUID()
    public var kind: Kind = .update
    public var date: Date = Date()
    public var appName: String
    public var bundleID: String
    public var path: String
    public var fromVersion: String
    public var toVersion: String
    public var initiator: Initiator
    public var source: String?
    public var outcome: Outcome = .installed
    public var error: String?
    /// 新版改了名、是另一个 App（不随语言变的标记，用来判断不再自动重试）
    public var renamed: Bool?
    /// 清的是删掉的 App 留下的文件，不是卸载一个 App（单独一个字段：旧版常新读到不认识的种类会整份读不出）
    public var leftover: Bool?

    // 校验
    public var downloadURL: String?
    public var teamID: String?
    public var teamName: String?
    public var sameTeam: Bool?
    public var notarized: Bool?
    public var packageCheck: String?
    public var note: String?

    // 还原
    public var backupPath: String?
    public var dataSnapshotPath: String?
    public var dataSnapshotBytes: Int64?
    public var keptUntil: Date?
    public var rolledBackAt: Date?
    public var rollbackOf: UUID?

    public init(app: InstalledApp, to: String, initiator: Initiator, source: UpdateSource?) {
        appName = app.name; bundleID = app.bundleID; path = app.path
        fromVersion = app.version; toVersion = to; self.initiator = initiator; self.source = source?.rawValue
    }

    public var downloadHost: String? { downloadURL.flatMap { URL(string: $0)?.host } }
    public var canRollBack: Bool {
        (kind == .update || kind == .uninstall) && outcome == .installed && rolledBackAt == nil
            && backupPath.map { FileManager.default.fileExists(atPath: $0) } == true
    }
}

/// 记录存在 ~/Library/Application Support/dev.local.freshen/records.json，App 与 upk 共用，写时加文件锁。
public final class RecordStore: @unchecked Sendable {
    public static let shared = RecordStore()
    let url: URL
    let lockURL: URL

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("records.json")
        lockURL = dir.appendingPathComponent("records.lock")
    }

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    /// 最新的在前。
    public func all() -> [Record] {
        withLock { read() }.sorted { $0.date > $1.date }
    }

    public func upsert(_ r: Record) {
        withLock {
            var list = read()
            if let i = list.firstIndex(where: { $0.id == r.id }) { list[i] = r } else { list.append(r) }
            if list.count > 5000 { list = Array(list.sorted { $0.date > $1.date }.prefix(5000)) }
            write(list)
        }
        NotificationCenter.default.post(name: RecordStore.didChange, object: nil)
        DistributedNotificationCenter.default().postNotificationName(RecordStore.didChangeDistributed, object: nil, userInfo: nil, deliverImmediately: true)
    }

    public func update(_ id: UUID, _ change: (inout Record) -> Void) {
        guard var r = all().first(where: { $0.id == id }) else { return }
        change(&r)
        upsert(r)
    }

    public static let didChange = Notification.Name("UpkeepRecordsDidChange")
    public static let didChangeDistributed = Notification.Name("dev.local.freshen.recordsDidChange")

    func read() -> [Record] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? RecordStore.decoder.decode([Record].self, from: d)) ?? []
    }

    func write(_ list: [Record]) {
        guard let d = try? RecordStore.encoder.encode(list) else { return }
        try? d.write(to: url, options: .atomic)
    }

    func withLock<T>(_ body: () -> T) -> T {
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        if fd >= 0 { flock(fd, LOCK_EX) }
        defer { if fd >= 0 { flock(fd, LOCK_UN); close(fd) } }
        return body()
    }
}
