import XCTest
@testable import UpkeepCore
@testable import HelperShared

final class AddonsTests: XCTestCase {
    var root = ""
    let fm = FileManager.default
    override func setUp() { root = NSTemporaryDirectory() + "addons-" + UUID().uuidString; try? fm.createDirectory(atPath: root + "/home", withIntermediateDirectories: true) }
    override func tearDown() { try? fm.removeItem(atPath: root) }

    func make(_ p: String, plist: [String: Any]? = nil) {
        let f = root + p
        try? fm.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if let plist { (plist as NSDictionary).write(toFile: f, atomically: true) } else { fm.createFile(atPath: f, contents: Data("x".utf8)) }
    }
    func probe(_ signs: [String: Addons.Signature], here: Set<String> = [], knows: Set<String> = [], teams: [String: String] = [:], major: Int = 27) -> Addons.Probe {
        var p = Addons.Probe()
        p.root = root; p.home = root + "/home"; p.major = major
        p.exists = { here.contains($0) }; p.knows = { knows.contains($0) }
        p.sign = { signs[($0 as NSString).lastPathComponent] ?? .init() }; p.teams = { _ in teams }; p.receipt = { _ in [] }; p.loads = { _ in true }
        return p
    }

    func testSystemExtensionsFollowTheirApp() {
        func e(_ id: String, _ app: String, _ state: String = "activated_enabled") -> [String: Any] {
            ["identifier": id, "teamID": "T", "state": state, "originPath": "/Applications/\(app).app/Contents/Library/SystemExtensions/\(id).systemextension", "categories": ["com.apple.system_extension.network_extension"]]
        }
        make("/Library/SystemExtensions/db.plist", plist: ["extensions": [e("a.b.gone.net", "Gone VPN"), e("a.b.gone.net2", "Gone VPN"), e("a.b.here.net", "Here"), e("com.x.moved.net", "Moved"), e("a.b.off.net", "Off", "activated_disabled")]])
        let o = Addons.overview(installed: [("com.x.moved", "/Applications/Sub/Moved.app")], probe: probe([:], here: ["/Applications/Here.app"]))
        XCTAssertEqual(o.settings.map(\.name), ["Gone VPN"])
        XCTAssertEqual(o.settings.first?.items.count, 2)
        XCTAssertEqual(Set(o.stay.compactMap(\.app)), ["/Applications/Here.app", "/Applications/Sub/Moved.app"], "换了位置的不算删了")
        XCTAssertTrue(o.clear.isEmpty, "系统扩展常新拿不掉")
    }

    func testHelperGoneOnlyWithEvidence() {
        for f in ["com.a.Gone-setapp.helper", "com.b.known.helper", "com.c.mystery.helper", "com.d.mate.helper", "com.d.OtherThing.helper", "io.fuse.broker"] { make("/Library/PrivilegedHelperTools/" + f) }
        make("/Library/LaunchDaemons/com.a.Gone-setapp.helper.plist", plist: ["Label": "com.a.Gone-setapp.helper", "ProgramArguments": [root + "/Library/PrivilegedHelperTools/com.a.Gone-setapp.helper"]])
        let o = Addons.overview(installed: [("com.d.shop", "/Applications/Other.app")], probe: probe([
            "com.a.Gone-setapp.helper": .init(id: "com.a.Gone-setapp.helper", team: "A", clients: ["com.a.Gone-setapp"]),
            "com.b.known.helper": .init(id: "com.b.known.helper", team: "B", clients: ["com.b.known"]),
            "com.c.mystery.helper": .init(id: "com.c.mystery.helper", team: "C"),
            "com.d.mate.helper": .init(id: "com.d.mate.helper", team: "D"),
            "com.d.OtherThing.helper": .init(id: "com.d.OtherThing.helper", team: "D"),
            "io.fuse.broker": .init(id: "io.fuse.broker", team: "F", clients: ["io.fuse.app.xpcservice.installer"])], knows: ["com.b.known"], teams: ["/Applications/Other.app": "D"]))
        XCTAssertEqual(o.clear.map(\.name), ["Gone"])
        XCTAssertEqual(o.clear.first?.items.first?.plists.count, 1, "启动文件要一起拿掉")
        XCTAssertEqual(o.clear.first?.items.first?.labels, ["com.a.Gone-setapp.helper"])
        XCTAssertEqual(o.ask.map(\.name), ["Fuse", "Mate", "Mystery"], "没有证据的不说删了；写的不是 App 的（macFUSE）也不算证据")
        XCTAssertEqual(o.ask[1].maker, "/Applications/Other.app", "同一家的另一个 App，不算它的")
        XCTAssertEqual(o.stay.count, 2)
    }

