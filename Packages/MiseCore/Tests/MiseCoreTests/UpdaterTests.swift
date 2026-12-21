import Foundation
import Testing
@testable import MiseCore

// Mirrors src/mainview/features/updater.test.ts. Logs are newest-first, so logs[0] is the latest line.
@MainActor struct UpdaterTests {
    func setup() -> (FakeRunner, AppState) {
        let runner = FakeRunner()
        // What mise reports after an action: the new version landed on disk.
        runner.installed([("node", "22.14.0", ["22.15.0", "22.14.0"])])
        runner.latest("node", ["22": "22.15.0"], overall: "24.0.0")
        let state = makeState(runner)
        state.plugins = [row()]
        return (runner, state)
    }

    func row(_ patch: (inout PluginRow) -> Void = { _ in }) -> PluginRow {
        var row = PluginRow(
            name: "node", activeGlobalVersion: "22.14.0", installedVersions: ["22.14.0"],
            sameMajorLatest: "22.15.0", releaseLatest: "24.0.0", status: .done)
        patch(&row)
        return row
    }

    @Test func updatingAnOlderInstalledMajorPreservesTheGlobalVersionEvenWithAutomaticSwitching() async {
        let (runner, state) = setup()
        state.settings.switchGlobalAfterUpdate = true
        state.plugins = [row { $0.activeGlobalVersion = "26.0.0"; $0.installedVersions = ["26.0.0", "24.20.0"]; $0.latestByLine = ["24": "24.21.0", "26": "26.1.0"] }]
        runner.installed([("node", "26.0.0", ["26.0.0", "24.21.0", "24.20.0"])])
        await state.updateInstalledSeries("node", "24.21.0")
        #expect(runner.count("install -y node@24.21.0") == 1)
        #expect(!runner.called(prefix: "use"))
        #expect(state.plugin("node")?.activeGlobalVersion == "26.0.0")
        #expect(state.plugin("node")?.installedVersions.contains("24.20.0") == true)
        await state.updateInstalledSeries("node", "24.21.0")
        await state.updateInstalledSeries("node", "27.0.0")
        #expect(runner.calls.filter { $0.first == "install" }.count == 1)
    }

    @Test func seriesUpdatesInstallOnlyByDefaultAndSwitchTheActiveMajorOnlyWhenEnabled() async {
        let (runner, state) = setup()
        state.plugins = [row { $0.latestByLine = ["22": "22.15.0"] }]
        await state.updateInstalledSeries("node", "22.15.0")
        #expect(!runner.called(prefix: "use"))
        state.plugins = [row { $0.latestByLine = ["22": "22.15.0"] }]
        state.settings.switchGlobalAfterUpdate = true
        await state.updateInstalledSeries("node", "22.15.0")
        #expect(runner.count("use -g -y node@22.15.0") == 1)
    }

    @Test func updateKeepsTheInstalledVersionVisibleWhenSwitchingGlobalFails() async {
        let (runner, state) = setup()
        runner.fail("use -g -y node@22.15.0", "use exploded")
        await state.updateToVersion("node", "22.15.0")
        #expect(runner.count("install -y node@22.15.0") == 1)
        let node = state.plugin("node")
        #expect(node?.status == .error)
        #expect(node?.error == "use exploded")
        #expect(node.map(ToolStatus.label) == "전역 전환 실패")
        #expect(state.updateSummary.errors == ["node 전역 전환 실패: use exploded"])
        #expect(node?.installedVersions == ["22.15.0", "22.14.0"])
        #expect(state.logs[0].contains("installed 22.15.0 but switching global failed - use exploded"))
        #expect(!state.busy)
    }

    @Test func updateStopsBeforeSwitchingGlobalWhenTheInstallFails() async {
        let (runner, state) = setup()
        runner.fail("install -y node@22.15.0", "install exploded")
        await state.updateToVersion("node", "22.15.0")
        #expect(!runner.called(prefix: "use"))
        #expect(state.plugin("node")?.status == .error)
        #expect(state.plugin("node").map(ToolStatus.label) == "설치 실패")
        #expect(state.updateSummary.menuBarToolTip(checking: false).contains("node 설치 실패: install exploded"))
        #expect(state.plugin("node")?.error == "install exploded")
        #expect(state.logs[0].contains("install failed - install exploded"))
        #expect(!state.busy)

        runner.fail("latest node", "network down")
        await state.retryCheck("node")
        #expect(state.plugin("node").map(ToolStatus.label) == "확인 실패")
        #expect(state.updateSummary.errors == ["node 확인 실패: network down"])
    }

