import Foundation
import AppKit

/// 本机还没有的 App：从开发者的 appcast 下载、核签名、装进「应用程序」（「发现」页的「获取」用，2026-12-04 作者「发现页的获取直接在常新里装」）。
/// 和更新走同一套检查：EdDSA（给了公钥就必须对上）、代码签名、Team ID 必须是登记的那一个、Apple 公证。
public struct NewAppSource: Sendable {
    public let name: String
    public let bundleIDs: [String]
    /// appcast：从开发者的更新源取最新版（我们自己的 App）；direct：开发者官方下载地址（严选，地址取自 Homebrew 条目）
    public enum Origin: Sendable { case appcast(URL, edKey: String?), direct(URL) }
    public let origin: Origin
    /// 认定的开发者；软件库的 App 为空：不认定开发者，只要求有开发者签名、过公证、文件校验值对得上
    public let teamID: String?
    public var note = L10n.t("从「严选」安装", "Installed from Picks")
    /// Homebrew 记录的下载文件 sha256（软件库用）
    public var sha256: String? = nil
    /// 装进「应用程序」后的文件名（Homebrew 记录的），下载前先看本机有没有
    public var appFile: String? = nil
    public init(name: String, bundleIDs: [String], feed: URL, teamID: String, edKey: String?) {
        self.name = name; self.bundleIDs = bundleIDs; self.origin = .appcast(feed, edKey: edKey); self.teamID = teamID
    }
    public init(name: String, bundleIDs: [String], url: URL, teamID: String?, note: String) {
        self.name = name; self.bundleIDs = bundleIDs; self.origin = .direct(url); self.teamID = teamID; self.note = note
    }
}

