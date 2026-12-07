import Foundation

/// Pure parsers for mise output. Port of the parsing halves of mise.rs / catalog.rs.
enum Parsers {
    static func sanitizeVersion(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func dedupe(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }

    static func trimmedLines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func json(_ text: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
    }

    /// `ls-remote --json` yields strings or `{version: …}` objects; plain lines are the fallback.
    static func parseRemoteVersions(_ stdout: String) -> [String] {
        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        if let entries = (try? json(trimmed)) as? [Any] {
            return entries.compactMap { entry in
                if let s = entry as? String { return sanitizeVersion(s) }
                if let obj = entry as? [String: Any], let v = obj["version"] as? String { return sanitizeVersion(v) }
                return nil
            }
        }
        return trimmedLines(trimmed)
    }

    /// `plugins ls --urls` rows: `name url`; a `*`-prefixed second column is a marker, not a URL.
    static func parsePluginInfoLines(_ stdout: String) -> [PluginDefinitionInfo] {
        trimmedLines(stdout).compactMap { line -> PluginDefinitionInfo? in
            let cols = line.split(whereSeparator: \.isWhitespace)
            guard let name = cols.first, !name.isEmpty else { return nil }
            let url = cols.dropFirst().first.map(String.init).flatMap { $0.hasPrefix("*") ? nil : $0 }
            return PluginDefinitionInfo(name: String(name), url: url)
        }
    }

    static func versions(fromEntry value: Any) -> [String] {
        guard let entries = value as? [Any] else { return [] }
        return entries.compactMap { (($0 as? [String: Any])?["version"] as? String).flatMap(sanitizeVersion) }
    }

    /// `ls --global --json`. Fails closed: unreadable data must never authorize a deletion.
    static func parseGlobalPlugins(_ stdout: String) throws -> [String: [String]] {
        let parsed: Any
        do { parsed = try json(stdout) } catch { throw MiseError("cannot parse global tool versions: \(error.localizedDescription)") }
        guard let entries = parsed as? [String: Any] else { throw MiseError("unexpected global tool JSON shape") }
        var result: [String: [String]] = [:]
        for (plugin, raw) in entries {
            guard let rows = raw as? [Any] else { throw MiseError("unexpected global version list") }
            if rows.contains(where: { ($0 as? [String: Any])?["version"] as? String == nil }) {
                throw MiseError("missing global tool version")
            }
            result[plugin] = versions(fromEntry: raw)
        }
        return result
    }

    /// `ls --installed --json`: tool → installed versions, newest first. Non-array values are skipped.
    static func parseInstalledPlugins(_ stdout: String) throws -> [String: [String]] {
        guard let parsed = try? json(stdout) else { throw MiseError("failed to parse JSON from 'mise ls --installed --json'") }
        guard let entries = parsed as? [String: Any] else { throw MiseError("unexpected installed tool JSON shape from mise") }
        var result: [String: [String]] = [:]
        for (plugin, raw) in entries where raw is [Any] {
            result[plugin] = dedupe(versions(fromEntry: raw)).sorted { Version.compare($0, $1) == .orderedDescending }
        }
        return result
    }

    /// `ls --installed --json`: tool → version → install directory. Best effort; sizes are optional.
    static func parseInstallPaths(_ stdout: String) -> [String: [String: String]] {
        guard let entries = (try? json(stdout)) as? [String: Any] else { return [:] }
        return entries.compactMapValues { raw in
            guard let rows = raw as? [[String: Any]] else { return nil }
            var paths: [String: String] = [:]
            for row in rows {
                if let version = (row["version"] as? String).flatMap(sanitizeVersion), let path = row["install_path"] as? String {
                    paths[version] = path
                }
            }
            return paths
        }
    }

    /// `ls --prunable`'s stderr: tool → mise's reason for each `WARN Failed to resolve tool version
    /// list for <tool>: <reason>`. Nil when any warning or error names no tool, so no answer is trusted.
    static func parseUnresolvedTools(_ stderr: String) -> [String: String]? {
        let prefix = "Failed to resolve tool version list for "
        var tools: [String: String] = [:]
        for line in stderr.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            // Any other warning or error, such as debug logging's `WARN [src:line] …`, trusts nothing.
            guard line.contains("WARN") || line.contains("ERROR") else { continue }
            guard line.hasPrefix("mise WARN") else { return nil }
            let message = line.dropFirst("mise WARN".count).drop(while: \.isWhitespace)
            guard message.hasPrefix(prefix), let colon = message.range(of: ": ") else { return nil }
            let tool = String(message[message.index(message.startIndex, offsetBy: prefix.count)..<colon.lowerBound])
            guard !tool.isEmpty, !tool.contains(" ") else { return nil }
            tools[tool] = String(message[colon.upperBound...])
        }
        return tools
    }

    /// `plugins ls --user --outdated`: a plugin mise could not check only warns on stderr as
    /// `WARN <plugin>: <error>`, so such a line, or any error, fails the check. Other warnings
    /// (a config mise could not resolve, a deprecation) are not about plugins.
    static func parseOutdatedPlugins(stdout: String, stderr: String, plugins: [String]) throws -> [String] {
        let failures = stderr.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { line in
            if line.hasPrefix("mise ERROR") { return true }
            guard line.hasPrefix("mise WARN") else { return false }
            let message = line.dropFirst("mise WARN".count).drop(while: \.isWhitespace)
            return plugins.contains { message.hasPrefix("\($0):") }
        }
        if !failures.isEmpty { throw MiseError(failures.joined(separator: "\n")) }
        // Piped output is a headerless table: name, URL, ref, local SHA, remote SHA.
        return stdout.split(separator: "\n").compactMap { $0.split(whereSeparator: \.isWhitespace).first.map(String.init) }
    }
}
