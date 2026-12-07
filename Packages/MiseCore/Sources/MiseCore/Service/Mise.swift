import Foundation

/// The 20 mise operations the UI calls (was 20 `tauri::command`s). Pure parsing lives in
/// `Parsers`; this type only sequences subprocess calls. Inject a fake `CommandRunner` in tests.
public struct Mise: Sendable {
    public let runner: any CommandRunner
    /// mise config.toml to edit for tool_alias; nil resolves the user's real one.
    public let configPath: String?

    public init(runner: any CommandRunner, configPath: String? = nil) {
        self.runner = runner
        self.configPath = configPath
    }

    func aliasPath() throws -> String { try configPath ?? ToolAliasEditor.configPath() }

    static func errOr(_ stderr: String, _ fallback: String) -> String {
        let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    /// Non-zero exit becomes a user-facing error (stderr, or the fallback when stderr is empty).
    func runOK(_ args: [String], fallback: String) async throws -> CommandResult {
        let result = try await runner.runMise(args)
        guard result.exitCode == 0 else { throw MiseError(Self.errOr(result.stderr, fallback)) }
        return result
    }

    func lines(_ args: [String], fallback: String) async throws -> [String] {
        Parsers.trimmedLines(try await runOK(args, fallback: fallback).stdout)
    }

    // MARK: mise itself

    public func version() async throws -> String? {
        try await lines(["--version"], fallback: "failed to run 'mise --version'").first
    }

    public func isInstalled() async -> Bool {
        (try? await version()) != nil
    }

    /// Let mise resolve durations, environment overrides and its self-update policy.
    public func releasePolicy() async throws -> MiseReleasePolicy {
        let repository = try await effectiveSetting("self_update.repository") ?? "jdx/mise"
        let apiURL = try await effectiveSetting("self_update.api_url") ?? "https://api.github.com"
        // ponytail: public release index only; fetch source-specific metadata if custom repositories are needed.
        guard repository == "jdx/mise", apiURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "https://api.github.com" else {
            throw MiseError("사용자 지정 mise 릴리스 저장소는 앱에서 확인할 수 없습니다. 터미널에서 mise self-update를 사용하세요.")
        }
        let minimumAge: String
        if let age = try await effectiveSetting("self_update.minimum_release_age") {
            minimumAge = age
        } else {
            minimumAge = try await effectiveSetting("minimum_release_age") ?? "24h"
        }
        let versionResult = try await runOK(["version", "--json"], fallback: "mise 업데이트 후보를 확인하지 못했습니다.")
        let version = try JSONSerialization.jsonObject(with: Data(versionResult.stdout.utf8)) as? [String: Any]
        guard let eligible = version?["latest"] as? String,
              eligible.wholeMatch(of: /v?\d+\.\d+\.\d+/) != nil else {
            throw MiseError("mise 정책에 맞는 업데이트 후보를 확인하지 못했습니다. 네트워크와 mise 버전을 확인하세요.")
        }
        return MiseReleasePolicy(eligibleVersion: eligible, minimumAge: minimumAge)
    }

    private func effectiveSetting(_ key: String) async throws -> String? {
        let result = try await runner.runMise(["settings", "get", key])
        if result.exitCode != 0 {
            if result.stderr.contains("Setting [\(key)] is not set") { return nil }
            throw MiseError(Self.errOr(result.stderr, "mise 설정을 확인하지 못했습니다: \(key)"))
        }
        let value = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw MiseError("mise 설정 응답이 비어 있습니다: \(key)") }
        return value
    }

