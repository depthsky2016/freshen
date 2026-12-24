import Foundation

/// 系统设置「登录时打开」那张名单，用系统公开的旧接口（LSSharedFileList）读、移除、放回。
/// 12-24 在 macOS 27.3 上用自造的 App 实测：不需要任何授权；移除后那个 App 自己读到的状态变成「没登记」，放回后变回「已打开」。
/// 接口标了废弃，所以按名字现取：哪一版系统真拿掉了，这里返回空，页面退回带用户去系统设置。
/// 不直接写成 Swift 调用还有一个原因：放回时要传的两个常量不是真对象，Swift 去持有它会崩。
public enum LoginItems {
    public struct Entry: Hashable, Sendable {
        public let path: String; public let bundleID: String
        public init(path: String, bundleID: String) { self.path = path; self.bundleID = bundleID }
    }

    private typealias P = UnsafeRawPointer
    private typealias Create = @convention(c) (P?, P, P?) -> P?
    private typealias Snapshot = @convention(c) (P, UnsafeMutablePointer<UInt32>) -> P?
    private typealias Resolve = @convention(c) (P, UInt32, P?) -> P?
    private typealias Remove = @convention(c) (P, P) -> Int32
    private typealias Insert = @convention(c) (P, P, P?, P?, P, P?, P?) -> P?

    private struct API {
        let list: P; let snapshot: Snapshot, resolve: Resolve, remove: Remove, insert: Insert; let last: P
        init?() {
            guard let h = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW),
                  let c = dlsym(h, "LSSharedFileListCreate"), let s = dlsym(h, "LSSharedFileListCopySnapshot"), let r = dlsym(h, "LSSharedFileListItemCopyResolvedURL"),
                  let d = dlsym(h, "LSSharedFileListItemRemove"), let i = dlsym(h, "LSSharedFileListInsertItemURL"),
                  let kind = dlsym(h, "kLSSharedFileListSessionLoginItems")?.load(as: P?.self), let last = dlsym(h, "kLSSharedFileListItemLast")?.load(as: P?.self),
                  let l = unsafeBitCast(c, to: Create.self)(nil, kind, nil) else { return nil }
            list = l; self.last = last
            snapshot = unsafeBitCast(s, to: Snapshot.self); resolve = unsafeBitCast(r, to: Resolve.self)
            remove = unsafeBitCast(d, to: Remove.self); insert = unsafeBitCast(i, to: Insert.self)
        }
        func release() { Unmanaged<AnyObject>.fromOpaque(list).release() }

        /// 名单里的每一条；body 里用完就放
        func each(_ body: (P, String) -> Void) -> Bool {
            var seed: UInt32 = 0
            guard let raw = snapshot(list, &seed) else { return false }
            let a = Unmanaged<CFArray>.fromOpaque(raw).takeRetainedValue()
            for n in 0..<CFArrayGetCount(a) {
                // 1 | 2：不弹框、不去挂载外接盘
                guard let item = CFArrayGetValueAtIndex(a, n), let u = resolve(item, 3, nil) else { continue }
                body(item, (Unmanaged<CFURL>.fromOpaque(u).takeRetainedValue() as URL).path)
            }
            return true
        }
    }

    private static let lock = NSLock()
    private static func with<T>(_ body: (API) -> T?) -> T? {
        lock.lock(); defer { lock.unlock() }
        guard let api = API() else { return nil }
        defer { api.release() }
        return body(api)
    }

    static func bundleID(_ path: String) -> String? {
        (NSDictionary(contentsOfFile: path + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// 名单读不到返回 nil，空名单返回空数组
    public static func all() -> [Entry]? {
        with { api in
            var out: [Entry] = []
            return api.each({ _, p in if let id = bundleID(p) { out.append(Entry(path: p, bundleID: id)) } }) ? out : nil
        }
    }

    /// 移除这个 App。同一个 App 登记了两份（两个位置）时一起移除：留着一份，开机照样会起
    public static func remove(path: String?, bundleID id: String) -> Bool {
        with { api in
            var n = 0, bad = false
            _ = api.each { item, p in
                guard p == path || (!id.isEmpty && bundleID(p) == id) else { return }
                if api.remove(api.list, item) == 0 { n += 1 } else { bad = true }
            }
            return n > 0 && !bad
        } ?? false
    }

    public static func add(path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        if all()?.contains(where: { $0.path == path }) == true { return true }
        return with { api in
            let u = URL(fileURLWithPath: path) as CFURL
            guard let r = api.insert(api.list, api.last, nil, nil, Unmanaged.passUnretained(u).toOpaque(), nil, nil) else { return false }
            Unmanaged<AnyObject>.fromOpaque(r).release()
            return true
        } ?? false
    }
}
