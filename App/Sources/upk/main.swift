import Foundation
import UpkeepCore

// upk：Upkeep 的命令行与 MCP 入口。人用和 AI 用走同一套安装器与记录。
//   upk status [--json]                      有更新的 App 及结论（可直接装 / 大版本 / 新发布）
//   upk update --safe | <App>… [--confirmed] 安装；--safe 只装修复版和小版本
//   upk rollback <App|记录 id>               还原到上一版本
//   upk log [--json] [--limit N]             记录
//   upk mcp                                  以 MCP（stdio）方式给 AI 用
//   upk guide                                给 AI 读的说明
//   upk ignore <App> [--version|--major|--app] 忽略：跳过这个版本 / 停在当前大版本 / 不更新
//   upk unignore <App>                       取消忽略
//   upk ignored [--json]                     忽略列表
//   upk probe [<App>…] [--json]              试装（下载、核对、解包、验签，不替换），查出会卡在哪一步

let argv = Array(CommandLine.arguments.dropFirst())
var dirs: [URL] = []
var json = false, safeOnly = false, confirmed = false
var ignoreKind: IgnoreRule.Kind = .version
var limit = 30
var positional: [String] = []
var it = argv.makeIterator()
while let a = it.next() {
    switch a {
    case "--dir": if let d = it.next() { dirs.append(URL(fileURLWithPath: d)) }
    case "--json": json = true
    case "--safe": safeOnly = true
    case "--confirmed": confirmed = true
    case "--limit": limit = Int(it.next() ?? "") ?? limit
    case "--wait": break
    case "--version": ignoreKind = .version
    case "--major": ignoreKind = .majorHold
    case "--app": ignoreKind = .app
    default: positional.append(a)
    }
}
let cmd = positional.first ?? "status"
let targets = Array(positional.dropFirst())
let core = Core(roots: dirs.isEmpty ? Inventory.defaultRoots : dirs)

func out(_ obj: Any) {
    let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    print(String(decoding: data, as: UTF8.self))
}

nonisolated(unsafe) var finished = false
nonisolated(unsafe) var exitCode: Int32 = 0

Telemetry.installReleaseSink(lib: "upkeep-cli")

Task {
    switch cmd {
    case "status", "check":
        let s = await core.status()
        if json { out(s) } else {
            let ups = s["updates"] as? [[String: Any]] ?? []
            for u in ups {
                let label = (u["label"] as? String).flatMap { $0.isEmpty ? nil : "［\($0)］" } ?? ""
                print("↑ \(u["name"] ?? "")  \(u["versions"] ?? "")  \(label)\(u["reason"] as? String ?? "")")
            }
            print("—— \(s["summary"] ?? "")")
        }
    case "update", "upgrade":
        if !safeOnly && targets.isEmpty { print("用法：upk update --safe | upk update <App>… [--confirmed]"); exitCode = 2; break }
        let r = await core.update(names: targets, safeOnly: safeOnly, confirmed: confirmed, initiator: .cli)
        if json { out(r) } else {
            for x in r["results"] as? [[String: Any]] ?? [] { print("\(x["name"] ?? ""): \(x["result"] ?? "")") }
        }
    case "rollback":
        guard let t = targets.first else { print("用法：upk rollback <App|记录 id>"); exitCode = 2; break }
        let r = core.rollback(target: t, initiator: .cli)
        if json { out(r) } else { print(r["result"] ?? r["error"] ?? "") }
    case "log":
        let r = core.log(limit: limit)
        if json { out(r) } else {
            for x in r {
                print("\(x["time"] ?? "")  \(x["name"] ?? "")  \(x["versions"] ?? "")  \(x["initiator"] ?? "")  \(x["outcome"] ?? "")")
            }
        }
    case "mcp":
        MCPServer(core: core).run()
        return
    case "guide":
        print(Core.guide)
    case "ignore":
        guard let t = targets.first else { print("用法：upk ignore <App> [--version|--major|--app]"); exitCode = 2; break }
        let r = await core.ignore(name: t, kind: ignoreKind, initiator: .cli)
        if json { out(r) } else { print(r["result"] ?? r["error"] ?? "") }
    case "unignore":
        guard let t = targets.first else { print("用法：upk unignore <App>"); exitCode = 2; break }
        let r = core.unignore(name: t)
        if json { out(r) } else { print(r["result"] ?? r["error"] ?? "") }
    case "ignored":
        let r = await core.ignoredList()
        if json { out(r) } else { for x in r { print("\(x["name"] ?? "")  \(x["rule"] ?? "")  \(x["latest"].map { "最新 \($0)" } ?? "")") } }
    case "sources":
        // 每个 App 归谁更新、从哪来（和窗口里「我的 App」的分栏同一个口径）
        let r = await core.sources()
        if json { out(r) } else {
            var n: [String: Int] = [:]
            for x in r { n[x["source"] as? String ?? "", default: 0] += 1 }
            for (k, v) in n.sorted(by: { $0.value > $1.value }) { print("\(v)\t\(k)") }
        }
    case "probe":
        let r = await core.probe(names: targets)
        if json { out(r) } else {
            for x in r { print("\((x["ok"] as? Bool) == true ? "✓" : "✗") \(x["name"] ?? "")  \(x["versions"] ?? "")  \(x["detail"] ?? "")\(x["note"].map { "  ⚠︎ \($0)" } ?? "")") }
            print("—— \(r.filter { ($0["ok"] as? Bool) == true }.count) / \(r.count) 通过")
        }
    default:
        print("用法：upk status [--json] | sources [--json] | update --safe | update <App>… [--confirmed] | rollback <App> | log [--json] | mcp | guide")
        exitCode = 2
    }
    finished = true
}
// 跑主 RunLoop（下载回调、App 退出通知走主线程）
while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
exit(exitCode)

