import Foundation
import HelperShared

/// 「输一次密码」那条路（没开免密小助手时）。
/// NSAppleScript 只能在主线程跑，原来直接 `DispatchQueue.main.sync`：密码框开着多久，整个界面就冻多久
/// （0.8.16 遥测：装更新时卡 5 秒以上）。现在另起一个常新自己的进程，在它的主线程上跑脚本，
/// 弹的还是同一个系统密码框，调用方只占一个后台线程等结果。
/// 子进程只收结构化的 PrivOp（挪 / 改属主 / 改时间），不收任意脚本，也只认常新自己拉起的调用。
public enum PasswordRun {
    public static let flag = "--privileged-ops"

    /// 要提权跑的 AppleScript
    public static func script(_ ops: [PrivOp], user: String) -> String {
        let cmd = ops.map { $0.shell(user: user) }.joined(separator: " && ")
        let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }

    /// 在后台线程调用：把 ops 经标准输入交给子进程，等它退出；退出码 0 算成
    public static func viaChild(_ ops: [PrivOp], executable: URL) -> Bool {
        guard let input = try? JSONEncoder().encode(ops.map(\.wire)) else { return false }
        let p = Process()
        p.executableURL = executable
        p.arguments = [flag]
        let pipe = Pipe()
        p.standardInput = pipe
        // 子进程先退了再写，系统默认发 SIGPIPE 把整个常新结束掉；改成只报写失败
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try p.run() } catch { return false }
        try? pipe.fileHandleForWriting.write(contentsOf: input)
        try? pipe.fileHandleForWriting.close()
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    public static func decode(_ data: Data) -> [PrivOp]? {
        guard let wire = try? JSONDecoder().decode([[String]].self, from: data) else { return nil }
        let ops = wire.compactMap(PrivOp.init(wire:))
        return ops.count == wire.count && !ops.isEmpty && ops.allSatisfy { PluginOps.check($0, home: NSHomeDirectory()) == nil } ? ops : nil
    }

    /// 子进程入口（main.swift）：只有父进程是同一个可执行文件时才跑
    public static func childMain() -> Int32 {
        var buf = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(getppid(), &buf, UInt32(buf.count)) > 0,
              let me = Bundle.main.executableURL?.resolvingSymlinksInPath().path,
              URL(fileURLWithPath: String(cString: buf)).resolvingSymlinksInPath().path == me,
              let ops = decode(FileHandle.standardInput.readDataToEndOfFile()) else { return 2 }
        var err: NSDictionary?
        NSAppleScript(source: script(ops, user: NSUserName()))?.executeAndReturnError(&err)
        return err == nil ? 0 : 1
    }
}
