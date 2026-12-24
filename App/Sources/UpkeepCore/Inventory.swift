import Foundation

/// 并行填的定长格子（每个下标只写一次）
final class Slots<T>: @unchecked Sendable {
    private var items: [T?]
    private let lock = NSLock()
    init(count: Int) { items = Array(repeating: nil, count: count) }
    func set(_ i: Int, _ v: T) { lock.lock(); items[i] = v; lock.unlock() }
    var values: [T] { lock.lock(); defer { lock.unlock() }; return items.compactMap { $0 } }
}

/// B1 清点：枚举本机 App，读出版本和更新来源标记。只读，不改任何东西。
public enum Inventory {
    public static var defaultRoots: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    public static func scan(roots: [URL] = defaultRoots, brewCasks: [String: String] = [:]) -> [InstalledApp] {
        var seen = Set<String>()
        var urls: [URL] = []
        for root in roots {
            for url in appBundles(in: root, depth: 2) where seen.insert(url.resolvingSymlinksInPath().path).inserted { urls.append(url) }
        }
        // 每个 App 要读 Info.plist、Frameworks 目录和本地化名，几百个 App 冷读要几秒（12-24 实测 2.4～7.5 秒）：分到各个核上同时读
        let slots = Slots<InstalledApp>(count: urls.count)
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            if let app = read(urls[i], brewCasks: brewCasks) { slots.set(i, app) }
        }
        return slots.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// /Applications 下一层 .app，再进一层普通文件夹（如 /Applications/Setapp、/Applications/Utilities）。
    static func appBundles(in dir: URL, depth: Int) -> [URL] {
        let fm = FileManager.default
        guard depth > 0, let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for item in items {
            if item.pathExtension == "app" { out.append(item); continue }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue, depth > 1 {
                out += appBundles(in: item, depth: depth - 1)
            }
        }
        return out
    }

    public static func read(_ url: URL, brewCasks: [String: String] = [:]) -> InstalledApp? {
        let contents = url.appendingPathComponent("Contents")
        guard let data = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }
        let build = (plist["CFBundleVersion"] as? String) ?? ""
        let short = (plist["CFBundleShortVersionString"] as? String) ?? build
        let name = url.deletingPathExtension().lastPathComponent
        let fm = FileManager.default

