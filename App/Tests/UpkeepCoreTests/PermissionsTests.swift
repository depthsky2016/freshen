import XCTest
import SQLite3
@testable import UpkeepCore

/// 权限底座：读系统权限库、把登记归到 App 名下、收回时发哪些重置命令。
final class PermissionsTests: XCTestCase {
    /// 造一个和系统权限库同表结构的临时库
    func makeDB(_ rows: [(String, String, Int, Int)]) throws -> String {
        let path = NSTemporaryDirectory() + "tcc-\(UUID().uuidString).db"
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE access (service TEXT, client TEXT, client_type INTEGER, auth_value INTEGER, auth_reason INTEGER, last_modified INTEGER)", nil, nil, nil), SQLITE_OK)
        for r in rows {
            let sql = "INSERT INTO access VALUES ('\(r.0)', '\(r.1)', \(r.2), \(r.3), 4, 1766000000)"
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        }
        addTeardownBlock { try? FileManager.default.removeItem(atPath: path) }
        return path
    }

    func testReadMapsServicesAndSkipsUnknown() throws {
        let db = try makeDB([
            ("kTCCServiceScreenCapture", "com.a.app", 0, 2),
            ("kTCCServiceAccessibility", "com.a.app", 0, 0),
            ("kTCCServicePostEvent", "/usr/local/bin/tool", 1, 2),
            ("kTCCServiceDeveloperTool", "com.apple.Terminal", 0, 2),     // 不管的服务
        ])
        guard case .ok(let e) = PermissionStore.read(path: db) else { return XCTFail("应该读得到") }
        XCTAssertEqual(e.count, 3)
        XCTAssertEqual(e[0], PermissionEntry(capability: .screen, client: .bundle("com.a.app"), allowed: true, modified: Date(timeIntervalSince1970: 1766000000)))
        XCTAssertFalse(e[1].allowed)
        XCTAssertEqual(e[2].capability, .control)
        XCTAssertEqual(e[2].client, .path("/usr/local/bin/tool"))
    }

    func testMissingDatabaseIsUnavailableNotNeedsAccess() {
        XCTAssertEqual(PermissionStore.read(path: "/nonexistent/TCC.db"), .unavailable("no database"))
        XCTAssertTrue(PermissionStore.denied(SQLITE_AUTH))
        XCTAssertFalse(PermissionStore.denied(SQLITE_CORRUPT))
    }

    /// 旧系统：系统库读四项，用户库读麦克风和摄像头；新系统用户库不在，那两项不算读得到
    func testSnapshotMergesBothLibraries() throws {
        let sys = try makeDB([("kTCCServiceScreenCapture", "com.a.app", 0, 2), ("kTCCServiceMicrophone", "com.stray", 0, 2)])
        let user = try makeDB([("kTCCServiceMicrophone", "com.a.app", 0, 2), ("kTCCServiceCamera", "com.a.app", 0, 0)])
        let old = PermissionStore.snapshot(systemDB: sys, userDB: user)
        XCTAssertEqual(old.readable, Set(Capability.allCases))
        XCTAssertEqual(old.entries.count, 3)        // 系统库里串进来的麦克风不算
        XCTAssertFalse(old.needsAccess)

        let new = PermissionStore.snapshot(systemDB: sys, userDB: "/nonexistent/TCC.db")
        XCTAssertEqual(new.readable, Capability.systemLevel)
        XCTAssertEqual(new.entries.map(\.capability), [.screen])
    }

    func testTopApp() {
        XCTAssertEqual(PermissionStore.topApp("/Applications/A.app/Contents/Frameworks/A Helper.app"), "/Applications/A.app")
        XCTAssertEqual(PermissionStore.topApp("/Applications/A.app/Contents/MacOS/a"), "/Applications/A.app")
        XCTAssertEqual(PermissionStore.topApp("/Applications/Setapp/B.app"), "/Applications/Setapp/B.app")
        XCTAssertNil(PermissionStore.topApp("/opt/homebrew/bin/node"))
    }