// MARK: - 共用实现（命令行与 MCP）

final class Core: @unchecked Sendable {
    let checker: Checker
    var cache: (Date, [CheckResult])?
    let settings = Settings.shared

    init(roots: [URL]) { checker = Checker(roots: roots) }

    static var guide: String { AIGuide.text }

    func results(fresh: Bool = false) async -> [CheckResult] {
        if !fresh, let c = cache, Date().timeIntervalSince(c.0) < 600 { return c.1 }
        let r = await checker.run()
        cache = (Date(), r)
        return r
    }

    func sources() async -> [[String: Any]] {
        await results(fresh: false).map { r in
            var d: [String: Any] = ["name": r.app.title, "bundle_id": r.app.bundleID, "installed": r.app.version, "path": r.app.path]
            switch r.status {
            case .updateAvailable(let i): d["source"] = i.source.rawValue; d["state"] = "update"; d["latest"] = i.version
            case .manual(let i): d["source"] = i.source.rawValue; d["state"] = "update_on_site"; d["latest"] = i.version; d["homepage"] = i.homepage?.absoluteString
            case .ignored(let i): d["source"] = i.source.rawValue; d["state"] = "ignored"; d["latest"] = i.version
            case .upToDate(let src): d["source"] = src.rawValue; d["state"] = "current"
            case .managedByAppStore(let i): d["source"] = "appStore"; d["state"] = i == nil ? "current" : "update"; d["latest"] = i?.version
            case .managedBySetapp: d["source"] = "setapp"; d["state"] = "managed"
            case .system: d["source"] = "system"; d["state"] = "managed"
            case .failed(let m): d["source"] = "ownFeed"; d["state"] = "unreachable"; d["error"] = m
            case .unknown: d["source"] = "developer"; d["state"] = "no_feed"
            case .external(let o):
                d["source"] = o.kind.rawValue; d["state"] = "no_feed"
                d["developer"] = o.developer; d["homepage"] = o.homepage?.absoluteString; d["error"] = o.feedError
                if o.ended == true { d["ended"] = true }
            }
            return d
        }
    }

    func updates() async -> [(CheckResult, UpdateInfo, Verdict)] {
        await results().compactMap { r in
            if case .updateAvailable(let i) = r.status { return (r, i, Verdict.of(r.app, i)) }
            return nil
        }
    }

