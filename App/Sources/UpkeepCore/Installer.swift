import Foundation
@_exported import HelperShared
import AppKit
import CryptoKit

/// B4 安装器：下载 → 解包 → 三查 → 旧版移备份 → 替换。
/// App 正在运行时先把新版准备好，等它退出再换（不打断用户）。
public final class Installer: @unchecked Sendable {
    public static let shared = Installer()

    public enum Stage: String, Sendable { case downloading = "下载", verifying = "校验", installing = "安装", waiting = "等退出" }
    public struct Progress: Sendable { public let stage: Stage; public let fraction: Double }

    public enum Outcome: Sendable, CustomStringConvertible, Equatable {
        case installed(String)          // 新版本号
        case waitingForQuit             // 新版已备好，App 退出后自动换
        case openedAppStore
        case handedToInstaller          // pkg 交给系统安装器
        case brewUpgraded(String)
        public var description: String {
            switch self {
            case .installed(let v): return L10n.t("已更新到 \(v)", "Updated to \(v)")
            case .waitingForQuit: return L10n.t("已备好，退出后自动更新", "Ready, updates when you quit it")
            case .openedAppStore: return L10n.t("已在 App Store 打开", "Opened in App Store")
            case .handedToInstaller: return L10n.t("已交给系统安装器", "Opened in Installer")
            case .brewUpgraded(let v): return L10n.t("已通过 Homebrew 更新到 \(v)", "Updated via Homebrew to \(v)")
            }
        }
    }

    public enum InstallError: Error, CustomStringConvertible {
        case noDownload, unsupportedArchive, appNotFoundInArchive, bundleMismatch(String)
        case signatureInvalid(String), teamMismatch(old: String, new: String), notNewer(String), alreadyCurrent
        case checksumMismatch, edSignatureInvalid, permissionDenied(String), brewFailed(String), shell(String), appRunning
        case extractFailed(String), download(String)
        /// 下载时网络出了问题（超时、连不上、连接断了），已经自动重试过；host 是开发者的下载服务器
        case network(host: String, why: NetworkWhy)
        /// 签名有效、开发者也对，但 Apple 那边查不到这一版的公证记录
        case notNotarized
        /// 本机 Gatekeeper 没放行，常新也没连上 Apple 核对公证（多半是网络）
        case notarizationUnchecked
        /// 新版改了名字、换了 Bundle ID（Hve Notes → Gridea）：不是同一个 App，不替换
        case renamed(name: String, id: String)
        /// dmg 里真正的安装包是 pkg（Synology Note Station：外面是 Automator 小助手）
        case pkgInside(URL)
        /// 要用系统安装器装，自动更新时不替用户弹安装器
        case needsInstaller
        /// 已核对开发者，交给系统安装器，等用户在安装器里点完（严选里的 pkg）
        case handedToInstaller
        /// 用户自己从官网下的包没有开发者签名（本机这份也没有）：没法证明是同一个开发者，要用户点头
        /// 没法比对开发者：新包没签名，或者本机这份没签名（by 是新包的签名者）
        case unsigned(by: String?)
        /// 安全类失败不再换路径重试（也不交给 brew：Synology 的 cask 会把安装助手当 App 装上）
        public var isSecurity: Bool {
            switch self {
            case .signatureInvalid, .teamMismatch, .checksumMismatch, .edSignatureInvalid, .bundleMismatch, .notNewer,
                 .renamed, .notNotarized, .notarizationUnchecked, .pkgInside, .needsInstaller, .handedToInstaller, .unsigned: return true
            default: return false
            }
        }
        /// 用户确认后可以照样装的失败
        public enum Override: Sendable { case teamChange, unnotarized, unchecked, unsigned }
        public var override: Override? {
            switch self {
            case .teamMismatch(_, let new): return new == L10n.t("没有开发者签名", "unsigned") ? nil : .teamChange
            case .notNotarized: return .unnotarized
            case .notarizationUnchecked: return .unchecked
            case .unsigned: return .unsigned
            default: return nil
            }
        }
        /// 换路径也装不上、再试一次也没用的（安装包本身的问题）
        public var isPermanent: Bool {
            switch self {
            case .signatureInvalid, .checksumMismatch, .edSignatureInvalid, .bundleMismatch, .notNewer, .renamed: return true
            case .teamMismatch: return override == nil       // 新版没有开发者签名：再试也一样
            default: return false
            }
        }
        public var description: String {
            switch self {
            case .noDownload: return L10n.t("没有下载地址", "No download URL")
            case .unsupportedArchive: return L10n.t("不认识的安装包格式", "Unsupported package format")
            case .appNotFoundInArchive: return L10n.t("安装包里没找到这个 App", "App not found in package")
            case .bundleMismatch(let b): return L10n.t("安装包里是另一个 App（\(b)），没替换", "Package contains a different app (\(b))")
            case .signatureInvalid(let m): return m.isEmpty
                ? L10n.t("安装包的签名对不上，可能没下载完整或被人改过，没替换", "The package’s signature doesn’t check out; it may be incomplete or altered. Not replaced")
                : L10n.t("签名校验没过，没替换：\(m)", "Signature check failed: \(m)")
            case .notNotarized: return L10n.t("Apple 那边查不到这一版的公证记录，没替换", "Apple has no notarization record for this version; not replaced")
            case .notarizationUnchecked: return L10n.t("没能连上 Apple 核对这一版有没有公证，多半是网络问题，没替换", "Couldn’t reach Apple to check notarization, probably a network problem; not replaced")
            case .teamMismatch(let o, let n): return L10n.t("开发者签名变了：旧版是 \(o)，新版是 \(n)", "Developer signature changed: \(o) → \(n)")
            case .alreadyCurrent: return L10n.t("本机已是这一版", "Already this version")
            case .notNewer(let v): return L10n.t("下载到的版本（\(v)）并不比本机新，没替换", "Downloaded version (\(v)) is not newer")
            case .checksumMismatch: return L10n.t("下载到的文件不完整或被改过（校验和不符），没替换", "The download is incomplete or altered (checksum mismatch); not replaced")
            case .edSignatureInvalid: return L10n.t("下载到的文件和开发者签过名的那份对不上，没替换。可以从官网重新取一份", "The download doesn’t match what the developer signed; not replaced. You can get a fresh copy from its site")
            case .permissionDenied(let p): return L10n.t("没有权限替换 \(p)", "No permission to replace \(p)")
            case .brewFailed(let m): return "Homebrew: \(m)"
            case .shell(let m): return m
            case .appRunning: return L10n.t("正在运行，退出后再装", "App is running; quit it first")
            case .extractFailed(let k): return L10n.t("安装包解不开（\(k)）", "Could not open the package (\(k))")
            case .download(let m): return L10n.t("下载没成功：\(m)", "Download failed: \(m)")
            case .network(let h, let why): return why.sentence(host: h)
            case .renamed(let n, _): return L10n.t("新版改名叫「\(n)」了，是另一个 App，没替换旧的。要用新版请到开发者网站下载", "The app was renamed to \(n); not replaced. Get it from the developer’s site")
            case .pkgInside: return L10n.t("这个 App 用系统安装器装", "Installs with the system Installer")
            case .unsigned(let who?): return L10n.t("你现在用的这份没有开发者签名，没法比对。这个包的签名是 \(who)", "Your current copy has no developer signature to compare with. This package is signed by \(who)")
            case .unsigned(nil): return L10n.t("这个包没有开发者签名，常新没法证明它和现在这份出自同一个人", "This package has no developer signature, so Freshen can’t confirm it comes from the same developer")
            case .handedToInstaller: return L10n.t("已核对开发者，安装器已经打开，在里面点继续装完", "Developer checked; finish in the Installer")
            case .needsInstaller: return L10n.t("这个 App 要用系统安装器装，点「再试一次」会打开安装器", "Needs the system Installer; click Try Again to open it")
            }
        }
    }

    /// 用户自己从官网下好的安装包。from 是从哪下的（拖进来的不知道）
    public struct LocalPackage: Sendable {
        public let file: URL, from: URL?
        public var allowUnsigned: Bool
        public init(file: URL, from: URL? = nil, allowUnsigned: Bool = false) { self.file = file; self.from = from; self.allowUnsigned = allowUnsigned }
    }