    func testOverviewAttributesEntries() {
        let e: [PermissionEntry] = [
            .init(capability: .screen, client: .bundle("com.a.app"), allowed: true),
            .init(capability: .control, client: .bundle("com.a.app.helper"), allowed: true),          // 系统定位到主 App 里的帮手
            .init(capability: .allFiles, client: .bundle("com.a.app"), allowed: false),
            .init(capability: .allFiles, client: .bundle("com.apple.Terminal"), allowed: true),       // 不在清单里，系统找得到
            .init(capability: .control, client: .bundle("ai.b.mac-helper"), allowed: true),           // 系统找不到，标识是已装 App 加一段
            .init(capability: .keyboard, client: .path("/Applications/A.app/Contents/MacOS/agent"), allowed: true),
            .init(capability: .control, client: .path("/bin/bash"), allowed: true),
            .init(capability: .control, client: .path("/opt/old/node"), allowed: true),               // 文件没了
            .init(capability: .screen, client: .bundle("im.gone.app"), allowed: true),                // App 删了
        ]
        let located = ["com.a.app.helper": "/Applications/A.app/Contents/Frameworks/A Helper.app",
                       "com.apple.Terminal": "/System/Applications/Utilities/Terminal.app"]
        let present: Set<String> = ["/Applications/A.app/Contents/MacOS/agent", "/bin/bash"]
        let o = PermissionStore.overview(
            snapshot: .init(entries: e, readable: Capability.systemLevel),
            installed: [("com.a.app", "/Applications/A.app"), ("ai.b.mac", "/Applications/B.app"), ("com.c.app", "/Applications/C.app")],
            declared: ["/Applications/C.app": [.microphone, .camera], "/Applications/A.app": [.microphone, .screen]],
            locate: { located[$0] }, exists: { present.contains($0) })

        let a = try! XCTUnwrap(o.apps["/Applications/A.app"])
        XCTAssertEqual(a.held, [.screen, .control, .keyboard])
        XCTAssertEqual(a.off, [.allFiles])
        XCTAssertEqual(a.declared, [.microphone])                 // 读得到的那几项不看声明
        XCTAssertEqual(a.bundleClients, ["com.a.app", "com.a.app.helper"])
        XCTAssertEqual(a.heldOrdered, [.screen, .control, .keyboard])
        XCTAssertEqual(o.apps["/System/Applications/Utilities/Terminal.app"]?.held, [.allFiles])
        XCTAssertEqual(o.apps["/Applications/B.app"]?.held, [.control])
        XCTAssertEqual(o.apps["/Applications/B.app"]?.bundleClients, ["ai.b.mac", "ai.b.mac-helper"])
        XCTAssertEqual(o.apps["/Applications/C.app"]?.declared, [.microphone, .camera])
        XCTAssertEqual(o.apps["/Applications/C.app"]?.held, [])
        XCTAssertEqual(o.tools, ["/bin/bash": [.control]])
        XCTAssertEqual(o.gone, ["node": [.control], "im.gone.app": [.screen]])
        XCTAssertEqual(o.readable, Capability.systemLevel)
    }

    /// 主 App 开着、帮手关着：算开着，不重复算成关着
    func testAllowedWinsOverDeniedForSameCapability() {
        let o = PermissionStore.overview(
            snapshot: .init(entries: [.init(capability: .screen, client: .bundle("com.a.app"), allowed: true),
                                      .init(capability: .screen, client: .bundle("com.a.app.helper"), allowed: false)],
                            readable: Capability.systemLevel),
            installed: [("com.a.app", "/Applications/A.app")])
        XCTAssertEqual(o.apps["/Applications/A.app"]?.held, [.screen])
        XCTAssertEqual(o.apps["/Applications/A.app"]?.off, [])
    }

    func testRevokeResetsEveryServiceForEveryClient() {
        var calls: [[String]] = []
        let failed = PermissionStore.revoke([.control, .screen], clients: ["com.a.app", "com.a.app.helper"]) { exe, args in
            XCTAssertEqual(exe, "/usr/bin/tccutil")
            calls.append(args)
            return args.last != "com.a.app.helper" || args[1] != "PostEvent"
        }
        XCTAssertEqual(calls, [
            ["reset", "ScreenCapture", "com.a.app"], ["reset", "Accessibility", "com.a.app"], ["reset", "PostEvent", "com.a.app"],
            ["reset", "ScreenCapture", "com.a.app.helper"], ["reset", "Accessibility", "com.a.app.helper"], ["reset", "PostEvent", "com.a.app.helper"],
        ])
        XCTAssertEqual(failed, 1)
    }

    func testEveryCapabilityRoundTripsItsServices() {
        for c in Capability.allCases {
            XCTAssertFalse(c.tccServices.isEmpty)
            for s in c.tccServices { XCTAssertEqual(Capability.from(service: "kTCCService" + s), c) }
            XCTAssertTrue(c.settingsURL.absoluteString.hasPrefix("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_"))
        }
        XCTAssertEqual(Set(Capability.ordered), Set(Capability.allCases))
    }

    // MARK: 卸载时一并收回、收回记录（0.9.0）