    func status() async -> [String: Any] {
        let all = await results(fresh: true)
        let ups = await updates()
        let rows: [[String: Any]] = ups.map { r, i, v in
            var d: [String: Any] = ["name": r.app.name, "bundle_id": r.app.bundleID, "path": r.app.path,
                                    "installed": r.app.version, "latest": i.version, "versions": Verdict.versions(r.app, i),
                                    "source": i.source.rawValue, "verdict": v.kind == .newRelease ? "new_release" : v.kind.rawValue,
                                    "label": v.label, "reason": v.fact, "needs_person": v.needsPerson,
                                    "running": Installer.isRunning(r.app.bundleID)]
            if let h = v.holdUntil { d["hold_until"] = ISO8601DateFormatter().string(from: h) }
            if let rd = i.releaseDate { d["released"] = ISO8601DateFormatter().string(from: rd) }
            if v.needsPerson { d["ask"] = L10n.t("\(r.app.name) \(Verdict.versions(r.app, i)) \(v.kind == .major ? "是大版本更新" : "没有开发者签名")：\(v.fact)要安装吗？", "\(r.app.name) \(Verdict.versions(r.app, i)) is \(v.kind == .major ? "a major update" : "unsigned"). \(v.fact) Install it?") }
            return d
        }
        let store = all.compactMap { r -> [String: Any]? in
            if case .managedByAppStore(let i?) = r.status { return ["name": r.app.name, "installed": r.app.version, "latest": i.version, "note": L10n.t("在 App Store 里更新", "Update in the App Store")] }
            return nil
        }
        let site = all.compactMap { r -> [String: Any]? in
            guard case .manual(let i) = r.status else { return nil }
            return ["name": r.app.name, "bundle_id": r.app.bundleID, "installed": r.app.version, "latest": i.version, "homepage": i.homepage?.absoluteString ?? "",
                    "note": L10n.t("到官网下载", "Download from the developer’s site")]
        }
        let safe = ups.filter { $0.2.kind == .safe }.count, major = ups.filter { $0.2.kind == .major }.count, bare = ups.filter { $0.2.kind == .unsigned }.count
        let fresh = ups.filter { $0.2.kind == .newRelease }.count
        let ignored = all.compactMap { r -> [String: Any]? in
            guard case .ignored(let i) = r.status else { return nil }
            return ["name": r.app.name, "installed": r.app.version, "latest": i.version, "rule": IgnoreStore.shared.rule(for: r.app.bundleID)?.summary ?? ""]
        }
        return ["updates": rows, "app_store_updates": store, "site_updates": site, "ignored_by_user": ignored,
                "summary": L10n.t("\(all.count) 个 App；可直接装 \(safe) 个，大版本 \(major) 个，新发布 \(fresh) 个，没有开发者签名 \(bare) 个，App Store \(store.count) 个，到官网下载 \(site.count) 个", "\(all.count) apps; \(safe) safe, \(major) major, \(fresh) new, \(bare) unsigned, \(store.count) in App Store, \(site.count) on developer sites")]
    }

    func match(_ name: String, in list: [(CheckResult, UpdateInfo, Verdict)]) -> [(CheckResult, UpdateInfo, Verdict)] {
        let n = name.lowercased()
        return list.filter { $0.0.app.name.lowercased() == n || $0.0.app.title.lowercased() == n || $0.0.app.bundleID.lowercased() == n }
    }

    /// AI 权限检查；返回 nil 表示放行，否则是拒绝原因。
    func deny(_ initiator: Initiator, _ v: Verdict?, confirmed: Bool) -> String? {
        guard initiator.isAI else { return nil }
        if !settings.aiEnabled { return L10n.t("用户已在常新里关闭 AI 访问。", "AI access is turned off in Freshen.") }
        if settings.isBlocked(initiator.name) { return L10n.t("用户已在常新里断开 \(initiator.name)。", "\(initiator.name) was disconnected in Freshen.") }
        guard let v else { return nil }
        if v.needsPerson {
            if settings.aiMajor == .deny { return L10n.t("用户设置为不允许 AI 安装大版本。请让用户在常新里自己确认。", "Major updates by AI are not allowed. Ask the user to confirm in Freshen.") }
            if !confirmed { return nil }   // 由调用方返回 needs_person
            return nil
        }
        if !settings.aiInstallSafe { return L10n.t("用户设置为不允许 AI 安装更新。", "AI is not allowed to install updates.") }
        return nil
    }

