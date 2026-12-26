import Foundation
import HelperShared

// 常新的免密小助手：系统按需启动，以 root 运行，只接受常新本体的连接，只做 HelperPolicy 允许的几件事。

final class Service: NSObject, FreshenHelperProtocol {
    let policy: HelperPolicy
    init(policy: HelperPolicy) { self.policy = policy }

    func version(reply: @escaping (String) -> Void) { reply(HelperIDs.version) }

    func run(_ ops: [[String]], reply: @escaping (Bool, String?) -> Void) {
        Idle.touch()
        let parsed = ops.compactMap(PrivOp.init(wire:))
        guard parsed.count == ops.count, !parsed.isEmpty else { return reply(false, "看不懂的请求") }
        for op in parsed { if let why = policy.check(op) { return reply(false, why) } }
        let fm = FileManager.default
        for op in parsed {
            do {
                switch op {
                case .move(let a, let b):
                    try fm.moveItem(atPath: a, toPath: b)
                case .chown(let p):
                    try chownTree(p)
                case .touch(let p):
                    try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: p)
                case .stow, .unstow, .purge, .stopJob: return reply(false, "小助手不做")   // policy.check 已经拦下
                case .startup(let l, let on):
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
                    p.arguments = [on ? "enable" : "disable", "system/\(l)"]
                    try p.run(); p.waitUntilExit()
                    guard p.terminationStatus == 0 else { return reply(false, "launchctl \(p.terminationStatus)") }
                }
            } catch {
                return reply(false, "\(error.localizedDescription)")
            }
        }
        reply(true, nil)
    }

    /// chown -R，不跟随符号链接
    func chownTree(_ root: String) throws {
        let gid = getpwuid(policy.uid).map { $0.pointee.pw_gid } ?? 20
        guard lchown(root, policy.uid, gid) == 0 else { throw POSIXError(.EPERM) }
        guard let e = FileManager.default.enumerator(atPath: root) else { return }
        while let rel = e.nextObject() as? String {
            _ = lchown(root + "/" + rel, policy.uid, gid)
        }
    }
}

final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.setCodeSigningRequirement(HelperIDs.clientRequirement)
        let uid = c.effectiveUserIdentifier
        guard uid != 0, let pw = getpwuid(uid) else { return false }
        let home = String(cString: pw.pointee.pw_dir)
        c.exportedInterface = NSXPCInterface(with: FreshenHelperProtocol.self)
        c.exportedObject = Service(policy: HelperPolicy(home: home, uid: uid))
        c.resume()
        Idle.touch()
        return true
    }
}

/// 闲 2 分钟就退出，下次有人连再由系统拉起来。
enum Idle {
    static var last = Date()
    static func touch() { DispatchQueue.main.async { last = Date() } }
}

let delegate = Listener()
let listener = NSXPCListener(machServiceName: HelperIDs.machService)
listener.delegate = delegate
listener.resume()
Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
    if Date().timeIntervalSince(Idle.last) > 120 { exit(0) }
}
RunLoop.main.run()
