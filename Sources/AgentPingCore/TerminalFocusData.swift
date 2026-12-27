import Foundation

/// Pure validation and parsing helpers for the extra terminal identifiers
/// collected by the hooks (Warp, WezTerm, kitty). Anything coming off the
/// local HTTP listener is untrusted input: these helpers reject malformed
/// values before they reach AppleScript or a subprocess argument.
public enum TerminalFocusData {
    /// A non-negative integer identifier (WezTerm pane id, kitty window id).
    /// Returns the trimmed string of ASCII digits, or nil.
    public static func numericID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 12,
              value.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) else {
            return nil
        }
        return value
    }

    /// A Warp session focus deep link: `warp://session/<id>`. Only that exact
    /// shape is accepted so a hook (or crafted request) can't make the app open
    /// an arbitrary URL.
    public static func warpSessionURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= 256, let components = URLComponents(string: value),
              components.scheme?.lowercased() == "warp",
              components.host?.lowercased() == "session",
              components.query == nil, components.fragment == nil else {
            return nil
        }
        let id = components.path.hasPrefix("/") ? String(components.path.dropFirst()) : components.path
        guard !id.isEmpty, id.count <= 128 else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        guard id.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return components.url
    }

    /// Normalizes an iTerm2 session identifier to the bare uppercase UUID.
    ///
    /// iTerm2 exports `ITERM_SESSION_ID` as `w0t1p0:<UUID>` (window/tab/pane
    /// prefix + UUID), but AppleScript's `unique ID` property returns just the
    /// UUID. Comparing the raw strings never matched, so both forms are
    /// reduced to the UUID before selecting or comparing sessions.
    public static func itermSessionUUID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 128 else { return nil }
        let suffix = value.split(separator: ":", omittingEmptySubsequences: false).last.map(String.init) ?? value
        guard suffix.count == 36 else { return nil }
        let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF-")
        guard suffix.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let parts = suffix.split(separator: "-", omittingEmptySubsequences: false).map(\.count)
        guard parts == [8, 4, 4, 4, 12] else { return nil }
        return suffix.uppercased()
    }

    /// A kitty remote-control listen address (`unix:...` or `tcp:...`).
    public static func kittyListenOn(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 512,
              value.hasPrefix("unix:") || value.hasPrefix("tcp:") else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:/._@-+")
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return value
    }

    /// Parses `wezterm cli list --format json`. Returns whether the pane with
    /// `pane` is the active one, or nil if the output can't answer that (for
    /// example an older WezTerm without `is_active`).
    public static func weztermPaneIsActive(pane: String, listJSON: Data) -> Bool? {
        guard let object = try? JSONSerialization.jsonObject(with: listJSON),
              let entries = object as? [[String: Any]] else { return nil }
        for entry in entries {
            guard let id = (entry["pane_id"] as? NSNumber)?.intValue, String(id) == pane else { continue }
            if let active = entry["is_active"] as? Bool { return active }
            return nil
        }
        return nil
    }

    /// Parses `kitten @ ls` output (OS windows -> tabs -> windows). Returns
    /// whether the window with `windowID` is the focused one, or nil if it
    /// isn't present in the snapshot.
    public static func kittyWindowIsFocused(windowID: String, lsJSON: Data) -> Bool? {
        guard let object = try? JSONSerialization.jsonObject(with: lsJSON),
              let osWindows = object as? [[String: Any]] else { return nil }
        for osWindow in osWindows {
            let osFocused = (osWindow["is_focused"] as? NSNumber)?.boolValue ?? false
            guard let tabs = osWindow["tabs"] as? [[String: Any]] else { continue }
            for tab in tabs {
                let tabFocused = (tab["is_focused"] as? NSNumber)?.boolValue ?? false
                guard let windows = tab["windows"] as? [[String: Any]] else { continue }
                for window in windows {
                    guard let id = (window["id"] as? NSNumber)?.intValue, String(id) == windowID else { continue }
                    let windowFocused = (window["is_focused"] as? NSNumber)?.boolValue ?? false
                    return osFocused && tabFocused && windowFocused
                }
            }
        }
        return nil
    }

    // MARK: - tmux / zellij multiplexers

    /// A tmux pane identifier such as `%3`.
    public static func tmuxPaneID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 2, value.count <= 12, value.hasPrefix("%") else { return nil }
        let digits = value.dropFirst()
        guard digits.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) else { return nil }
        return value
    }

    /// The first field of `TMUX` (the tmux server socket path), e.g.
    /// `/private/tmp/tmux-501/default`.
    public static func tmuxSocketPath(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= 512, value.hasPrefix("/"), !value.contains("..") else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-@+")
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return value
    }

    /// Parses the `#{pane_active} #{window_active}` output of
    /// `tmux display-message`. Both must be `1` for the pane to be visible.
    public static func tmuxPaneActive(from output: String) -> Bool? {
        let parts = output.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init)
        guard parts.count >= 2, ["0", "1"].contains(parts[0]), ["0", "1"].contains(parts[1]) else { return nil }
        return parts[0] == "1" && parts[1] == "1"
    }

    /// A Zellij terminal pane identifier, normalized to `terminal_<n>`.
    public static func zellijPaneID(_ raw: String?) -> String? {
        guard let number = zellijPaneNumber(raw) else { return nil }
        return "terminal_\(number)"
    }

    /// The Zellij session name passed to `zellij --session <name>`.
    public static func zellijSessionName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 128, !value.hasPrefix("-") else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_. -")
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return value
    }

    public struct ZellijPaneState: Equatable {
        public let tabID: Int
        public let isFocused: Bool

        public init(tabID: Int, isFocused: Bool) {
            self.tabID = tabID
            self.isFocused = isFocused
        }
    }

    private static func zellijPaneNumber(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("terminal_") { value.removeFirst("terminal_".count) }
        guard !value.isEmpty, value.count <= 10,
              value.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) else { return nil }
        return Int(value)
    }

    /// Parses `zellij action list-panes --json` and returns the focused/tab
    /// state for the terminal pane matching `pane`.
    public static func zellijPaneState(pane: String, panesJSON: Data) -> ZellijPaneState? {
        guard let number = zellijPaneNumber(pane),
              let object = try? JSONSerialization.jsonObject(with: panesJSON),
              let entries = object as? [[String: Any]] else { return nil }
        for entry in entries {
            guard let id = (entry["id"] as? NSNumber)?.intValue, id == number else { continue }
            if (entry["is_plugin"] as? Bool) == true { return nil }
            let tabID = (entry["tab_id"] as? NSNumber)?.intValue ?? 0
            let focused = (entry["is_focused"] as? NSNumber)?.boolValue ?? false
            return ZellijPaneState(tabID: tabID, isFocused: focused)
        }
        return nil
    }

    // MARK: - Editor integrated terminals (VS Code family companion extension)

    /// Normalizes a TTY path (for example `/dev/ttys001` or `ttys001`) so the
    /// hook payload and the companion extension's `ps` lookup can be compared
    /// safely. Returns nil for anything that isn't a plain device name.
    public static func normalizeTTY(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("/dev/") { value.removeFirst(5) }
        guard !value.isEmpty, value.count <= 64, !value.contains("/"),
              !value.contains("..") else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return "/dev/" + value
    }

    /// Whether a companion-extension response file acknowledges `expectedID`
    /// with `ok: true`.
    public static func editorResponseSucceeded(json: Data, expectedID: String) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: json),
              let dict = object as? [String: Any],
              let ok = dict["ok"] as? Bool, ok,
              let id = dict["id"] as? String else { return false }
        return id == expectedID
    }

    /// State snapshot written by the companion extension. `updatedAt` is a
    /// Unix epoch timestamp in seconds.
    public struct EditorFocusState: Equatable {
        public let pid: Int
        public let appBundleID: String?
        public let activeTerminalTTY: String?
        public let windowFocused: Bool
        public let terminalTTYs: [String]
        public let updatedAt: TimeInterval

        public init?(json: Data) {
            guard let object = try? JSONSerialization.jsonObject(with: json),
                  let dict = object as? [String: Any] else { return nil }
            let pid = (dict["pid"] as? NSNumber)?.intValue ?? 0
            guard pid > 0, let updated = dict["updatedAt"] as? NSNumber else { return nil }
            self.pid = pid
            self.appBundleID = dict["appBundleID"] as? String
            self.activeTerminalTTY = normalizeTTY(dict["activeTerminalTty"] as? String)
            self.windowFocused = (dict["windowFocused"] as? NSNumber)?.boolValue ?? false
            var ttys: [String] = []
            if let entries = dict["terminals"] as? [[String: Any]] {
                for entry in entries {
                    if let tty = normalizeTTY(entry["tty"] as? String) { ttys.append(tty) }
                }
            }
            self.terminalTTYs = ttys
            self.updatedAt = updated.doubleValue
        }

        /// True when this snapshot is recent and says the window is focused
        /// with the exact terminal selected.
        public func matches(tty: String, now: Date, maxAge: TimeInterval = 10) -> Bool {
            guard let target = TerminalFocusData.normalizeTTY(tty),
                  activeTerminalTTY == target, windowFocused else { return false }
            let age = now.timeIntervalSince1970 - updatedAt
            return age >= -1 && age <= maxAge
        }

        /// True when this editor window hosts any terminal on `tty`.
        public func owns(tty: String) -> Bool {
            guard let target = TerminalFocusData.normalizeTTY(tty) else { return false }
            return terminalTTYs.contains(target)
        }
    }

    /// Parses a `ps -t <tty> -o pid=,ppid=,tty=,command=` snapshot and picks
    /// the shell process (or a foreground process as fallback) that belongs to
    /// the terminal hosted on `tty`. Used for `zed --focus-terminal <PID>`.
    public static func zedTerminalProcessID(from psOutput: String, tty: String) -> String? {
        guard let targetTTY = normalizeTTY(tty) else { return nil }
        struct Process {
            let pid: String
            let ppid: String
            let tty: String
            let command: String
        }
        var processes: [Process] = []
        for line in psOutput.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 3, whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 4,
                  parts[0].unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }),
                  parts[1].unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }),
                  normalizeTTY(parts[2]) == targetTTY else { continue }
            processes.append(Process(pid: parts[0], ppid: parts[1], tty: parts[2], command: parts[3]))
        }
        guard !processes.isEmpty else { return nil }

        let shells: Set<String> = ["zsh", "bash", "fish", "sh", "dash", "ksh", "tcsh", "csh", "nu", "pwsh", "elvish", "xonsh"]
        let ttysPIDs = Set(processes.map(\.pid))
        func baseName(_ command: String) -> String {
            let executable = command.split(separator: " ").first.map(String.init) ?? command
            var base = (executable as NSString).lastPathComponent.lowercased()
            if base.hasPrefix("-") { base.removeFirst() } // login shells show as -zsh
            return base
        }
        // Prefer a shell whose parent isn't another process on the same tty
        // (login shells have their launching shell on the same tty).
        for process in processes {
            let base = baseName(process.command)
            if shells.contains(base), !ttysPIDs.contains(process.ppid) {
                return process.pid
            }
        }
        for process in processes {
            if shells.contains(baseName(process.command)) {
                return process.pid
            }
        }
        return processes.last?.pid
    }

    /// Combines per-surface focus checks: any explicit `false` wins, any `true`
    /// resolves the result, and all-`nil` stays unknown.
    public static func combineFocus(_ values: [Bool?]) -> Bool? {
        if values.contains(false) { return false }
        if values.contains(true) { return true }
        return nil
    }

}
