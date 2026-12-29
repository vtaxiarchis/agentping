import AppKit
import ApplicationServices
import AgentPingCore
import Foundation

/// Sends a short banner reply to the terminal tab that produced an alert:
/// focuses the exact tab, pastes the text, presses Return, then restores the
/// user's clipboard.
///
/// Synthetic key events need Accessibility permission. If it hasn't been
/// granted yet, we ask once and explain how to enable it instead of silently
/// dropping the reply.
final class ReplySender {
    static let shared = ReplySender()

    private var sending = false
    private var generation = 0

    private init() {}

    /// Accepts a reply if it is non-empty and the exact terminal tab could be
    /// focused. Returns false when the banner should stay up (for example when
    /// Accessibility access is missing or the target tab can't be selected).
    @discardableResult
    func send(_ raw: String, to alert: PendingAlert, fallbackBundleID: String?) -> Bool {
        assert(Thread.isMainThread)

        guard Settings.shared.replyEnabled else { return false }
        guard let text = BannerReply.normalize(raw) else { return false }

        // OpenCode's plugin runs in a long-lived service with potentially
        // stale terminal env; refresh the alert from the live TUI process
        // before choosing the target app/focus path.
        let prepared = TerminalFocuser.resolvingOpenCodeTerminal(alert)

        guard let target = TerminalFocuser.targetBundleID(for: prepared, fallbackBundleID: fallbackBundleID) else {
            Log.write("reply: no target terminal for alert from \(alert.source)")
            NSSound.beep()
            return false
        }

        guard !sending else {
            Log.write("reply: another reply is already in flight")
            NSSound.beep()
            return false
        }

        // OpenCode can run several sessions behind one TUI/background
        // service. Pasting into the terminal would land in whichever session
        // is currently visible, not necessarily the one that raised the
        // alert. Deliver OpenCode replies through its own API by session ID.
        if prepared.source.caseInsensitiveCompare("OpenCode") == .orderedSame,
           let sessionID = prepared.sessionID,
           isValidOpenCodeSessionID(sessionID) {
            return sendOpenCodeReply(text, sessionID: sessionID, alert: prepared)
        }

        guard ensureControlAccess(for: target) else { return false }

        sending = true
        generation += 1
        let currentGeneration = generation

        // Resolve a possibly-stale iTerm2 session (OpenCode's background
        // service keeps the environment of the terminal that started it) and
        // use the resolved session for both focusing and verification.
        var effectiveAlert = prepared
        if target.caseInsensitiveCompare("com.googlecode.iterm2") == .orderedSame,
           let resolved = TerminalFocuser.resolveITermSession(for: prepared) {
            effectiveAlert.itermSessionID = resolved
        }

        // `focus` returns false when it could only activate the app (or failed).
        // In that case we must not paste — the cursor could be in the wrong tab.
        guard TerminalFocuser.focus(effectiveAlert, fallbackBundleID: fallbackBundleID, resolveOpenCode: false) else {
            sending = false
            Log.write("reply: couldn't focus the exact tab for \(alert.source) [\(target)]; reply not sent")
            NSSound.beep()
            presentFocusFailureAlert(alert: prepared, target: target)
            return false
        }

        waitForTarget(target,
                      alert: effectiveAlert,
                      text: text,
                      attempt: 0,
                      generations: currentGeneration)
        return true
    }

    // MARK: - OpenCode API replies

