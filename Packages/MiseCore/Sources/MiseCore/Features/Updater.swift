import Foundation

/// Tool list, update checks and version actions. Port of src/mainview/features/updater.ts.
extension AppState {
    // MARK: Tool list

    /// Reloads the tool list from mise. False (with toolsError set) when mise could not be read.
    func loadPlugins() async -> Bool {
        setBusy(true, Strings.loadingPlugins)
        toolsCheckedAt = nil
        toolsError = nil
        defer { toolsLoaded = true }
        do {
            plugins = try await mise.installedPlugins().map(PluginRow.init)
            refreshVersionSizes()
            addLog("Loaded \(plugins.count) plugin(s).")
            setBusy(false)
            return true
        } catch {
            toolsError = error.localizedDescription
            addLog("Failed to load plugins: \(error.localizedDescription)")
            setBusy(false, Strings.loadFailed)
            return false
        }
    }

    /// Re-reads one row's versions from mise. Nil when mise no longer lists the tool (row dropped).
    func refreshPlugin(_ name: String) async throws -> PluginRow? {
        guard let found = try await mise.installedPlugins().first(where: { $0.name == name }) else {
            plugins.removeAll { $0.name == name }
            addLog("\(name): no longer listed by mise; removed from the list.")
            return nil
        }
        updatePlugin(name) {
            $0.activeGlobalVersion = found.activeGlobalVersion
            $0.installedVersions = found.installedVersions
            $0.unusedVersions = found.unusedVersions
            $0.unusedUnknownReason = found.unusedUnknownReason
            $0.installPaths = found.installPaths
        }
        refreshVersionSizes()
        return plugin(name)
    }

    // MARK: Update checks

    func checkPlugin(_ row: PluginRow) async {
        guard let base = row.baseVersion else {
            updatePlugin(row.name) { $0.status = .error; $0.error = "no active/installed version to compare" }
            addLog("\(row.name): no base version found.")
            return
        }
        updatePlugin(row.name) { $0.status = .checking }
        do {
            let lines = Set((row.installedVersions + [base]).compactMap { Version.line(of: $0, tool: row.name) }).sorted()
            let result = try await mise.checkPluginUpdates(plugin: row.name, baseVersion: base, lines: lines, includePrereleases: settings.showPrereleases)
            updatePlugin(row.name) {
                $0.latestByLine = result.latestByLine
                $0.sameMajorLatest = result.sameMajorLatest
                $0.releaseLatest = result.releaseLatest
                $0.overallLatest = result.overallLatest
                $0.status = result.error == nil ? .done : .error
                $0.error = result.error
            }
            addLog(result.error.map { "\(row.name): \($0)" }
                ?? "\(row.name): checked, base=\(base).")
        } catch {
            updatePlugin(row.name) { $0.status = .error; $0.error = error.localizedDescription }
            addLog("\(row.name): \(error.localizedDescription)")
        }
    }

    /// Checks every tool, four at a time. Never installs anything.
    public func checkUpdates() async {
        if busy || plugins.isEmpty { return }
        setBusy(true, Strings.checkingUpdates, progress: 0)
        for index in plugins.indices { plugins[index].status = .idle; plugins[index].error = nil }

        let queue = plugins
        let total = Double(queue.count)
        var next = 0
        var processed = 0.0
        await withTaskGroup(of: String.self) { group in
            for _ in 0..<min(4, queue.count) {
                let row = queue[next]
                next += 1
                setBusy(true, Strings.checking(row.name), progress: processed / total * 100)
                group.addTask { await self.checkPlugin(row); return row.name }
            }
            for await name in group {
                processed += 1
                setBusy(true, Strings.checking(name), progress: processed / total * 100)
                if next < queue.count {
                    let row = queue[next]
                    next += 1
                    group.addTask { await self.checkPlugin(row); return row.name }
                }
            }
        }
        toolsCheckedAt = Date()
        setBusy(false, Strings.checkComplete, progress: 100)
    }

    /// Full refresh: reload the tool list, then check every tool. Safe to await from app start-up.
    public func reloadAndCheckTools(check: Bool = true) async {
        if busy { return }
        if await loadPlugins(), check { await checkUpdates() }
    }

    /// Row-level retry: reconcile the row's versions from mise first, then check it.
    public func retryCheck(_ name: String) async {
        if toolActionsDisabled(name) || plugin(name) == nil { return }
        setBusy(false)
        toolOperations[name] = Strings.checking(name)
        updatePlugin(name) { $0.status = .checking }
        defer {
            toolOperations[name] = nil
            if toolOperations.isEmpty { setBusy(false, Strings.checkComplete) }
        }
        do {
            if let row = try await refreshPlugin(name) { await checkPlugin(row) }
        } catch {
            let message = "refresh failed - \(error.localizedDescription)"
            updatePlugin(name) { $0.status = .error; $0.error = message }
            addLog("\(name): \(message)")
        }
    }

    // MARK: Version actions