    func update(names: [String], safeOnly: Bool, confirmed: Bool, initiator: Initiator) async -> [String: Any] {
        if let d = deny(initiator, nil, confirmed: false) { return ["error": d] }
        let ups = await updates()
        var todo: [(CheckResult, UpdateInfo, Verdict)] = []
        var results: [[String: Any]] = []
        if safeOnly { todo = ups.filter { $0.2.kind == .safe } }
        for n in names {
            let m = match(n, in: ups)
            if m.isEmpty {
                let low = n.lowercased()
                if let r = await self.results().first(where: { $0.app.name.lowercased() == low || $0.app.title.lowercased() == low || $0.app.bundleID.lowercased() == low }),
                   case .manual(let i) = r.status {
                    results.append(["name": n, "installed": false, "latest": i.version, "homepage": i.homepage?.absoluteString ?? "",
                                    "result": L10n.t("到官网下载", "Download from the developer’s site")])
                } else {
                    results.append(["name": n, "result": L10n.t("没有可装的更新（名字或 Bundle ID 对不上，或已是最新）", "No update found")])
                }
            }
            todo += m
        }
        var runnable: [(CheckResult, UpdateInfo, Initiator)] = []
        for (r, i, v) in todo {
            if let d = deny(initiator, v, confirmed: confirmed) { results.append(["name": r.app.name, "result": d, "installed": false]); continue }
            if v.needsPerson && !confirmed {
                results.append(["name": r.app.name, "installed": false, "needs_person": true, "reason": v.fact,
                                "ask": L10n.t("\(r.app.name) \(Verdict.versions(r.app, i)) \(v.kind == .major ? "是大版本更新" : "没有开发者签名")：\(v.fact)要安装吗？", "\(r.app.name) is \(v.kind == .major ? "a major update" : "unsigned"). Install it?")])
                continue
            }
            if Installer.isRunning(r.app.bundleID) {
                results.append(["name": r.app.name, "installed": false, "result": L10n.t("正在运行，没有安装。请用户退出它后再装，或在常新里点更新（会在退出时自动安装）。", "Running; not installed. Ask the user to quit it first.")])
                continue
            }
            let rule: String? = initiator.isAI ? (v.needsPerson ? Settings.aiMajorRuleText : Settings.aiSafeRuleText) : nil
            let ini = Initiator(name: initiator.name, via: initiator.via, rule: rule ?? initiator.rule, isAI: initiator.isAI)
            runnable.append((r, i, ini))
        }
        let done = await concurrentMap(runnable, limit: 3) { r, i, ini -> [String: Any] in
            do {
                let o = try await Installer.shared.install(r.app, i, initiator: ini, stageIfRunning: false) { _ in }
                return ["name": r.app.name, "installed": true, "result": o.description]
            } catch {
                return ["name": r.app.name, "installed": false, "result": "\(error)"]
            }
        }
        results += done
        if initiator.isAI {
            let n = done.filter { $0["installed"] as? Bool == true }.count
            settings.touchClient(initiator.name, action: L10n.t("安装 \(n) 个更新", "Installed \(n) updates"))
        }
        cache = nil
        return ["results": results]
    }