extension Installer {
    /// 装好后返回 App 的位置。destDir 默认「应用程序」，测试时换成临时目录。
    @discardableResult
    public func installNew(_ s: NewAppSource, destDir: URL = URL(fileURLWithPath: "/Applications"), initiator: Initiator = .manual, record: Bool = true,
                           progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> URL {
        progress(Progress(stage: .downloading, fraction: 0))
        // 本机已经有这个 App（任何位置）就不装，绝不覆盖用户现有的版本（12-04 作者「不要装微信，会覆盖我电脑上的版本」）
        for id in s.bundleIDs where destDir.path == "/Applications" && NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil {
            throw InstallError.shell(L10n.t("本机已经装了 \(s.name)，不会覆盖", "\(s.name) is already on this Mac"))
        }
        if let f = s.appFile, fm.fileExists(atPath: destDir.appendingPathComponent(f).path) {
            throw InstallError.shell(L10n.t("「应用程序」里已经有 \(f)，不会覆盖", "\(f) is already in Applications"))
        }
        let url: URL
        var edSignature: String? = nil, edKey: String? = nil
        switch s.origin {
        case .direct(let u): url = u
        case .appcast(let feed, let key):
            let feedData: Data
            do { feedData = try await HTTP.get(feed) }
            catch { throw InstallError.download(L10n.t("读不到更新源", "Could not read the update feed")) }
            guard let item = SparkleSource.best(SparkleSource.parse(feedData)), let u = item.url else { throw InstallError.noDownload }
            url = u; edSignature = item.edSignature; edKey = key
        }

        let job = workDir.appendingPathComponent("new-\(s.bundleIDs.first ?? "app")-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: job, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: job) }
        let file: URL
        var packageCheck = L10n.t("来源未提供，只核对代码签名", "None provided; code signature checked")
        do {
            file = try await downloadChecked(url, to: job, progress: progress) { f in
                progress(Progress(stage: .verifying, fraction: 0))
                if let want = s.sha256 {
                    guard Installer.sha256(of: f) == want else { throw InstallError.checksumMismatch }
                    packageCheck = L10n.t("和 Homebrew 记录的 SHA-256 一致", "SHA-256 matches Homebrew")
                }
                if let key = edKey {
                    let data = try Data(contentsOf: f, options: .mappedIfSafe)
                    guard let sig = edSignature, Installer.verifyEd25519(data: data, signatureB64: sig, publicKeyB64: key) else { throw InstallError.edSignatureInvalid }
                    packageCheck = L10n.t("EdDSA 一致", "EdDSA matches")
                }
            }
        }
        catch let e as HTTP.StatusError { throw InstallError.download("HTTP \(e.code)") }
        catch let e as URLError { throw InstallError.network(host: url.host ?? url.absoluteString, why: NetworkWhy(e)) }
        let kind = Installer.sniff(file)
        // 系统安装器装的：安装包的开发者必须是登记的那一个，再交给安装器（用户自己点继续）
        func handToInstaller(_ pkg: URL) throws -> Never {
            let t = Installer.pkgTeam(pkg)
            if let want = s.teamID {
                guard t == want else { throw InstallError.teamMismatch(old: want, new: t ?? L10n.t("没有开发者签名", "unsigned")) }
            } else if t == nil {
                throw InstallError.signatureInvalid(L10n.t("安装包没有开发者签名", "The installer package has no developer signature"))
            }
            let keep = workDir.appendingPathComponent("\(s.name).pkg")
            try? fm.removeItem(at: keep); try fm.copyItem(at: pkg, to: keep)
            NSWorkspace.shared.open(keep)
            throw InstallError.handedToInstaller
        }
        if kind == .pkg { try handToInstaller(file) }

        var staged: URL?
        var lastError: Error = InstallError.appNotFoundInArchive
        // 软件库里有的条目不知道 Bundle ID：按 Homebrew 记录的 App 名找
        for id in s.bundleIDs.isEmpty ? [""] : s.bundleIDs {
            do { staged = try extractApp(file, kind: kind, bundleID: id, name: s.name, into: job); break }
            catch let e as InstallError {
                lastError = e
                if case .extractFailed = e { throw e }
                if case .pkgInside(let pkg) = e { try handToInstaller(pkg) }
            }
        }
        guard let app = staged, let info = Inventory.read(app), s.bundleIDs.isEmpty || s.bundleIDs.contains(info.bundleID) else { throw lastError }
        if s.bundleIDs.isEmpty, destDir.path == "/Applications", NSWorkspace.shared.urlForApplication(withBundleIdentifier: info.bundleID) != nil {
            throw InstallError.shell(L10n.t("本机已经装了 \(info.name)，不会覆盖", "\(info.name) is already on this Mac"))
        }

        Installer.stripDetritus(app)
        let sig = Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path], timeout: 300)
        guard sig?.status == 0 else { throw InstallError.signatureInvalid("") }
        let team = Installer.teamInfo(app)
        if let want = s.teamID {
            guard team.id == want else { throw InstallError.teamMismatch(old: want, new: team.id ?? L10n.t("没有开发者签名", "unsigned")) }
        } else if team.id == nil {
            throw InstallError.signatureInvalid(L10n.t("没有开发者签名", "No developer signature"))
        }
        switch await Installer.notarization(app) {
        case .passed, .passedViaApple: break
        case .revoked: throw InstallError.signatureInvalid(L10n.t("开发者证书已被 Apple 吊销", "The developer certificate was revoked by Apple"))
        case .notNotarized: throw InstallError.notNotarized
        case .unchecked: throw InstallError.notarizationUnchecked
        }

        progress(Progress(stage: .installing, fraction: 0.5))
        let dest = destDir.appendingPathComponent(app.lastPathComponent)
        guard !fm.fileExists(atPath: dest.path) else { throw InstallError.shell(L10n.t("「应用程序」里已经有 \(app.lastPathComponent)", "\(app.lastPathComponent) is already in Applications")) }
        do { try fm.moveItem(at: app, to: dest) }
        catch {
            guard let runner = privilegedRunner,
                  runner([.move(app.path, dest.path), .chown(dest.path)]) else { throw InstallError.permissionDenied(dest.path) }
        }
        Shell.run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-f", dest.path], timeout: 30)

        if record, let installed = Inventory.read(dest) {
            var rec = Record(app: installed, to: installed.version, initiator: initiator, source: .sparkle)
            rec.kind = .install
            rec.fromVersion = "—"
            rec.downloadURL = url.absoluteString
            rec.packageCheck = packageCheck
            rec.teamID = team.id; rec.teamName = team.name; rec.sameTeam = s.teamID == nil ? nil : true; rec.notarized = true
            rec.note = s.note
            records.upsert(rec)
        }
        progress(Progress(stage: .installing, fraction: 1))
        return dest
    }
}