    private func isValidOpenCodeSessionID(_ sessionID: String) -> Bool {
        guard !sessionID.isEmpty, sessionID.count <= 128 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        return sessionID.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private func opencodeExecutable() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates = [
            home + "/.opencode/bin/opencode",
            "/opt/homebrew/bin/opencode",
            "/usr/local/bin/opencode",
            home + "/.local/bin/opencode",
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for dir in path.split(separator: ":") {
                candidates.append(String(dir) + "/opencode")
            }
        }
        if let override = ProcessInfo.processInfo.environment["OPENCODE_BIN"], !override.isEmpty {
            candidates.insert(override, at: 0)
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func sendOpenCodeReply(_ text: String, sessionID: String, alert: PendingAlert) -> Bool {
        guard let executable = opencodeExecutable() else {
            Log.write("reply: OpenCode CLI not found; reply not sent")
            presentReplyError(alert: alert,
                              detail: "The opencode command-line tool wasn't found. Install OpenCode or add it to your PATH.")
            return false
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["text": text]),
              let payload = String(data: data, encoding: .utf8) else {
            return false
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = [
            "api", "session.prompt",
            "--param", "sessionID=\(sessionID)",
            "--data", payload,
        ]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            Log.write("reply: couldn't launch OpenCode CLI: \(error.localizedDescription)")
            presentReplyError(alert: alert, detail: "Couldn't launch the opencode CLI: \(error.localizedDescription)")
            return false
        }

        let outBox = DataBox()
        let errBox = DataBox()
        let reading = DispatchGroup()
        reading.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            reading.leave()
        }
        if reading.wait(timeout: .now() + 4) == .timedOut {
            process.terminate()
            Log.write("reply: OpenCode API timed out for session \(sessionID)")
            presentReplyError(alert: alert, detail: "OpenCode didn't respond in time.")
            return false
        }
        process.waitUntilExit()
        let stdout = String(decoding: outBox.data, as: UTF8.self)
        let stderr = String(decoding: errBox.data, as: UTF8.self)

        if process.terminationStatus == 0 {
            Log.write("reply: sent via OpenCode API to session \(sessionID)")
            return true
        }

        let detail = String((stderr.isEmpty ? stdout : stderr).trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        Log.write("reply: OpenCode API failed (status \(process.terminationStatus)): \(detail)")
        presentReplyError(alert: alert,
                          detail: detail.isEmpty ? "OpenCode rejected the reply." : detail)
        return false
    }

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }

    private func presentReplyError(alert: PendingAlert, detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let info = NSAlert()
        info.messageText = "Couldn't send reply to OpenCode"
        info.informativeText = """
        The reply for this \(alert.source) alert wasn't accepted by OpenCode.

        \(detail)
        """
        info.alertStyle = .warning
        info.addButton(withTitle: "OK")
        info.runModal()
    }

    // MARK: - Focus / paste sequence

    private func waitForTarget(_ target: String,
                               alert: PendingAlert,
                               text: String,
                               attempt: Int,
                               generations: Int) {
        guard generations == generation, sending else { return }

        if isFrontmost(target) {
            // Give the selected tab/URL focus a beat to settle before pasting.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                self?.verifyAndPaste(target, alert: alert, text: text,
                                     attempt: attempt, generations: generations)
            }
            return
        }

