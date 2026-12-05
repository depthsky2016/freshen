import SwiftUI
import AppKit

let snapshotMode = MainActor.assumeIsolated { Snapshot.runIfRequested() || IntroFrames.runIfRequested() }
if !snapshotMode { UpkeepApp.main() }