        var h = InstalledApp.Hints()
        h.isAppStore = fm.fileExists(atPath: contents.appendingPathComponent("_MASReceipt/receipt").path)
        h.isSetapp = url.path.contains("/Setapp/") || bundleID.hasSuffix("-setapp")
        h.isApple = bundleID.hasPrefix("com.apple.")
        h.sparkleFeed = (plist["SUFeedURL"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        h.sparkleEDKey = plist["SUPublicEDKey"] as? String
        let frameworks = (try? fm.contentsOfDirectory(atPath: contents.appendingPathComponent("Frameworks").path)) ?? []
        h.hasSparkleFramework = frameworks.contains { $0.hasPrefix("Sparkle") }
        h.isElectron = frameworks.contains("Electron Framework.framework")
        if let yml = try? String(contentsOf: contents.appendingPathComponent("Resources/app-update.yml"), encoding: .utf8) {
            h.electronUpdateYML = yml
        }
        h.ownUpdater = Self.ownUpdater(frameworks: frameworks, plist: plist, hasYML: h.electronUpdateYML != nil)
        if Self.isWebApp(bundleID: bundleID, path: url.path) { h.isWebApp = true }
        // 有些 App 把 Sparkle 源写在用户偏好里，不在 Info.plist
        if h.sparkleFeed == nil, h.hasSparkleFramework,
           let feed = UserDefaults(suiteName: bundleID)?.string(forKey: "SUFeedURL"), !feed.isEmpty {
            h.sparkleFeed = feed
        }
        // 只认 brew 默认装到的位置，别的目录里同名 App 不算 brew 管（否则会误升级真正那份）
        let parent = url.deletingLastPathComponent().path
        if parent == "/Applications" || parent == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path {
            h.brewCask = brewCasks[url.lastPathComponent.lowercased()]
        }

        return InstalledApp(path: url.path, name: name, bundleID: bundleID, version: short, build: build,
                            minimumSystem: plist["LSMinimumSystemVersion"] as? String, hints: h,
                            localizedName: Self.localizedName(contents: contents, fileName: name))
    }

    /// App 包里带着的更新器。只说明「它自己会更新」，地址读不到的时候才用得上。
    static func ownUpdater(frameworks: [String], plist: [String: Any], hasYML: Bool) -> String? {
        if frameworks.contains(where: { $0.hasPrefix("Sparkle") }) { return "Sparkle" }
        // Electron 打包默认都带 Squirrel.framework，不说明它会自己更新；要有 app-update.yml 才算
        let electron = frameworks.contains { $0.hasPrefix("Electron Framework") }
        if hasYML || (!electron && frameworks.contains(where: { $0.hasPrefix("Squirrel") })) { return "Squirrel" }
        if frameworks.contains(where: { $0.hasPrefix("KeystoneRegistration") }) || plist["KSProductID"] != nil || plist["GoogleUpdateIdentifier"] != nil { return "Keystone" }
        if frameworks.contains(where: { $0.hasPrefix("DevMateKit") }) { return "DevMate" }
        if let f = frameworks.first(where: { let l = $0.lowercased(); return l.contains("autoupdate") || l.contains("updater") }) {
            return (f as NSString).deletingPathExtension
        }
        return nil
    }

    /// 浏览器「安装为 App」生成的壳，和 Claude 桌面端生成的页面 App：没有自己的版本，跟着网页走。
    static func isWebApp(bundleID: String, path: String) -> Bool {
        let id = bundleID.lowercased()
        let browsers = ["com.google.chrome", "com.microsoft.edgemac", "com.brave.browser", "com.vivaldi.vivaldi", "org.chromium.chromium",
                        "company.thebrowser.browser", "com.operasoftware.opera", "com.apple.safari.webapp"]
        if browsers.contains(where: { id.hasPrefix($0) && (id.contains(".app.") || id.contains(".webapp.")) }) { return true }
        if id.hasPrefix("com.apple.safari.webapp") || id.contains(".artifact-app.") { return true }
        return path.contains(" Apps.localized/") || path.contains("/Claude Apps/")
    }

    /// 按界面语言取 App 自带的本地化名（lproj 里 InfoPlist.strings 的 CFBundleDisplayName / CFBundleName）。
    /// 不用 Bundle(url:)：它按路径缓存，App 更新后读到的还是旧的。
    static func localizedName(contents: URL, fileName: String, preferences: [String] = Locale.preferredLanguages) -> String? {
        let res = contents.appendingPathComponent("Resources")
        let lprojs = ((try? FileManager.default.contentsOfDirectory(atPath: res.path)) ?? [])
            .filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }
        guard !lprojs.isEmpty else { return nil }
        // 一定要带 forPreferences：不带时按常新自己的开发语言（英文）挑，中文系统也会拿到英文名（12-08 实测）
        for loc in Bundle.preferredLocalizations(from: lprojs, forPreferences: preferences) {
            let dir = res.appendingPathComponent(loc + ".lproj")
            let dict = (NSDictionary(contentsOf: dir.appendingPathComponent("InfoPlist.strings")) as? [String: Any])
                ?? (NSDictionary(contentsOf: dir.appendingPathComponent("InfoPlist.loctable")) as? [String: [String: Any]])?[loc]
            for key in ["CFBundleDisplayName", "CFBundleName"] {
                if let v = (dict?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                    return v.caseInsensitiveCompare(fileName) == .orderedSame ? nil : v
                }
            }
            return nil
        }
        return nil
    }
}
