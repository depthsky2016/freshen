import SwiftUI
import AppKit
import UpkeepCore

/// 什么都没点、只是切回常新时，主线程要忙多久（2026-12-31，遥测里八成卡顿离上一次操作超过 10 分钟）：Upkeep --idle-bench [页…]
/// 不上屏、不写本机的结果。拿上次检查的真实结果摆好一页，等它静下来，再连着「切回来」几次，
/// 每次量后面 4 秒里主线程花的处理器时间和最长一次没响应。处理器时间不受别的程序抢占影响，对照改前改后看它。
enum IdleBench {
    static func mainCPU(_ t: thread_t) -> Double {
        var i = thread_basic_info(), n = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_info(t, thread_flavor_t(THREAD_BASIC_INFO), $0, &n) } }
        guard r == KERN_SUCCESS else { return 0 }
        return Double(i.user_time.seconds + i.system_time.seconds) * 1000 + Double(i.user_time.microseconds + i.system_time.microseconds) / 1000
    }

    @MainActor static func runIfRequested() -> Bool {
        guard Env.bench else { return false }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let me = mach_thread_self()
        // 整轮检查分段：目录、清点、联网查到五成 / 九成 / 全部。--idle-bench check [只查前几个]
        if CommandLine.arguments.contains("check") {
            Task.detached {
                let t0 = Date(), ms = { (d: Date) in Int(Date().timeIntervalSince(d) * 1000) }
                let marks = CheckMarks(), c = Checker(); c.useStaleCatalog = true; c.slow = Checker.Slow()
                let r = await c.run(trigger: "bench") { p in marks.at(p.done, p.total, ms(t0)) }
                print("共 \(r.count) 个  \(marks.text)  全程 \(ms(t0)) ms"); print(c.phases.map { "  \($0.0) \(Int($0.1 * 1000)) ms" }.joined(separator: "\n"))
                print("  最慢：" + (c.slow?.top ?? []).map { "\($0.0) \(String(format: "%.1f", $0.1))" }.joined(separator: "，")); exit(0)
            }
            NSApplication.shared.run()
            return true
        }
        // 打开那一下：进程起来到第一屏画完，分段。--idle-bench launch，一次几秒，多跑几次取中位
        if CommandLine.arguments.contains("launch") {
            DispatchQueue.main.async { MainActor.assumeIsolated {
                LaunchClock.mark("begin")
                let c0 = mainCPU(me), model = Model()
                model.allowAuto = false
                let host = NSHostingView(rootView: ContentView().environmentObject(model))
                let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820), styleMask: [.titled], backing: .buffered, defer: false)
                win.isReleasedWhenClosed = false; win.contentView = host
                host.layoutSubtreeIfNeeded(); LaunchClock.mark("laid_out")
                if let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: r) }
                LaunchClock.mark("drawn")
                print(String(format: "  主线程 %.0f ms", mainCPU(me) - c0))
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { print(String(format: "  三秒后主线程 %.0f ms，整个进程 %.0f ms", mainCPU(me) - c0, Double(clock()) / 1000)); exit(0) } }
            } }
            NSApplication.shared.run()
            return true
        }
        Task { @MainActor in
            let model = Model()
            model.allowAuto = false
            guard !model.results.isEmpty else { print("没有上次的检查结果，先正常打开常新查一次"); exit(1) }
            let all: [(String, HomePage)] = [("mac", .mac), ("updates", .updates), ("discover", .discover), ("tools", .tools), ("space", .space), ("speed", .speed)]
            let want = Set(CommandLine.arguments.drop { $0 != "--idle-bench" }.dropFirst())
            print("apps \(model.results.count)  App Store 更新 \(model.appStoreUpdates.count)  官网更新 \(model.siteUpdates.count)")
            for (name, page) in all where want.isEmpty || want.contains(name) {
                let tab = [.mac, .updates, .discover].contains(page)
                model.macPart = tab ? nil : page
                let host = NSHostingView(rootView: ContentView(page: tab ? page : .mac).environmentObject(model))
                let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820), styleMask: [.titled], backing: .buffered, defer: false)
                win.isReleasedWhenClosed = false
                win.contentView = host
                // 窗口没上屏，系统不替它排版：照屏幕的节奏自己催
                let beat = Timer(timeInterval: 1 / 30, repeats: true) { _ in MainActor.assumeIsolated { host.layoutSubtreeIfNeeded() } }
                RunLoop.main.add(beat, forMode: .common)
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                func measure(_ label: String, _ act: () -> Void) async {
                    let c0 = mainCPU(me)
                    var last = CFAbsoluteTimeGetCurrent(), worst = 0.0
                    let end = last + 4
                    act()
                    while CFAbsoluteTimeGetCurrent() < end {
                        try? await Task.sleep(nanoseconds: 10_000_000)
                        let n = CFAbsoluteTimeGetCurrent(); worst = max(worst, n - last - 0.01); last = n
                    }
                    print(String(format: "%@  %@  主线程 %.0f ms  最长没响应 %.0f ms", name, label, mainCPU(me) - c0, worst * 1000)); fflush(stdout)
                }
                await measure("放着不动") {}
                for i in 1...3 { await measure("切回来 \(i)") { NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp) } }
                if page == .tools { print("后台读到：声音设备 \(ToolBox.shared.outs.count) 个，正在用的\(ToolBox.shared.out == nil ? "没读到" : "读到了")；开机状态\(LoginState.shared.known ? "问到了" : "没问到")") }
                beat.invalidate(); win.contentView = nil; win.close()
            }
            exit(0)
        }
        NSApplication.shared.run()
        return true
    }
}

/// 查到一半、九成、全部各在什么时候
private final class CheckMarks: @unchecked Sendable {
    private let l = NSLock(); private var first: Int?, half: Int?, most: Int?, all: Int?
    func at(_ n: Int, _ t: Int, _ ms: Int) { l.withLock { if first == nil { first = ms }; if half == nil, n * 2 >= t { half = ms }; if most == nil, n * 10 >= t * 9 { most = ms }; if n == t { all = ms } } }
    var text: String { l.withLock { "第一个 \(first ?? 0)  五成 \(half ?? 0)  九成 \(most ?? 0)  全部 \(all ?? 0) ms" } }
}
