import Testing
import Foundation
@testable import UpkeepCore

@Test func loadsAddUpPerApp() {
    let a = [AppLoad.Proc(pid: 1, app: "/A.app", cpu: 0, bytes: 5), .init(pid: 2, app: "/A.app", cpu: 1_000_000_000, bytes: 5)]
    let b = [AppLoad.Proc(pid: 1, app: "/A.app", cpu: 2_000_000_000, bytes: 10), .init(pid: 2, app: "/A.app", cpu: 2_000_000_000, bytes: 20), .init(pid: 3, app: "/B.app", cpu: 9_000_000_000, bytes: 1)]
    let l = AppLoad.loads(a, b, seconds: 2)
    #expect(l.first == .init(app: "/A.app", cores: 1.5, bytes: 30, pids: [1, 2]))
    #expect(l.last?.cores == 0)   // 刚起来的没有前一次可比
}

@Test func systemJobsReadOnlyTheSecondSample() {
    let t = "Processes\nPID  %CPU COMMAND\n1  900.0 backupd\n\nProcesses\nPID  %CPU COMMAND\n301  40.0 mds_stores\n302  30.1 mdworker_shared\n0  80.0 kernel_task\n5  99.0 WindowServer\n"
    #expect(AppLoad.systemJobs(top: t) == [.spotlight])
}

@Test func liveSampleSeesAppsWithSaneNumbers() async {
    let r = await AppLoad.sample(seconds: 1)
    #expect(r.machine.memory > 0)
    #expect(r.loads.allSatisfy { $0.cores >= 0 && $0.cores <= Double(ProcessInfo.processInfo.processorCount) + 1 && $0.app.hasSuffix(".app") })
    if ProcessInfo.processInfo.environment["UPKEEP_LIVE_LOAD"] != nil { for l in r.loads.prefix(14) { print("load", l.app, String(format: "%.2f", l.cores), l.bytes / 1_000_000, "MB", l.pids.count) }; print("load", r.jobs, r.machine) }
}

@Test func leftoverNamesAreReadable() {
    #expect(StartupStore.readable("com.xiaomi.pcsuite.launcher") == "Xiaomi pcsuite")
    #expect(StartupStore.readable("com.adguard.pac") == "Adguard pac")
    #expect(StartupStore.readable("com.oldnotes.helper") == "Oldnotes")
    #expect(StartupStore.readable("/Library/LaunchAgents/com.foo.bar.plist") == "Foo bar")
    #expect(StartupStore.readable("3K4R6ZGH22.pro.usage.mac.Helper") == "Usage")
    #expect(StartupStore.readable("cc.wisevideo.wisevideoHelper") == "wisevideoHelper")
    #expect(StartupStore.readable("Dropbox") == "Dropbox")
    #expect(StartupStore.readable("com.browsewithnook.nook") == "Nook")
}

@Test func simulatorAppsAreNotMacApps() {
    #expect(AppLoad.owner("/Library/Developer/CoreSimulator/Volumes/iOS_24A/Runtimes/iOS 27.0.simruntime/Contents/Resources/RuntimeRoot/System/Library/CoreServices/SpringBoard.app/SpringBoard") == nil)
    #expect(AppLoad.owner("/Users/a/Library/Developer/CoreSimulator/Devices/X/data/Containers/Bundle/Application/Y/Tidemark.app/Tidemark") == nil)
    let a = "/Applications/One.app"
    #expect(AppLoad.owner(a + "/Contents/Helpers/h") == a)
}