    let fm = FileManager.default
    public let workDir: URL
    public let backupDir: URL
    public var dataDir: URL { backupDir.appendingPathComponent("Data") }
    /// 等退出的：bundleID → (旧 App, 备好的新 App, 版本, 记录 id, 数据快照)
    private var pending: [String: (InstalledApp, URL, String, UUID)] = [:]
    private let lock = NSLock()
    /// 退出后完成安装时回调（UI 用来刷新）
    public var onPendingFinished: (@Sendable (InstalledApp, Result<String, Error>) -> Void)?
    /// 没权限时请求管理员授权执行的命令（App 里用 AppleScript 实现；命令行为 nil）
    public var privilegedRunner: (@Sendable ([PrivOp]) -> Bool)?
    /// 只走输密码的那几件（系统插件）
    public var passwordRunner: (@Sendable ([PrivOp]) -> Bool)?
    /// 卸载前收回这些标识名下的权限登记（单测里换成记录用的假实现）
    public var resetPermissions: @Sendable (Set<String>) -> Bool = { PermissionStore.resetAll(clients: $0) }
    let records = RecordStore.shared

    /// 旧版本与数据快照保留天数、总量上限
    public static let keepDays: Double = 3
    /// 大版本的旧版多留几天：许可证、用法有没有变，要用上一阵才知道
    public static let keepDaysMajor: Double = 14
    static func keepDays(from old: InstalledApp, to version: String) -> Double {
        Verdict.of(old, UpdateInfo(source: .catalog, version: version)).kind == .major ? keepDaysMajor : keepDays
    }
    public static func keepsLong(_ old: InstalledApp, _ info: UpdateInfo) -> Bool { keepDays(from: old, to: info.version) == keepDaysMajor }
    /// 保留期按修改时间算（见 pruneBackups）：多留的往后写几天
    static func stamp(_ days: Double) -> Date { Date().addingTimeInterval((days - keepDays) * 86400) }
    public static let maxBackupBytes: Int64 = 5_000_000_000   // 和界面显示同口径（十进制 GB）