    func testDeadKindsAndUntouchables() {
        make("/Library/Internet Plug-Ins/Flash.plugin/Contents/x"); make("/Library/Internet Plug-Ins/readme.txt"); make("/Library/QuickLook/Old.qlgenerator/Contents/x")
        make("/Library/Extensions/Net.kext/Contents/x"); make("/Library/Security/SecurityAgentPlugins/Login.bundle/Contents/x"); make("/Library/Audio/Plug-Ins/HAL/com.apple.thing.driver/x")
        let o = Addons.overview(installed: [], probe: probe([:]))
        XCTAssertEqual(o.clear.map(\.name), ["Flash", "Old"])
        XCTAssertEqual(o.ask.map(\.name), ["Login", "Net"])
        XCTAssertEqual(o.ask.map { $0.items.allSatisfy(\.removable) }, [false, true], "登录窗口插件不给拿")
        var intel = probe([:]); intel.loads = { _ in false }
        XCTAssertEqual(Addons.overview(installed: [], probe: intel).clear.map(\.name), ["Flash", "Net", "Old"], "这块芯片跑不了的驱动等于没用")
        XCTAssertEqual(Addons.overview(installed: [], probe: probe([:], major: 14)).ask.map(\.name), ["Login", "Net", "Old"], "macOS 14 还在用快速查看插件")
    }

    func testKnownNamesAndReceipts() {
        for f in ["ByteviewAudioDevice.driver", "iShotAudioPlugin.driver", "BlackHole2ch.driver", "Omi.driver", "Left.driver"] { make("/Library/Audio/Plug-Ins/HAL/" + f + "/Contents/x") }
        make("/Library/PrivilegedHelperTools/com.youqu.todesk.helper")
        var p = probe(["ByteviewAudioDevice.driver": .init(id: "shaonge.ByteviewAudioPlugin", team: "Z"), "iShotAudioPlugin.driver": .init(id: "audio.existential.iShotAudioPlugin", team: "I"),
                       "BlackHole2ch.driver": .init(id: "audio.existential.BlackHole2ch", team: "E"), "Omi.driver": .init(id: "x.y.omi", team: "O", company: "Omi Studio"), "Left.driver": .init(id: "x.y.left", team: "L"),
                       "com.youqu.todesk.helper": .init(id: "com.youqu.todesk.helper", team: "T")], teams: ["/Applications/iDock.app": "I", "/Applications/iShot.app": "I"])
        p.receipt = { $0.hasSuffix("Left.driver") ? ["Left Pro.app"] : [] }
        let o = Addons.overview(installed: [("com.electron.lark", "/Applications/Lark.app"), ("cn.b.idock", "/Applications/iDock.app"), ("cn.b.ishot", "/Applications/iShot.app")], probe: p)
        XCTAssertEqual(Set(o.stay.compactMap(\.app)), ["/Applications/Lark.app", "/Applications/iShot.app"], "代号认得出，同一家的不混")
        XCTAssertEqual(Set(o.clear.map(\.name)), ["ToDesk", "Left Pro"], "收据写的 App 不在了")
        XCTAssertEqual(o.ask.map(\.name), ["BlackHole", "Omi"])
        XCTAssertNotNil(o.ask[0].about); XCTAssertEqual(o.ask[1].company, "Omi Studio")
        XCTAssertEqual(Addons.company("Developer ID Application: Dr.Buho (HK) Inc. (S7F733N4B5)"), "Dr.Buho (HK) Inc.")
        XCTAssertNil(Addons.company("Apple Development: someone (X)"), "个人的名字不摆出来")
        XCTAssertEqual(Addons.topApps(["Applications/A.app", "Applications/A.app/Contents/B.app", "Library/X/C.app"]), ["A.app"])
        XCTAssertTrue(ExtensionSheet.network.url.absoluteString.hasSuffix("com.apple.system_extension.network_extension.extension-point"))
    }

    func testRules() {
        let home = "/Users/x", b = PluginOps.box + "/" + UUID().uuidString
        func ok(_ o: PrivOp) -> Bool { PluginOps.check(o, home: home) == nil }
        XCTAssertTrue(ok(.stow("/Library/Audio/Plug-Ins/HAL/A.driver", b)))
        XCTAssertTrue(ok(.stow("/Users/x/Library/QuickLook/A.qlgenerator", b)))
        for p in ["/Library/Security/SecurityAgentPlugins/A.bundle", "/System/Library/Extensions/A.kext", "/etc/sudoers", "/Library/LaunchDaemons/../../etc/x", "/Library/LaunchDaemons/..", "/Library/LaunchDaemons/com.apple.x.plist", "/Library/LaunchDaemons/" + HelperIDs.machService + ".plist", "/Users/ab/Library/QuickLook/A"] {
            XCTAssertFalse(ok(.stow(p, b)), p); XCTAssertFalse(ok(.unstow(b, p)), p)
        }
        for x in ["/", PluginOps.box, PluginOps.box + "/..", PluginOps.box + "/a", b + "/x"] { XCTAssertFalse(ok(.purge(x)), x) }
        XCTAssertFalse(ok(.stopJob("com.apple.x"))); XCTAssertFalse(ok(.stopJob("a;rm"))); XCTAssertFalse(ok(.stopJob("com.openssh.sshd")))
        let all: [PrivOp] = [.stow("/Library/QuickLook/a", b), .unstow(b, "/Library/QuickLook/a"), .purge(b), .stopJob("a.b.c")]
        for o in all {
            XCTAssertEqual(PrivOp(wire: o.wire), o)
            XCTAssertNotNil(HelperPolicy(home: home, uid: 501).check(o), "常驻的小助手一律不接")
        }
    }

