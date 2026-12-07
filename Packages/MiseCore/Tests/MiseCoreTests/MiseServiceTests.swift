import Foundation
import Testing
@testable import MiseCore

struct MiseServiceTests {
    @Test func deletingTheActiveGlobalVersionIsRefusedBeforeAnyUninstall() async throws {
        let runner = FakeRunner(["ls --global --json": CommandResult(stdout: #"{"node":[{"version":"22.0.0"}]}"#, stderr: "", exitCode: 0)])
        let mise = Mise(runner: runner)
        await #expect(throws: MiseError("cannot delete active global version")) {
            try await mise.deleteVersion(plugin: "node", version: "22.0.0")
        }
        #expect(await runner.calls == [["ls", "--global", "--json"]])
    }

    @Test func checkingUpdatesNeverInstalls() async throws {
        let runner = FakeRunner()
        runner.latest("node", ["20": "20.2.0"], overall: "22.3.0")
        let info = try await Mise(runner: runner).checkPluginUpdates(plugin: "node", baseVersion: "20.1.0", lines: ["18", "20"], includePrereleases: false)
        #expect(info.sameMajorLatest == "20.2.0")
        #expect(info.latestByLine == ["20": "20.2.0"])
        #expect(info.releaseLatest == "22.3.0")
        #expect(await runner.calls == [["latest", "node@18"], ["latest", "node@20"], ["latest", "node"]])
    }

    @Test func aLineMiseCannotResolveFailsTheWholeToolRatherThanLookingUpToDate() async throws {
        let partial = FakeRunner(["latest node@20": FakeRunner.ok("20.2.0")])
        partial.fail("latest node@22", "registry unreachable")
        let failed = try await Mise(runner: partial).checkPluginUpdates(plugin: "node", baseVersion: "20.1.0", lines: ["20", "22"], includePrereleases: false)
        #expect(failed.error == "registry unreachable")
        #expect(failed.latestByLine.isEmpty)
    }

    @Test func remoteListingIsFetchedOnlyForPreReleasesAndItsFailureHidesOnlyThePreRelease() async throws {
        let runner = FakeRunner()
        runner.latest("node", ["20": "20.2.0"], overall: "22.3.0")
        let stable = try await Mise(runner: runner).checkPluginUpdates(plugin: "node", baseVersion: "20.1.0", lines: ["20"], includePrereleases: false)
        #expect(stable.sameMajorLatest == "20.2.0")
        #expect(!runner.called(prefix: "ls-remote"))

        runner.fail("ls-remote node --json", "rate limited")
        let withPre = try await Mise(runner: runner).checkPluginUpdates(plugin: "node", baseVersion: "20.1.0", lines: ["20"], includePrereleases: true)
        #expect(withPre.error == nil)
        #expect(withPre.sameMajorLatest == "20.2.0")
        #expect(withPre.releaseLatest == "22.3.0")
        #expect(withPre.overallLatest == nil)
    }

    @Test func installedPluginsMergeGlobalOnlyTools() async throws {
        let runner = FakeRunner([
            "ls --installed --json": CommandResult(stdout: #"{"node":[{"version":"20.1.0"},{"version":"22.0.0"}]}"#, stderr: "", exitCode: 0),
            "ls --global --json": CommandResult(stdout: #"{"node":[{"version":"22.0.0"}],"ruby":[{"version":"3.4.0"}]}"#, stderr: "", exitCode: 0),
        ])
        let plugins = try await Mise(runner: runner).installedPlugins()
        #expect(plugins == [
            PluginSummary(name: "node", activeGlobalVersion: "22.0.0", installedVersions: ["22.0.0", "20.1.0"]),
            PluginSummary(name: "ruby", activeGlobalVersion: "3.4.0", installedVersions: []),
        ])
    }

    @Test func installedPluginsCarryInstallPathsAndWhatMiseReportsAsUnused() async throws {
        let runner = FakeRunner([
            "ls --installed --json": FakeRunner.ok(#"{"node":[{"version":"24.22.3","install_path":"/i/node/24.22.3"},{"version":"24.22.2","install_path":"/i/node/24.22.2"}],"bun":[{"version":"1.4.4"}]}"#),
            "ls --global --json": FakeRunner.ok(#"{"node":[{"version":"24.22.3"}]}"#),
            "ls --prunable --json": FakeRunner.ok(#"{"node":[{"version":"24.22.2"}]}"#),
        ])
        #expect(try await Mise(runner: runner).installedPlugins() == [
            PluginSummary(name: "bun", installedVersions: ["1.4.4"], unusedVersions: []),
            PluginSummary(name: "node", activeGlobalVersion: "24.22.3", installedVersions: ["24.22.3", "24.22.2"],
                          unusedVersions: ["24.22.2"], installPaths: ["24.22.3": "/i/node/24.22.3", "24.22.2": "/i/node/24.22.2"]),
        ])
        // A mise that cannot list prunable versions leaves usage unknown instead of failing the list.
        runner.fail("ls --prunable --json", "unexpected argument '--prunable'")
        #expect(try await Mise(runner: runner).installedPlugins().map(\.unusedVersions) == [nil, nil])
        // Neither can one that warns: it lists versions of a config it failed to resolve as prunable.
        runner.queue("ls --prunable --json", [CommandResult(
            stdout: #"{"flutter":[{"version":"stable"}]}"#, stderr: "mise WARN Failed to resolve tool version list for flutter", exitCode: 0)])
        #expect(try await Mise(runner: runner).installedPlugins().map(\.unusedVersions) == [nil, nil])
    }

    static let flutterWarning = "mise WARN  Failed to resolve tool version list for flutter: [~/.config/mise/config.toml] flutter@stable: flutter is set to backend 'https://github.com/epilo9er-oss/asdf-flutter.git#mise', which mise could not resolve"
    static let flutterReason = "[~/.config/mise/config.toml] flutter@stable: flutter is set to backend 'https://github.com/epilo9er-oss/asdf-flutter.git#mise', which mise could not resolve"

    func unresolvedFlutterRunner() -> FakeRunner {
        let runner = FakeRunner([
            "ls --installed --json": FakeRunner.ok(#"{"flutter":[{"version":"stable"}],"pnpm":[{"version":"12.27.0"},{"version":"12.26.0"}]}"#),
            "ls --global --json": FakeRunner.ok(#"{"flutter":[{"version":"stable"}],"pnpm":[{"version":"12.27.0"}]}"#),
        ])
        runner.queue("ls --prunable --json", [CommandResult(
            stdout: #"{"flutter":[{"version":"stable"}],"pnpm":[{"version":"12.26.0"}]}"#, stderr: Self.flutterWarning, exitCode: 0)])
        return runner
    }

    @Test func aWarningThatNamesOneToolBlocksOnlyThatTool() async throws {
        let mise = Mise(runner: unresolvedFlutterRunner())
        #expect(try await mise.installedPlugins() == [
            PluginSummary(name: "flutter", activeGlobalVersion: "stable", installedVersions: ["stable"],
                          unusedVersions: nil, unusedUnknownReason: Self.flutterReason),
            PluginSummary(name: "pnpm", activeGlobalVersion: "12.27.0", installedVersions: ["12.27.0", "12.26.0"],
                          unusedVersions: ["12.26.0"]),
        ])
    }

    @Test func aWarningThatNamesNoListedToolBlocksEveryTool() async throws {
        let runner = unresolvedFlutterRunner()
        // Unattributable: a warning without a tool, or one naming a tool absent from the listing.
        for stderr in [
            "mise WARN  something else went wrong",
            Self.flutterWarning.replacingOccurrences(of: "for flutter:", with: "for dart:"),
            Self.flutterWarning.replacingOccurrences(of: "mise WARN ", with: "WARN [src/toolset/mod.rs:42]"),
            Self.flutterWarning + "\nmise ERROR  something failed",
        ] {
            runner.queue("ls --prunable --json", [CommandResult(
                stdout: #"{"flutter":[{"version":"stable"}],"pnpm":[{"version":"12.26.0"}]}"#, stderr: stderr, exitCode: 0)])
            #expect(try await Mise(runner: runner).installedPlugins().map(\.unusedVersions) == [nil, nil])
        }
    }

    @Test func deleteWithAToolWarningRemovesOtherToolsButNeverTheWarnedOrGlobalOne() async throws {
        let runner = unresolvedFlutterRunner()
        let mise = Mise(runner: runner)
        await #expect(throws: MiseError.self) { try await mise.deleteVersion(plugin: "flutter", version: "stable") }
        _ = try await mise.deleteVersion(plugin: "pnpm", version: "12.26.0")
        #expect(runner.count("uninstall -y pnpm@12.26.0") == 1)
        #expect(!runner.called(prefix: "uninstall -y flutter"))

        // Even without the global guard's help, the warned tool's versions stay.
        runner.reply("ls --global --json", #"{"pnpm":[{"version":"12.27.0"}]}"#)
        await #expect(throws: MiseError.self) { try await mise.deleteVersion(plugin: "flutter", version: "stable") }
        #expect(!runner.called(prefix: "uninstall -y flutter"))
    }

    @Test func diskUsageSumsFilesAndReportsNothingForAMissingDirectory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mise-manager-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("bin"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(count: 100_000).write(to: dir.appendingPathComponent("bin/node"))
        #expect((DiskUsage.size(of: dir.path) ?? 0) >= 100_000)
        #expect(DiskUsage.size(of: dir.path + "-missing") == nil)
    }

    @Test func nonZeroExitUsesStderrThenFallback() async throws {
        let runner = FakeRunner(["plugins ls --core": CommandResult(stdout: "", stderr: "", exitCode: 2)])
        await #expect(throws: MiseError("failed to run 'mise plugins ls --core'")) {
            try await Mise(runner: runner).corePluginNames()
        }
    }
}

// Runs against the real mise when it is installed: proves spawning, PATH resolution, streaming and `ls --json` parsing.
struct MiseCLIIntegrationTests {
    static var miseAvailable: Bool { PathResolver.resolveMiseExecutable().hasPrefix("/") }

    @Test func largeOutputDoesNotBlockOnTheOtherPipe() async throws {
        let cli = MiseCLI()
        // The watchdog makes a pipe deadlock fail instead of hanging the test runner.
        let result = try await cli.runShell("/bin/sh", ["-c", """
            (sleep 5; kill -TERM $$) >/dev/null 2>&1 &
            watchdog=$!
            sleep 0.1
            i=0
            while [ "$i" -lt 10000 ]; do
                printf '0123456789abcdef\\n'
                i=$((i + 1))
            done
            printf '완료\\r\\n마지막' >&2
            kill "$watchdog"
            """])
        #expect(result.exitCode == 0)
        #expect(result.stdout == String(repeating: "0123456789abcdef\n", count: 10000))
        #expect(result.stderr == "완료\n마지막\n")
    }

    @Test(.enabled(if: miseAvailable)) func versionIsStreamedAndReturned() async throws {
        let cli = MiseCLI()
        let version = try await Mise(runner: cli).version()
        #expect(version?.isEmpty == false)
        var first: OutputLine?
        for await line in cli.output { first = line; break }
        #expect(first?.stream == .stdout)
        #expect(first?.line == version)
    }

    @Test(.enabled(if: miseAvailable)) func installedPluginsParseRealOutput() async throws {
        let plugins = try await Mise(runner: MiseCLI()).installedPlugins()
        #expect(plugins.allSatisfy { !$0.name.isEmpty })
    }

    @Test func unresolvableMiseFailsWithThePathDiagnostic() async {
        let cli = MiseCLI(environment: ["MISE_BIN": "/nonexistent/mise", "PATH": "/nonexistent", "HOME": "/nonexistent"])
        do {
            _ = try await cli.runMise(["--version"])
            Issue.record("expected a spawn failure")
        } catch {
            #expect("\(error)".hasPrefix("failed to spawn mise executable '/nonexistent/mise' (PATH='/nonexistent:"))
        }
    }

    @Test func unknownExecutableReportsSpawnFailure() async throws {
        let cli = MiseCLI()
        let result = try await cli.runShell("definitely-not-a-real-binary-xyz", [])
        #expect(result.exitCode != 0)
    }
}
