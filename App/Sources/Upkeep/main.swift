import SwiftUI
import AppKit
import UpkeepCore

// 「输一次密码」的子进程（见 PasswordRun）：只跑授权脚本，不起界面
if CommandLine.arguments.dropFirst().first == PasswordRun.flag { exit(PasswordRun.childMain()) }

let snapshotMode = MainActor.assumeIsolated { Snapshot.runIfRequested() || TabBench.runIfRequested() || IdleBench.runIfRequested() || StartupDump.runIfRequested() }
#if DEBUG
let siteTest = MainActor.assumeIsolated { SiteSelftest.runIfRequested() }
#endif
if !snapshotMode { UpkeepApp.main() }
