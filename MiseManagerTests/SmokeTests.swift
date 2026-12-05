import AppKit
import MiseCore
@testable import MiseManager
import Testing

// Proves the app-hosted test bundle links MiseCore; feature-flow tests live in the package.
@Test func appTestBundleLinksMiseCore() {
    #expect(Version.major(of: "1.2.3") == 1)
}

/// Startup marks the app busy at once and logs as it loads; the test host must show neither.
@MainActor @Test func theTestHostSkipsTheStartupChecks() async {
    let delegate = AppDelegate()
    delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    for _ in 0..<10 { await Task.yield() }
    let state = delegate.state
    #expect(!state.busy)
    #expect(!state.miseInstalledChecked)
    #expect(state.logs.isEmpty)
}
