import AppKit
import WebKit
import UpkeepCore

#if DEBUG
/// 「从官网装」走一遍真的（不开窗口，只在开发构建里）：Upkeep --site-selftest <App 路径> <网页> <网页上链接里的一段>
/// 要配合 CFFIXED_USER_HOME 指到临时目录跑，记录和备份才不会写进自己的
enum SiteSelftest {
    @MainActor static func runIfRequested() -> Bool {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--site-selftest"), i + 3 < a.count, ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else { return false }
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            guard let app = Inventory.read(URL(fileURLWithPath: a[i + 1])), let page = URL(string: a[i + 2]) else { print("读不到 App"); exit(2) }
            let model = Model(), info = UpdateInfo(source: .catalog, version: "99", homepage: page)
            let r = CheckResult(app: app, status: .manual(info))
            model.results = [r]
            let s = SiteStep(r: r, info: info, model: model)
            s.start()
            var last = ""
            @MainActor func say() { let t = "\(s.stage)\(s.hint.map { " 提示：\($0)" } ?? "")"; let k = String(t.prefix(14)); if k != last { last = k; print(t) } }
            for _ in 0..<200 where s.loading { try? await Task.sleep(nanoseconds: 200_000_000) }
            say()
            let js = "(()=>{const l=[...document.links].find(x=>x.href.includes(\(String(reflecting: a[i + 3]))));if(!l)return 'none';l.click();return l.href})()"
            print("点了", (try? await s.web?.evaluateJavaScript(js)) as Any)
            for _ in 0..<500 {
                try? await Task.sleep(nanoseconds: 200_000_000); say()
                if case .done = s.stage { break }; if case .failed = s.stage { break }; if case .unreachable = s.stage { break }
                if s.hint != nil { break }
            }
            print("结果", s.stage, "现在的版本", Inventory.read(app.url)?.version ?? "没了", "还列着", model.siteUpdates.count)
            for x in RecordStore.shared.all() { print("记录", x.outcome, x.fromVersion, x.toVersion, x.packageCheck ?? "", "留到", x.keptUntil as Any, x.backupPath ?? "") }
            exit(0)
        }
        NSApplication.shared.run()
        return true
    }
}
#endif