    /// Candidates are only meaningful for the base and the lines they were checked against. After a
    /// successful mutation a verified row whose base did not move and that gained no line stays done;
    /// anything else is re-checked, so a cached 22.15 is never offered as a same-major update for
    /// 20.x and a newly installed line is not left without mise's answer.
    func settlePlugin(before: PluginRow, row: PluginRow) async {
        func lines(_ plugin: PluginRow) -> Set<String> { Set(plugin.installedVersions.compactMap { Version.line(of: $0, tool: plugin.name) }) }
        if before.status == .done && before.baseVersion == row.baseVersion && lines(row).isSubset(of: lines(before)) {
            updatePlugin(row.name) { $0.status = .done; $0.error = nil }
        } else {
            await checkPlugin(row)
        }
    }

    /// One mutation per tool; re-read the row from mise whether
    /// or not the command succeeded, so whatever mise actually did is what the table shows.
    /// The action runs in its own task so `cancelToolAction` can stop it (and mise's process group).
    func runToolAction(
        _ name: String, status: PluginStatus, label: String,
        action: @escaping @MainActor () async throws -> Void, okLog: @autoclosure () -> String, failure: @autoclosure () -> ToolActionFailure
    ) async {
        guard !toolActionsDisabled(name), let before = plugin(name), !Task.isCancelled else { return }
        setBusy(false)
        toolOperations[name] = label
        updatePlugin(name) { $0.status = status }
        let task = Task { try await action() }
        toolTasks[name] = task
        defer {
            toolOperations[name] = nil
            toolTasks[name] = nil
            liveOutputLine = ""
        }
        do {
            try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch is CancellationError {
            // What mise did before the stop is re-read below like any success.
            addLog("\(name): cancelled.")
        } catch {
            // Best-effort re-read; the command error is what matters. A base that moved anyway
            // (partially applied command) must not keep stale candidates.
            let row = try? await refreshPlugin(name)
            if let row, before.baseVersion != row.baseVersion { updatePlugin(name) { $0.clearCandidates() } }
            let failed = failure()
            let message = error.localizedDescription
            // mise also sends progress to stderr. Keep the transcript in the log, lead with the error in the UI.
            let detail = message.range(of: "mise ERROR ").map { String(message[$0.upperBound...]) } ?? message
            updatePlugin(name) { $0.status = .error; $0.actionFailure = failed; $0.error = detail }
            addLog("\(name): \(failed.log) - \(message)")
            return
        }
        if !task.isCancelled { addLog("\(name): \(okLog())") }
        do {
            if let row = try await refreshPlugin(name) { await settlePlugin(before: before, row: row) }
        } catch {
            let message = "refresh failed after success - \(error.localizedDescription)"
            updatePlugin(name) { $0.status = .error; $0.error = message }
            addLog("\(name): \(message)")
        }
    }

    /// Installs, updates and global switches can be stopped; a delete is left to finish.
    public func toolActionCancellable(_ name: String) -> Bool {
        toolTasks[name] != nil && plugin(name)?.status == .updating
    }

    public func cancelToolAction(_ name: String) {
        guard toolActionCancellable(name) else { return }
        toolTasks[name]?.cancel()
    }

    public func installVersion(_ name: String, _ version: String) async {
        await runToolAction(
            name, status: .updating, label: Strings.installing("\(name)@\(version)"),
            action: { [self] in try await installTool(name, version: version) },
            okLog: "installed \(version).", failure: .install)
    }

    public func seriesUpdateSwitchesGlobal(_ plugin: PluginRow, _ version: String) -> Bool {
        settings.switchGlobalAfterUpdate
            && plugin.activeGlobalVersion.flatMap { Version.line(of: $0, tool: plugin.name) }.map { $0 == Version.line(of: version, tool: plugin.name) } == true
    }

    /// Series updates install only; the global default moves only when the setting says so.
    public func updateInstalledSeries(_ name: String, _ version: String) async {
        guard !toolActionsDisabled(name), let plugin = plugin(name), ToolStatus.installedSeries(plugin).contains(where: { $0.update == version }) else { return }
        if seriesUpdateSwitchesGlobal(plugin, version) { await updateToVersion(name, version) } else { await installVersion(name, version) }
    }

    public func useInstalledVersion(_ name: String, _ version: String) async {
        await runToolAction(
            name, status: .updating, label: Strings.using("\(name)@\(version)"),
            action: { [self] in try await switchGlobalVersion(name, version: version) },
            okLog: "switched global version to \(version).", failure: .switchGlobal)
    }

    /// "Update to X": install then switch global. The old version stays installed.
    public func updateToVersion(_ name: String, _ version: String) async {
        var failure = ToolActionFailure.install
        await runToolAction(
            name, status: .updating, label: Strings.updating("\(name)@\(version)"),
            action: { [self] in
                try await installTool(name, version: version)
                failure = .switchAfterInstall(version)
                try await switchGlobalVersion(name, version: version)
            },
            okLog: "updated to \(version) (installed + switched global).", failure: failure)
    }

    public func deleteInstalledVersion(_ name: String, _ version: String) async {
        await deleteInstalledVersions(name, [version])
    }

    /// Deletes in order and stops at the first failure; the row is re-read either way.
    /// A clean-up was confirmed against an earlier read, so it re-reads mise first and deletes only
    /// the confirmed versions that are still candidates: never one that has since come into use.
    /// Returns the versions mise removed.
    @discardableResult
    public func deleteInstalledVersions(_ name: String, _ versions: [String], cleanup: Bool = false) async -> [String] {
        guard !toolActionsDisabled(name), let plugin = plugin(name), !versions.isEmpty else { return [] }
        if let active = plugin.activeGlobalVersion, versions.contains(active) {
            addLog("\(name): cannot delete active global version \(active).")
            return []
        }
        var deleted: [String] = []
        await runToolAction(
            name, status: .deleting,
            label: versions.count == 1 ? Strings.deleting("\(name)@\(versions[0])") : Strings.deletingVersions(name, versions.count),
            action: { [self] in
                var targets = versions
                if cleanup {
                    let candidates = try await refreshPlugin(name).map(ToolStatus.cleanupCandidates) ?? []
                    targets = versions.filter(candidates.contains)
                }
                for version in targets {
                    _ = try await mise.deleteVersion(plugin: name, version: version)
                    deleted.append(version)
                }
            },
            okLog: deleted.isEmpty ? "nothing left to clean up." : "deleted \(deleted.joined(separator: ", ")).",
            failure: .delete(removed: deleted))
        return deleted
    }

    private func installTool(_ name: String, version: String) async throws {
        let spec = "\(name)@\(version)"
        try await toolConfigQueue.run(.install, onWait: {
            toolOperations[name] = "\(spec) 설치 대기 중"
        }) {
            toolOperations[name] = Strings.installing(spec)
            _ = try await mise.install(plugin: name, version: version)
        }
    }

    private func switchGlobalVersion(_ name: String, version: String) async throws {
        let spec = "\(name)@\(version)"
        try await toolConfigQueue.run(.switchGlobal, onWait: {
            toolOperations[name] = "\(spec) 전역 전환 대기 중"
        }) {
            toolOperations[name] = Strings.using(spec)
            _ = try await mise.useGlobal(plugin: name, version: version)
        }
    }

    // MARK: Confirm dialogs

    public func requestMajorUpdate(_ name: String, _ version: String) {
        guard !toolActionsDisabled(name) else { return }
        pendingMajorUpdate = PendingMajorUpdate(pluginName: name, fromVersion: plugin(name)?.activeGlobalVersion, targetVersion: version)
    }

    public func confirmMajorUpdate() async {
        guard let pending = pendingMajorUpdate, !toolActionsDisabled(pending.pluginName) else { return }
        pendingMajorUpdate = nil
        await updateToVersion(pending.pluginName, pending.targetVersion)
    }

    public func requestDelete(_ name: String, _ version: String) {
        guard !toolActionsDisabled(name) else { return }
        pendingDelete = PendingDelete(pluginName: name, versions: [version])
    }

    /// Confirms deleting every superseded version of a tool in one step.
    public func requestCleanup(_ name: String) {
        guard !toolActionsDisabled(name), let plugin = plugin(name) else { return }
        let versions = ToolStatus.cleanupCandidates(plugin)
        if !versions.isEmpty { pendingDelete = PendingDelete(pluginName: name, versions: versions, cleanup: true) }
    }

    /// Every tool's clean-up candidates, in list order; tools with none are left out.
    public var cleanupPlan: [PendingDelete] {
        plugins.compactMap { plugin in
            let versions = ToolStatus.cleanupCandidates(plugin)
            return versions.isEmpty ? nil : PendingDelete(pluginName: plugin.name, versions: versions, cleanup: true)
        }
    }

    /// Runs a confirmed list-wide clean-up one tool at a time. Each tool goes through the same
    /// re-validating delete as its own clean-up button, so a version that came into use since the
    /// confirmation is spared.
    public func cleanUpAll(_ plan: [PendingDelete]) async {
        guard bulkCleanup?.running != true, !plan.isEmpty else { return }
        bulkCleanup = BulkCleanup(plan: plan)
        for item in plan {
            let deleted = await deleteInstalledVersions(item.pluginName, item.versions, cleanup: true)
            let row = plugin(item.pluginName)
            // A failed refresh leaves deleted versions in the row, so what mise removed decides.
            let kept = item.versions.filter { !deleted.contains($0) && row?.installedVersions.contains($0) == true }
            if !kept.isEmpty {
                bulkCleanup?.results.append(CleanupResult(
                    pluginName: item.pluginName, kept: kept, error: row?.status == .error ? row?.error : nil))
            }
            bulkCleanup?.finished += 1
        }
    }
}
