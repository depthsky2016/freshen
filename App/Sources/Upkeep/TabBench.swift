import SwiftUI
import AppKit
import UpkeepCore

/// 切标签要多久（2026-12-24 作者「各个模块切换的时候有明显的卡顿」）：Upkeep --tab-bench
/// 不上屏。先整轮检查一遍拿到本机真实数据，再把每一页各建两遍（第一遍是刚打开后第一次切过去，第二遍是再切回来），
/// 量「建页面 + 排版 + 画出来」在主线程上花的毫秒数，这段时间里界面不响应。和 scripts/perf_check.sh 配着用。
enum TabBench {
    @MainActor
    static func runIfRequested() -> Bool {
        guard CommandLine.arguments.contains("--tab-bench") else { return false }
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            let model = Model()
            model.allowAuto = false
            await model.check()
            model.measureFootprints()
            let want = model.results.filter { Installer.canUninstall($0.app) && !$0.app.hints.isApple }.count
            for _ in 0..<360 where model.footprints.count < want { try? await Task.sleep(nanoseconds: 500_000_000) }
            model.loadPermissions()
            for _ in 0..<120 where model.permissionAccess == .unknown { try? await Task.sleep(nanoseconds: 500_000_000) }
            await model.refreshStartup()
            try? await Task.sleep(nanoseconds: 6_000_000_000)   // 用户查完到第一次切标签，中间总有几秒
            let pages: [(String, HomePage)] = [("这台 Mac", .mac), ("严选", .discover), ("我的 App", .home), ("更新", .updates), ("权限", .permissions), ("启动", .startup), ("卸载", .uninstall), ("记录", .history)]
            print("apps \(model.results.count) records \(model.records.count)")
            var hosts: [NSWindow] = []
            for round in 1...2 {
                var total = 0.0
                for (name, page) in pages {
                    let t0 = CFAbsoluteTimeGetCurrent()
                    let host = NSHostingView(rootView: ContentView(page: page).environmentObject(model))
                    let size = NSSize(width: 1280, height: 820)
                    let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
                    win.contentView = host
                    host.frame = NSRect(origin: .zero, size: size)
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: rep) }
                    let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
                    total += ms
                    print(String(format: "round %d  %@  %.0f ms", round, name, ms))
                    hosts.append(win)
                    // 让页面自己的 .task（算占用、读权限）跑完再量下一页，免得算到别人头上
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
                print(String(format: "round %d  合计  %.0f ms", round, total))
            }
            exit(0)
        }
        NSApplication.shared.run()
        return true
    }
}