    @Test func installErrorShowsTheReasonAndKeepsProgressInTheLog() async {
        let (runner, state) = setup()
        let reason = "config.toml changed during installation"
        runner.fail("install -y node@22.15.0", "installing 1 tool\nmise ERROR \(reason)\nprevious lockfiles were preserved")
        await state.installVersion("node", "22.15.0")
        #expect(state.updateSummary.menuBarToolTip(checking: false).hasSuffix("node 설치 실패: \(reason)"))
        #expect(state.logs[0].contains("installing 1 tool"))
        #expect(state.plugin("node")?.error?.contains("previous lockfiles were preserved") == true)
    }

    @Test func aSecondErrorLineCannotHideTheFirstReason() async {
        let (runner, state) = setup()
        runner.fail("install -y node@22.15.0", "mise ERROR permission denied\nmise ERROR Version: 2026.12.14")
        await state.installVersion("node", "22.15.0")
        #expect(state.updateSummary.menuBarToolTip(checking: false).hasSuffix("node 설치 실패: permission denied"))
    }

    @Test func successfulUpdateReReadsTheRowFromMiseAndClearsAStaleError() async {
        let (runner, state) = setup()
        state.plugins = [row { $0.status = .error; $0.error = "old" }]
        runner.installed([("node", "22.15.0", ["22.15.0", "22.14.0"])])
        await state.updateToVersion("node", "22.15.0")
        // The base moved (22.14 -> 22.15), so the candidates are re-checked against the new base.
        #expect(runner.count("latest node") == 1)
        let node = state.plugin("node")
        #expect(node?.status == .done)
        #expect(node?.error == nil)
        #expect(node?.activeGlobalVersion == "22.15.0")
        #expect(state.logs[1].contains("updated to 22.15.0"))
        #expect(state.logs[0].contains("checked, base=22.15.0"))
    }

    @Test func aRefreshFailureAfterASuccessfulCommandIsReportedAsARefreshFailure() async {
        let (runner, state) = setup()
        runner.fail("ls --installed --json", "ls exploded")
        await state.useInstalledVersion("node", "22.14.0")
        #expect(state.logs[1].contains("switched global version to 22.14.0"))
        #expect(state.plugin("node")?.status == .error)
        #expect(state.plugin("node").map(ToolStatus.label) == "확인 실패")
        #expect(state.plugin("node")?.error == "refresh failed after success - ls exploded")
        #expect(state.logs[0].contains("refresh failed after success - ls exploded"))
        #expect(!state.busy)
    }

    @Test func installOnlyKeepsTheVerifiedCandidatesWhenTheBaseVersionDoesNotMove() async {
        let (runner, state) = setup()
        await state.installVersion("node", "24.0.0")
        #expect(runner.count("install -y node@24.0.0") == 1)
        #expect(!runner.called(prefix: "latest"))
        let node = state.plugin("node")
        #expect(node?.status == .done)
        #expect(node?.sameMajorLatest == "22.15.0")
        #expect(node?.installedVersions == ["22.15.0", "22.14.0"])
        #expect(state.logs[0].contains("installed 24.0.0."))
        #expect(!state.busy)
    }

    @Test func installingIntoANewLineReChecksSoThatLineGetsItsAnswer() async {
        let (runner, state) = setup()
        runner.installed([("node", "22.14.0", ["24.0.0", "22.14.0"])])
        runner.latest("node", ["22": "22.15.0", "24": "24.1.0"], overall: "24.1.0")
        await state.installVersion("node", "24.0.0")
        #expect(runner.count("latest node") == 1)
        let node = state.plugin("node")!
        #expect(node.status == .done)
        #expect(node.latestByLine == ["22": "22.15.0", "24": "24.1.0"])
        #expect(state.updateSummary.uncomparable.isEmpty)

        // Another version in a line that already existed, or removing a line, reuses the answers.
        runner.installed([("node", "22.14.0", ["24.1.0", "24.0.0", "22.14.0"])])
        await state.installVersion("node", "24.1.0")
        runner.installed([("node", "22.14.0", ["22.14.0"])])
        await state.deleteInstalledVersions("node", ["24.1.0", "24.0.0"])
        #expect(runner.count("latest node") == 1)
    }

