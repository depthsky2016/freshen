import AppKit
import UpkeepCore

/// 启动项底座自检（不上屏、只读）：Upkeep --startup-selftest [--no-login-list]，把这台 Mac 上读到的启动项按归属列出来
enum StartupDump {
    @MainActor static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--startup-flow-selftest"), i + 1 < args.count, ProcessInfo.processInfo.environment["UPKEEP_STARTUP_DIR"] != nil { flow(args[i + 1]); return true }
        guard args.contains("--startup-selftest") else { return false }
        let t0 = CFAbsoluteTimeGetCurrent()
        let installed = Inventory.scan().map { (bundleID: $0.bundleID, path: $0.path) }
        let t1 = CFAbsoluteTimeGetCurrent()
        let list = args.contains("--no-login-list") ? nil : StartupStore.lists()
        let o = StartupStore.overview(installed: installed, user: StartupStore.launchd(StartupStore.userDomain), system: StartupStore.launchd("system"), list: list, turnedOff: StartupLog.turnedOff(StartupLog.shared.all()),
                                      probe: .init(locate: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }))
        print(String(format: "apps %d  scan %.0f ms  startup %.0f ms  login list %@", installed.count, (t1 - t0) * 1000, (CFAbsoluteTimeGetCurrent() - t1) * 1000, o.loginListRead ? "read" : "unreadable"))
        for k in [StartupOwner.Kind.app, .program, .gone, .script] {
            let l = o.owners.filter { $0.kind == k }
            print("== \(k.rawValue) \(l.count)")
            for w in l {
                print("\(w.isOn ? "on " : "off") \(w.title)  \(w.caution.map { "[\($0.rawValue)]" } ?? "")")
                for i in w.items { print("      \(i.kind.rawValue) \(i.when.rawValue) \(i.state.rawValue)\(i.broken ? " BROKEN" : "") pid \(i.pid.map(String.init) ?? "-")  \(i.label)") }
            }
        }
        exit(0)
    }

    /// 整条动作走一遍：关掉 → 现在就退出 → 全部开回。只对自造的假 App（标识以 com.example.freshen. 开头）做，记录写到 UPKEEP_STARTUP_DIR
    @MainActor static func flow(_ app: String) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            let model = Model()
            model.allowAuto = false
            guard (NSDictionary(contentsOfFile: app + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String)?.hasPrefix("com.example.freshen.") == true else { print("不是假 App，不动"); exit(1) }
            _ = LoginItems.add(path: app)
            await model.check()
            await model.refreshStartup()
            @MainActor func mine() -> [StartupOwner] { model.startup.owners.filter { w in w.items.contains { $0.label.hasPrefix("com.example.freshen.") } } }
            @MainActor func show(_ t: String) {
                print("-- \(t)  开机 \(model.atLoginCount) 个  提示：\(model.notice ?? "无")")
                for w in mine() { print("   \(w.title) \(w.items.map { "\($0.label)=\($0.kind.rawValue)/\($0.state.rawValue)/pid \($0.pid.map(String.init) ?? "-")" })") }
                for e in StartupLog.shared.all() { print("   记录 \(e.action.rawValue) \(e.labels) 已还原 \(e.back) \(e.logins ?? [:])") }
            }
            show("开始")
            let l = mine()
            guard !l.isEmpty, l.allSatisfy({ $0.path == app && $0.items.allSatisfy { $0.label.hasPrefix("com.example.freshen.") } }) else { print("不是假 App，不动"); exit(1) }
            await model.cleanStartup(l, seen: l)
            show("关掉后"); print("   还开着 \(model.startupResult?.open ?? -1)，内存 \(model.startupResult?.openBytes ?? -1)")
            await model.quitStartup()
            show("退出后"); print("   腾出 \(model.startupResult?.freed ?? -1)，没退 \(model.startupResult?.stuck ?? -1)")
            await model.undoCleanStartup()
            show("开回后")
            // 「这台 Mac」的焕新：只留假 App 在「关掉」那边，别的都点成不动，更新一个不选
            UserDefaults.standard.removeObject(forKey: Model.startupKnownKey)
            for w in model.startupOffer { model.startupChosen[w.id] = w.path == app }
            model.selectAll(false)
            guard model.startupToOffer.filter(model.startupOff).allSatisfy({ $0.path == app }), model.selectedUpdates.isEmpty else { print("会动到别的 App，不做"); exit(1) }
            print("   焕新前 \(model.macPhase)")
            await model.freshAll()
            show("焕新后"); print("   \(model.macPhase) \(model.freshRun.map { "关掉 \($0.startup) 装上 \($0.updated)" } ?? "无结果")")
            UserDefaults.standard.removeObject(forKey: Model.startupKnownKey)
            print("   收拾 \(LoginItems.remove(path: app, bundleID: "com.example.freshen.flow"))")
            exit(0)
        }
        NSApplication.shared.run()
    }
}
