/// One entry point for startup, manual and scheduled checks. Checks never install.
extension AppState {
    /// False when it was skipped because another check or an action was running.
    @discardableResult
    public func checkAllUpdates() async -> Bool {
        if busy || updateCheckRunning { return false }
        if !miseIsInstalled { return true }
        updateCheckRunning = true
        defer { updateCheckRunning = false }
        await reloadMiseVersion()
        // Show local tools before waiting for network-dependent release checks.
        await reloadAndCheckTools(check: false)
        await checkLatestMiseRelease()
        if toolsError == nil { await checkUpdates() }
        await checkPluginDefinitionUpdates()
        let clean = toolsError == nil && miseCurrentError == nil && miseLatestError == nil && pluginUpdatesError == nil
        setBusy(false, clean ? Strings.checkComplete : Strings.ready, progress: clean ? 100 : nil)
        return true
    }
}
