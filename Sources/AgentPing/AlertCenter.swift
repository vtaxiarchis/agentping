import AppKit
import AgentPingCore
import Foundation
import UserNotifications

/// Owns the list of pending alerts and decides whether an incoming event
/// should produce a visible banner.
final class AlertCenter {
    static let shared = AlertCenter()

    private(set) var alerts: [PendingAlert] = []
    var onChange: (() -> Void)?

    let banner = BannerController()
    private let settings = Settings.shared
    private(set) var lastTerminalBundleID: String?
    private var expiryTimer: Timer?

    private init() {
        banner.actionHandler = { [weak self] alert, action in
            guard let self else { return }
            switch action {
            case .focus:
                self.focus(alert)
            case .dismiss:
                self.remove(alert.id)
            case .snooze:
                self.snoozeAlert(alert)
            }
        }
        banner.replyHandler = { [weak self] alert, text in
            self?.reply(to: alert, text: text) ?? false
        }
    }

    func start() {
        settings.onChange = { [weak self] in self?.onChange?() }
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            self?.expire()
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    // MARK: - Events

    func ingest(_ rawPayload: HookPayload, force: Bool = false) {
        assert(Thread.isMainThread)
        // OpenCode's plugin runs in a long-lived service process whose terminal
        // env can point at an older tab/terminal. Resolve the live TUI process
        // (ps/lsof) so bundleID, tab focus, suppression and history all use it.
        let payload = TerminalFocuser.resolvingOpenCodePayload(rawPayload)

        let alertKey = AlertSnoozeKey.make(source: payload.source,
                                           sessionID: payload.sessionID,
                                           kind: payload.kind,
                                           cwd: payload.cwd)
        let bundleID = TerminalFocuser.inferBundleID(termProgram: payload.termProgram,
                                                      explicit: payload.bundleID)
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let appIsFocused = bundleID != nil
            && frontmost?.caseInsensitiveCompare(bundleID!) == .orderedSame

        // While the *specific* tab that produced this prompt is on screen,
        // suppress actionable prompts (permission/question) — they're already
        // visible. Fall back to whole-app detection when the terminal can't
        // report per-tab focus. "Finished" and other notifications still fire,
        // and muted sources / Do Not Disturb silence everything.
        let tabIsFocused = appIsFocused
            ? (TerminalFocuser.isFocusedTab(
                bundleID: bundleID,
                termProgram: payload.termProgram,
                tty: payload.tty,
                itermSessionID: payload.itermSessionID,
                weztermPane: payload.weztermPane,
                kittyWindowID: payload.kittyWindowID,
                kittyListenOn: payload.kittyListenOn,
                tmuxPane: payload.tmuxPane,
                tmuxSocket: payload.tmuxSocket,
                zellijPane: payload.zellijPane,
                zellijSession: payload.zellijSession) ?? true)
            : false

        let snoozed = settings.isSnoozed(key: alertKey)
        let quiet = settings.isSourceMuted(payload.source) || settings.isSilenced()
        let suppressedByFocus = !force
            && settings.onlyWhenUnfocused
            && tabIsFocused
            && payload.kind.isActionable
        let silent = !force && (quiet || suppressedByFocus || snoozed)

        let title = payload.title.isEmpty ? payload.kind.title : payload.title
        var message = payload.message.isEmpty ? title : payload.message

        // For "finished" notifications, format the agent's answer according to
        // the chosen style. The answer comes from the transcript (Claude/Copilot)
        // or from the plugin message (OpenCode).
        if payload.kind == .idle || payload.kind == .done {
            let raw: String?
            if let path = payload.transcriptPath,
               let answer = TranscriptExtractor.lastAnswerText(from: path) {
                raw = answer
            } else {
                raw = payload.message.isEmpty ? nil : payload.message
            }
            if let raw, !raw.isEmpty {
                message = AnswerFormatter.format(raw, style: Settings.shared.answerStyle)
            }
        }

        let alert = PendingAlert(
            kind: payload.kind,
            source: payload.source,
            title: title,
            message: message,
            sessionID: payload.sessionID,
            cwd: payload.cwd,
            bundleID: bundleID,
            termProgram: payload.termProgram,
            itermSessionID: payload.itermSessionID,
            tty: payload.tty,
            warpFocusURL: payload.warpFocusURL,
            weztermPane: payload.weztermPane,
            kittyWindowID: payload.kittyWindowID,
            kittyListenOn: payload.kittyListenOn,
            tmuxPane: payload.tmuxPane,
            tmuxSocket: payload.tmuxSocket,
            zellijPane: payload.zellijPane,
            zellijSession: payload.zellijSession,
            silentlyDelivered: silent
        )

        if let index = alerts.firstIndex(where: { key(for: $0) == key(for: alert) }) {
            let previous = alerts[index]
            if previous.kind == alert.kind,
               alert.receivedAt.timeIntervalSince(previous.receivedAt) < 4 {
                alerts[index].receivedAt = alert.receivedAt
                onChange?()
                return
            }
            alerts.remove(at: index)
        }

        HistoryStore.shared.record(alert)

        // Neither a snoozed agent nor a prompt whose exact tab is already on
        // screen should leave a lingering pending alert in the menu.
        if !force && snoozed {
            Log.write("suppressed (snoozed): \(alert.kind.rawValue) from \(alert.source)")
            onChange?()
            return
        }
        if suppressedByFocus {
            Log.write("suppressed (focused tab): \(alert.kind.rawValue) from \(alert.source)")
            onChange?()
            return
        }

        alerts.insert(alert, at: 0)
        if alerts.count > 20 { alerts = Array(alerts.prefix(20)) }

        if silent {
            Log.write("stored silently: \(alert.kind.rawValue) from \(alert.source)")
        } else {
            // Distinct per-kind sounds are played by the app (NSSound addresses
            // the system sounds reliably); in uniform mode the native
            // notification's own system-default sound takes over, so we skip
            // the app sound to avoid a double play.
            switch settings.notificationStyle {
            case .banner:
                banner.show(alert, seconds: settings.bannerSeconds)
                if settings.soundEnabled { AlertSoundPlayer.play(for: alert.kind, mode: settings.soundMode) }
            case .system:
                postSystemNotification(alert)
                if settings.soundEnabled && settings.soundMode == .distinct {
                    AlertSoundPlayer.play(for: alert.kind, mode: settings.soundMode)
                }
            case .both:
                banner.show(alert, seconds: settings.bannerSeconds)
                postSystemNotification(alert)
                if settings.soundEnabled && settings.soundMode == .distinct {
                    AlertSoundPlayer.play(for: alert.kind, mode: settings.soundMode)
                }
            }
        }

        onChange?()
    }

    /// Post a native macOS notification. Clicking it focuses the terminal.
    private func postSystemNotification(_ alert: PendingAlert) {
        let content = UNMutableNotificationContent()
        content.title = "\(alert.source) — \(alert.title)"
        content.body = alert.message
        // Distinct mode: the app plays the per-kind sound itself, so post the
        // notification silently. Uniform mode: let the notification play the
        // system default sound, matching the original single-sound behaviour.
        content.sound = (settings.soundEnabled && settings.soundMode == .uniform) ? .default : nil
        // Only question/idle alerts show the native Reply text-input action,
        // and only while inline replies are enabled in Settings/menu.
        let canReply = settings.replyEnabled && alert.kind.supportsBannerReply
        content.categoryIdentifier = canReply
            ? NotificationActionID.replyCategory
            : NotificationActionID.category
        content.userInfo = [
            "alertID": alert.id.uuidString,
            "source": alert.source,
            "kind": alert.kind.rawValue,
            "title": alert.title,
            "message": alert.message,
            "sessionID": alert.sessionID ?? "",
            "bundleID": alert.bundleID ?? "",
            "termProgram": alert.termProgram ?? "",
            "itermSessionID": alert.itermSessionID ?? "",
            "tty": alert.tty ?? "",
            "warpFocusURL": alert.warpFocusURL ?? "",
            "weztermPane": alert.weztermPane ?? "",
            "kittyWindowID": alert.kittyWindowID ?? "",
            "kittyListenOn": alert.kittyListenOn ?? "",
            "tmuxPane": alert.tmuxPane ?? "",
            "tmuxSocket": alert.tmuxSocket ?? "",
            "zellijPane": alert.zellijPane ?? "",
            "zellijSession": alert.zellijSession ?? "",
            "cwd": alert.cwd ?? "",
        ]
        let request = UNNotificationRequest(
            identifier: alert.id.uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private var testIndex = 0

    func testAlert() {
        let samples: [(source: String, kind: AlertKind, title: String, message: String)] = [
            ("Claude Code", .permission, "Permission needed", "Claude Code wants to run: rm -rf build/"),
            ("Copilot CLI", .question, "Waiting for your answer", "Copilot CLI has a question about the deploy."),
            ("OpenCode", .idle, "Waiting for your input", "OpenCode finished its turn and is waiting for you."),
        ]
        let sample = samples[testIndex % samples.count]
        testIndex += 1

        var payload = HookPayload()
        payload.source = sample.source
        payload.kind = sample.kind
        payload.title = sample.title
        payload.message = sample.message
        payload.cwd = FileManager.default.homeDirectoryForCurrentUser.path
        payload.termProgram = "Apple_Terminal"
        ingest(payload, force: true)
    }

    // MARK: - Mutations

    /// Sends a reply through the shared `ReplySender` and clears the alert on
    /// success. Used by both the banner reply field and the native
    /// notification Reply action.
    @discardableResult
    func reply(to alert: PendingAlert, text: String) -> Bool {
        guard ReplySender.shared.send(text, to: alert,
                                      fallbackBundleID: lastTerminalBundleID) else {
            return false
        }
        banner.dismissIfShowing(alert.id)
        remove(alert.id)
        return true
    }

    func focus(_ alert: PendingAlert) {
        let resolved = TerminalFocuser.resolvingOpenCodeTerminal(alert)
        TerminalFocuser.focus(resolved, fallbackBundleID: lastTerminalBundleID, resolveOpenCode: false)
        remove(alert.id)
    }

    /// Silences this agent/session for `interval` and clears its pending
    /// alerts, without affecting other agents. Distinct from the menu bar's
    /// global "Snooze all 1 hour".
    func snoozeAlert(_ alert: PendingAlert, for interval: TimeInterval = 3600) {
        let snoozeKey = key(for: alert)
        settings.snooze(key: snoozeKey, until: Date().addingTimeInterval(interval))
        let before = alerts.count
        alerts.removeAll { key(for: $0) == snoozeKey }
        if alerts.count != before { onChange?() }
        Log.write("snoozed \(alert.source) for \(Int(interval / 60))m")
    }

    func remove(_ id: UUID) {
        let before = alerts.count
        alerts.removeAll { $0.id == id }
        if alerts.count != before { onChange?() }
    }

    func clearAll() {
        guard !alerts.isEmpty else { return }
        alerts.removeAll()
        onChange?()
    }

    func terminalActivated(_ bundleID: String) {
        if TerminalFocuser.knownTerminalBundleIDs.contains(bundleID) {
            lastTerminalBundleID = bundleID
        }
        let before = alerts.count
        alerts.removeAll { $0.bundleID?.caseInsensitiveCompare(bundleID) == .orderedSame }
        if alerts.count != before { onChange?() }
    }

    func statusDictionaries() -> [[String: Any]] {
        alerts.map { alert in
            var dict: [String: Any] = [
                "id": alert.id.uuidString,
                "kind": alert.kind.rawValue,
                "source": alert.source,
                "title": alert.title,
                "message": alert.message,
                "receivedAt": ISO8601DateFormatter().string(from: alert.receivedAt),
            ]
            if let sessionID = alert.sessionID { dict["sessionID"] = sessionID }
            if let cwd = alert.cwd { dict["cwd"] = cwd }
            if let bundleID = alert.bundleID { dict["bundleID"] = bundleID }
            return dict
        }
    }

    // MARK: - Internals

    private func key(for alert: PendingAlert) -> String {
        AlertSnoozeKey.make(source: alert.source,
                            sessionID: alert.sessionID,
                            kind: alert.kind,
                            cwd: alert.cwd)
    }

    private func expire() {
        settings.pruneExpiredSnoozes()
        let now = Date()
        let before = alerts.count
        alerts.removeAll { alert in
            let age = now.timeIntervalSince(alert.receivedAt)
            return age > 15 * 60 || (alert.silentlyDelivered && age > 120)
        }
        if alerts.count != before { onChange?() }
    }
}
