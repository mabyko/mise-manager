import Foundation

public struct PluginSummary: Equatable, Sendable {
    public var name: String
    public var activeGlobalVersion: String?
    public var installedVersions: [String]
    /// Installed versions that no tracked config or running process selects (`mise ls --prunable`).
    /// Nil when this mise could not tell.
    public var unusedVersions: [String]?
    /// mise's reason when it named this tool as one it could not resolve; usage is then unknown.
    public var unusedUnknownReason: String?
    /// Version → install directory, for disk usage.
    public var installPaths: [String: String]

    public init(
        name: String, activeGlobalVersion: String? = nil, installedVersions: [String] = [],
        unusedVersions: [String]? = nil, unusedUnknownReason: String? = nil, installPaths: [String: String] = [:]
    ) {
        self.name = name
        self.activeGlobalVersion = activeGlobalVersion
        self.installedVersions = installedVersions
        self.unusedVersions = unusedVersions
        self.unusedUnknownReason = unusedUnknownReason
        self.installPaths = installPaths
    }
}

public struct PluginUpdateInfo: Equatable, Sendable {
    public var plugin: String
    public var baseVersion: String
    public var sameMajorLatest: String?
    public var latestByLine: [String: String]
    public var releaseLatest: String?
    public var overallLatest: String?
    public var error: String?

    public init(
        plugin: String, baseVersion: String, sameMajorLatest: String? = nil,
        latestByLine: [String: String] = [:], releaseLatest: String? = nil,
        overallLatest: String? = nil, error: String? = nil
    ) {
        self.plugin = plugin
        self.baseVersion = baseVersion
        self.sameMajorLatest = sameMajorLatest
        self.latestByLine = latestByLine
        self.releaseLatest = releaseLatest
        self.overallLatest = overallLatest
        self.error = error
    }
}

public struct UpdateResult: Equatable, Sendable {
    public var plugin: String
    public var targetVersion: String
    public var stdout: String

    public init(plugin: String, targetVersion: String, stdout: String) {
        self.plugin = plugin
        self.targetVersion = targetVersion
        self.stdout = stdout
    }
}

public struct PluginInstallResult: Equatable, Sendable {
    public var plugin: String
    public var stdout: String

    public init(plugin: String, stdout: String) {
        self.plugin = plugin
        self.stdout = stdout
    }
}

public struct PluginDefinitionInfo: Equatable, Sendable {
    public var name: String
    public var url: String?
    /// "tool_alias" | "mise_user" for installed user plugins; nil for remote listings.
    public var source: String?

    public init(name: String, url: String? = nil, source: String? = nil) {
        self.name = name
        self.url = url
        self.source = source
    }
}

public struct MiseSelfUpdateResult: Equatable, Sendable {
    public var beforeVersion: String?
    public var afterVersion: String?
    public var stdout: String
    public var stderr: String

    public init(beforeVersion: String?, afterVersion: String?, stdout: String, stderr: String) {
        self.beforeVersion = beforeVersion
        self.afterVersion = afterVersion
        self.stdout = stdout
        self.stderr = stderr
    }
}

public struct MiseInstallResult: Equatable, Sendable {
    public var success: Bool
    public var stdout: String
    public var stderr: String

    public init(success: Bool, stdout: String, stderr: String) {
        self.success = success
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Every failure the UI shows is a plain message (Rust used `Result<_, String>`).
public struct MiseError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
}
