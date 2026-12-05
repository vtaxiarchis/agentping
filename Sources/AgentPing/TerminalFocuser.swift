import AppKit
import AgentPingCore
import Foundation

enum TerminalFocuser {
    /// Terminals we know how to bring forward.
    static let knownTerminalBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.microsoft.VSCode",
        "dev.warp.Warp-Stable",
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

    static func focus(_ alert: PendingAlert, fallbackBundleID: String?) {
        let bundleID = alert.bundleID
            ?? inferBundleID(termProgram: alert.termProgram, explicit: nil)
            ?? fallbackBundleID

        guard let bundleID else {
            Log.write("focus: no terminal bundle id for alert from \(alert.source)")
            NSSound.beep()
            return
        }

        // Try to select the exact tab first. This needs macOS Automation
        // permission the first time; if the user declines we simply activate
        // the whole application instead.
        if bundleID == "com.googlecode.iterm2",
           let sessionID = alert.itermSessionID,
           selectITermSession(sessionID) {
            return
        }

        if bundleID == "com.apple.Terminal",
           let tty = alert.tty,
           selectTerminalTab(tty) {
            return
        }

        activate(bundleID)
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

    private static func selectITermSession(_ sessionID: String) -> Bool {
        let safe = sanitizeForAppleScript(sessionID)
        let source = """
        tell application "iTerm2"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if unique ID of s is "\(safe)" then
                            select w
                            tell w to select t
                            tell s to select
                            activate
                            return true
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return false
        """
        return runAppleScript(source)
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

    /// Keep only characters that are legal in a tty path or iTerm session id.
    /// This strips quotes, newlines and control characters so a crafted value
    /// can never break out of the AppleScript string literal.
    private static func sanitizeForAppleScript(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/:._-")
        return String(value.unicodeScalars.filter { allowed.contains($0) })
    }
}