    func testBundleIDsInAppFindsHelpersButNotResources() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("upk-perm-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        func make(_ rel: String, _ id: String) throws {
            let c = root.appendingPathComponent(rel).appendingPathComponent("Contents")
            try fm.createDirectory(at: c, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0).write(to: c.appendingPathComponent("Info.plist"))
        }
        try make("X.app", "com.x.main")
        try make("X.app/Contents/Frameworks/X Helper.app", "com.x.main.helper")
        try make("X.app/Contents/Library/LoginItems/Launcher.app", "com.x.launcher")
        try make("X.app/Contents/XPCServices/Worker.xpc", "com.x.worker")
        try make("X.app/Contents/Frameworks/Y.framework/Versions/A/Helpers/Deep Helper.app", "com.x.deep")
        // 资源目录里带的别人的 App 不算它的帮手
        try make("X.app/Contents/Resources/Bundled.app", "com.other.bundled")
        XCTAssertEqual(PermissionStore.bundleIDs(inApp: root.appendingPathComponent("X.app").path),
                       ["com.x.main", "com.x.main.helper", "com.x.launcher", "com.x.worker", "com.x.deep"])
        XCTAssertTrue(PermissionStore.bundleIDs(inApp: root.appendingPathComponent("Missing.app").path).isEmpty)
    }

    func testResetAllRunsOncePerClient() {
        var calls: [[String]] = []
        let ok = PermissionStore.resetAll(clients: ["com.b", "com.a"]) { exe, args in calls.append([exe] + args); return args.last == "com.a" }
        XCTAssertTrue(ok)
        XCTAssertEqual(calls, [["/usr/bin/tccutil", "reset", "All", "com.a"], ["/usr/bin/tccutil", "reset", "All", "com.b"]])
        XCTAssertFalse(PermissionStore.resetAll(clients: ["com.x"]) { _, _ in false })
        XCTAssertFalse(PermissionStore.resetAll(clients: []) { _, _ in true })
    }

    func testPermissionLogKeepsNewestFirstAndSurvivesUnknownCapability() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("upk-revokes-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = PermissionLog(url: url)
        XCTAssertTrue(log.all().isEmpty)
        log.add([RevokeEntry(appName: "A", bundleID: "com.a", path: "/Applications/A.app", caps: [.control, .screen], date: Date(timeIntervalSince1970: 1000))])
        log.add([RevokeEntry(appName: "B", bundleID: "com.b", path: "/Applications/B.app", caps: [.keyboard], date: Date(timeIntervalSince1970: 2000))])
        XCTAssertEqual(log.all().map(\.appName), ["B", "A"])
        XCTAssertEqual(log.all()[1].caps, [.screen, .control])
        // 以后多出新的权限种类：读到不认识的跳过，整份记录不能读坏
        let raw = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\"keyboard\"", with: "\"somethingNew\"")
        try raw.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(log.all().count, 2)
        XCTAssertEqual(log.all()[0].caps, [])
    }

    /// 真机：对专门造的探针 App 收回一次，再回读系统权限库确认登记没了。
    /// 只在 UPKEEP_REAL_REVOKE=<探针的标识> 时跑，而且只认 com.gatheon.permprobe 开头的标识，碰不到任何真实 App。
    func testRealRevokeRoundTrip() throws {
        guard let id = ProcessInfo.processInfo.environment["UPKEEP_REAL_REVOKE"], id.hasPrefix("com.gatheon.permprobe") else { throw XCTSkip("UPKEEP_REAL_REVOKE=<探针标识> 才跑") }
        func mine() throws -> [PermissionEntry] {
            guard case .ok(let all) = PermissionStore.read(path: PermissionStore.systemDB) else { throw XCTSkip("读不到系统权限库（终端要有完全磁盘访问）") }
            return all.filter { if case .bundle(let b) = $0.client { return b == id }; return false }
        }
        let before = try mine()
        XCTAssertFalse(before.isEmpty, "探针还没有登记")
        XCTAssertEqual(PermissionStore.revoke(Set(before.map(\.capability)), clients: [id]), 0)
        XCTAssertTrue(try mine().isEmpty, "收回后登记还在")
    }

    func testSystemNamesFollowSystemLanguageAndFallBackByKey() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("upk-names-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Localizable.loctable")
        let table: [String: Any] = [
            "LocProvenance": "not a language",
            "en": ["SCREENANDAUDIOCAPTURE": "Screen & System Audio Recording", "SCREEN_CAPTURE": "Screen Recording", "ACCESSIBILITY_APPS": "Accessibility",
                   "ALL_FILES": "Full Disk Access", "LISTEN_EVENT": "Input Monitoring", "MICROPHONE": "Microphone", "CAMERA": "Camera"],
            "zh_CN": ["SCREEN_CAPTURE": "屏幕录制", "ACCESSIBILITY_APPS": "无障碍", "ALL_FILES": "完全磁盘访问权限", "LISTEN_EVENT": "输入监控"],
        ]
        try PropertyListSerialization.data(fromPropertyList: table, format: .binary, options: 0).write(to: url)

        let zh = SystemNames.load(url: url, languages: ["zh-Hans-CN", "en-CN"])
        XCTAssertEqual(zh[.control], "无障碍")
        XCTAssertEqual(zh[.allFiles], "完全磁盘访问权限")
        XCTAssertEqual(zh[.screen], "屏幕录制", "旧系统没有新键时退到旧键")
        XCTAssertNil(zh[.microphone], "表里没有的不编")

        let new = ["ACCESSIBILITY_APPS": "无障碍", "ACCESSIBILITY": "系统与App保护覆盖", "ACCESSIBILITY_ROW_GLOBAL": "控制整台Mac和所有App"]
        XCTAssertEqual(SystemNames.names(in: new)[.control], "系统与App保护覆盖", "27.3 起能控制电脑的 App 在另一页")
        XCTAssertTrue(SystemNames.isList(new))
        XCTAssertFalse(SystemNames.isList(["ACCESSIBILITY_APPS": "辅助功能"]), "旧系统还是一排开关")

        let en = SystemNames.load(url: url, languages: ["en-US"])
        XCTAssertEqual(en[.screen], "Screen & System Audio Recording", "有新键时用新键")
        XCTAssertEqual(en[.keyboard], "Input Monitoring")

        XCTAssertTrue(SystemNames.load(url: dir.appendingPathComponent("nope.loctable"), languages: ["en"]).isEmpty)
        try Data("not a plist".utf8).write(to: url)
        XCTAssertTrue(SystemNames.load(url: url, languages: ["en"]).isEmpty)
    }

    // MARK: 给常新自己授权走哪套流程

    func testGrantLabelsComeFromSystemTableAndPickTheFlow() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("upk-grant-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Localizable.loctable")
        let table: [String: Any] = [
            // 27.3 起的表：有「绕过系统保护」这一套
            "zh_CN": ["ALL_FILES": "完全磁盘访问权限", "FDA_ASK_BYPASS": "绕过系统保护", "FDA_ASK_CHOOSE_FOLDERS": "选取文件夹", "BYPASS_APPROVAL_OK": "好",
                      "FDA_REVIEW_ALLOW": "打开完全磁盘访问", "ALL_FILES_FDA_WARNING_QUIT_NOW": "现在退出"],
            // 更早的表：只有开关
            "en": ["ALL_FILES": "Full Disk Access", "FDA_ASK_BYPASS": ""],
        ]
        try PropertyListSerialization.data(fromPropertyList: table, format: .binary, options: 0).write(to: url)

        let new = SystemNames.grantLabels(in: SystemNames.strings(url: url, languages: ["zh-Hans-CN"]))
        XCTAssertEqual(new, GrantLabels(bypass: "绕过系统保护", chooseFolders: "选取文件夹", ok: "好", turnOn: "打开完全磁盘访问", quitNow: "现在退出"))
        XCTAssertEqual(new.flow, .review, "表里有「绕过系统保护」的系统走新流程")

        let old = SystemNames.grantLabels(in: SystemNames.strings(url: url, languages: ["en-US"]))
        XCTAssertNil(old.bypass, "空串不算")
        XCTAssertEqual(old.flow, .toggle, "没有这一句的系统还是打开开关")

        XCTAssertEqual(SystemNames.grantLabels(in: [:]).flow, .toggle, "表读不到时按老办法，不编步骤")
        XCTAssertEqual(SystemNames.grantLabels(in: ["FDA_ASK_BYPASS": String(repeating: "长", count: 61)]).flow, .toggle, "不像按钮名的不用")
    }

    func testAppDisplayNameFollowsSystemLanguageLikeFinder() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("upk-name-\(UUID().uuidString)/Freshen.app")
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        for (lang, name) in [("zh-Hans", "常新"), ("en", "Freshen"), ("de", "Freshen")] {
            let dir = app.appendingPathComponent("Contents/Resources/\(lang).lproj")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try "\"CFBundleDisplayName\" = \"\(name)\";\n\"CFBundleName\" = \"\(name)\";\n".write(to: dir.appendingPathComponent("InfoPlist.strings"), atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(AppDisplayName.localized(appPath: app.path, languages: ["zh-Hans-CN", "en-CN"]), "常新", "中文系统的选择窗口里显示的是「常新」")
        XCTAssertEqual(AppDisplayName.localized(appPath: app.path, languages: ["de-DE"]), "Freshen")
        XCTAssertEqual(AppDisplayName.localized(appPath: app.path, languages: ["ja-JP"]), "Freshen", "没有这门语言时退到英文")
        XCTAssertNil(AppDisplayName.localized(appPath: "/nonexistent/X.app", languages: ["en"]), "读不到就交给调用方用文件名")
    }

    func testOnlyQuitFromSystemSettingsCountsForReopen() {
        XCTAssertTrue(GrantRelaunch.isSystemSettings(path: "/System/Applications/System Settings.app/Contents/MacOS/System Settings"))
        XCTAssertTrue(GrantRelaunch.isSystemSettings(path: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/MacOS/SecurityPrivacyExtension"))
        XCTAssertTrue(GrantRelaunch.isSystemSettings(path: "/System/Applications/System Preferences.app/Contents/MacOS/System Preferences"))
        // 用户自己退出、注销重启、活动监视器，都不重开
        XCTAssertFalse(GrantRelaunch.isSystemSettings(path: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"))
        XCTAssertFalse(GrantRelaunch.isSystemSettings(path: "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"))
        XCTAssertFalse(GrantRelaunch.isSystemSettings(path: "/System/Applications/Utilities/Activity Monitor.app/Contents/MacOS/Activity Monitor"))
        XCTAssertFalse(GrantRelaunch.isSystemSettings(path: "/usr/bin/osascript"))
        XCTAssertFalse(GrantRelaunch.isSystemSettings(path: ""))
    }

    // MARK: 授权小窗摆在哪

    func testGrantPanelSitsBesideSettingsWindowAndFallsBack() {
        let size = CGSize(width: 300, height: 140)
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
        // 系统设置在屏幕中间：右边放得下，贴右边，和窗口上半截对齐
        let mid = CGRect(x: 398, y: 150, width: 716, height: 700)
        let a = GrantPanelLayout.place(settings: mid, screen: screen, size: size)
        XCTAssertEqual(a.side, .right)
        XCTAssertEqual(a.origin.x, mid.maxX + 14)
        XCTAssertEqual(a.origin.y, mid.maxY - 150 - size.height)
        // 窗口靠着屏幕右边：换到左边
        let right = CGRect(x: 790, y: 150, width: 716, height: 700)
        let b = GrantPanelLayout.place(settings: right, screen: screen, size: size)
        XCTAssertEqual(b.side, .left)
        XCTAssertEqual(b.origin.x, right.minX - 14 - size.width)
        // 屏幕窄、窗口居中，两边都放不下：放到窗口下面，靠右半边
        let small = CGRect(x: 0, y: 0, width: 1100, height: 900)
        let c = GrantPanelLayout.place(settings: CGRect(x: 192, y: 300, width: 716, height: 560), screen: small, size: size)
        XCTAssertEqual(c.side, .below)
        XCTAssertEqual(c.origin.y, 300 - 14 - size.height)
        // 窗口把屏幕占满：放屏幕右下角，不指方向
        let d = GrantPanelLayout.place(settings: CGRect(x: 192, y: 20, width: 716, height: 870), screen: small, size: size)
        XCTAssertEqual(d.side, .free)
        XCTAssertEqual(d.origin, CGPoint(x: small.maxX - size.width - 24, y: 24))
        // 系统设置还没开出窗口：先放右下角
        XCTAssertEqual(GrantPanelLayout.place(settings: nil, screen: screen, size: size).side, .free)
        // 小窗永远整个在屏幕里
        for s in [mid, right, CGRect(x: -200, y: -300, width: 716, height: 700), CGRect(x: 900, y: 700, width: 716, height: 700)] {
            let r = GrantPanelLayout.place(settings: s, screen: screen, size: size)
            XCTAssertTrue(screen.contains(CGRect(origin: r.origin, size: size)), "\(s) → \(r.origin)")
        }
    }

    func testWindowFrameFlipsFromTopLeftToBottomLeftOrigin() {
        // 主屏高 1000：离顶 100、高 700 的窗口，底边离屏幕底 200
        XCTAssertEqual(GrantPanelLayout.flipped(CGRect(x: 50, y: 100, width: 716, height: 700), primaryHeight: 1000), CGRect(x: 50, y: 200, width: 716, height: 700))
    }

    func testSystemReadableIsFalseForMissingOrUnreadableDatabase() {
        XCTAssertFalse(PermissionStore.systemReadable(path: "/nonexistent/TCC.db"))
    }
}