    init() {
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen")
        workDir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.local.freshen/work")
        backupDir = support.appendingPathComponent("Backups")
        try? fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: backupDir.appendingPathComponent("Data"), withIntermediateDirectories: true)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier else { return }
            self?.finishPending(bundleID: id)
        }
    }

    public var pendingIDs: Set<String> { lock.lock(); defer { lock.unlock() }; return Set(pending.keys) }

    /// 正在运行、而且没有普通窗口（菜单栏 / 后台 App）
    public static func isBackgroundOnly(_ bundleID: String) -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        return !apps.isEmpty && apps.allSatisfy { $0.activationPolicy != .regular }
    }

    public static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    // MARK: 主流程

    /// 装一个更新。无论成败都写一条记录（谁发起、依据、下载地址、签名、公证、旧版与数据备份）。
    /// stageIfRunning=false 时（命令行、AI），正在运行的 App 不装，抛 appRunning。
    /// replaceRunning：常新给自己更新时用，正在运行也直接换（运行中的进程不受影响，换完由界面重新打开）
    public func install(_ app: InstalledApp, _ info: UpdateInfo, initiator: Initiator = .manual, stageIfRunning: Bool = true,
                        allowTeamChange: Bool = false, allowUnnotarized: Bool = false, replaceRunning: Bool = false,
                        local: LocalPackage? = nil, progress: @escaping @Sendable (Progress) -> Void) async throws -> Outcome {
        let start = Date()
        func report(_ r: TelemetryEvent.InstallResult, _ reason: TelemetryEvent.Reason) {
            Telemetry.shared.track(.installResult(bundleID: app.bundleID, toVersion: info.version, source: info.source.rawValue,
                                                  initiator: TelemetryEvent.initiator(initiator), verdict: Verdict.of(app, info).kind.rawValue,
                                                  result: r, reason: reason, seconds: Date().timeIntervalSince(start)))
        }
        do {
            let out = try await HTTP.on(app.bundleID) {
                try await installInner(app, info, initiator: initiator, stageIfRunning: stageIfRunning, allowTeamChange: allowTeamChange,
                                       allowUnnotarized: allowUnnotarized, replaceRunning: replaceRunning, local: local, progress: progress)
            }
            switch out {
            case .installed, .brewUpgraded: report(.installed, .none)
            case .waitingForQuit: report(.waiting, .none)
            case .openedAppStore: report(.app_store, .none)
            case .handedToInstaller: report(.installer, .none)
            }
            return out
        } catch {
            if case InstallError.alreadyCurrent = error { report(.already_current, .none) } else { report(TelemetryEvent.result(error), TelemetryEvent.reason(error)) }
            throw error
        }
    }

    func installInner(_ app: InstalledApp, _ info: UpdateInfo, initiator: Initiator, stageIfRunning: Bool,
                      allowTeamChange: Bool, allowUnnotarized: Bool = false, replaceRunning: Bool = false, local: LocalPackage? = nil,
                      progress: @escaping @Sendable (Progress) -> Void) async throws -> Outcome {
        var rec = Record(app: app, to: info.version, initiator: initiator, source: info.source)
        rec.downloadURL = local.map { $0.from?.absoluteString } ?? info.downloadURL?.absoluteString
        if info.source == .appStore {
            if let u = info.storeURL { await MainActor.run { _ = NSWorkspace.shared.open(u) } }
            rec.outcome = .openedAppStore; rec.downloadURL = info.storeURL?.absoluteString
            records.upsert(rec)
            return .openedAppStore
        }
        if !stageIfRunning && !replaceRunning && Installer.isRunning(app.bundleID) { throw InstallError.appRunning }
        do {
            let out = try await installDirect(app, info, rec: &rec, stageIfRunning: stageIfRunning, allowTeamChange: allowTeamChange,
                                              allowUnnotarized: allowUnnotarized, replaceRunning: replaceRunning,
                                              auto: initiator.rule != nil, local: local, progress: progress)
            records.upsert(rec)
            return out
        } catch InstallError.alreadyCurrent {
            throw InstallError.alreadyCurrent          // 我们误报的更新，不算失败，不写记录
        } catch let e as InstallError where e.isSecurity {
            rec.outcome = .failed; rec.error = e.description
            if case .renamed = e { rec.renamed = true }
            records.upsert(rec)
            throw e
        } catch {
            // 下载或解包这类问题：Homebrew 装的再试一次 brew
            if local == nil, let token = app.hints.brewCask, Brew.path != nil, !Installer.isRunning(app.bundleID) {
                do {
                    let out = try brewUpgrade(app, token: token, rec: &rec, progress: progress)
                    records.upsert(rec)
                    return out
                } catch let e2 {
                    rec.outcome = .failed; rec.error = "\(error)；Homebrew：\(e2)"; records.upsert(rec)
                    throw e2
                }
            }
            rec.outcome = .failed; rec.error = "\(error)"
            if case InstallError.renamed = error { rec.renamed = true }
            records.upsert(rec)
            throw error
        }
    }

    /// 试装：下载、核对、解包、验签都走一遍，不替换、不写记录。用来一次查出所有更新会卡在哪一步。
    public func probe(_ app: InstalledApp, _ info: UpdateInfo) async -> (ok: Bool, detail: String, note: String?) {
        var rec = Record(app: app, to: info.version, initiator: .cli, source: info.source)
        do {
            let out = try await HTTP.on(app.bundleID) { try await installDirect(app, info, rec: &rec, stageIfRunning: true, dryRun: true) { _ in } }
            switch out {
            case .handedToInstaller: return (true, "pkg", rec.note)
            default: return (true, [rec.packageCheck, rec.teamName, rec.notarized == true ? "notarized" : nil].compactMap { $0 }.joined(separator: " · "), rec.note)
            }
        } catch {
            let brew = app.hints.brewCask != nil && Brew.path != nil
            return (false, "\(error)" + (brew ? " [brew fallback]" : ""), rec.note)
        }
    }

    func installDirect(_ app: InstalledApp, _ info: UpdateInfo, rec: inout Record, stageIfRunning: Bool, dryRun: Bool = false, allowTeamChange: Bool = false,
                       allowUnnotarized: Bool = false, replaceRunning: Bool = false, auto: Bool = false, local: LocalPackage? = nil, progress: @escaping @Sendable (Progress) -> Void) async throws -> Outcome {
        guard let url = local?.file ?? info.downloadURL else { throw InstallError.noDownload }
        let job = workDir.appendingPathComponent("\(app.bundleID)-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: job, withIntermediateDirectories: true)
        var keepJob = false
        defer { if !keepJob { try? fm.removeItem(at: job) } }
        let file: URL
        var check: String? = nil
        if let local {
            // 用户自己从官网下好的：拷一份进来再动，原文件不碰
            progress(Progress(stage: .verifying, fraction: 0))
            file = job.appendingPathComponent(local.file.lastPathComponent)
            try fm.copyItem(at: local.file, to: file)
            check = L10n.t("你从官网下载的，核对代码签名", "Downloaded by you from its site; code signature checked")
        } else { do {
            if let r = info.referer { DownloadHints.shared.setHeaders(["Referer": r], for: url) }
            file = try await downloadChecked(url, to: job, progress: progress) { f in
                progress(Progress(stage: .verifying, fraction: 0))
                let data = try Data(contentsOf: f, options: .mappedIfSafe)
                if let sha = info.sha512 {
                    let got = Data(SHA512.hash(data: data)).base64EncodedString()
                    if got != sha { throw InstallError.checksumMismatch }
                    check = L10n.t("SHA-512 一致", "SHA-512 matches")
                }
                if let sha = info.sha256 {
                    if SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() != sha.lowercased() { throw InstallError.checksumMismatch }
                    check = L10n.t("SHA-256 一致", "SHA-256 matches")
                }
                if let sig = info.edSignature, let key = app.hints.sparkleEDKey {
                    if Installer.verifyEd25519(data: data, signatureB64: sig, publicKeyB64: key) { check = L10n.t("EdDSA 一致", "EdDSA matches") }
                    else if self.keyRotated(f, data: data, signature: sig, old: app, job: job) {
                        check = L10n.t("开发者换过更新密钥，新密钥一致，Apple 签名仍是同一个开发者", "The developer replaced their update key; the new key matches and the Apple signature is the same developer")
                    } else { throw InstallError.edSignatureInvalid }
                }
            }
        }
        catch let e as HTTP.StatusError { throw InstallError.download("HTTP \(e.code)") }
        catch let e as URLError { throw InstallError.network(host: url.host ?? url.absoluteString, why: NetworkWhy(e)) } }
        if let c = check { rec.packageCheck = c }
        if rec.packageCheck == nil { rec.packageCheck = L10n.t("来源未提供，只核对代码签名", "None provided; code signature checked") }

        let kind = Installer.sniff(file)
        /// pkg 交给系统安装器：先核对安装包签名和旧版是同一个开发者；自动更新时不替用户弹安装器
        func handToInstaller(_ pkg: URL) async throws -> Outcome {
            let oldTeam = Installer.teamInfo(app.url).id
            let pkgTeam = Installer.pkgTeam(pkg)
            rec.teamID = pkgTeam; rec.sameTeam = oldTeam == nil ? nil : oldTeam == pkgTeam
            if info.source == .catalog, local == nil, oldTeam == nil || oldTeam != pkgTeam { throw InstallError.signatureInvalid(L10n.t("和你现在用的不是同一个开发者签的", "not signed by the same developer as your copy")) }
            if let o = oldTeam, pkgTeam != o, !(allowTeamChange && pkgTeam != nil) { throw InstallError.teamMismatch(old: o, new: pkgTeam ?? L10n.t("没有开发者签名", "unsigned")) }
            rec.packageCheck = L10n.t("安装包签名：\(pkgTeam ?? "无")", "Installer signature: \(pkgTeam ?? "none")")
            if let local, pkgTeam == nil || oldTeam == nil, !local.allowUnsigned { throw InstallError.unsigned(by: pkgTeam) }
            if dryRun { return .handedToInstaller }
            if auto { throw InstallError.needsInstaller }
            await MainActor.run { _ = NSWorkspace.shared.open(pkg) }
            keepJob = true
            rec.outcome = .handedToInstaller
            return .handedToInstaller
        }
        if kind == .pkg { return try await handToInstaller(file) }
        let staged: URL
        do { staged = try extractApp(file, kind: kind, bundleID: app.bundleID, name: app.name, into: job) }
        catch InstallError.pkgInside(let pkg) { return try await handToInstaller(pkg) }
        let newVersion = try await verify(new: staged, old: app, rec: &rec, allowTeamChange: allowTeamChange, allowUnnotarized: allowUnnotarized, local: local, info: info)
        rec.toVersion = newVersion
        if dryRun { return .installed(newVersion) }

        if !replaceRunning && Installer.isRunning(app.bundleID) {
            guard stageIfRunning else { throw InstallError.appRunning }
            lock.withLock { pending[app.bundleID] = (app, staged, newVersion, rec.id) }
            savePending()
            keepJob = true
            rec.outcome = .waitingForQuit
            progress(Progress(stage: .waiting, fraction: 1))
            return .waitingForQuit
        }
        progress(Progress(stage: .installing, fraction: 0.5))
        try finishReplace(app, staged: staged, rec: &rec)
        progress(Progress(stage: .installing, fraction: 1))
        return .installed(newVersion)
    }

    /// 快照数据 → 旧版移进备份 → 新版放进去，结果写进 rec。
    func finishReplace(_ app: InstalledApp, staged: URL, rec: inout Record) throws {
        let snap = snapshotData(app, id: rec.id)
        rec.dataSnapshotPath = snap.0?.path; rec.dataSnapshotBytes = snap.1
        let days = Installer.keepDays(from: app, to: rec.toVersion)
        if let p = rec.dataSnapshotPath { try? fm.setAttributes([.modificationDate: Installer.stamp(days)], ofItemAtPath: p) }
        let backup = try replace(old: app, with: staged, keep: days, with: rec.dataSnapshotPath)
        rec.backupPath = backup.path
        rec.keptUntil = Date().addingTimeInterval(days * 86400)
        rec.outcome = .installed
        rec.date = Date()
    }

    func brewUpgrade(_ app: InstalledApp, token: String, rec: inout Record, progress: @escaping @Sendable (Progress) -> Void) throws -> Outcome {
        guard let brew = Brew.path else { throw InstallError.brewFailed("not installed") }
        progress(Progress(stage: .installing, fraction: 0.3))
        let oldTeam = Installer.teamInfo(app.url)
        // brew 不留旧版：先克隆一份进备份，保证能还原
        let snap = snapshotData(app, id: rec.id)
        let backup = backupURL(for: app)
        _ = Shell.run("/bin/cp", ["-cR", app.path, backup.path], timeout: 300)
        let r = Shell.run(brew, ["upgrade", "--cask", "--greedy", token], timeout: 900,
                          env: ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ENV_HINTS": "1", "NONINTERACTIVE": "1"]
                            .merging(Settings.shared.proxy(for: app.bundleID)?.environment ?? [:]) { a, _ in a })
        guard r?.status == 0, let now = Inventory.read(app.url) else {
            try? fm.removeItem(at: backup)
            throw InstallError.brewFailed((r?.stderr ?? "").split(separator: "\n").last.map(String.init) ?? "")
        }
        let newTeam = Installer.teamInfo(app.url)
        rec.teamID = newTeam.id; rec.teamName = newTeam.name; rec.sameTeam = oldTeam.id == newTeam.id
        rec.notarized = newTeam.id == nil ? nil : (Shell.run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path], timeout: 120)?.status == 0)
        rec.packageCheck = L10n.t("Homebrew 校验", "Checked by Homebrew")
        rec.backupPath = backup.path; rec.dataSnapshotPath = snap.0?.path; rec.dataSnapshotBytes = snap.1
        let days = Installer.keepDays(from: app, to: now.version)
        rec.keptUntil = Date().addingTimeInterval(days * 86400)
        rec.toVersion = now.version; rec.outcome = .installed; rec.date = Date()
        for p in [backup.path, rec.dataSnapshotPath].compactMap({ $0 }) { try? fm.setAttributes([.modificationDate: Installer.stamp(days)], ofItemAtPath: p) }
        pruneBackups(sparing: [backup.path, rec.dataSnapshotPath].compactMap { $0 })
        return .brewUpgraded(now.version)
    }

    public enum QuitResult: Sendable, Equatable { case quit, forced, refused }

    /// 让正在运行的 App 退出（退出后自动换上备好的新版），可选在装好后重新打开。
    /// 12-04 作者「退出并更新没有生效」：Fantastical 这类只在菜单栏的 App 收到退出请求会答应、但不退。
    /// 所以先礼貌请它退出，8 秒后还在：没有普通窗口的（菜单栏 / 后台 App，没有要保存的文档）强制退出；
    /// 普通 App 可能有没保存的内容，不强退，返回 refused 让界面告诉用户。
    @MainActor
    public func quitAndUpdate(_ bundleID: String, relaunch: Bool = true) async -> QuitResult {
        if relaunch { relaunchAfter.insert(bundleID) }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        if apps.isEmpty { finishPending(bundleID: bundleID); return .quit }
        for r in apps { r.terminate() }
        func gone() -> Bool { apps.allSatisfy(\.isTerminated) }
        for _ in 0..<16 { if gone() { return .quit }; try? await Task.sleep(nanoseconds: 500_000_000) }
        if apps.allSatisfy({ $0.activationPolicy != .regular }) {
            for r in apps where !r.isTerminated { r.forceTerminate() }
            for _ in 0..<10 { if gone() { return .forced }; try? await Task.sleep(nanoseconds: 500_000_000) }
        }
        relaunchAfter.remove(bundleID)
        return .refused
    }

    // MARK: 等退出的新版落盘（12-04：只记在内存里，常新一重启就丢，新版本白下载）

    struct PendingEntry: Codable { let app: InstalledApp; let staged: String; let version: String; let record: UUID }
    var pendingFile: URL { backupDir.deletingLastPathComponent().appendingPathComponent("pending.json") }

    func savePending() {
        lock.lock()
        let list = pending.values.map { PendingEntry(app: $0.0, staged: $0.1.path, version: $0.2, record: $0.3) }
        lock.unlock()
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: pendingFile, options: .atomic) }
    }

    /// 启动时：读回等退出的新版；App 已经不在运行的当场换上；工作目录里没人认领的旧下载清掉
    /// 只在主窗口 App 里调（命令行 upk 短命，不接手别人的等退出任务，也不清工作目录）
    public func restorePending() {
        let list = (try? JSONDecoder().decode([PendingEntry].self, from: Data(contentsOf: pendingFile))) ?? []
        lock.lock()
        for e in list where fm.fileExists(atPath: e.staged) && fm.fileExists(atPath: e.app.path) {
            pending[e.app.bundleID] = (e.app, URL(fileURLWithPath: e.staged), e.version, e.record)
        }
        let keep = Set(pending.values.map { $0.1.deletingLastPathComponent().deletingLastPathComponent().path })
        let ids = Array(pending.keys)
        lock.unlock()
        savePending()
        // 没人认领的旧下载里常是解开的整个 App（几千个文件），删起来放后台，不压着启动
        DispatchQueue.global(qos: .utility).async { [self] in
            for d in (try? fm.contentsOfDirectory(at: workDir, includingPropertiesForKeys: nil)) ?? [] where !keep.contains(d.path) {
                // 一小时内的可能是别的进程（upk）正在下的，不动
                let m = (try? d.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                guard Date().timeIntervalSince(m) > 3600 else { continue }
                try? fm.removeItem(at: d)
            }
        }
        for id in ids where !Installer.isRunning(id) { finishPending(bundleID: id) }
    }
    private var relaunchAfter = Set<String>()

    func finishPending(bundleID: String) {
        lock.lock(); let p = pending.removeValue(forKey: bundleID); lock.unlock()
        guard let (app, staged, version, recID) = p else { return }
        savePending()
        // 等进程完全退干净
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { [self] in
            guard var rec = records.all().first(where: { $0.id == recID }) else { return }
            do {
                try finishReplace(app, staged: staged, rec: &rec)
                records.upsert(rec)
                Installer.reportAfterQuit(rec, .installed, .none)
                try? fm.removeItem(at: staged.deletingLastPathComponent().deletingLastPathComponent())
                onPendingFinished?(app, .success(version))
                DispatchQueue.main.async { [self] in
                    if relaunchAfter.remove(bundleID) != nil {
                        NSWorkspace.shared.openApplication(at: app.url, configuration: .init())
                    }
                }
            } catch {
                rec.outcome = .failed; rec.error = "\(error)"; records.upsert(rec)
                Installer.reportAfterQuit(rec, TelemetryEvent.result(error), TelemetryEvent.reason(error))
                onPendingFinished?(app, .failure(error))
            }
        }
    }

    /// 等退出的新版真正换上（或换失败）时也报一条 install_result，verdict 记 after_quit。
    /// 12-11 遥测：35 次 waiting 之后只看得到 1 次 installed，分不清是没换上还是换上了没报。
    static func reportAfterQuit(_ rec: Record, _ r: TelemetryEvent.InstallResult, _ reason: TelemetryEvent.Reason) {
        Telemetry.shared.track(.installResult(bundleID: rec.bundleID, toVersion: rec.toVersion, source: rec.source ?? "",
                                              initiator: TelemetryEvent.initiator(rec.initiator), verdict: "after_quit",
                                              result: r, reason: reason, seconds: Date().timeIntervalSince(rec.date)))
    }

    // MARK: 下载

    /// 一个包最多下几次（第一次 + 自动重试）
    public static let downloadAttempts = 3
    /// 同时下载的包最多 3 个：一次点了十几个更新时，慢网络上全挤在一起会互相拖到超时（12-07 一台 Mac 同一秒 6 个超时）
    static let downloadGate = AsyncGate(3)

    /// 网络抖动、超时、连接断了、服务器 5xx / 429：等一会儿接着下（有断点就从断点续），最多 downloadAttempts 次
    static func retriable(_ code: URLError.Code) -> Bool {
        [.timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet,
         .secureConnectionFailed, .resourceUnavailable, .cannotLoadFromNetwork, .internationalRoamingOff, .callIsActive,
         .dataNotAllowed, .backgroundSessionWasDisconnected].contains(code)
    }

    func download(_ url: URL, to dir: URL, progress: @escaping @Sendable (Progress) -> Void) async throws -> URL {
        progress(Progress(stage: .downloading, fraction: 0))
        await Installer.downloadGate.acquire()
        defer { Installer.downloadGate.release() }
        let delegate = DownloadDelegate { f in progress(Progress(stage: .downloading, fraction: f)) }
        var resume: Data? = nil
        var attempt = 0
        while true {
            attempt += 1
            do {
                let (tmp, resp): (URL, URLResponse)
                if let r = resume { (tmp, resp) = try await HTTP.downloadSession.download(resumeFrom: r, delegate: delegate) }
                else {
                    var req = URLRequest(url: url)
                    for (k, v) in DownloadHints.shared.headers(for: url) { req.setValue(v, forHTTPHeaderField: k) }
                    (tmp, resp) = try await HTTP.downloadSession.download(for: req, delegate: delegate)
                }
                if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                    if (h.statusCode >= 500 || h.statusCode == 429) && attempt < Installer.downloadAttempts {
                        resume = nil; try await Installer.backoff(attempt); continue
                    }
                    throw HTTP.StatusError(code: h.statusCode, url: url)
                }
                var name = resp.suggestedFilename ?? url.lastPathComponent
                if name.isEmpty { name = "download" }
                let dest = dir.appendingPathComponent(name)
                try? fm.removeItem(at: dest)
                try fm.moveItem(at: tmp, to: dest)
                // 更新源写了大小的，核对一下：断点续传或网络中途掉包会拿到一个短文件，之后只会报「校验和不符」
                if let want = DownloadHints.shared.length(for: url),
                   let got = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value, got != want {
                    try? fm.removeItem(at: dest)
                    if attempt < Installer.downloadAttempts { resume = nil; try await Installer.backoff(attempt); continue }
                    throw InstallError.download(L10n.t("文件不完整（\(got) / \(want) 字节）", "Incomplete file (\(got) of \(want) bytes)"))
                }
                progress(Progress(stage: .downloading, fraction: 1))
                return dest
            } catch let e as URLError where Installer.retriable(e.code) && attempt < Installer.downloadAttempts {
                resume = e.downloadTaskResumeData
                try await Installer.backoff(attempt)
            }
        }
    }

    /// 下载并核对；核对没过（校验和 / EdDSA 不符）时删掉整包从头再下一次（不续传）。
    /// 12-11 Air：DuckDuckGo、妙言源头的包和签名都对，Air 上却反复「校验和不符」，是那台机器上下坏了的包；
    /// 之前一次不符就放弃，用户每点一次都撞同一个坏结果。
    func downloadChecked(_ url: URL, to dir: URL, progress: @escaping @Sendable (Progress) -> Void,
                         check: (URL) throws -> Void) async throws -> URL {
        var tries = 0
        while true {
            tries += 1
            let f = try await download(url, to: dir, progress: progress)
            do { try check(f); return f }
            catch let e as InstallError {
                var bad = false
                if case .checksumMismatch = e { bad = true }
                if case .edSignatureInvalid = e { bad = true }
                guard bad, tries < 2 else { throw e }
                try? fm.removeItem(at: f)
            }
        }
    }

    /// 第 1 次失败等 3 秒，第 2 次等 10 秒
    static func backoff(_ attempt: Int) async throws {
        try await Task.sleep(nanoseconds: UInt64(attempt <= 1 ? 3 : 10) * 1_000_000_000)
    }

    final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let onProgress: (Double) -> Void
        init(_ f: @escaping (Double) -> Void) { onProgress = f }
        // 每收到一小块数据系统就回调一次，一个几百 MB 的包是几千次，原来次次都让整个窗口重画（12-11 卡顿）。
        // 只在涨了 1% 以上、或者离上次过了 0.2 秒时才往外报。
        private var lastFraction = -1.0
        private var lastTime = Date.distantPast
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            guard totalBytesExpectedToWrite > 0 else { return }
            let f = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            let now = Date()
            guard f >= 1 || f - lastFraction >= 0.01 || now.timeIntervalSince(lastTime) >= 0.2 else { return }
            lastFraction = f; lastTime = now
            onProgress(f)
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }

    // MARK: 解包

    public enum ArchiveKind { case zip, dmg, pkg, tar, unknown }

    public static func sniff(_ file: URL) -> ArchiveKind {
        let ext = file.pathExtension.lowercased()
        guard let h = try? FileHandle(forReadingFrom: file) else { return .unknown }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 8)) ?? Data()
        if head.starts(with: [0x50, 0x4B]) { return .zip }
        if head.starts(with: Array("xar!".utf8)) { return .pkg }
        // dmg 先认：尾部 512 字节以 koly 开头。压缩 dmg 的开头可能就是 xz / bzip2 / gzip 数据（元宝 2.95 是 xz），不能先按 tar 认
        if let size = try? h.seekToEnd(), size > 512 {
            try? h.seek(toOffset: size - 512)
            if let tail = try? h.read(upToCount: 4), tail == Data("koly".utf8) { return .dmg }
        }
        if ext == "dmg" { return .dmg }
        if head.starts(with: [0x1F, 0x8B]) || head.starts(with: [0x42, 0x5A, 0x68]) || head.starts(with: [0xFD, 0x37, 0x7A, 0x58]) { return .tar }
        switch ext { case "zip": return .zip; case "pkg", "mpkg": return .pkg; default: return .unknown }
    }

    func extractApp(_ file: URL, kind: ArchiveKind, bundleID: String, name: String = "", into job: URL) throws -> URL {
        let out = job.appendingPathComponent("extracted")
        try? fm.removeItem(at: out)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        switch kind {
        case .zip:
            guard Shell.run("/usr/bin/ditto", ["-x", "-k", file.path, out.path], timeout: 600)?.status == 0 else { throw InstallError.extractFailed("zip") }
            return try findApp(in: out, bundleID: bundleID, expectedName: name)
        case .tar:
            guard Shell.run("/usr/bin/tar", ["-xf", file.path, "-C", out.path], timeout: 600)?.status == 0 else { throw InstallError.extractFailed("tar") }
            return try findApp(in: out, bundleID: bundleID, expectedName: name)
        case .dmg:
            let mount = job.appendingPathComponent("mnt")
            try fm.createDirectory(at: mount, withIntermediateDirectories: true)
            // 带许可协议的 dmg：往 stdin 喂 Y。路径当参数传：文件名是网页给的，拼进命令里就能被当成命令执行
            let attach = Shell.run("/bin/sh", ["-c", "yes | /usr/bin/hdiutil attach -nobrowse -readonly -noautoopen -noverify -mountpoint \"$1\" \"$2\"", "sh", mount.path, file.path], timeout: 300)
            guard attach?.status == 0 else { throw InstallError.extractFailed("dmg：" + (attach?.stderr ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) }
            defer { Installer.detach(attach?.stdout ?? "", mount: mount.path) }
            let inDmg: URL
            do { inDmg = try findApp(in: mount, bundleID: bundleID, expectedName: name) }
            catch let e as InstallError {
                // 外面的 App 不是正主、但盘里有 pkg（可能藏成 .xxx.pkg）：真正的安装包是它。
                // 名字不同的也算：Google Earth Pro 的盘里另放了一个更新助手。pkg 是不是同一个开发者签的，交给安装器之前会核对
                guard let pkg = Installer.findPkg(in: mount) else { throw e }
                let dest = job.appendingPathComponent(pkg.lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
                guard Shell.run("/usr/bin/ditto", [pkg.path, dest.path], timeout: 600)?.status == 0 else { throw e }
                throw InstallError.pkgInside(dest)
            }
            let dest = out.appendingPathComponent(inDmg.lastPathComponent)
            guard Shell.run("/usr/bin/ditto", [inDmg.path, dest.path], timeout: 600)?.status == 0 else { throw InstallError.extractFailed(L10n.t("dmg 拷贝", "dmg copy")) }
            return dest
        case .pkg, .unknown:
            throw InstallError.unsupportedArchive
        }
    }

    /// 推出刚挂上的盘。机器忙的时候一次推不掉，而卷先卸下、盘还挂着时按挂载点就再也找不到它了，所以按盘号推，推到掉为止
    static func detach(_ attached: String, mount: String) {
        let dev = attached.split(separator: "\n").first { $0.hasPrefix("/dev/disk") }.flatMap { $0.split(whereSeparator: \.isWhitespace).first }.map(String.init)
        for n in 0..<5 {
            if Shell.run("/usr/bin/hdiutil", ["detach", "-force", dev ?? mount], timeout: 60)?.status == 0 { return }
            if let dev, !FileManager.default.fileExists(atPath: dev) { return }
            Thread.sleep(forTimeInterval: Double(n + 1))
        }
    }

    /// 盘里的 pkg，包括藏起来的（Synology 把真正的安装包叫 .synology-note-station-client.installer.pkg）
    static func findPkg(in dir: URL) -> URL? {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [])) ?? []
        return items.first { ["pkg", "mpkg"].contains($0.pathExtension.lowercased()) }
    }

    /// pkg 的签名开发者 Team ID（pkgutil 里「Developer ID Installer: 名字 (TEAMID)」）；没签名或校验不过返回 nil
    static func pkgTeam(_ pkg: URL) -> String? {
        guard let r = Shell.run("/usr/sbin/pkgutil", ["--check-signature", pkg.path], timeout: 120), r.status == 0 else { return nil }
        guard let line = r.stdout.split(separator: "\n").first(where: { $0.contains("Developer ID Installer:") }),
              let open = line.lastIndex(of: "("), let close = line.lastIndex(of: ")"), open < close else { return nil }
        return String(line[line.index(after: open)..<close])
    }

    func findApp(in dir: URL, bundleID: String, expectedName: String = "") throws -> URL {
        var candidates: [URL] = []
        func walk(_ d: URL, _ depth: Int) {
            guard depth >= 0, let items = try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil, options: []) else { return }
            for i in items {
                if i.lastPathComponent == "__MACOSX" { continue }
                if i.pathExtension == "app" { candidates.append(i) } else { walk(i, depth - 1) }
            }
        }
        walk(dir, 3)
        if let exact = candidates.first(where: { Inventory.read($0)?.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }) { return exact }
        // 只有一个 App 且名字相同：交给 verify 判断（开发者相同才允许 Bundle ID 变更）。
        // 名字不同的（Synology 的 dmg 里是一个安装助手）不当成新版本。
        // Automator 包出来的安装助手（Synology Note Station 的 dmg）名字和正主一样，但 Bundle ID 是 com.apple.automator.*：不是 App 本身。
        if candidates.count == 1, let n = Inventory.read(candidates[0]), n.name == expectedName,
           !n.bundleID.hasPrefix("com.apple.automator.") { return candidates[0] }
        if candidates.count == 1, let n = Inventory.read(candidates[0]), !expectedName.isEmpty, n.name != expectedName,
           !n.bundleID.hasPrefix("com.apple.automator.") { throw InstallError.renamed(name: n.name, id: n.bundleID) }
        if let other = candidates.first, let id = Inventory.read(other)?.bundleID { throw InstallError.bundleMismatch(id) }
        throw InstallError.appNotFoundInArchive
    }

    /// 开发者换过更新密钥（妙言 2.x → 4.x）：本机这份里的旧公钥验不过新包。照 Sparkle 自己的规则，更新密钥和 Apple 签名只换其中一个就认：
    /// 新包里带的公钥要能验过这个包，新旧两份又是同一个 Developer ID 签的（签名是否完好、公证，后面照常查）。
    func keyRotated(_ file: URL, data: Data, signature: String, old: InstalledApp, job: URL) -> Bool {
        guard let team = Installer.teamInfo(old.url).id else { return false }
        let dir = job.appendingPathComponent("key-\(UUID().uuidString.prefix(6))")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        guard let app = try? extractApp(file, kind: Installer.sniff(file), bundleID: old.bundleID, name: old.name, into: dir),
              let key = Inventory.read(app)?.hints.sparkleEDKey, key != old.hints.sparkleEDKey else { return false }
        return Installer.verifyEd25519(data: data, signatureB64: signature, publicKeyB64: key)
            && Installer.signedBy(team, app)
    }

    /// 签名完好，而且真是这个开发者签的（只看 TeamIdentifier 那一行，自己写一个也能冒充）
    static func signedBy(_ team: String, _ app: URL) -> Bool {
        Installer.stripDetritus(app)
        let need = "=anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        return Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R", need, app.path], timeout: 300)?.status == 0
    }

    // MARK: 三查

    /// 新包：签名有效、通过公证评估、Team ID 与旧版一致、版本确实更新。返回新版本号，校验结果写进 rec。
    func verify(new: URL, old: InstalledApp, rec: inout Record, allowTeamChange: Bool = false, allowUnnotarized: Bool = false,
                local: LocalPackage? = nil, info: UpdateInfo? = nil) async throws -> String {
        guard let n = Inventory.read(new) else { throw InstallError.appNotFoundInArchive }
        // 从 dmg / zip 拷出来的文件可能带 Finder 信息等扩展属性，严格验签会报 detritus（Edge、ProtonVPN、TG Pro）。
        // 扩展属性不在代码签名范围内，清掉再验。
        Installer.stripDetritus(new)
        let sig = Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path], timeout: 300)
        // 开发者根本没签名的（Sniffnet、PeaZip）：没有签名可验，文件已经和 GitHub 公布的 sha256 对上了（下载那一步），完整性有据。签了却对不上的照样不装
        let bare = Installer.neverSigned(sig?.stderr ?? "") && info?.trace != nil && info?.sha256 != nil && Installer.teamInfo(old.url).id == nil
        guard sig?.status == 0 || bare else { rec.note = Installer.codesignDetail(sig?.stderr ?? "", root: new); throw InstallError.signatureInvalid("") }
        let oldTeam = Installer.teamInfo(old.url), newTeam = Installer.teamInfo(new)
        rec.teamID = newTeam.id; rec.teamName = newTeam.name; rec.sameTeam = oldTeam.id == newTeam.id
        func who(_ t: (id: String?, name: String?)) -> String {
            guard let id = t.id else { return L10n.t("没有开发者签名", "unsigned") }
            return t.name.map { "\($0)（\(id)）" } ?? id
        }
        // 地址是从开放目录找来的：只认和本机这份同一个开发者签的，不给「仍然更新」的口子
        // 例外：本机这份就没有开发者签名，安装包取自 App 自己程序里写明的地方（trace），用户勾了才会走到这里。Bundle ID 必须一样（下面那条会查）
        if info?.source == .catalog, local == nil, oldTeam.id == nil, let from = info?.trace {
            rec.note = L10n.t("新旧两份都没有开发者签名，新版取自 \(from)", "Neither copy has a developer signature; the new one came from \(from)")
        } else if info?.source == .catalog, local == nil, oldTeam.id == nil || oldTeam.id != newTeam.id {
            throw InstallError.signatureInvalid(L10n.t("和你现在用的不是同一个开发者签的", "not signed by the same developer as your copy"))
        }
        // 本机这份没有开发者签名：没东西可比，网页给的是谁签的都要用户点头
        if let local, oldTeam.id == nil {
            guard local.allowUnsigned else { throw InstallError.unsigned(by: newTeam.id == nil ? nil : who(newTeam)) }
            if newTeam.id == nil { rec.note = L10n.t("新旧两份都没有开发者签名，用户已确认是从官网下的", "Neither copy has a developer signature; user confirmed it came from its site") }
        }
        if oldTeam.id != newTeam.id {
            if oldTeam.id == nil, newTeam.id != nil {
                // 旧版没签名、新版有签名并会经过公证检查：是变好了
                rec.note = L10n.t("旧版没有开发者签名，新版由 \(who(newTeam)) 签名", "Old version was unsigned; new one is signed by \(who(newTeam))")
            } else if allowTeamChange, newTeam.id != nil {
                rec.note = L10n.t("开发者签名变了：\(who(oldTeam)) → \(who(newTeam))，用户已确认", "Developer changed: \(who(oldTeam)) → \(who(newTeam)); user confirmed")
            } else {
                throw InstallError.teamMismatch(old: who(oldTeam), new: who(newTeam))
            }
        }
        // Bundle ID 换了：只有同一个开发者签的才接受（Baron 1.0.5 从 com.baron.ai 改成 com.baronz.ai）
        // 只差大小写的是同一个（妙言 com.tw93.MiaoYan → com.tw93.miaoyan）
        if n.bundleID.caseInsensitiveCompare(old.bundleID) != .orderedSame {
            // 没签名的开源 App 换标识（PeaZip 11、Hiddify 5）：地址是它自己写的、sha256 对上、App 同名，和用户自己拖进去覆盖是一回事
            let traced = oldTeam.id == nil && info?.trace != nil && info?.sha256 != nil && n.name == old.name
            guard newTeam.id != nil && oldTeam.id == newTeam.id || traced else { throw InstallError.bundleMismatch(n.bundleID) }
            rec.note = traced ? L10n.t("开发者把 App 标识从 \(old.bundleID) 改成了 \(n.bundleID)，新版取自 \(info?.trace ?? "")", "The developer changed the app’s ID from \(old.bundleID) to \(n.bundleID); the new version came from \(info?.trace ?? "")") : L10n.t("Bundle ID 从 \(old.bundleID) 改为 \(n.bundleID)，开发者签名相同", "Bundle ID changed from \(old.bundleID) to \(n.bundleID), same developer")
        }
        if newTeam.id != nil {
            switch await Installer.notarization(new) {
            case .passed: rec.notarized = true
            case .passedViaApple:
                rec.notarized = true
                rec.note = L10n.t("这台 Mac 没能在线核对公证，常新向 Apple 查到了这一版的公证记录", "This Mac couldn’t check notarization online; Freshen found the record at Apple")
            case .revoked(let d):
                rec.notarized = false; rec.note = d
                throw InstallError.signatureInvalid(L10n.t("开发者证书已被 Apple 吊销", "The developer certificate was revoked by Apple"))
            case .notNotarized(let d):
                rec.notarized = false
                guard allowUnnotarized else { rec.note = d; throw InstallError.notNotarized }
                rec.note = L10n.t("Apple 查不到这一版的公证记录，用户已确认照样装", "No notarization record at Apple; user chose to install anyway")
            case .unchecked(let d):
                guard allowUnnotarized else { rec.note = d; throw InstallError.notarizationUnchecked }
                rec.note = L10n.t("没能连上 Apple 核对公证，用户已确认照样装", "Couldn’t check notarization with Apple; user chose to install anyway")
            }
        }
        let newer = Version.isOutdated(installedVersion: old.version, installedBuild: old.build, remoteVersion: n.version, remoteBuild: n.build)
        if !newer {
            // 下载到的就是本机这一版：来源的版本号写法不同（iStat Menus 7.50.3 / 7.50），记下来以后不再列
            if Version.compare(old.version, n.version) == .orderedSame && old.build == n.build {
                if let i = info { KnownSame.add(old, i.version) }
                throw InstallError.alreadyCurrent
            }
            throw InstallError.notNewer(n.version)
        }
        return n.version
    }

    /// codesign 说的是「从来没签过」，不是「签了但对不上」
    static func neverSigned(_ stderr: String) -> Bool {
        stderr.contains("code object is not signed at all") && !stderr.contains("In subcomponent") || stderr.contains("code has no resources but signature indicates they must be present")
    }

    public enum NotarizationResult: Equatable { case passed, passedViaApple, revoked(String), notNotarized(String), unchecked(String) }

    /// 公证检查：先问本机 Gatekeeper；它没放行、又不是证书被吊销，再直接向 Apple 查票据。
    /// 公证了但没贴票据的 App（RustDesk、muCommander），spctl 要联网查，连不上 Apple 就当成没公证（12-08 作者 另一台 Mac）。
    public static func notarization(_ app: URL) async -> NotarizationResult {
        let gate = Shell.run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path], timeout: 120)
        if gate?.status == 0 { return .passed }
        let detail = codesignDetail(gate?.stderr ?? "", root: app)
        if detail.lowercased().contains("revoked") { return .revoked(detail) }
        switch await Notary.lookup(app) {
        case .notarized: return .passedViaApple
        case .notFound: return .notNotarized(detail)
        case .unknown(let why): return .unchecked([detail, why].filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }

    /// 清掉拷贝带来的 Finder 信息、隔离标记等扩展属性（严格验签会报 detritus：Edge、ProtonVPN、TG Pro），
    /// 但保留 com.apple.cs.*：非 Mach-O 文件放在 MacOS/、Frameworks/ 里时，签名就存在这几个扩展属性里
    /// （VLC 的 plugins/*.jar、腾讯柠檬的 Frameworks/*.plist）。以前 `xattr -cr` 全清，把签名一起清掉，
    /// 验签报「code object is not signed at all」，这是 0.8.5 及以前「签名校验没过」的主要来源。
    public static func stripDetritus(_ root: URL) {
        func strip(_ path: String) {
            let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
            guard size > 0 else { return }
            var buf = [CChar](repeating: 0, count: size)
            guard listxattr(path, &buf, size, XATTR_NOFOLLOW) == size else { return }
            let names = buf.split(separator: 0).compactMap { String(validatingCString: Array($0) + [0]) }
            for n in names where !n.hasPrefix("com.apple.cs.") { removexattr(path, n, XATTR_NOFOLLOW) }
        }
        strip(root.path)
        guard let e = FileManager.default.enumerator(atPath: root.path) else { return }
        while let rel = e.nextObject() as? String { strip(root.appendingPathComponent(rel).path) }
    }

    /// codesign / spctl 的输出只留第一条原因和 App 内的相对路径，写进记录方便排查
    static func codesignDetail(_ stderr: String, root: URL) -> String {
        let base = root.deletingLastPathComponent().path + "/"
        let lines = stderr.split(separator: "\n").map { $0.replacingOccurrences(of: base, with: "") }
        return lines.prefix(2).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// 开发者签名：Team ID 与「Developer ID Application: 名字 (ID)」里的名字。
    public static func teamInfo(_ app: URL) -> (id: String?, name: String?) {
        guard let r = Shell.run("/usr/bin/codesign", ["-dv", "--verbose=2", app.path], timeout: 60) else { return (nil, nil) }
        var id: String?, name: String?
        for line in (r.stderr + r.stdout).split(separator: "\n") {
            if line.hasPrefix("TeamIdentifier=") {
                let v = String(line.dropFirst("TeamIdentifier=".count)); id = v == "not set" ? nil : v
            } else if name == nil, line.hasPrefix("Authority=") {
                var v = String(line.dropFirst("Authority=".count))
                for p in ["Developer ID Application: ", "Apple Mac OS Application Signing", "Apple Development: "] where v.hasPrefix(p) { v = String(v.dropFirst(p.count)) }
                if let i = v.range(of: " (", options: .backwards) { v = String(v[..<i.lowerBound]) }
                name = v.isEmpty ? nil : v
            }
        }
        return (id, name)
    }

    public static func teamID(_ app: URL) -> String? {
        guard let r = Shell.run("/usr/bin/codesign", ["-dv", app.path], timeout: 60) else { return nil }
        for line in (r.stderr + r.stdout).split(separator: "\n") where line.hasPrefix("TeamIdentifier=") {
            let v = String(line.dropFirst("TeamIdentifier=".count))
            return v == "not set" ? nil : v
        }
        return nil
    }

    public static func verifyEd25519(data: Data, signatureB64: String, publicKeyB64: String) -> Bool {
        guard let sig = Data(base64Encoded: signatureB64), let keyData = Data(base64Encoded: publicKeyB64),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else { return false }
        return key.isValidSignature(sig, for: data)
    }

    // MARK: 替换

    func backupURL(for app: InstalledApp, note: String = "") -> URL {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        return backupDir.appendingPathComponent("\(app.name) \(app.version)\(note) \(stamp).app")
    }

    @discardableResult
    func replace(old: InstalledApp, with staged: URL, keep: Double = Installer.keepDays, with snapshot: String? = nil) throws -> URL {
        let backup = backupURL(for: old)
        try move(old.url, to: backup, thenPut: staged, at: old.url)
        // 备份按「挪进来的时间」计保留期
        try? fm.setAttributes([.modificationDate: Installer.stamp(keep)], ofItemAtPath: backup.path)
        // 让 Launch Services 认新版
        Shell.run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-f", old.path], timeout: 30)
        pruneBackups(sparing: [backup.path, snapshot].compactMap { $0 })
        return backup
    }

    // MARK: 换 App 的那一小段不能被打断
    // 0.8.18：退出常新不再弹确认框（12-22 作者 截图：常新只在菜单栏时那个框藏在别的窗口后面，菜单全灰，退不掉）。
    // 下载、校验随时可以丢；只有「旧版挪走、新版放上」这两步之间被打断会让那个 App 缺一半，退出时等它做完。

    private let swapCond = NSCondition()
    private var swapCount = 0

    /// 有没有哪个 App 正在被换成新版
    public var isSwapping: Bool { swapCond.lock(); defer { swapCond.unlock() }; return swapCount > 0 }

    func swapping<T>(_ body: () throws -> T) rethrows -> T {
        swapCond.lock(); swapCount += 1; swapCond.unlock()
        defer { swapCond.lock(); swapCount -= 1; swapCond.broadcast(); swapCond.unlock() }
        return try body()
    }

    /// 等正在换的做完，最多等 timeout 秒；返回 true 表示已经没有在换的。
    @discardableResult
    public func waitForSwaps(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        swapCond.lock(); defer { swapCond.unlock() }
        while swapCount > 0 { if !swapCond.wait(until: deadline) { return swapCount == 0 } }
        return true
    }

    /// 把 a 挪到 aDest，再把 b 放到 bDest；没权限时请管理员授权一次做完。
    func move(_ a: URL, to aDest: URL, thenPut b: URL, at bDest: URL) throws {
        try swapping { try moveUnguarded(a, to: aDest, thenPut: b, at: bDest) }
    }

    private func moveUnguarded(_ a: URL, to aDest: URL, thenPut b: URL, at bDest: URL) throws {
        do {
            try fm.moveItem(at: a, to: aDest)
            do { try fm.moveItem(at: b, to: bDest) }
            catch { try? fm.moveItem(at: aDest, to: a); throw error }
        } catch {
            guard let runner = privilegedRunner else { throw InstallError.permissionDenied(a.path) }
            guard runner([.move(a.path, aDest.path), .move(b.path, bDest.path), .chown(aDest.path), .touch(aDest.path)]) else { throw InstallError.permissionDenied(a.path) }
        }
    }

    func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    // MARK: 数据快照（APFS 克隆，几乎不占空间）

    /// 偏好设置 plist 与 Application Support 下以 Bundle ID 或 App 名命名的目录。不碰 Containers（会触发访问其他 App 数据的授权）。
    func dataLocations(_ app: InstalledApp) -> [URL] {
        let lib = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        var c = [lib.appendingPathComponent("Preferences/\(app.bundleID).plist"),
                 lib.appendingPathComponent("Application Support/\(app.bundleID)")]
        if app.name != app.bundleID { c.append(lib.appendingPathComponent("Application Support/\(app.name)")) }
        return c.filter { fm.fileExists(atPath: $0.path) }
    }

    func snapshotData(_ app: InstalledApp, id: UUID) -> (URL?, Int64?) {
        let src = dataLocations(app)
        guard !src.isEmpty else { return (nil, nil) }
        let dest = dataDir.appendingPathComponent(id.uuidString)
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        var total: Int64 = 0
        var manifest: [String: String] = [:]
        for (i, s) in src.enumerated() {
            let size = Installer.size(of: s)
            if size > 2 * 1024 * 1024 * 1024 { continue }      // 单个超过 2 GB 的不快照
            let d = dest.appendingPathComponent("\(i)-\(s.lastPathComponent)")
            if Shell.run("/bin/cp", ["-cR", s.path, d.path], timeout: 120)?.status == 0 {
                manifest[d.lastPathComponent] = s.path
                total += size
            }
        }
        guard !manifest.isEmpty else { try? fm.removeItem(at: dest); return (nil, nil) }
        try? JSONSerialization.data(withJSONObject: manifest).write(to: dest.appendingPathComponent("manifest.json"))
        return (dest, total)
    }

    public static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0 }
        var total: Int64 = 0
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey], options: []) {
            for case let f as URL in e { total += Int64((try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0) }
        }
        return total
    }

    // MARK: 还原

    /// 把一次更新还原：新版移进备份，旧版放回原处；有数据快照的连数据一起还原；这个版本记为跳过。
    public func rollback(_ recordID: UUID, initiator: Initiator = .manual) throws -> Record {
        guard var orig = records.all().first(where: { $0.id == recordID }) else { throw InstallError.shell(L10n.t("找不到这条记录", "Record not found")) }
        guard orig.canRollBack, let backupPath = orig.backupPath else { throw InstallError.shell(L10n.t("旧版本已不在备份里，无法还原", "The old version is no longer in backups")) }
        if Installer.isRunning(orig.bundleID) { throw InstallError.appRunning }
        let current = URL(fileURLWithPath: orig.path)
        guard let now = Inventory.read(current) else { throw InstallError.appNotFoundInArchive }
        var rec = Record(app: now, to: orig.fromVersion, initiator: initiator, source: nil)
        rec.kind = .rollback; rec.rollbackOf = orig.id
        let parked = backupURL(for: now, note: L10n.t(" 还原前", " before rollback"))
        try move(current, to: parked, thenPut: URL(fileURLWithPath: backupPath), at: current)
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: parked.path)
        Shell.run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-f", current.path], timeout: 30)
        rec.backupPath = parked.path
        rec.keptUntil = Date().addingTimeInterval(Installer.keepDays * 86400)
        // 数据：先给现状拍一份，再放回更新前的
        if let snap = orig.dataSnapshotPath {
            let before = snapshotData(now, id: rec.id)
            rec.dataSnapshotPath = before.0?.path; rec.dataSnapshotBytes = before.1
            restoreData(from: URL(fileURLWithPath: snap), bundleID: orig.bundleID)
        }
        let team = Installer.teamInfo(current)
        rec.teamID = team.id; rec.teamName = team.name
        rec.outcome = .installed
        records.upsert(rec)
        orig.rolledBackAt = Date()
        records.upsert(orig)
        IgnoreStore.shared.ignoreVersion(orig.bundleID, orig.toVersion, name: orig.appName, by: initiator.name)
        Telemetry.shared.track(.rollback(bundleID: orig.bundleID, badVersion: orig.toVersion, initiator: TelemetryEvent.initiator(initiator),
                                         ok: true, hoursSinceInstall: Date().timeIntervalSince(orig.date) / 3600))
        return rec
    }

    func restoreData(from snap: URL, bundleID: String) {
        guard let d = try? Data(contentsOf: snap.appendingPathComponent("manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: d) as? [String: String] else { return }
        for (name, original) in manifest {
            let src = snap.appendingPathComponent(name), dst = URL(fileURLWithPath: original)
            if dst.pathExtension == "plist" && dst.path.contains("/Preferences/") {
                // 走 cfprefsd，避免缓存把旧值写回去
                Shell.run("/usr/bin/defaults", ["import", bundleID, src.path], timeout: 30)
            } else {
                try? fm.removeItem(at: dst)
                Shell.run("/bin/cp", ["-cR", src.path, dst.path], timeout: 120)
            }
        }
    }

    // MARK: 清理

    /// 旧版本与数据快照保留 3 天（大版本 14 天）；总量超过 5 GB 时从最老的删起。
    /// 修改时间管到期（大版本的往后写了 11 天），挪进来的先后看 attributeModificationDate：按到期日排，刚做的小版本备份会排在大版本前面先被删。
    /// sparing：这一次刚做的，总量超了也不动，记录里才说过留着能还原
    static let keepMark = "keep-until-expired"
    public func pruneBackups(sparing: [String] = []) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .attributeModificationDateKey]
        var items = ((try? fm.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: keys)) ?? []).filter { $0.lastPathComponent != "Data" }
        items += (try? fm.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: keys)) ?? []
        let cutoff = Date().addingTimeInterval(-Installer.keepDays * 86400)
        var alive: [(URL, Date, Int64)] = []
        for i in items {
            let v = try? i.resourceValues(forKeys: Set(keys))
            let d = v?.contentModificationDate ?? .distantPast
            if d < cutoff { try? fm.removeItem(at: i) }
            // 清残留时答应留满 3 天：不参与总量淘汰，也不挤掉别的 App 的旧版本
            else if fm.fileExists(atPath: i.appendingPathComponent(Installer.keepMark).path) { continue }
            else { alive.append((i, v?.attributeModificationDate ?? d, Installer.size(of: i))) }
        }
        let names = Set(sparing.map { ($0 as NSString).lastPathComponent })
        for u in Installer.overflow(alive, limit: Installer.backupLimit(free: Installer.freeBytes(at: backupDir)), sparing: names) { try? fm.removeItem(at: u) }
    }

    /// 总量超了删哪些：先进来的先删，这一次刚做的不删
    static func overflow(_ items: [(URL, Date, Int64)], limit: Int64, sparing: Set<String>) -> [URL] {
        var total = items.reduce(0) { $0 + $1.2 }, out: [URL] = []
        for (u, _, s) in items.sorted(by: { $0.1 < $1.1 }) where total > limit && !sparing.contains(u.lastPathComponent) { out.append(u); total -= s }
        return out
    }

    public func backupBytes() -> Int64 { Installer.size(of: backupDir) }

    /// 备份总量上限：平时 5 GB；磁盘快满时收到可用空间的四分之一，最少留 1 GB（够放最近一两个 App 的旧版本）。
    /// 12-24 作者 本机只剩 12 GB，早上更新 18 个 App 的旧版本占了 4 GB。
    public static func backupLimit(free: Int64?) -> Int64 {
        guard let f = free else { return maxBackupBytes }
        return min(maxBackupBytes, max(1_000_000_000, f / 4))
    }
    static func freeBytes(at url: URL) -> Int64? {
        let dir = FileManager.default.fileExists(atPath: url.path) ? url : url.deletingLastPathComponent()
        return (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }
    /// 用户在设置里点「现在清掉」：旧版本和数据快照全删，之后这些更新不能再还原。返回没删掉的个数（系统保护着的）
    @discardableResult
    public func clearBackups() -> Int {
        var items = ((try? fm.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent != "Data" }
        items += (try? fm.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: nil)) ?? []
        var left = 0
        for i in items { do { try fm.removeItem(at: i) } catch { left += 1 } }
        return left
    }
}

