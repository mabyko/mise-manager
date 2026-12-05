import Testing
@testable import MiseCore

// Mirrors src/mainview/features/updates.test.ts and the action half of core/runtime.test.ts.
@MainActor struct UpdatesTests {
    @Test func allUpdateSourcesAreCheckedOnceAndOverlappingChecksAreSkipped() async {
        let runner = FakeRunner()
        let state = makeState(runner, latest: { runner.mark("__latest__"); return "v9.9.9" })
        runner.reply("--version", "2026.9.5 macos-arm64")
        runner.installed([("node", "22.14.0", ["22.14.0"])])

        async let first = state.checkAllUpdates()
        await state.checkAllUpdates()
        _ = await first

        for key in ["--version", "ls --installed --json", "__latest__", "latest node", "plugins ls --user --outdated"] {
            #expect(runner.count(key) == 1, "\(key)")
        }
        #expect(runner.index("--version")! < runner.index("ls --installed --json")!)
        #expect(runner.index("ls --installed --json")! < runner.index("__latest__")!)
        #expect(runner.index("__latest__")! < runner.index("latest node")!)
        #expect(!state.updateCheckRunning)
        #expect(!state.busy)
        #expect(state.progressLabel == Strings.checkComplete)

        // Skipped because other work is running: the scheduler retries once that work is done.
        state.setBusy(true)
        #expect(await state.checkAllUpdates() == false)
        #expect(runner.count("--version") == 1)
        state.setBusy(false)
        #expect(await state.checkAllUpdates())
    }

    @Test func theMenuBarTitleCountsUpdatesAndItsToolTipNamesTheFirstFailure() {
        let state = makeState(FakeRunner())
        state.plugins = [PluginRow(name: "node", activeGlobalVersion: "22.14.0", installedVersions: ["22.14.0"],
                                   status: .error, error: "network down\nretry later")]
        let failing = state.updateSummary
        #expect(failing.menuBarTitle(checking: false) == "!")
        #expect(failing.menuBarTitle(checking: true) == "…")
        #expect(failing.menuBarToolTip(checking: false) == "Mise Manager · 업데이트 0개 · 확인 실패: node: network down")

        state.plugins = [PluginRow(name: "node", activeGlobalVersion: "22.14.0", installedVersions: ["22.14.0"],
                                   latestByLine: ["22": "22.15.0"], sameMajorLatest: "22.15.0", status: .done)]
        #expect(state.updateSummary.menuBarTitle(checking: false) == "1")
    }

    @Test func aCheckedToolWithNothingToCompareIsListedInsteadOfLeavingTheCheckUnfinished() async {
        let runner = FakeRunner()
        let state = makeState(runner, latest: { "v2026.9.5" })
        runner.reply("--version", "2026.9.5 macos-arm64")
        runner.reply("version --json", #"{"latest":"2026.9.5"}"#)
        runner.installed([("http:tla2tools", nil, ["1.7.4"]), ("node", "22.14.0", ["22.14.0"])])
        runner.latest("node", ["22": "22.14.0"], overall: "22.14.0")

        await state.checkAllUpdates()
        #expect(state.updateSummary.errors.isEmpty)
        #expect(state.updateSummary.uncomparable == ["http:tla2tools 1.x"])
        #expect(!state.updateSummary.attention)

        // One unanswered line of an otherwise current tool is named too, so it never passes as checked.
        state.plugins[1].installedVersions = ["27.0.0-alpha.1", "22.14.0"]
        #expect(state.updateSummary.uncomparable == ["http:tla2tools 1.x", "node 27.x"])
        state.plugins[1].installedVersions = ["22.14.0"]

        for global in ["22.14.0", "pypy3.10-7.3.19"] {
            state.plugins[1].activeGlobalVersion = global
            state.plugins[1].installedVersions = ["22.14.0", "pypy3.10-7.3.19", "stable"]
            #expect(state.updateSummary.uncomparable == ["http:tla2tools 1.x", "node pypy3.10-7.3.19"])
            #expect(!state.updateSummary.attention)
        }
        state.plugins[1].installedVersions = ["stable"]
        #expect(state.updateSummary.uncomparable == ["http:tla2tools 1.x"])
        state.plugins[1].installedVersions = ["22.14.0"]

        // A tool that has not been checked still asks for a check.
        state.plugins[0].status = .idle
        #expect(state.updateSummary.attention)
        #expect(state.updateSummary.uncomparable.isEmpty)
    }

    @Test func theOwnerHandlesATrayInstallOnceAndKeepsTheGlobalDefault() async {
        let runner = FakeRunner()
        let state = makeState(runner)
        state.plugins = [PluginRow(
            name: "node", activeGlobalVersion: "26.0.0", installedVersions: ["26.0.0", "24.20.0"],
            latestByLine: ["26": "26.1.0", "24": "24.21.0"], sameMajorLatest: "26.1.0", releaseLatest: "26.1.0", status: .done)]
        runner.installed([("node", "26.0.0", ["26.0.0", "24.20.0", "24.21.0"])])
        let id = state.updateSummary.items.first { $0.to == "24.21.0" }!.id

        await state.run(.apply(id: id))
        #expect(runner.count("install -y node@24.21.0") == 1)
        #expect(!runner.called(prefix: "use"))
        #expect(state.plugins[0].installedVersions.contains("24.21.0"))
        #expect(state.plugins[0].activeGlobalVersion == "26.0.0")
        #expect(state.updateSummary.items.map(\.to) == ["26.1.0"])

        await state.run(.apply(id: id))
        await state.run(.use(name: "node", version: "99.0.0"))
        #expect(runner.calls.filter { $0.first == "install" }.count == 1)
        #expect(!runner.called(prefix: "use"))

        state.updateCheckRunning = true
        await state.run(.apply(id: state.updateSummary.items[0].id))
        #expect(runner.calls.filter { $0.first == "install" }.count == 1)
    }
}

@MainActor struct StartupTests {
    @Test func missingMiseLandsOnTheMiseTabWithoutTouchingTools() async {
        let runner = FakeRunner()
        let state = makeState(runner)
        runner.fail("--version", "not found")
        await state.startup()
        #expect(!state.miseIsInstalled)
        #expect(state.activeTab == .mise)
        #expect(state.progressLabel == Strings.miseRequired)
        #expect(!runner.called(prefix: "ls"))
    }

    @Test func intervalTimerIsArmedEvenWhenMiseIsMissing() async {
        let runner = FakeRunner()
        let state = makeState(runner)
        state.settings.checkIntervalHours = 1
        runner.fail("--version", "not found")
        await state.startup()
        #expect(state.intervalTask != nil)
        state.settings.checkIntervalHours = 0
        state.scheduleIntervalChecks()
        #expect(state.intervalTask == nil)
    }

    @Test func startupWithoutAutomaticChecksLoadsToolsButNeverChecksRemotes() async {
        let runner = FakeRunner()
        let state = makeState(runner)
        state.settings.checkOnStartup = false
        runner.reply("--version", "2026.9.5")
        runner.installed([("node", "22.14.0", ["22.14.0"])])
        await state.startup()
        #expect(state.miseVersion == "2026.9.5")
        #expect(state.plugins.map(\.name) == ["node"])
        #expect(!runner.called(prefix: "latest"))
        #expect(!state.busy)
    }
}