    func rollback(target: String, initiator: Initiator) -> [String: Any] {
        if initiator.isAI {
            if let d = deny(initiator, nil, confirmed: false) { return ["error": d] }
            if !settings.aiRollback { return ["error": L10n.t("用户设置为不允许 AI 还原。", "AI is not allowed to roll back.")] }
        }
        let recs = RecordStore.shared.all()
        let t = target.lowercased()
        guard let r = recs.first(where: { $0.id.uuidString.lowercased() == t })
                ?? recs.first(where: { ($0.appName.lowercased() == t || $0.bundleID.lowercased() == t) && $0.canRollBack }) else {
            return ["error": L10n.t("没有 \(target) 可还原的记录（旧版本保留 3 天，大版本 14 天）。", "Nothing to roll back for \(target).")]
        }
        do {
            let ini = initiator.isAI ? Initiator(name: initiator.name, via: initiator.via, rule: Settings.aiRollbackRuleText, isAI: true) : initiator
            let n = try Installer.shared.rollback(r.id, initiator: ini)
            if initiator.isAI { settings.touchClient(initiator.name, action: L10n.t("还原 \(r.appName)", "Rolled back \(r.appName)")) }
            return ["result": L10n.t("\(r.appName) 已还原到 \(n.toVersion)，\(r.toVersion) 记为跳过。", "\(r.appName) rolled back to \(n.toVersion)."), "record_id": n.id.uuidString]
        } catch {
            return ["error": "\(error)"]
        }
    }

    func skip(name: String, initiator: Initiator) async -> [String: Any] {
        if initiator.isAI {
            if let d = deny(initiator, nil, confirmed: false) { return ["error": d] }
            if !settings.aiSkip { return ["error": L10n.t("用户设置为不允许 AI 跳过版本。", "AI is not allowed to skip versions.")] }
        }
        var m = match(name, in: await updates())
        if m.isEmpty {   // 要到官网下的那些也能跳过
            let low = name.lowercased()
            m = await results().compactMap { r in
                guard case .manual(let i) = r.status, r.app.name.lowercased() == low || r.app.title.lowercased() == low || r.app.bundleID.lowercased() == low else { return nil }
                return (r, i, Verdict.of(r.app, i))
            }
        }
        guard let (r, i, _) = m.first else { return ["error": L10n.t("没有 \(name) 的更新", "No update for \(name)")] }
        IgnoreStore.shared.ignoreVersion(r.app.bundleID, i.version, name: r.app.name, by: initiator.name)
        cache = nil
        return ["result": L10n.t("已跳过 \(r.app.name) \(i.version)", "Skipped \(r.app.name) \(i.version)")]
    }

    /// 人用的忽略（命令行）；AI 只能用 skip_version。
    func ignore(name: String, kind: IgnoreRule.Kind, initiator: Initiator) async -> [String: Any] {
        let all = await results(fresh: false)
        let n = name.lowercased()
        guard let r = all.first(where: { $0.app.name.lowercased() == n || $0.app.bundleID.lowercased() == n }) else {
            return ["error": L10n.t("本机没有 \(name)", "\(name) is not installed")]
        }
        let latest: String? = {
            switch r.status { case .updateAvailable(let i), .ignored(let i), .manual(let i): return i.version; default: return nil }
        }()
        switch kind {
        case .version:
            guard let v = latest else { return ["error": L10n.t("\(r.app.name) 没有可跳过的新版本", "No new version to skip")] }
            IgnoreStore.shared.ignoreVersion(r.app.bundleID, v, name: r.app.name, by: initiator.name)
        case .majorHold: IgnoreStore.shared.holdMajor(r.app, by: initiator.name)
        case .app: IgnoreStore.shared.ignoreApp(r.app.bundleID, name: r.app.name, version: r.app.version, by: initiator.name)
        }
        cache = nil
        return ["result": "\(r.app.name)：" + (IgnoreStore.shared.rule(for: r.app.bundleID)?.summary ?? "")]
    }

    func unignore(name: String) -> [String: Any] {
        let n = name.lowercased()
        let hits = IgnoreStore.shared.rules.filter { $0.appName.lowercased() == n || $0.bundleID.lowercased() == n }
        guard !hits.isEmpty else { return ["error": L10n.t("忽略列表里没有 \(name)", "\(name) is not ignored")] }
        hits.forEach { IgnoreStore.shared.remove($0.id) }
        cache = nil
        return ["result": L10n.t("\(hits[0].appName) 已恢复检查", "\(hits[0].appName) will be checked again")]
    }

