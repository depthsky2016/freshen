import SwiftUI
import AppKit

let snapshotMode = MainActor.assumeIsolated { Snapshot.runIfRequested() }
if !snapshotMode { UpkeepApp.main() }