    /// 拼出来的命令真跑一遍（在临时文件夹里，不提权）：挪走、位置照原样、放回后一模一样；已有同名的不盖
    func testShellMovesAndPutsBack() throws {
        let src = root + "/L/it's a.driver", box = root + "/box"
        make("/L/it's a.driver/Contents/x")
        func sh(_ o: PrivOp) -> Int32 { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", o.shell(user: "x")]; try? p.run(); p.waitUntilExit(); return p.terminationStatus }
        XCTAssertEqual(sh(.stow(src, box)), 0)
        XCTAssertFalse(fm.fileExists(atPath: src)); XCTAssertTrue(fm.fileExists(atPath: box + src + "/Contents/x"))
        XCTAssertEqual(sh(.unstow(box, src)), 0)
        XCTAssertTrue(fm.fileExists(atPath: src + "/Contents/x")); XCTAssertFalse(fm.fileExists(atPath: box + src))
        XCTAssertEqual(sh(.stopJob("no.such.job")), 0, "没在跑的不算失败")
    }

    func testBrowserExtensions() throws {
        let d = "/support/Google/Chrome/Default", id = String(repeating: "a", count: 32), off = String(repeating: "b", count: 32), some = String(repeating: "c", count: 32)
        func json(_ p: String, _ o: Any) { make(p); try? JSONSerialization.data(withJSONObject: o).write(to: URL(fileURLWithPath: root + p)) }
        json("\(d)/Extensions/\(id)/1.9_0/manifest.json", ["name": "old"])
        json("\(d)/Extensions/\(id)/1.10_0/manifest.json", ["name": "__MSG_AppName__", "default_locale": "en", "host_permissions": ["<all_urls>"], "icons": ["16": "a.png", "128": "/b.png"]])
        json("\(d)/Extensions/\(id)/1.10_0/_locales/zh_CN/messages.json", ["appname": ["message": "翻译 - 最好用的翻译"]])
        json("\(d)/Extensions/\(off)/1/manifest.json", ["name": "Off"])
        json("\(d)/Extensions/\(some)/1/manifest.json", ["name": "Some", "host_permissions": ["https://a.com/*"]])
        json("\(d)/Secure Preferences", ["extensions": ["settings": [off: ["disable_reasons": [1]], id: ["location": 1]]]])
        let r = BrowserAddons.read(installed: ["com.google.Chrome"], support: root + "/support", languages: ["zh-Hans-CN"])
        XCTAssertEqual(r.first?.items.map(\.name), ["翻译", "Some"])
        XCTAssertEqual(r.first?.watching, 1)
        XCTAssertEqual(r.first?.items.first?.icon?.hasSuffix("1.10_0/b.png"), true)
        XCTAssertTrue(BrowserAddons.read(installed: [], support: root + "/support").isEmpty)
    }

    /// 只读本机，打印出来人看：UPKEEP_REAL_ADDONS=1
    func testThisMac() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["UPKEEP_REAL_ADDONS"] == nil)
        let apps = Inventory.scan().map { (bundleID: $0.bundleID, path: $0.path) }, t = Date()
        let o = Addons.overview(installed: apps)
        var log = ""; func print(_ a: Any...) { log += a.map { "\($0)" }.joined(separator: " ") + "\n" }
        defer { try? log.write(toFile: NSTemporaryDirectory() + "upkeep-addons.txt", atomically: true, encoding: .utf8) }
        print("用时", Date().timeIntervalSince(t), "App", apps.count)
        for (n, l) in [("可拿掉", o.clear), ("去设置", o.settings), ("说不准", o.ask), ("在用", o.stay)] { for w in l { print("【\(n)】", w.why.rawValue, w.name, w.company ?? "", w.about ?? "", w.maker ?? "", w.kinds.map(\.rawValue), w.items.map { $0.system ? $0.label + "=" + ($0.shown ?? "?") : ($0.path as NSString).lastPathComponent + ($0.plists.isEmpty ? "" : "+\($0.plists.count)") }) } }
        for b in BrowserAddons.read(installed: Set(apps.map(\.bundleID))) { print("【浏览器】", b.bundleID, b.items.count, b.watching, b.items.map(\.name)) }
    }
}
