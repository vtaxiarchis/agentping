import AppKit
import ApplicationServices
import AgentPingCore
import Foundation

enum TerminalFocuser {
    /// Terminals we know how to bring forward.
    static let knownTerminalBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.microsoft.VSCode",
        "dev.warp.Warp-Stable",
        "dev.warp.Warp",
        "com.mitchellh.ghostty",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "co.zeit.hyper",
        "org.tabby",
        "org.alacritty",
        "dev.zed.Zed",
        "com.jetbrains.intellij",
        "com.jetbrains.intellij.ce",
    ]

    static func inferBundleID(termProgram: String?, explicit: String?) -> String? {
        if let explicit, !explicit.isEmpty { return explicit }
        guard let program = termProgram?.lowercased(), !program.isEmpty else { return nil }
        switch program {
        case "apple_terminal": return "com.apple.Terminal"
        case "iterm.app": return "com.googlecode.iterm2"
        case "vscode": return "com.microsoft.VSCode"
        case "warpterminal": return "dev.warp.Warp-Stable"
        case "ghostty": return "com.mitchellh.ghostty"
        case "wezterm": return "com.github.wez.wezterm"
        case "kitty": return "net.kovidgoyal.kitty"
        case "hyper": return "co.zeit.hyper"
        case "tabby": return "org.tabby"
        case "alacritty": return "org.alacritty"
        case "zed": return "dev.zed.Zed"
        default: return nil
        }
    }

    /// Resolves the terminal app that should receive an alert's focus/reply.
    static func targetBundleID(for alert: PendingAlert, fallbackBundleID: String?) -> String? {
        alert.bundleID
            ?? inferBundleID(termProgram: alert.termProgram, explicit: nil)
            ?? fallbackBundleID
    }

    /// Brings the alert's terminal forward. Returns true when the exact
    /// tab/session/window was selected (or a deep link was opened) and false
    /// when only whole-app activation was possible. Callers that paste a reply
    /// use the return value to avoid typing into the wrong tab.
    @discardableResult
    static func focus(_ alert: PendingAlert, fallbackBundleID: String?) -> Bool {
        let bundleID = targetBundleID(for: alert, fallbackBundleID: fallbackBundleID)

        guard let bundleID else {
            Log.write("focus: no terminal bundle id for alert from \(alert.source)")
            NSSound.beep()
            return false
        }

        // Try to select the exact tab/session/window first. Every branch
        // degrades gracefully to plain app activation when the terminal
        // doesn't support the API, is an older version, or permission was
        // declined.
        switch bundleID {
        case "com.googlecode.iterm2":
            if let sessionID = resolveITermSession(for: alert), selectITermSession(sessionID) { return true }

        case "com.apple.Terminal":
            if let tty = alert.tty, selectTerminalTab(tty) { return true }

        case "com.mitchellh.ghostty":
            // Ghostty 1.3+ AppleScript dictionary (terminals expose `tty`).
            if let tty = alert.tty, selectGhosttyTerminal(tty) { return true }

        case "dev.warp.Warp-Stable", "dev.warp.Warp":
            // Recent Warp exports WARP_FOCUS_URL (warp://session/<id>).
            if let url = TerminalFocusData.warpSessionURL(alert.warpFocusURL) {
                NSWorkspace.shared.open(url)
                return true
            }

        case "com.github.wez.wezterm":
            if let pane = TerminalFocusData.numericID(alert.weztermPane), selectWezTermPane(pane) {
                activate(bundleID)
                return true
            }

        case "net.kovidgoyal.kitty":
            if let windowID = TerminalFocusData.numericID(alert.kittyWindowID),
               let listenOn = TerminalFocusData.kittyListenOn(alert.kittyListenOn),
               selectKittyWindow(windowID, listenOn: listenOn) {
                activate(bundleID)
                return true
            }

        case "org.alacritty":
            // Alacritty has no tabs and no scripting API. Best-effort window
            // focus via Accessibility when there is a unique cwd match.
            if let cwd = alert.cwd, focusAlacrittyWindow(cwd: cwd, bundleID: bundleID) { return true }

        default:
            break
        }

        activate(bundleID)
        return false
    }

    private static func activate(_ bundleID: String) {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            app.activate(options: [.activateAllWindows])
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            Log.write("focus: \(bundleID) is not installed")
            NSSound.beep()
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private static func runAppleScript(_ source: String) -> Bool {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return false }
        let result = script.executeAndReturnError(&error)
        if let error {
            Log.write("AppleScript failed: \(error)")
            return false
        }
        return result.booleanValue
    }

    private static func runAppleScriptString(_ source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let result = script.executeAndReturnError(&error)
        if let error {
            Log.write("AppleScript failed: \(error)")
            return nil
        }
        return result.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether the exact tab/session that produced an alert is the one on screen
    /// right now. Returns nil when the terminal type can't report per-tab focus
    /// (caller falls back to whole-app detection). Requires macOS Automation
    /// permission where applicable; without it this returns nil and degrades
    /// gracefully.
    static func isFocusedTab(bundleID: String?,
                             termProgram: String?,
                             tty: String?,
                             itermSessionID: String?,
                             weztermPane: String? = nil,
                             kittyWindowID: String? = nil,
                             kittyListenOn: String? = nil) -> Bool? {
        let id = bundleID ?? inferBundleID(termProgram: termProgram, explicit: nil)
        switch id {
        case "com.apple.Terminal":
            guard let tty, !tty.isEmpty else { return nil }
            guard let current = currentTerminalTTY() else { return nil }
            return current == tty

        case "com.googlecode.iterm2":
            guard let target = TerminalFocusData.itermSessionUUID(itermSessionID),
                  let current = TerminalFocusData.itermSessionUUID(currentITermSessionID()) else {
                return nil
            }
            return current == target

        case "com.mitchellh.ghostty":
            guard let tty, !tty.isEmpty else { return nil }
            guard let current = currentGhosttyTTY() else { return nil }
            return current == tty

        case "com.github.wez.wezterm":
            guard let pane = TerminalFocusData.numericID(weztermPane) else { return nil }
            return wezTermPaneIsActive(pane)

        case "net.kovidgoyal.kitty":
            guard let windowID = TerminalFocusData.numericID(kittyWindowID),
                  let listenOn = TerminalFocusData.kittyListenOn(kittyListenOn) else { return nil }
            return kittyWindowIsFocused(windowID, listenOn: listenOn)

        default:
            return nil
        }
    }

    // MARK: - Terminal.app

    private static func currentTerminalTTY() -> String? {
        runAppleScriptString("""
        tell application "Terminal"
            if (count of windows) > 0 then
                return tty of selected tab of front window
            end if
        end tell
        """)
    }

    private static func selectTerminalTab(_ tty: String) -> Bool {
        let safe = sanitizeForAppleScript(tty)
        let source = """
        tell application "Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is "\(safe)" then
                        set selected tab of w to t
                        set index of w to 1
                        activate
                        return true
                    end if
                end repeat
            end repeat
        end tell
        return false
        """
        return runAppleScript(source)
    }

    // MARK: - iTerm2

    /// Returns the iTerm2 session that should receive focus for `alert`.
    ///
    /// Hooks normally carry the right `ITERM_SESSION_ID`, but OpenCode's
    /// long-lived background service keeps the environment of whichever
    /// terminal started it — after the TUI moves to a new iTerm window/tab the
    /// alert's session UUID can be stale. In that case, locate the iTerm
    /// session whose TTY is running the OpenCode TUI for the alert's working
    /// directory and use it instead.
    static func resolveITermSession(for alert: PendingAlert) -> String? {
        let sessions = listITermSessions()
        guard !sessions.isEmpty else { return nil }

        let reported = TerminalFocusData.itermSessionUUID(alert.itermSessionID)
        if let reported, sessions.contains(where: { $0.uuid == reported }) {
            return reported
        }

        // Only auto-heal OpenCode alerts, whose plugin runs in a long-lived
        // service process. Other hooks execute inside the terminal tab itself.
        guard alert.source.caseInsensitiveCompare("OpenCode") == .orderedSame else {
            return reported
        }

        let opencodeSessions = sessions.compactMap { session -> (String, String?)? in
            guard let pid = opencodeTUIPid(onTTY: session.tty) else { return nil }
            return (session.uuid, processCwd(pid: pid))
        }
        guard !opencodeSessions.isEmpty else { return reported }

        if let cwd = alert.cwd.map(normalizePath) {
            let exact = opencodeSessions.filter { $0.1.map(normalizePath) == cwd }.map(\.0)
            if exact.count == 1 {
                Log.write("focus: resolved stale iTerm session to \(exact[0]) by cwd")
                return exact[0]
            }
        }
        // No cwd match (or ambiguous): only fall back when there is a single
        // OpenCode TUI session in iTerm.
        if opencodeSessions.count == 1 {
            Log.write("focus: resolved stale iTerm session to \(opencodeSessions[0].0) (only OpenCode TUI)")
            return opencodeSessions[0].0
        }
        return reported
    }

    private static func listITermSessions() -> [(uuid: String, tty: String)] {
        guard let raw = runAppleScriptString("""
        tell application "iTerm2"
            set out to ""
            repeat with w in (every window)
                try
                    repeat with t in (every tab of w)
                        try
                            repeat with s in (every session of t)
                                try
                                    set out to out & (unique ID of s) & "|" & (tty of s) & linefeed
                                end try
                            end repeat
                        end try
                    end repeat
                end try
            end repeat
            return out
        end tell
        """) else { return [] }
        var result: [(uuid: String, tty: String)] = []
        for line in raw.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let uuid = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let tty = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if TerminalFocusData.itermSessionUUID(uuid) != nil, !tty.isEmpty {
                result.append((uuid, tty))
            }
        }
        return result
    }

    /// Finds a process named `opencode` (the TUI, not the headless service)
    /// attached to the given TTY.
    private static func opencodeTUIPid(onTTY ttyPath: String) -> String? {
        let tty = ttyPath.hasPrefix("/dev/") ? String(ttyPath.dropFirst(5)) : ttyPath
        guard !tty.isEmpty,
              let result = runProcess("/bin/ps", ["-t", tty, "-o", "pid=,command="]) else {
            return nil
        }
        for line in result.stdout.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let pid = String(trimmed[..<space])
            let command = String(trimmed[space...]).trimmingCharacters(in: .whitespaces)
            let tokens = command.split(separator: " ").map(String.init)
            guard let executable = tokens.first else { continue }
            let base = (executable as NSString).lastPathComponent.lowercased()
            if base == "opencode" || base == "opencode-tui" {
                return pid
            }
        }
        return nil
    }

    private static func processCwd(pid: String) -> String? {
        guard let result = runProcess("/usr/sbin/lsof", ["-a", "-p", pid, "-d", "cwd", "-Fn"]),
              result.status == 0 else {
            return nil
        }
        for line in result.stdout.split(separator: "\n") where line.hasPrefix("n") {
            let path = String(line.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty { return path }
        }
        return nil
    }

    private static func normalizePath(_ path: String) -> String {
        var value = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count > 1 && value.hasSuffix("/") { value.removeLast() }
        return URL(fileURLWithPath: value).resolvingSymlinksInPath().path
    }

    private static func currentITermSessionID() -> String? {
        runAppleScriptString("""
        tell application "iTerm2"
            if (count of windows) > 0 then
                return unique ID of current session of current window
            end if
        end tell
        """)
    }

    private static func selectITermSession(_ sessionID: String) -> Bool {
        // iTerm2's ITERM_SESSION_ID is `w0t1p0:<UUID>` while AppleScript's
        // `unique ID` is the bare UUID; match on the normalized UUID. Snapshot
        // each level and tolerate transient Invalid index errors while iTerm2
        // windows/tabs are being rearranged.
        guard let uuid = TerminalFocusData.itermSessionUUID(sessionID) else {
            Log.write("focus: invalid iTerm session id")
            return false
        }
        let safe = sanitizeForAppleScript(uuid)
        let source = """
        tell application "iTerm2"
            repeat with w in (every window)
                try
                    repeat with t in (every tab of w)
                        try
                            repeat with s in (every session of t)
                                try
                                    set sid to (unique ID of s) as text
                                    if sid is "\(safe)" or sid ends with (":" & "\(safe)") then
                                        select w
                                        tell w to select t
                                        tell s to select
                                        activate
                                        return true
                                    end if
                                end try
                            end repeat
                        end try
                    end repeat
                end try
            end repeat
        end tell
        return false
        """
        let ok = runAppleScript(source)
        if !ok { Log.write("focus: iTerm2 session \(safe) not found") }
        return ok
    }

    // MARK: - Ghostty (AppleScript, 1.3+)

    private static func currentGhosttyTTY() -> String? {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.mitchellh.ghostty").isEmpty else {
            return nil
        }
        return runAppleScriptString("""
        tell application "Ghostty"
            if (count of windows) > 0 then
                return tty of focused terminal of selected tab of front window
            end if
        end tell
        """)
    }

    private static func selectGhosttyTerminal(_ tty: String) -> Bool {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.mitchellh.ghostty").isEmpty else {
            return false
        }
        let safe = sanitizeForAppleScript(tty)
        let source = """
        tell application "Ghostty"
            set matches to every terminal whose tty is "\(safe)"
            if (count of matches) > 0 then
                focus (item 1 of matches)
                return true
            end if
        end tell
        return false
        """
        return runAppleScript(source)
    }

    // MARK: - WezTerm (`wezterm cli`)

    private static func weztermExecutable() -> String? {
        findExecutable([
            "/Applications/WezTerm.app/Contents/MacOS/wezterm",
            "$HOME/Applications/WezTerm.app/Contents/MacOS/wezterm",
            "/opt/homebrew/bin/wezterm",
            "/usr/local/bin/wezterm",
            "/usr/bin/wezterm",
        ])
    }

    private static func selectWezTermPane(_ pane: String) -> Bool {
        guard let executable = weztermExecutable() else {
            Log.write("wezterm: executable not found")
            return false
        }
        guard let result = runProcess(executable, ["cli", "activate-pane", "--pane-id", pane]),
              result.status == 0 else { return false }
        return true
    }

    private static func wezTermPaneIsActive(_ pane: String) -> Bool? {
        guard let executable = weztermExecutable(),
              let result = runProcess(executable, ["cli", "list", "--format", "json"]),
              result.status == 0 else { return nil }
        return TerminalFocusData.weztermPaneIsActive(pane: pane, listJSON: Data(result.stdout.utf8))
    }

    // MARK: - kitty (`kitten @` remote control)

    private static func kittenExecutable() -> String? {
        findExecutable([
            "/Applications/kitty.app/Contents/MacOS/kitten",
            "$HOME/Applications/kitty.app/Contents/MacOS/kitten",
            "/opt/homebrew/bin/kitten",
            "/usr/local/bin/kitten",
            "/Applications/kitty.app/Contents/MacOS/kitty",
            "$HOME/Applications/kitty.app/Contents/MacOS/kitty",
            "/opt/homebrew/bin/kitty",
            "/usr/local/bin/kitty",
        ])
    }

    private static func selectKittyWindow(_ windowID: String, listenOn: String) -> Bool {
        guard let executable = kittenExecutable() else {
            Log.write("kitty: kitten executable not found")
            return false
        }
        guard let result = runProcess(executable, ["@", "--to", listenOn, "focus-window", "--match", "id:\(windowID)"]),
              result.status == 0 else { return false }
        return true
    }

    private static func kittyWindowIsFocused(_ windowID: String, listenOn: String) -> Bool? {
        guard let executable = kittenExecutable(),
              let result = runProcess(executable, ["@", "--to", listenOn, "ls"]),
              result.status == 0 else { return nil }
        return TerminalFocusData.kittyWindowIsFocused(windowID: windowID, lsJSON: Data(result.stdout.utf8))
    }

    // MARK: - Alacritty (Accessibility, best-effort)

    /// Alacritty has no tabs and no scripting surface. If Accessibility access
    /// has already been granted, raise the window whose title/document matches
    /// the alert's working directory — but only when exactly one window
    /// matches, so we never guess wrong. Returns false to fall back to app
    /// activation.
    private static func focusAlacrittyWindow(cwd: String, bundleID: String) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            return false
        }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else { return false }

        let fullPath = cwd.hasSuffix("/") && cwd.count > 1 ? String(cwd.dropLast()) : cwd
        let basename = (fullPath as NSString).lastPathComponent

        var matches: [AXUIElement] = []
        for window in windows {
            var titleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef)
            let title = (titleRef as? String) ?? ""
            var docRef: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &docRef)
            let doc = (docRef as? String) ?? ""
            if alacrittyWindowMatches(title: title, document: doc, fullPath: fullPath, basename: basename) {
                matches.append(window)
            }
        }

        guard matches.count == 1 else { return false }
        let window = matches[0]
        app.activate(options: [.activateAllWindows])
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        Log.write("focus: raised Alacritty window matching \(fullPath)")
        return true
    }

    private static func alacrittyWindowMatches(title: String, document: String,
                                               fullPath: String, basename: String) -> Bool {
        if document == fullPath || document == "file://" + fullPath { return true }
        if title.contains(fullPath) { return true }
        if basename.count >= 4, title.contains(basename) { return true }
        return false
    }

    // MARK: - Subprocess helper

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }

    private struct ProcessResult {
        let status: Int32
        let stdout: String
    }

    private static func findExecutable(_ candidates: [String]) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for candidate in candidates {
            let path = candidate.replacingOccurrences(of: "$HOME", with: home)
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    /// Runs a helper CLI directly (never through a shell) with a short timeout
    /// so a wedged terminal server can't block the UI. Returns nil on launch
    /// failure or timeout.
    private static func runProcess(_ executable: String, _ arguments: [String],
                                   timeout: TimeInterval = 1.5) -> ProcessResult? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            Log.write("process failed: \(executable): \(error.localizedDescription)")
            return nil
        }

        let box = DataBox()
        let reading = DispatchGroup()
        reading.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            box.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            reading.leave()
        }

        if reading.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = reading.wait(timeout: .now() + 0.2)
            Log.write("process timed out: \(executable)")
            return nil
        }
        process.waitUntilExit()
        return ProcessResult(status: process.terminationStatus, stdout: String(decoding: box.data, as: UTF8.self))
    }

    /// Keep only characters that are legal in a tty path or iTerm session id.
    /// This strips quotes, newlines and control characters so a crafted value
    /// can never break out of the AppleScript string literal.
    private static func sanitizeForAppleScript(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/:._-")
        return String(value.unicodeScalars.filter { allowed.contains($0) })
    }
}
