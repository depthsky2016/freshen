import Foundation
import Darwin

// 「让后台的 App 让路」（第三十六轮）：看不见却一直忙着的 App，请系统把它放到省电核心上跑，快的核心留给正在用的。
// 系统自带的 taskpolicy -b 用的就是这个办法，不用管理员密码，随时能撤回，App 照常运行只是慢一点。
// 12-26 在 M3 上量过：后台 6 个满载的活和前台 4 个并行的活抢，前台从 1.9～2.1 秒降到 1.3 秒，撤回后又回到 1.9 秒。
public enum AppAside {
    /// PRIO_DARWIN_BG，头文件里的宏 Swift 读不到
    private static let background: Int32 = 0x1000

    @discardableResult static func set(_ pid: Int32, _ aside: Bool) -> Bool { setpriority(PRIO_DARWIN_PROCESS, id_t(pid), aside ? background : 0) == 0 }

    /// 一个 App 名下的进程一起挪，返回挪成了的 App
    public static func move(_ apps: Set<String>, aside: Bool) -> Set<String> {
        guard !apps.isEmpty else { return [] }
        var ok = Set<String>()
        for p in AppLoad.processes() where apps.contains(p.app) { if set(p.pid, aside) { ok.insert(p.app) } }
        return ok
    }

    // 常新中途没了（崩溃、断电以外的退出），下次打开要把它们放回去，所以记在盘上
    static let key = "speedAside"
    public static var saved: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
        set { newValue.isEmpty ? UserDefaults.standard.removeObject(forKey: key) : UserDefaults.standard.set(newValue.sorted(), forKey: key) }
    }
}
