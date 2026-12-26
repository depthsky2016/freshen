import Testing
import Foundation
@testable import UpkeepCore

@Test func boostOnlyPicksAppsNobodyIsUsing() {
    let now = Date(), old = now.addingTimeInterval(-7200)
    func a(_ id: String, _ c: String = "", visible: Bool = false, awake: Bool = false, used: Date? = nil) -> Bool {
        IdleApps.idle(.init(path: "/Applications/None.app", id: id, category: c, visible: visible, awake: awake, used: used ?? old), now: now)
    }
    #expect(a("com.microsoft.edgemac"))
    #expect(!a("com.microsoft.edgemac", visible: true))
    #expect(!a("com.microsoft.edgemac", awake: true))
    #expect(!a("com.microsoft.edgemac", used: now.addingTimeInterval(-600)))
    #expect(!IdleApps.idle(.init(path: "/A.app", id: "com.a.b"), now: now))   // 不知道上次什么时候用的，不勾
    #expect(!a("com.tencent.xinWeChat"))
    #expect(!a("com.docker.docker"))
    #expect(!a("com.some.chat", "public.app-category.social-networking"))
    #expect(!a("com.1password.1password"))
    #expect(!a(""))
    // 刚用过、正忙着的不退出，但可以让路；放着歌的、开着窗口的不动
    #expect(IdleApps.canYield(.init(path: "/A.app", id: "com.a.b", used: now)))
    #expect(!IdleApps.canYield(.init(path: "/A.app", id: "com.a.b", awake: true)))
    #expect(!IdleApps.canYield(.init(path: "/A.app", id: "com.docker.docker")))
}

/// 真挪一个进程再放回来：不用管理员密码，优先级真的降下去（省电核心上是 4）、真的回来
@Test func aProcessCanStepAsideAndComeBack() throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/yes")
    p.standardOutput = FileHandle(forWritingAtPath: "/dev/null")
    try p.run()
    defer { p.terminate() }
    func priority() -> Int32 {
        var i = proc_taskinfo()
        return proc_pidinfo(p.processIdentifier, PROC_PIDTASKINFO, 0, &i, Int32(MemoryLayout<proc_taskinfo>.size)) > 0 ? i.pti_priority : -1
    }
    #expect(AppAside.set(p.processIdentifier, true))
    usleep(200_000)
    #expect(priority() <= 4)
    #expect(AppAside.set(p.processIdentifier, false))
    usleep(200_000)
    #expect(priority() > 4)
}