/// 下载时网络出的是哪种问题（给用户看的一句话；遥测按超时 / 其他分）
public enum NetworkWhy: String, Sendable {
    case timedOut, unreachable, dropped, offline, tls, other
    public init(_ e: URLError) {
        switch e.code {
        case .timedOut: self = .timedOut
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed: self = .unreachable
        case .networkConnectionLost: self = .dropped
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: self = .offline
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .clientCertificateRejected: self = .tls
        default: self = .other
        }
    }
    /// 给用户看的一句：发生了什么 + 一步可做的出路（「⋯」里有「设代理」「到开发者网站下载」）
    func sentence(host h: String) -> String {
        switch self {
        case .timedOut: return L10n.t("从 \(h) 下载太慢、超时了，自动重试过也没成。多半是网络问题：稍后再试，或在「⋯」里设代理、到开发者网站下载。",
                                      "Downloading from \(h) timed out, even after retrying. Usually a network problem: try again later, or use “⋯” to set a proxy or get it from the developer’s site.")
        case .unreachable, .tls: return L10n.t("连不上 \(h)（开发者的下载服务器），自动重试过也没成。多半是网络问题：稍后再试，或在「⋯」里设代理、到开发者网站下载。",
                                               "Couldn’t connect to \(h), the developer’s download server, even after retrying. Usually a network problem: try again later, or use “⋯” to set a proxy or get it from the developer’s site.")
        case .dropped: return L10n.t("从 \(h) 下载到一半断了，自动续传过也没成。多半是网络问题：稍后再试，或在「⋯」里设代理、到开发者网站下载。",
                                     "The download from \(h) kept dropping, even after resuming. Usually a network problem: try again later, or use “⋯” to set a proxy or get it from the developer’s site.")
        case .offline: return L10n.t("这台 Mac 好像没联网，联网后点「再试一次」。", "This Mac seems to be offline. Click Try Again once you’re connected.")
        case .other: return L10n.t("从 \(h) 下载没成功，自动重试过也没成。稍后再试，或在「⋯」里设代理、到开发者网站下载。",
                                   "Downloading from \(h) failed, even after retrying. Try again later, or use “⋯” to set a proxy or get it from the developer’s site.")
        }
    }
}

/// 有上限的异步闸门：同时最多 n 个进去，其余排队
final class AsyncGate: @unchecked Sendable {
    private var free: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let lock = NSLock()
    init(_ n: Int) { free = n }
    func acquire() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if free > 0 { free -= 1; lock.unlock(); c.resume() }
            else { waiters.append(c); lock.unlock() }
        }
    }
    func release() {
        lock.lock()
        if waiters.isEmpty { free += 1; lock.unlock() }
        else { let c = waiters.removeFirst(); lock.unlock(); c.resume() }
    }
}
