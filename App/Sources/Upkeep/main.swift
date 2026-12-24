import SwiftUI
import AppKit
import UpkeepCore

// 「输一次密码」的子进程（见 PasswordRun）：只跑授权脚本，不起界面
if CommandLine.arguments.dropFirst().first == PasswordRun.flag { exit(PasswordRun.childMain()) }

let snapshotMode = MainActor.assumeIsolated { Snapshot.runIfRequested() || IntroFrames.runIfRequested() || TabBench.runIfRequested() || StartupDump.runIfRequested() }
if !snapshotMode { UpkeepApp.main() }
