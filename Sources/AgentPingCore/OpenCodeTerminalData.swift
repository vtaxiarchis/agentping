import Foundation

/// One process row from `ps -ax -o pid=,ppid=,tty=,command=`.
public struct OpenCodeProcessEntry: Equatable {
    public let pid: String
    public let ppid: String
    public let tty: String
    public let command: String

    public init(pid: String, ppid: String, tty: String, command: String) {
        self.pid = pid
        self.ppid = ppid
        self.tty = tty
        self.command = command
    }
}

/// A live OpenCode TUI candidate resolved from the process list, with the
/// terminal identity taken from the TUI process itself (not the long-lived
/// background service that runs the plugin).
public struct OpenCodeTerminalCandidate: Equatable {
    public let pid: String
    public let ppid: String
    public let tty: String
    public let command: String
    public let cwd: String?
    public let environment: [String: String]
    public let bundleID: String?

    public init(pid: String,
                ppid: String,
                tty: String,
                command: String,
                cwd: String? = nil,
                environment: [String: String] = [:],
                bundleID: String? = nil) {
        self.pid = pid
        self.ppid = ppid
        self.tty = tty
        self.command = command
        self.cwd = cwd
        self.environment = environment
        self.bundleID = bundleID
    }
}

/// Pure parsing and matching helpers for resolving a live OpenCode TUI
/// process to its terminal. The OpenCode plugin runs in a long-lived service
/// whose environment can be stale; the TUI process still carries the real
/// terminal/PTY environment for wherever it is running right now.
public enum OpenCodeTerminalData {
    public static func parseProcessEntries(_ output: String) -> [OpenCodeProcessEntry] {
        var entries: [OpenCodeProcessEntry] = []
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 3, whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 4,
                  parts[0].unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }),
                  parts[1].unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) else { continue }
            let command = parts[3].trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty else { continue }
            entries.append(OpenCodeProcessEntry(pid: parts[0], ppid: parts[1],
                                                tty: parts[2], command: command))
        }
        return entries
    }

    private static let nonInteractiveSubcommands: Set<String> = [
        "serve", "service", "acp", "run", "debug", "api", "auth", "mcp",
        "plugin", "models", "stats", "upgrade", "update", "uninstall",
        "pair", "machine", "reload", "completions", "--help", "-h",
        "--version", "-v", "--completions",
    ]

    /// True for an OpenCode TUI process: the `opencode`/`opencode-tui`
    /// executable attached to a real controlling TTY, running interactively
    /// (not `serve`, `run`, `acp`, etc.).
    public static func isOpenCodeTUI(entry: OpenCodeProcessEntry) -> Bool {
        guard TerminalFocusData.normalizeTTY(entry.tty) != nil else { return false }
        let tokens = entry.command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let executable = tokens.first else { return false }
        let base = (executable as NSString).lastPathComponent.lowercased()
        guard base == "opencode" || base == "opencode-tui" else { return false }
        for argument in tokens.dropFirst() {
            let lowered = argument.lowercased()
            if nonInteractiveSubcommands.contains(lowered) { return false }
            if lowered.hasPrefix("--service") { return false }
        }
        return true
    }

    /// Parses the `n<path>` line from `lsof -a -p <pid> -d cwd -Fn`.
    public static func parseLsofCwd(_ output: String) -> String? {
        for line in output.split(separator: "\n") where line.hasPrefix("n") {
            let path = String(line.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty { return path }
        }
        return nil
    }

    /// Extracts `KEY=VALUE` environment tokens from `ps eww -p <pid> -o command=`.
    /// Terminal identity values don't contain whitespace; unrelated values that
    /// do (for example PATH entries) are harmlessly skipped.
    public static func parseProcessEnvironment(_ output: String) -> [String: String] {
        var result: [String: String] = [:]
        let tokens = output.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
        for token in tokens {
            let value = String(token)
            guard let equals = value.firstIndex(of: "=") else { continue }
            let key = String(value[..<equals])
            guard !key.isEmpty,
                  key.unicodeScalars.first.map({ $0 == "_" || ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122) }) == true,
                  key.unicodeScalars.allSatisfy({
                      $0 == "_" || ($0.value >= 65 && $0.value <= 90)
                          || ($0.value >= 97 && $0.value <= 122)
                          || ($0.value >= 48 && $0.value <= 57)
                  }) else { continue }
            result[key] = String(value[value.index(after: equals)...])
        }
        return result
    }

    public static func normalizedPath(_ path: String) -> String {
        var value = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count > 1 && value.hasSuffix("/") { value.removeLast() }
        return URL(fileURLWithPath: value).resolvingSymlinksInPath().path
    }

    private static func commandContainsDirectory(_ command: String, target: String, cwd: String?) -> Bool {
        let tokens = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init).dropFirst()
        for rawToken in tokens {
            var token = rawToken.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if token.isEmpty || token.hasPrefix("-") { continue }
            if !token.hasPrefix("/") {
                guard let cwd, !cwd.isEmpty else { continue }
                token = (cwd as NSString).appendingPathComponent(token)
            }
            if normalizedPath(token) == target { return true }
        }
        return false
    }

    /// Picks the live OpenCode TUI that most likely raised an alert. Prefer an
    /// exact working-directory (or command-line directory argument) match; use
    /// the single candidate when there is only one; and for multiple matches
    /// with the same directory, only use the reported TTY when it distinguishes
    /// one unambiguously instead of guessing.
    public static func selectOpenCodeCandidate(_ candidates: [OpenCodeTerminalCandidate],
                                               alertCwd: String?,
                                               reportedTTY: String?) -> OpenCodeTerminalCandidate? {
        guard !candidates.isEmpty else { return nil }

        var filtered: [OpenCodeTerminalCandidate]
        if let alertCwd, !alertCwd.isEmpty {
            let target = normalizedPath(alertCwd)
            let exact = candidates.filter { candidate in
                guard let cwd = candidate.cwd, !cwd.isEmpty else { return false }
                return normalizedPath(cwd) == target
            }
            if !exact.isEmpty {
                filtered = exact
            } else {
                let byArgument = candidates.filter {
                    commandContainsDirectory($0.command, target: target, cwd: $0.cwd)
                }
                if !byArgument.isEmpty {
                    filtered = byArgument
                } else if candidates.count == 1 {
                    filtered = candidates
                } else {
                    filtered = []
                }
            }
        } else if candidates.count == 1 {
            filtered = candidates
        } else {
            filtered = candidates
        }

        if filtered.count == 1 { return filtered[0] }
        if let reported = TerminalFocusData.normalizeTTY(reportedTTY) {
            let byTTY = filtered.filter { TerminalFocusData.normalizeTTY($0.tty) == reported }
            if byTTY.count == 1 { return byTTY[0] }
        }
        // Multiple live OpenCode TUIs share the same directory (or none could
        // be matched): refuse to guess — the caller falls back to its existing
        // terminal identity instead of focusing a random tab.
        return nil
    }
}
