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
}