    func ignoredList() async -> [[String: Any]] {
        let all = await results(fresh: false)
        let f = ISO8601DateFormatter()
        return IgnoreStore.shared.rules.map { rule in
            var d: [String: Any] = ["name": rule.appName, "bundle_id": rule.bundleID, "kind": rule.kind.rawValue,
                                    "rule": rule.summary, "since": f.string(from: rule.date), "by": rule.by]
            if let r = all.first(where: { $0.app.bundleID == rule.bundleID }) {
                d["installed"] = r.app.version
                if case .ignored(let i) = r.status { d["latest"] = i.version }
            }
            return d
        }
    }

    func probe(names: [String]) async -> [[String: Any]] {
        var list = await updates()
        if !names.isEmpty { list = names.flatMap { match($0, in: list) } }
        return await withTaskGroup(of: [String: Any].self) { g in
            var it = list.makeIterator(); var running = 0; var out: [[String: Any]] = []
            func add(_ u: (CheckResult, UpdateInfo, Verdict)) {
                g.addTask {
                    let p = await Installer.shared.probe(u.0.app, u.1)
                    var d: [String: Any] = ["name": u.0.app.name, "versions": Verdict.versions(u.0.app, u.1), "source": u.1.source.rawValue,
                                            "ok": p.ok, "detail": p.detail, "url": u.1.downloadURL?.absoluteString ?? ""]
                    if let n = p.note { d["note"] = n }
                    return d
                }
            }
            while running < 3, let u = it.next() { add(u); running += 1 }
            while let r = await g.next() {
                out.append(r)
                FileHandle.standardError.write(Data("\(out.count)/\(list.count) \(r["ok"] as? Bool == true ? "ok" : "FAIL") \(r["name"] ?? "")\n".utf8))
                if let u = it.next() { add(u) }
            }
            return out.sorted { ($0["ok"] as? Bool == true ? 1 : 0, $0["name"] as? String ?? "") < ($1["ok"] as? Bool == true ? 1 : 0, $1["name"] as? String ?? "") }
        }
    }

    func log(limit: Int) -> [[String: Any]] {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"
        return RecordStore.shared.all().prefix(limit).map { r in
            var d: [String: Any] = ["id": r.id.uuidString, "time": f.string(from: r.date), "name": r.appName, "bundle_id": r.bundleID,
                                    "versions": "\(r.fromVersion) → \(r.toVersion)", "kind": r.kind.rawValue,
                                    "initiator": r.initiator.name, "outcome": r.outcome.rawValue, "can_roll_back": r.canRollBack]
            if let v = r.initiator.via { d["via"] = v }
            if let v = r.initiator.rule { d["rule"] = v }
            if let v = r.downloadURL { d["download_url"] = v }
            if let v = r.teamID { d["team_id"] = v }
            if let v = r.teamName { d["developer"] = v }
            if let v = r.sameTeam { d["same_developer_as_before"] = v }
            if let v = r.notarized { d["notarized"] = v }
            if let v = r.packageCheck { d["package_check"] = v }
            if let v = r.error { d["error"] = v }
            if let v = r.rolledBackAt { d["rolled_back_at"] = f.string(from: v) }
            return d
        }
    }
}

// MARK: - MCP（JSON-RPC 2.0，stdio，一行一条）

final class MCPServer: @unchecked Sendable {
    let core: Core
    var client = "AI"
    let writeLock = NSLock()
    let inflight = DispatchGroup()
    init(core: Core) { self.core = core }

    var initiator: Initiator { .ai(client, rule: "") }

