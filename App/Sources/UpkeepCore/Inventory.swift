import Foundation

/// B1 清点：枚举本机 App，读出版本和更新来源标记。只读，不改任何东西。
public enum Inventory {
    public static var defaultRoots: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    public static func scan(roots: [URL] = defaultRoots, brewCasks: [String: String] = [:]) -> [InstalledApp] {
        var seen = Set<String>()
        var out: [InstalledApp] = []
        for root in roots {
            for url in appBundles(in: root, depth: 2) {
                let path = url.resolvingSymlinksInPath().path
                guard seen.insert(path).inserted, let app = read(url, brewCasks: brewCasks) else { continue }
                out.append(app)
            }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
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
                            minimumSystem: plist["LSMinimumSystemVersion"] as? String, hints: h)
    }
}