    @Test func aSeriesUpdateSwitchesTheGlobalVersionOnlyWithinItsOwnLine() {
        let (_, state) = setup()
        state.settings.switchGlobalAfterUpdate = true
        let java = PluginRow(name: "java", activeGlobalVersion: "temurin-21.0.12+101.0.LTS", installedVersions: ["temurin-21.0.12+101.0.LTS"])
        #expect(state.seriesUpdateSwitchesGlobal(java, "temurin-21.0.13+9.0.LTS"))
        #expect(!state.seriesUpdateSwitchesGlobal(java, "temurin-25.0.5+8.0.LTS"))
        #expect(!state.seriesUpdateSwitchesGlobal(row(), "24.0.0"))
        // A global version without a line never matches, even against another lineless version.
        let pypy = PluginRow(name: "python", activeGlobalVersion: "pypy3.10-7.3.19", installedVersions: ["pypy3.10-7.3.19"])
        #expect(!state.seriesUpdateSwitchesGlobal(pypy, "pypy3.12-8.0.1"))
    }

    @Test func switchingGlobalToAnotherMajorReChecksCandidatesForTheNewBase() async {
        let (runner, state) = setup()
        state.plugins = [row { $0.installedVersions = ["22.14.0", "20.19.0"] }]
        runner.installed([("node", "20.19.0", ["22.14.0", "20.19.0"])])
        runner.latest("node", ["20": "20.20.0", "22": "22.15.0"], overall: "24.0.0")
        await state.useInstalledVersion("node", "20.19.0")
        #expect(runner.count("latest node") == 1)
        // One query per installed line and one for the tool: checks only ever ask, never install.
        #expect(runner.calls.filter { $0.first == "latest" } == [["latest", "node@20"], ["latest", "node@22"], ["latest", "node"]])
        let node = state.plugin("node")!
        #expect(node.status == .done)
        #expect(node.activeGlobalVersion == "20.19.0")
        #expect(node.sameMajorLatest == "20.20.0")
        #expect(ToolStatus.update(node) == ToolUpdate(primary: "20.20.0", major: "24.0.0"))
    }

    @Test func aFailedCommandWhoseBaseStillMovedDropsTheStaleCandidates() async {
        let (runner, state) = setup()
        state.plugins = [row { $0.installedVersions = ["22.14.0", "20.19.0"] }]
        runner.fail("use -g -y node@20.19.0", "use exploded")
        runner.installed([("node", "20.19.0", ["22.14.0", "20.19.0"])])
        await state.useInstalledVersion("node", "20.19.0")
        #expect(!runner.called(prefix: "latest"))
        let node = state.plugin("node")!
        #expect(node.status == .error)
        #expect(node.error == "use exploded")
        #expect(node.activeGlobalVersion == "20.19.0")
        #expect(node.sameMajorLatest == nil)
        #expect(node.releaseLatest == nil)
        #expect(ToolStatus.update(node) == nil)
    }

    @Test func aRowWhoseLastCheckFailedIsReCheckedAfterASuccessfulCommand() async {
        let (runner, state) = setup()
        state.plugins = [row { $0.status = .error; $0.error = "network down" }]
        await state.installVersion("node", "22.15.0")
        #expect(runner.count("latest node") == 1)
        #expect(state.logs[0].contains("base=22.14.0"))
        #expect(state.plugin("node")?.status == .done)
        #expect(state.plugin("node")?.error == nil)
    }

    @Test func pythonIsCheckedPerMinorLine() async {
        let (runner, state) = setup()
        runner.installed([("python", "3.12.8", ["3.12.8", "3.11.9"])])
        runner.latest("python", ["3.12": "3.12.16", "3.11": "3.11.14", "3": "3.15.2"], overall: "3.15.2")
        state.plugins = [PluginRow(name: "python", activeGlobalVersion: "3.12.8", installedVersions: ["3.12.8", "3.11.9"])]
        await state.retryCheck("python")
        #expect(runner.count("latest python@3.12") == 1)
        #expect(runner.count("latest python@3.11") == 1)
        #expect(runner.count("latest python@3") == 0)
        #expect(state.plugin("python")?.sameMajorLatest == "3.12.16")
    }

    @Test func retryReconcilesVersionsFromMiseBeforeCheckingAndKeepsARefreshFailure() async {
        let (runner, state) = setup()
        state.plugins = [row { $0.status = .error; $0.error = "refresh failed after success - ls exploded" }]
        await state.retryCheck("node")
        #expect(runner.count("ls --installed --json") == 1)
        #expect(runner.count("latest node") == 1)
        #expect(state.logs[0].contains("base=22.14.0"))
        #expect(state.plugin("node")?.status == .done)
        #expect(state.plugin("node")?.error == nil)
        #expect(state.plugin("node")?.installedVersions == ["22.15.0", "22.14.0"])
        #expect(!state.busy)
        #expect(state.progressLabel == Strings.checkComplete)

        runner.fail("ls --installed --json", "ls exploded again")
        await state.retryCheck("node")
        #expect(runner.count("latest node") == 1)
        #expect(state.plugin("node")?.status == .error)
        #expect(state.plugin("node")?.error == "refresh failed - ls exploded again")
        #expect(!state.busy)
    }