    func send(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        writeLock.withLock {
            FileHandle.standardOutput.write(d)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
    }

    func run() {
        DispatchQueue.global().async { [self] in
            while let line = readLine(strippingNewline: true) {
                guard !line.isEmpty, let d = line.data(using: .utf8),
                      let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                inflight.enter()
                Task { await self.handle(msg); self.inflight.leave() }
            }
            // 输入结束：等手上的请求答完再退出
            inflight.wait()
            exit(0)
        }
    }

    func reply(_ id: Any?, _ result: [String: Any]) {
        guard let id else { return }
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    func handle(_ msg: [String: Any]) async {
        let id = msg["id"]
        let method = msg["method"] as? String ?? ""
        let params = msg["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            if let info = params["clientInfo"] as? [String: Any], let n = info["name"] as? String, !n.isEmpty { client = MCPServer.pretty(n) }
            Settings.shared.touchClient(client)
            reply(id, ["protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                       "capabilities": ["tools": [:]],
                       "serverInfo": ["name": "upkeep", "version": AIGuide.version],
                       "instructions": Core.guide])
        case "ping":
            reply(id, [:])
        case "tools/list":
            reply(id, ["tools": MCPServer.tools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            let r = await call(name, args)
            let text = String(decoding: (try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
            let isErr = (r as? [String: Any])?["error"] != nil
            Telemetry.shared.track(.aiCall(tool: ["list_updates", "update_apps", "rollback_app", "skip_version", "history"].contains(name) ? name : "other",
                                           client: TelemetryEvent.client(client), allowed: !isErr))
            reply(id, ["content": [["type": "text", "text": text]], "isError": isErr])
        default:
            if id != nil { send(["jsonrpc": "2.0", "id": id!, "error": ["code": -32601, "message": "Method not found"]]) }
        }
    }

    static func pretty(_ n: String) -> String {
        switch n.lowercased() {
        case "claude-code": return "Claude Code"
        case "claude-ai", "claude": return "Claude"
        case "codex", "codex-mcp-client": return "Codex"
        case "cursor", "cursor-vscode": return "Cursor"
        default: return n
        }
    }

    func call(_ name: String, _ a: [String: Any]) async -> Any {
        if let d = core.deny(initiator, nil, confirmed: false) { return ["error": d] }
        Settings.shared.touchClient(client)
        switch name {
        case "list_updates":
            return await core.status()
        case "update_apps":
            let apps = a["apps"] as? [String] ?? []
            let safe = a["safe_only"] as? Bool ?? apps.isEmpty
            return await core.update(names: apps, safeOnly: safe, confirmed: a["user_confirmed"] as? Bool ?? false, initiator: initiator)
        case "rollback_app":
            return core.rollback(target: a["app"] as? String ?? "", initiator: initiator)
        case "skip_version":
            return await core.skip(name: a["app"] as? String ?? "", initiator: initiator)
        case "history":
            return core.log(limit: a["limit"] as? Int ?? 20)
        default:
            return ["error": "unknown tool \(name)"]
        }
    }

    static let tools: [[String: Any]] = [
        ["name": "list_updates",
         "description": "列出这台 Mac 上有更新的 App。每条带 verdict（safe 修复版或小版本 / major 大版本 / new_release 发布不满 3 天）、reason 和是否正在运行。",
         "inputSchema": ["type": "object", "properties": [:] as [String: Any]]],
        ["name": "update_apps",
         "description": "安装更新。不传 apps 时只装全部 safe 的。major 的更新需要先把 reason 告诉用户、用户同意后再以 user_confirmed=true 调用。正在运行的 App 不会被安装。每次操作以你的名字写进常新的记录。",
         "inputSchema": ["type": "object", "properties": [
            "apps": ["type": "array", "items": ["type": "string"], "description": "App 名或 Bundle ID"],
            "safe_only": ["type": "boolean", "description": "只装修复版和小版本"],
            "user_confirmed": ["type": "boolean", "description": "用户已在对话里同意安装大版本"]]]],
        ["name": "rollback_app",
         "description": "把 App 还原到更新前的版本（连同更新前的数据）。旧版本保留 3 天。",
         "inputSchema": ["type": "object", "properties": ["app": ["type": "string"]], "required": ["app"]]],
        ["name": "skip_version",
         "description": "跳过某个 App 当前的新版本，之后不再提示。",
         "inputSchema": ["type": "object", "properties": ["app": ["type": "string"]], "required": ["app"]]],
        ["name": "history",
         "description": "常新的记录：每次安装和还原的发起方、依据、下载地址、开发者签名、公证结果、能否还原。",
         "inputSchema": ["type": "object", "properties": ["limit": ["type": "integer"]]]],
    ]
}