        guard attempt < 12 else {
            Log.write("reply: \(target) did not become frontmost; reply not sent")
            sending = false
            NSSound.beep()
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.waitForTarget(target, alert: alert, text: text,
                                attempt: attempt + 1, generations: generations)
        }
    }

    private func verifyAndPaste(_ target: String,
                                alert: PendingAlert,
                                text: String,
                                attempt: Int,
                                generations: Int) {
        guard generations == generation, sending else { return }

        guard isFrontmost(target) else {
            waitForTarget(target, alert: alert, text: text,
                          attempt: attempt + 1, generations: generations)
            return
        }

        // Terminals that can report per-tab focus must agree that the exact
        // tab is now selected. A nil answer means the terminal can't report it
        // (Warp, Alacritty, …) and we accept the frontmost check above.
        let focusedTab = TerminalFocuser.isFocusedTab(
            bundleID: target,
            termProgram: alert.termProgram,
            tty: alert.tty,
            itermSessionID: alert.itermSessionID,
            weztermPane: alert.weztermPane,
            kittyWindowID: alert.kittyWindowID,
            kittyListenOn: alert.kittyListenOn,
            tmuxPane: alert.tmuxPane,
            tmuxSocket: alert.tmuxSocket,
            zellijPane: alert.zellijPane,
            zellijSession: alert.zellijSession
        )

        if focusedTab == false {
            if attempt < 2 {
                // Selection can lag a beat behind activation; refocus once or
                // twice before giving up.
                TerminalFocuser.focus(alert, fallbackBundleID: target, resolveOpenCode: false)
                waitForTarget(target, alert: alert, text: text,
                              attempt: attempt + 1, generations: generations)
            } else {
                Log.write("reply: exact tab is not focused for \(alert.source) [\(target)]; reply not sent")
                sending = false
                NSSound.beep()
            }
            return
        }

        // Re-check right before typing in case the grant was narrowed or
        // revoked while the terminal was coming forward.
        guard controlAccess(for: target) == .granted else {
            Log.write("reply: control access for \(target) is no longer allowed; reply not sent")
            sending = false
            NSSound.beep()
            return
        }

        // On macOS 27.3+ a limited "Choose Apps" grant drops HID-level key
        // events (even to the chosen app). Posting directly to the target
        // process works for chosen apps, but only after an AX read confirms
        // access — which also triggers the "Ask First" system prompt.
        var targetPID: pid_t?
        if usesProtectedLimitedGrant {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: target).first else {
                Log.write("reply: target app \(target) is not running; reply not sent")
                sending = false
                NSSound.beep()
                presentFocusFailureAlert(alert: alert, target: target)
                return
            }
            let result = axReadStatus(pid: app.processIdentifier)
            guard result == .success else {
                Log.write("reply: limited grant cannot control \(target) yet (AX error \(result.rawValue)); reply not sent")
                sending = false
                NSSound.beep()
                presentAskFirstAlert(target: target)
                return
            }
            Log.write("reply: using process-scoped key events for \(target) (pid \(app.processIdentifier))")
            targetPID = app.processIdentifier
        }

        paste(text, target: target, targetPID: targetPID, generations: generations)
    }

    private func paste(_ text: String, target: String, targetPID: pid_t?, generations: Int) {
        let pasteboard = NSPasteboard.general
        let snapshot = ClipboardSnapshot(pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let ourChangeCount = pasteboard.changeCount

        postKey(keyCode: 9, flags: .maskCommand, targetPID: targetPID) // ⌘V

        // Press Return only if the target terminal is still in front; if the
        // user switched apps in between, never send the keystroke elsewhere.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            guard let self, generations == self.generation else { return }
            if self.isFrontmost(target) {
                self.postKey(keyCode: 36, targetPID: targetPID) // Return
                Log.write("reply: pasted and submitted reply to \(target)")
            } else {
                Log.write("reply: terminal lost focus before Return; text pasted without sending")
            }

            // Restore the previous clipboard after the paste has landed, but
            // only if nothing else wrote to the pasteboard in the meantime.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if pasteboard.changeCount == ourChangeCount {
                    snapshot.restore(to: pasteboard)
                }
                if generations == self.generation {
                    self.sending = false
                }
            }
        }
    }

    // MARK: - Synthetic input

    private func isFrontmost(_ bundleID: String) -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier?
            .caseInsensitiveCompare(bundleID) == .orderedSame
    }

    private func postKey(keyCode: CGKeyCode, flags: CGEventFlags = [], targetPID: pid_t? = nil) {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            Log.write("reply: couldn't create key event")
            return
        }
        down.flags = flags
        up.flags = flags
        if let targetPID {
            // Limited "Choose Apps" grant: HID events are dropped on 27.3+,
            // but events posted to the chosen process are delivered.
            down.postToPid(targetPID)
            usleep(12_000)
            up.postToPid(targetPID)
        } else {
            down.post(tap: .cghidEventTap)
            usleep(12_000)
            up.post(tap: .cghidEventTap)
        }
    }

    /// Explains a failed exact-tab focus instead of leaving the banner looking
    /// dead. Test alerts have no real terminal tab, so they hit this path.
    private func presentFocusFailureAlert(alert: PendingAlert, target: String) {
        NSApp.activate(ignoringOtherApps: true)
        let terminal = appName(for: target)
        let info = NSAlert()
        info.messageText = "Couldn't focus the terminal tab"
        info.informativeText = """
        AgentPing couldn't select the exact tab for this \(alert.source) alert in \(terminal), \
        so the reply wasn't sent.

        If this is a Test Alert, there is no waiting terminal tab to reply to. Otherwise \
        restart the CLI session so it picks up the terminal identifier, then try again.
        """
        info.alertStyle = .warning
        info.addButton(withTitle: "OK")
        info.runModal()
    }

    // MARK: - Accessibility / control permission

    private enum ControlAccess {
        case granted
        case limitedToOtherApps
        case notGranted
    }

    /// macOS 27.3 split the old Accessibility list into "System & App
    /// Protection Override" (which controls other apps) and an assistive-only
    /// "Accessibility" list. Agents need the former, where the user can grant
    /// every app ("Override System Protections") or only chosen apps
    /// ("Choose Apps" — e.g. just the terminal apps AgentPing should type in).
    private var usesProtectionOverride: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return version.majorVersion > 27
            || (version.majorVersion == 27 && version.minorVersion >= 3)
    }

    /// On macOS 27.3+, a limited "Choose Apps" grant still reports
    /// `AXIsProcessTrusted() == true`, but synthetic key events are only
    /// delivered to the chosen apps. Ask AX specifically whether the grant is
    /// for all applications. (`CGPreflightPostEventAccess()` must not be used:
    /// it caches its answer and stays false after a grant.)
    private var hasFullControlGrant: Bool {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionTargetBundleIdentifier": "*"] as CFDictionary)
    }

    /// Per-target check on macOS 27.3+: true when `bundleID` is one of the
    /// apps AgentPing is allowed to control under "Choose Apps".
    private func isTrustedForTarget(_ bundleID: String) -> Bool {
        let options: [String: Any] = ["AXTrustedCheckOptionTargetBundleIdentifier": bundleID]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// True on macOS 27.3+ when the app only has a "Choose Apps" grant
    /// (not the full "Override System Protections" grant).
    private var usesProtectedLimitedGrant: Bool {
        usesProtectionOverride && !hasFullControlGrant
    }

    /// Performs an AX read against the target process. Under "Choose Apps /
    /// Ask First" this brings up macOS's allow prompt and returns
    /// `kAXErrorAPIDisabled` until the user approves (or "At Any Time").
    private func axReadStatus(pid: pid_t) -> AXError {
        let axApp = AXUIElementCreateApplication(pid)
        var role: CFTypeRef?
        return AXUIElementCopyAttributeValue(axApp, kAXRoleAttribute as CFString, &role)
    }

    private func presentAskFirstAlert(target: String) {
        NSApp.activate(ignoringOtherApps: true)
        let terminal = appName(for: target)
        let info = NSAlert()
        info.messageText = "Allow AgentPing to control \(terminal)"
        info.informativeText = """
        macOS blocked AgentPing from typing into \(terminal). If macOS is asking whether \
        AgentPing may control \(terminal), click Allow (or Allow Until Tomorrow), then send \
        the reply again.

        To avoid being asked again, set \(terminal) to At Any Time in System Settings ▸ \
        Privacy & Security ▸ System & App Protection Override (under AgentPing → Choose Apps), \
        or give AgentPing Override System Protections.
        """
        info.alertStyle = .informational
        info.addButton(withTitle: "Open System Settings")
        info.addButton(withTitle: "OK")
        if info.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func controlAccess(for targetBundleID: String) -> ControlAccess {
        if !usesProtectionOverride {
            return AXIsProcessTrusted() ? .granted : .notGranted
        }
        if hasFullControlGrant || isTrustedForTarget(targetBundleID) {
            return .granted
        }
        return AXIsProcessTrusted() ? .limitedToOtherApps : .notGranted
    }

    private func ensureControlAccess(for targetBundleID: String) -> Bool {
        switch controlAccess(for: targetBundleID) {
        case .granted:
            return true
        case .limitedToOtherApps:
            let name = appName(for: targetBundleID)
            Log.write("reply: control permission is limited to other apps (needs \(targetBundleID))")
            presentControlAlert(limited: true, targetName: name)
            return false
        case .notGranted:
            if !usesProtectionOverride {
                let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
            }
            Log.write("reply: control permission is required to type into \(targetBundleID)")
            presentControlAlert(limited: false, targetName: appName(for: targetBundleID))
            return false
        }
    }

    private func appName(for bundleID: String) -> String {
        if let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName,
           !name.isEmpty {
            return name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID
    }

    private func permissionInstructions(limited: Bool, targetName: String) -> (title: String, message: String) {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let location = Bundle.main.bundleURL.path

        if usesProtectionOverride {
            if limited {
                return (
                    "Give AgentPing access to \(targetName)",
                    """
                    AgentPing is allowed to control only selected apps, and \(targetName) isn't \
                    one of them.

                    In System Settings ▸ Privacy & Security ▸ System & App Protection Override, \
                    open AgentPing's options and allow \(targetName) — add it under Choose Apps, \
                    or switch AgentPing to Override System Protections (all apps) — then send \
                    the reply again.
                    """
                )
            }
            return (
                "Allow AgentPing to send replies",
                """
                AgentPing needs permission to paste your reply into \(targetName).

                In System Settings ▸ Privacy & Security ▸ System & App Protection Override:

                • If AgentPing is already listed: open its options and allow \(targetName), \
                or choose Override System Protections (all apps).
                • If it isn't listed: click +, choose AgentPing at \(location), then pick \
                Choose Apps and select only your terminal apps (set them to At Any Time). \
                You can also pick Override System Protections if you prefer.

                You don't have to grant access to every app — Choose Apps limited to your \
                terminal(s) is enough.
                """
            )
        }

        let pane = version.majorVersion >= 27 ? "Device Control and Data Access" : "Accessibility"
        let action = limited
            ? "allow \(targetName), then send the reply again."
            : "enable AgentPing, then send the reply again."
        let title = limited ? "Give AgentPing access to \(targetName)" : "Allow AgentPing to send replies"
        let message = """
        AgentPing needs permission to control your terminal when it pastes a reply.

        In System Settings ▸ Privacy & Security ▸ \(pane), \(action)
        """
        return (title, message)
    }

    private func presentControlAlert(limited: Bool, targetName: String) {
        NSApp.activate(ignoringOtherApps: true)
        let info = permissionInstructions(limited: limited, targetName: targetName)
        let alert = NSAlert()
        alert.messageText = info.title
        alert.informativeText = info.message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Show AgentPing in Finder")
        alert.addButton(withTitle: "Later")
        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            // Works on every macOS: it opens Accessibility on older releases,
            // Device Control and Data Access on 27.0–27.2, and System & App
            // Protection Override on 27.3+.
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        default:
            break
        }
    }

    // MARK: - Clipboard snapshot

    /// Captures the previous pasteboard contents so a reply doesn't clobber
    /// whatever the user had copied.
    private struct ClipboardSnapshot {
        private let entries: [[(NSPasteboard.PasteboardType, Data)]]
        private let restorable: Bool

        init(_ pasteboard: NSPasteboard) {
            let items = pasteboard.pasteboardItems ?? []
            if items.isEmpty {
                entries = []
                restorable = true
                return
            }
            var captured: [[(NSPasteboard.PasteboardType, Data)]] = []
            for item in items {
                var pairs: [(NSPasteboard.PasteboardType, Data)] = []
                for type in item.types {
                    if let data = item.data(forType: type) {
                        pairs.append((type, data))
                    }
                }
                if !pairs.isEmpty { captured.append(pairs) }
            }
            entries = captured
            restorable = !captured.isEmpty
        }

        func restore(to pasteboard: NSPasteboard) {
            guard restorable else { return }
            pasteboard.clearContents()
            guard !entries.isEmpty else { return }
            let items: [NSPasteboardItem] = entries.map { pairs in
                let item = NSPasteboardItem()
                for (type, data) in pairs {
                    item.setData(data, forType: type)
                }
                return item
            }
            pasteboard.writeObjects(items)
        }
    }
}