    @Test func deleteRefusesTheActiveGlobalVersionAndDropsAToolMiseNoLongerLists() async {
        let (runner, state) = setup()
        await state.deleteInstalledVersion("ghost", "1.0.0")
        #expect(state.logs.isEmpty)
        await state.deleteInstalledVersion("node", "22.14.0")
        #expect(!runner.called(prefix: "uninstall"))
        #expect(state.logs.first?.contains("cannot delete active global version") == true)

        state.plugins = [row { $0.activeGlobalVersion = nil; $0.installedVersions = ["22.14.0"] }]
        runner.installed([])
        runner.reply("ls --prunable --json", #"{"node":[{"version":"22.14.0"}]}"#)
        await state.deleteInstalledVersion("node", "22.14.0")
        #expect(runner.count("uninstall -y node@22.14.0") == 1)
        #expect(state.plugin("node") == nil)
        #expect(!state.busy)
    }

    @Test func cleanUpDeletesEverySupersededVersionAndStopsAtTheFirstFailure() async {
        let (runner, state) = setup()
        let installed = ["22.14.0", "22.13.0", "22.12.0", "20.9.0"]
        state.plugins = [row { $0.installedVersions = installed; $0.unusedVersions = ["22.13.0", "22.12.0", "20.9.0"] }]
        state.requestCleanup("node")
        #expect(state.pendingDelete == PendingDelete(pluginName: "node", versions: ["22.13.0", "22.12.0"], cleanup: true))

        runner.installed([("node", "22.14.0", ["22.14.0", "20.9.0"])])
        runner.reply("ls --prunable --json", #"{"node":[{"version":"22.13.0"},{"version":"22.12.0"},{"version":"20.9.0"}]}"#)
        await state.deleteInstalledVersions("node", ["22.13.0", "22.12.0"])
        #expect(runner.count("uninstall -y node@22.13.0") == 1)
        #expect(runner.count("uninstall -y node@22.12.0") == 1)
        #expect(state.logs.contains { $0.contains("deleted 22.13.0, 22.12.0.") })
        #expect(state.plugin("node")?.installedVersions == ["22.14.0", "20.9.0"])
        state.pendingDelete = nil
        state.requestCleanup("node")
        #expect(state.pendingDelete == nil)

        state.plugins = [row { $0.installedVersions = installed; $0.unusedVersions = ["22.13.0", "22.12.0"] }]
        runner.fail("uninstall -y node@22.13.0", "busy")
        await state.deleteInstalledVersions("node", ["22.13.0", "22.12.0"])
        #expect(runner.count("uninstall -y node@22.12.0") == 1)
        #expect(state.plugin("node")?.status == .error)
        #expect(state.plugin("node").map(ToolStatus.label) == "삭제 실패")
        await state.deleteInstalledVersions("node", ["22.12.0", "22.14.0"])
        #expect(state.logs.first?.contains("cannot delete active global version 22.14.0") == true)
    }

    @Test func cleanUpReReadsMiseAndSparesAVersionThatCameIntoUseAfterTheConfirmation() async {
        let (runner, state) = setup()
        let installed = ["22.14.0", "22.13.0", "22.12.0"]
        state.plugins = [row { $0.installedVersions = installed; $0.unusedVersions = ["22.13.0", "22.12.0"] }]
        state.requestCleanup("node")
        #expect(state.pendingDelete == PendingDelete(pluginName: "node", versions: ["22.13.0", "22.12.0"], cleanup: true))

        // By the time the user confirms, mise reports only 22.12.0 as unused.
        runner.installed([("node", "22.14.0", installed)])
        runner.reply("ls --prunable --json", #"{"node":[{"version":"22.12.0"}]}"#)
        await state.deleteInstalledVersions("node", ["22.13.0", "22.12.0"], cleanup: true)
        #expect(runner.count("uninstall -y node@22.12.0") == 1)
        #expect(!runner.called(prefix: "uninstall -y node@22.13.0"))
        #expect(state.logs.contains { $0.contains("deleted 22.12.0.") })

        // A single delete gets the same answer: mise reports 22.13.0 in use, so it stays.
        await state.deleteInstalledVersions("node", ["22.13.0"])
        #expect(!runner.called(prefix: "uninstall -y node@22.13.0"))
        #expect(state.plugin("node")?.error == "node@22.13.0 is in use; not deleted")

        runner.reply("ls --prunable --json", #"{}"#)
        await state.deleteInstalledVersions("node", ["22.12.0"], cleanup: true)
        #expect(runner.count("uninstall -y node@22.12.0") == 1)
        #expect(state.logs.contains { $0.contains("nothing left to clean up.") })
    }

    @Test func deletingRequiresMiseToReportTheVersionUnusedWithoutWarnings() async {
        let (runner, state) = setup()
        state.plugins = [row { $0.installedVersions = ["22.14.0", "20.9.0"] }]
        runner.installed([("node", "22.14.0", ["22.14.0", "20.9.0"])])

        // mise cannot answer at all: nothing is deleted.
        runner.fail("ls --prunable --json", "unexpected argument '--prunable'")
        await state.deleteInstalledVersion("node", "20.9.0")
        #expect(!runner.called(prefix: "uninstall"))
        #expect(state.plugin("node")?.error == "mise could not tell whether node@20.9.0 is in use; not deleted")

        // mise warns that it could not resolve a config, so its prunable list may include versions in use.
        runner.queue("ls --prunable --json", [CommandResult(
            stdout: #"{"node":[{"version":"20.9.0"}]}"#, stderr: "mise WARN Failed to resolve tool version list for node", exitCode: 0)])
        await state.deleteInstalledVersion("node", "20.9.0")
        #expect(!runner.called(prefix: "uninstall"))
        #expect(state.plugin("node")?.unusedVersions == nil)
        #expect(ToolStatus.versionGroups(state.plugin("node")!).flatMap(\.versions).map(\.isUnused) == [false, nil])

        runner.reply("ls --prunable --json", #"{"node":[{"version":"20.9.0"}]}"#)
        await state.deleteInstalledVersion("node", "20.9.0")
        #expect(runner.count("uninstall -y node@20.9.0") == 1)
    }

    @Test func cleanUpAllPlansOnlyUnusedSupersededVersionsAndReportsWhatIsLeft() async {
        let (runner, state) = setup()
        state.plugins = [
            // 22.13.0 is in use by a project; 22.12.0 is unused; 20.9.0 is unused but the newest of its line.
            row { $0.installedVersions = ["22.14.0", "22.13.0", "22.12.0", "20.9.0"]; $0.unusedVersions = ["22.12.0", "20.9.0"] },
            row { $0.name = "bun"; $0.activeGlobalVersion = "1.2.4"; $0.installedVersions = ["1.2.4", "1.2.3"]; $0.unusedVersions = ["1.2.3"] },
            // mise could not answer for java, so nothing is offered for it.
            row { $0.name = "java"; $0.activeGlobalVersion = "21.0.2"; $0.installedVersions = ["21.0.2", "21.0.1"]; $0.unusedVersions = nil },
            // The global version is superseded within its line yet must never be offered.
            row { $0.name = "go"; $0.activeGlobalVersion = "1.24.0"; $0.installedVersions = ["1.24.1", "1.24.0"]; $0.unusedVersions = ["1.24.0"] },
        ]
        let plan = state.cleanupPlan
        #expect(plan == [
            PendingDelete(pluginName: "node", versions: ["22.12.0"], cleanup: true),
            PendingDelete(pluginName: "bun", versions: ["1.2.3"], cleanup: true),
        ])

        // By the time it runs, bun 1.2.3 came into use and node's uninstall fails.
        runner.installed([("node", "22.14.0", ["22.14.0", "22.13.0", "22.12.0", "20.9.0"]), ("bun", "1.2.4", ["1.2.4", "1.2.3"])])
        runner.reply("ls --prunable --json", #"{"node":[{"version":"22.12.0"},{"version":"20.9.0"}]}"#)
        runner.fail("uninstall -y node@22.12.0", "permission denied")
        await state.cleanUpAll(plan)
        #expect(!runner.called(prefix: "uninstall -y bun"))
        #expect(!runner.called(prefix: "uninstall -y node@22.13.0"))
        #expect(!runner.called(prefix: "uninstall -y node@20.9.0"))
        #expect(!runner.called(prefix: "uninstall -y java"))
        #expect(!runner.called(prefix: "uninstall -y go"))
        #expect(state.bulkCleanup?.running == false)
        #expect(state.bulkCleanup?.finished == 2)
        #expect(state.bulkCleanup?.results.map(\.pluginName) == ["node", "bun"])
        #expect(state.bulkCleanup?.results.first?.kept == ["22.12.0"])
        #expect(state.bulkCleanup?.results.first?.error?.contains("permission denied") == true)
        #expect(state.bulkCleanup?.results.last == CleanupResult(pluginName: "bun", kept: ["1.2.3"], error: nil))

        // A successful run leaves nothing to report and nothing left to plan.
        runner.reply("uninstall -y node@22.12.0", "")
        runner.queue("ls --installed --json", [
            FakeRunner.ok(#"{"node":[{"version":"22.14.0"},{"version":"22.13.0"},{"version":"22.12.0"},{"version":"20.9.0"}]}"#),
            FakeRunner.ok(#"{"node":[{"version":"22.14.0"},{"version":"22.13.0"},{"version":"20.9.0"}]}"#),
        ])
        runner.reply("ls --global --json", #"{"node":[{"version":"22.14.0"}]}"#)
        await state.cleanUpAll([PendingDelete(pluginName: "node", versions: ["22.12.0"], cleanup: true)])
        #expect(runner.count("uninstall -y node@22.12.0") == 2)
        #expect(state.bulkCleanup?.results.isEmpty == true)
        #expect(state.cleanupPlan.isEmpty)

        // The version is removed but re-reading mise afterwards fails: it is not reported as kept.
        state.plugins = [row { $0.installedVersions = ["22.14.0", "22.12.0"]; $0.unusedVersions = ["22.12.0"] }]
        runner.queue("ls --installed --json", [
            FakeRunner.ok(#"{"node":[{"version":"22.14.0"},{"version":"22.12.0"}]}"#),
            FakeRunner.failure("ls exploded"),
        ])
        await state.cleanUpAll([PendingDelete(pluginName: "node", versions: ["22.12.0"], cleanup: true)])
        #expect(runner.count("uninstall -y node@22.12.0") == 3)
        #expect(state.bulkCleanup?.results.isEmpty == true)
    }

    @Test func installDirectoriesAreMeasuredInTheBackgroundAndForgottenWhenRemoved() async {
        let runner = FakeRunner()
        runner.reply("ls --installed --json", #"{"node":[{"version":"22.14.0","install_path":"/i/22.14.0"},{"version":"22.13.0","install_path":"/i/22.13.0"}]}"#)
        runner.reply("ls --global --json", #"{"node":[{"version":"22.14.0"}]}"#)
        let state = AppState(mise: Mise(runner: runner), settings: Settings(defaults: testDefaults()),
                             latestRelease: { [] }, diskUsage: { $0.hasSuffix("22.13.0") ? 7 : 5 })
        await state.reloadAndCheckTools(check: false)
        await state.sizeTask?.value
        let node = state.plugin("node")!
        #expect(state.diskSize(node, ["22.13.0"]) == 7)
        #expect(state.diskSize(node, ["22.14.0", "22.13.0"]) == 12)
        #expect(state.diskSize(node, ["22.14.0", "9.9.9"]) == nil)

        runner.reply("ls --installed --json", #"{"node":[{"version":"22.14.0","install_path":"/i/22.14.0"}]}"#)
        await state.deleteInstalledVersion("node", "22.13.0")
        #expect(state.versionSizes == ["/i/22.14.0": 5])
    }

    @Test func actionsAreNoOpsWhileAnotherActionIsRunning() async {
        let (runner, state) = setup()
        state.setBusy(true)
        await state.useInstalledVersion("node", "22.14.0")
        await state.reloadAndCheckTools()
        #expect(runner.calls.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func aStuckInstallCanBeCancelledAndTheRowIsReReadFromMise() async {
        let (runner, state) = setup()
        let install = runner.pause("install -y node@22.15.0")
        let task = Task { await state.updateToVersion("node", "22.15.0") }
        for await _ in install.started {}
        #expect(state.toolActionCancellable("node"))
        #expect(!state.toolActionCancellable("bun"))

        state.cancelToolAction("node")
        await task.value
        #expect(state.toolOperations.isEmpty)
        #expect(!runner.called(prefix: "use -g"))
        #expect(runner.count("ls --installed --json") == 1)
        #expect(state.plugin("node")?.status == .done)
        #expect(state.plugin("node")?.error == nil)
        #expect(state.logs.contains { $0.contains("node: cancelled") })
        #expect(!state.toolActionCancellable("node"))
    }

    @Test(.timeLimit(.minutes(1))) func differentToolsRunTogetherAndKeepTheirOwnLocksAndResults() async {
        let (runner, state) = setup()
        state.plugins += ["bun", "python"].map {
            PluginRow(name: $0, activeGlobalVersion: "1.0.0", installedVersions: ["1.0.0"],
                      latestByLine: ["1": "1.1.0"], status: .done)
        }
        runner.installed([("node", "22.14.0", ["22.14.0", "22.15.0"]),
                          ("bun", "1.0.0", ["1.0.0"]), ("python", "1.0.0", ["1.0.0", "1.1.0"])])
        runner.fail("install -y bun@1.1.0", "download failed")
        let node = runner.pause("install -y node@22.15.0")
        let bun = runner.pause("install -y bun@1.1.0")
        defer { node.resume.finish(); bun.resume.finish() }
        let first = Task { await state.installVersion("node", "22.15.0") }
        for await _ in node.started {}
        #expect(state.busy)
        #expect(state.toolActionsDisabled("node"))
        #expect(!state.toolActionsDisabled("bun"))

        // The tray dispatcher must allow the second tool too.
        let second = Task { await state.run(.apply(id: "bun@1.1.0")) }
        for await _ in bun.started {}
        #expect(state.toolOperations.count == 2)
        #expect(state.progressLabel == "도구 2개 작업 중")
        #expect(state.progress == nil)
        #expect(!state.toolActionsDisabled("python"))
        let python = runner.pause("install -y python@1.1.0")
        defer { python.resume.finish() }
        let third = Task { await state.installVersion("python", "1.1.0") }
        for await _ in python.started {}
        #expect(state.toolOperations.count == 3)
        #expect(state.progressLabel == "도구 3개 작업 중")
        let calls = runner.calls
        await state.installVersion("node", "24.0.0")
        await state.useInstalledVersion("node", "22.14.0")
        await state.deleteInstalledVersion("node", "22.15.0")
        await state.checkAllUpdates()
        await state.reloadMiseVersion()
        await state.checkLatestMiseRelease()
        await state.reloadPluginDefinitions()
        state.miseVersion = "2026.9.7"
        state.miseLatestVersion = "2026.9.8"
        state.miseEligibleVersion = "2026.9.8"
        state.miseLoaded = true
        state.miseLatestLoaded = true
        state.openMiseUpdateDialog()
        await state.confirmMiseSelfUpdate()
        #expect(!state.pendingMiseUpdateConfirm)
        #expect(runner.calls == calls)

        python.resume.finish()
        await third.value
        #expect(state.plugin("python")?.status == .done)
        bun.resume.finish()
        await second.value
        #expect(state.plugin("bun")?.status == .error)
        #expect(state.plugin("bun")?.error == "download failed")
        #expect(state.busy)
        #expect(state.progressLabel == Strings.installing("node@22.15.0"))
        #expect(state.toolActionsDisabled("node"))
        #expect(!state.toolActionsDisabled("python"))
        #expect(runner.count("install -y python@1.1.0") == 1)

        node.resume.finish()
        await first.value
        #expect(state.plugin("node")?.status == .done)
        #expect(state.plugin("node")?.installedVersions.contains("22.15.0") == true)
        #expect(state.toolOperations.isEmpty)
        #expect(!state.busy)
        #expect(state.progressLabel == Strings.ready)
    }

    @Test(.timeLimit(.minutes(1))) func selfUpdateBlocksEveryToolActionButAllowsNavigation() async {
        let (runner, state) = setup()
        state.miseVersion = "2026.9.7"
        state.miseLatestVersion = "2026.9.8"
        state.miseEligibleVersion = "2026.9.8"
        state.miseLoaded = true
        state.miseLatestLoaded = true
        let update = runner.pause("self-update -y --no-plugins")
        defer { update.resume.finish() }
        let task = Task { await state.confirmMiseSelfUpdate() }
        for await _ in update.started {}
        #expect(state.busy)
        #expect(state.toolActionsDisabled("node"))
        #expect(state.toolActionsDisabled("bun"))
        #expect(state.progressLabel == Strings.runningMiseSelfUpdate)
        let calls = runner.calls
        await state.installVersion("node", "22.15.0")
        await state.useInstalledVersion("node", "22.14.0")
        await state.deleteInstalledVersion("node", "22.15.0")
        await state.run(.use(name: "node", version: "22.14.0"))
        await state.installPluginDefinition("bun")
        await state.reloadPluginDefinitions()
        await state.run(.open(tab: .logs))
        #expect(state.activeTab == .logs)
        #expect(runner.calls == calls)
        update.resume.finish()
        await task.value
        #expect(!state.busy)
        #expect(!state.toolActionsDisabled("node"))
    }

    private func waitForOperation(_ label: String, on name: String, in state: AppState) async {
        for _ in 0..<10_000 {
            if state.toolOperations[name] == label { return }
            await Task.yield()
        }
        #expect(state.toolOperations[name] == label)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func globalWritesWaitForEachOtherAndReleaseAfterFailure(cancelWaiting: Bool) async {
        let (runner, state) = setup()
        state.plugins.append(PluginRow(name: "bun", activeGlobalVersion: "1.0.0", installedVersions: ["1.0.0", "1.1.0"], status: .done))
        runner.installed([("node", "22.14.0", ["22.14.0"]), ("bun", "1.0.0", ["1.0.0", "1.1.0"])])
        runner.fail("use -g -y node@22.14.0", "config write failed")
        let node = runner.pause("use -g -y node@22.14.0")
        defer { node.resume.finish() }
        let first = Task { await state.useInstalledVersion("node", "22.14.0") }
        for await _ in node.started {}
        let second = Task { await state.useInstalledVersion("bun", "1.1.0") }
        await waitForOperation("bun@1.1.0 전역 전환 대기 중", on: "bun", in: state)
        #expect(runner.count("use -g -y bun@1.1.0") == 0)
        if cancelWaiting {
            state.cancelToolAction("bun")
            await second.value
            #expect(!state.toolActionsDisabled("bun"))
            #expect(state.busy)
        }
        node.resume.finish()
        await first.value
        await second.value
        #expect(state.plugin("node").map(ToolStatus.label) == "전역 전환 실패")
        #expect(!state.busy)
        #expect(runner.count("use -g -y bun@1.1.0") == (cancelWaiting ? 0 : 1))
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func globalSwitchWaitsForInstallsAndBlocksLaterInstalls(cancelSwitch: Bool) async {
        let (runner, state) = setup()
        state.plugins += ["bun", "pnpm"].map {
            PluginRow(name: $0, activeGlobalVersion: "1.0.0", installedVersions: ["1.0.0"], status: .done)
        }
        runner.installed([("node", "22.14.0", ["22.14.0", "22.15.0"]),
                          ("bun", "1.0.0", ["1.0.0", "1.1.0"]), ("pnpm", "1.0.0", ["1.0.0", "1.1.0"])])
        let node = runner.pause("install -y node@22.15.0")
        let bun = runner.pause("use -g -y bun@1.1.0")
        defer { node.resume.finish(); bun.resume.finish() }
        let first = Task { await state.installVersion("node", "22.15.0") }
        for await _ in node.started {}
        let second = Task { await state.updateToVersion("bun", "1.1.0") }
        await waitForOperation("bun@1.1.0 전역 전환 대기 중", on: "bun", in: state)
        #expect(runner.count("install -y bun@1.1.0") == 1)
        #expect(!runner.called(prefix: "use -g"))

        let third = Task { await state.installVersion("pnpm", "1.1.0") }
        await waitForOperation("pnpm@1.1.0 설치 대기 중", on: "pnpm", in: state)
        #expect(!runner.called(prefix: "install -y pnpm"))
        if cancelSwitch {
            state.cancelToolAction("bun")
            await second.value
            await third.value
            #expect(!runner.called(prefix: "use -g"))
            #expect(state.toolActionsDisabled("node"))
            node.resume.finish()
        } else {
            node.resume.finish()
            for await _ in bun.started {}
            #expect(!runner.called(prefix: "install -y pnpm"))
            bun.resume.finish()
        }
        await first.value
        await second.value
        await third.value
        #expect(runner.count("install -y pnpm@1.1.0") == 1)
        #expect(!state.busy)
    }

    @Test func reloadRecordsALoadErrorAndSkipsChecksAndAGoodLoadChecksEveryTool() async {
        let (runner, state) = setup()
        let listing = runner.calls.isEmpty ? #"{"node":[{"version":"22.15.0"},{"version":"22.14.0"}]}"# : ""
        runner.queue("ls --installed --json", [FakeRunner.failure("mise missing"), FakeRunner.ok(listing)])
        await state.reloadAndCheckTools()
        #expect(state.toolsLoaded)
        #expect(state.toolsError == "mise missing")
        #expect(!state.busy)
        #expect(!runner.called(prefix: "latest"))

        await state.reloadAndCheckTools()
        #expect(state.toolsError == nil)
        #expect(runner.count("latest node") == 1)
        let node = state.plugin("node")
        #expect(node?.status == .done)
        #expect(node?.installedVersions == ["22.15.0", "22.14.0"])
        #expect(!state.busy)
        #expect(state.progressLabel == Strings.checkComplete)
        #expect(state.progress == 100)
    }
}