    public func selfUpdate() async throws -> MiseSelfUpdateResult {
        let before = (try? await version()) ?? nil
        let result = try await runOK(
            ["self-update", "-y", "--no-plugins"],
            fallback: "mise self-update failed; package-manager installations must be updated through their package manager"
        )
        let after = (try? await version()) ?? before
        return MiseSelfUpdateResult(
            beforeVersion: before, afterVersion: after,
            stdout: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines),
            stderr: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    func installMise(_ program: String, _ args: [String]) async throws -> MiseInstallResult {
        let result = try await runner.runShell(program, args)
        return MiseInstallResult(
            success: result.exitCode == 0,
            stdout: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines),
            stderr: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    public func installViaSh() async throws -> MiseInstallResult {
        try await installMise("sh", ["-c", "curl https://mise.run | sh"])
    }

    public func installViaBrew() async throws -> MiseInstallResult {
        try await installMise("brew", ["install", "mise"])
    }

    // MARK: Tool versions

    /// Not exposed to the UI directly; guards deletion and fills active versions.
    func globalPlugins() async throws -> [String: [String]] {
        try Parsers.parseGlobalPlugins(
            try await runOK(["ls", "--global", "--json"], fallback: "cannot read global tool versions").stdout)
    }

    /// `versions`: installed versions that no tracked config or running process selects.
    /// `unresolved`: tools mise warned it could not resolve, with its reason. mise still exits 0 and
    /// lists such a tool's configured versions as prunable, so they are never trusted.
    struct Prunable {
        var versions: [String: [String]]
        var unresolved: [String: String]
    }

    /// Nil when mise cannot answer, or warns about something it does not pin on a listed tool,
    /// instead of failing the tool list.
    func prunableVersions() async -> Prunable? {
        guard let result = try? await runner.runMise(["ls", "--prunable", "--json"]), result.exitCode == 0,
              let unresolved = Parsers.parseUnresolvedTools(result.stderr),
              let versions = try? Parsers.parseInstalledPlugins(result.stdout),
              // A warned name missing from the listing may be an alias of a listed tool: trust nothing.
              unresolved.keys.allSatisfy({ versions[$0] != nil }) else { return nil }
        return Prunable(versions: versions, unresolved: unresolved)
    }

    public func installedPlugins() async throws -> [PluginSummary] {
        let stdout = try await runOK(["ls", "--installed", "--json"], fallback: "failed to run 'mise ls --installed --json'").stdout
        let installed = try Parsers.parseInstalledPlugins(stdout)
        let paths = Parsers.parseInstallPaths(stdout)
        let globals = try await globalPlugins()
        let prunable = await prunableVersions()
        var summaries = installed.compactMap { plugin, versions -> PluginSummary? in
            versions.isEmpty ? nil
                : PluginSummary(
                    name: plugin, activeGlobalVersion: globals[plugin]?.first, installedVersions: versions,
                    unusedVersions: prunable.flatMap { $0.unresolved[plugin] == nil ? $0.versions[plugin] ?? [] : nil },
                    unusedUnknownReason: prunable?.unresolved[plugin], installPaths: paths[plugin] ?? [:])
        }
        for (plugin, versions) in globals where installed[plugin]?.isEmpty != false && !versions.isEmpty {
            summaries.append(PluginSummary(name: plugin, activeGlobalVersion: versions.first, installedVersions: []))
        }
        return summaries.sorted { $0.name < $1.name }
    }

    /// What mise itself resolves for a request such as `node` or `node@24`; nil when it has nothing.
    func latest(_ request: String) async throws -> String? {
        Parsers.trimmedLines(try await runOK(["latest", request], fallback: "failed to resolve the latest \(request)").stdout).last
    }

    /// mise's latest for every installed line and for the tool overall. Any failed `latest` becomes
    /// the row's error: a tool is never reported up to date on partial answers. The remote listing
    /// (hundreds of KB for java) only feeds the pre-release candidate, so it is fetched only when
    /// pre-releases are shown, and its failure only hides that candidate.
    public func checkPluginUpdates(
        plugin: String, baseVersion: String, lines: [String], includePrereleases: Bool
    ) async throws -> PluginUpdateInfo {
        do {
            var lineLatest: [String: String] = [:]
            for line in lines { lineLatest[line] = try await latest("\(plugin)@\(line)") }
            let releaseLatest = try await latest(plugin)
            var remote = ""
            if includePrereleases, let result = try? await runner.runMise(["ls-remote", plugin, "--json"]), result.exitCode == 0 {
                remote = result.stdout
            }
            return UpdatePlanner.plan(
                plugin: plugin, baseVersion: baseVersion, remoteStdout: remote,
                lineLatest: lineLatest, releaseLatest: releaseLatest)
        } catch let error as MiseError {
            return PluginUpdateInfo(plugin: plugin, baseVersion: baseVersion, error: error.message)
        }
    }

    func toolCommand(_ args: [String], plugin: String, version: String, fallback: String) async throws -> UpdateResult {
        let result = try await runOK(args, fallback: fallback)
        return UpdateResult(plugin: plugin, targetVersion: version, stdout: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func useGlobal(plugin: String, version: String) async throws -> UpdateResult {
        let spec = "\(plugin)@\(version)"
        return try await toolCommand(["use", "-g", "-y", spec], plugin: plugin, version: version, fallback: "failed to set global version for \(spec)")
    }

    public func install(plugin: String, version: String) async throws -> UpdateResult {
        let spec = "\(plugin)@\(version)"
        return try await toolCommand(["install", "-y", spec], plugin: plugin, version: version, fallback: "failed to install \(spec)")
    }

    /// The last guard before `mise uninstall`: removes only a version mise reports unused right now.
    /// Never the global selection, never one a tracked config selects, and nothing when mise cannot tell.
    public func deleteVersion(plugin: String, version: String) async throws -> UpdateResult {
        if try await globalPlugins()[plugin]?.contains(version) == true {
            throw MiseError("cannot delete active global version")
        }
        let spec = "\(plugin)@\(version)"
        guard let prunable = await prunableVersions() else {
            throw MiseError("mise could not tell whether \(spec) is in use; not deleted")
        }
        if let reason = prunable.unresolved[plugin] {
            throw MiseError("mise could not tell whether \(spec) is in use (\(reason)); not deleted")
        }
        guard prunable.versions[plugin]?.contains(version) == true else { throw MiseError("\(spec) is in use; not deleted") }
        return try await toolCommand(["uninstall", "-y", spec], plugin: plugin, version: version, fallback: "failed to uninstall \(spec)")
    }

    // MARK: Plugin definitions

    public func outdatedPluginDefinitions() async throws -> [String] {
        let plugins = Parsers.parsePluginInfoLines(
            try await runOK(["plugins", "ls", "--user"], fallback: "cannot read installed plugins").stdout).map(\.name)
        let result = try await runOK(
            ["plugins", "ls", "--user", "--outdated"],
            fallback: "cannot check plugin updates; this mise version may not support --outdated")
        return try Parsers.parseOutdatedPlugins(stdout: result.stdout, stderr: result.stderr, plugins: plugins)
    }

    public func installedUserPluginInfos() async throws -> [PluginDefinitionInfo] {
        let result = try await runOK(["plugins", "ls", "--user", "--urls"], fallback: "failed to run 'mise plugins ls --user --urls'")
        let aliases = try ToolAliasEditor.readUserAliases(at: try aliasPath())
        return Parsers.parsePluginInfoLines(result.stdout).map { info in
            var info = info
            if let alias = aliases[info.name] {
                info.url = alias
                info.source = "tool_alias"
            } else {
                info.source = "mise_user"
            }
            return info
        }.sorted { $0.name < $1.name }
    }

    public func corePluginNames() async throws -> [String] {
        try await lines(["plugins", "ls", "--core"], fallback: "failed to run 'mise plugins ls --core'").sorted()
    }

    public func installedToolNames() async throws -> [String] {
        let result = try await runOK(["ls", "--installed", "--json"], fallback: "failed to run 'mise ls --installed --json'")
        guard let entries = (try? Parsers.json(result.stdout)) as? [String: Any] else {
            throw MiseError("failed to parse JSON from 'mise ls --installed --json'")
        }
        return entries.keys.sorted()
    }

    public func remotePluginInfos() async throws -> [PluginDefinitionInfo] {
        let result = try await runOK(["plugins", "ls-remote", "--urls"], fallback: "failed to run 'mise plugins ls-remote --urls'")
        return Parsers.parsePluginInfoLines(result.stdout).sorted { $0.name < $1.name }
    }

    public func updatePluginDefinition(_ plugin: String) async throws -> PluginInstallResult {
        // Empty input to `plugins update` means ALL plugins; require one installed name.
        if plugin.isEmpty || plugin.hasPrefix("-") || plugin.contains("#") { throw MiseError("invalid plugin name") }
        let installed = try await lines(["plugins", "ls", "--user"], fallback: "cannot read installed plugins")
        guard installed.contains(plugin) else {
            throw MiseError("only installed external plugins can be updated; update mise for core plugins")
        }
        let result = try await runOK(["plugins", "update", plugin], fallback: "plugin update failed")
        return PluginInstallResult(plugin: plugin, stdout: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func installPluginDefinition(
        plugin: String, gitUrl: String? = nil, force: Bool = false, removeToolAlias: Bool = false
    ) async throws -> PluginInstallResult {
        var args = ["plugins", "install", "-y"]
        if force { args.append("--force") }
        args.append(plugin)
        let url = gitUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url, !url.isEmpty { args.append(url) }

        let result = try await runOK(args, fallback: "failed to install plugin '\(plugin)'")
        var stdout = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        func append(_ extra: String) { stdout = stdout.isEmpty ? extra : stdout + "\n" + extra }

        if let url, !url.isEmpty {
            append("Updated tool_alias in \(try ToolAliasEditor.updateUserAlias(at: try aliasPath(), plugin: plugin, gitUrl: url)).")
        } else if removeToolAlias {
            append("Removed tool_alias from \(try ToolAliasEditor.removeUserAlias(at: try aliasPath(), plugin: plugin)).")
        }
        return PluginInstallResult(plugin: plugin, stdout: stdout)
    }

    public func uninstallPluginDefinition(_ plugin: String) async throws -> PluginInstallResult {
        let result = try await runOK(["plugins", "uninstall", "-y", plugin], fallback: "failed to uninstall plugin '\(plugin)'")
        return PluginInstallResult(plugin: plugin, stdout: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
