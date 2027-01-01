import AppKit
import AgentPingCore
import ServiceManagement
import SwiftUI
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var activationObserver: NSObjectProtocol?
    private var countDot: NSView?
    private var setupWindow: NSWindow?
    private var settingsWindow: NSWindow?

    /// Shift the status icon up (positive) by a few points to fine-tune
    /// vertical alignment in the menu bar. 0 = perfectly centred.
    private let statusIconVerticalOffset: CGFloat = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()

        AlertCenter.shared.onChange = { [weak self] in
            self?.refreshUI()
        }
        AlertCenter.shared.start()

        HotKeyManager.shared.onHotKey = { [weak self] in
            self?.jumpToLatestWaiting()
        }
        HotKeyManager.shared.onRegistrationChange = { failed in
            NotificationCenter.default.post(name: .agentpingHotKeyStatusChanged,
                                            object: nil, userInfo: ["failed": failed])
        }

        EventServer.shared.onPayload = { payload, isTest in
            AlertCenter.shared.ingest(payload, force: isTest)
        }
        EventServer.shared.onStatus = {
            AlertCenter.shared.statusDictionaries()
        }
        EventServer.shared.onClear = {
            AlertCenter.shared.clearAll()
        }
        EventServer.shared.onReady = { [weak self] port in
            self?.writePortFile(port)
            self?.refreshUI()
        }
        EventServer.shared.onFailure = { message in
            Log.write("server failure: \(message)")
        }
        EventServer.shared.start()

        observeActivations()
        refreshUI()
        writePidFile()
        Log.write("AgentPing launched")

        registerNotificationCategories()
        UNUserNotificationCenter.current().delegate = self
        if Settings.shared.notificationStyle != .banner {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }

        if CommandLine.arguments.contains("--test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                AlertCenter.shared.testAlert()
            }
        }

        // Silently check for updates a moment after launch (throttled daily).
        if Settings.shared.autoCheckForUpdates {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.performAutomaticUpdateCheck()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyManager.shared.setEnabled(false)
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        try? FileManager.default.removeItem(at: Log.directory.appendingPathComponent("port"))
        try? FileManager.default.removeItem(at: Log.directory.appendingPathComponent("pid"))
        EventServer.shared.stop()
        Log.write("AgentPing terminated")
    }

    /// Registers Open / Dismiss / Snooze 1h buttons for native notifications,
    /// plus an inline Reply text-input action for question/idle alerts.
    private func registerNotificationCategories() {
        let open = UNNotificationAction(identifier: NotificationActionID.open,
                                        title: "Open", options: [])
        let dismiss = UNNotificationAction(identifier: NotificationActionID.dismiss,
                                           title: "Dismiss", options: [])
        let snooze = UNNotificationAction(identifier: NotificationActionID.snooze,
                                          title: "Snooze agent 1h", options: [])
        let reply = UNTextInputNotificationAction(
            identifier: NotificationActionID.reply,
            title: "Reply",
            options: [],
            textInputButtonTitle: "Send",
            textInputPlaceholder: "Reply to the waiting agent…"
        )
        let plain = UNNotificationCategory(identifier: NotificationActionID.category,
                                           actions: [open, dismiss, snooze],
                                           intentIdentifiers: [],
                                           options: [])
        let repliable = UNNotificationCategory(identifier: NotificationActionID.replyCategory,
                                               actions: [reply, open, dismiss, snooze],
                                               intentIdentifiers: [],
                                               options: [])
        UNUserNotificationCenter.current().setNotificationCategories([plain, repliable])
    }

    /// Handles clicks and action buttons on native notifications: Open
    /// focuses the exact tab, Dismiss clears the pending alert, Snooze 1h
    /// silences alerts for an hour.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        let info = response.notification.request.content.userInfo
        if let update = info["updateUrl"] as? String, let url = URL(string: update) {
            NSWorkspace.shared.open(url)
            return
        }

        let alertID = (info["alertID"] as? String).flatMap { UUID(uuidString: $0) }

        switch response.actionIdentifier {
        case NotificationActionID.reply:
            let text = (response as? UNTextInputNotificationResponse)?.userText ?? ""
            guard let replyText = BannerReply.normalize(text) else { return }
            let alert = liveAlert(id: alertID, info: info)
            AlertCenter.shared.reply(to: alert, text: replyText)
            return
        case NotificationActionID.snooze:
            if alertID != nil {
                AlertCenter.shared.snoozeAlert(liveAlert(id: alertID, info: info))
            } else {
                Settings.shared.snoozeUntil = Date().addingTimeInterval(3600)
            }
            return
        case NotificationActionID.dismiss:
            if let alertID { AlertCenter.shared.remove(alertID) }
            return
        case UNNotificationDismissActionIdentifier:
            // The system already removed the notification; leave the pending
            // alert in the menu unless the user explicitly chose Dismiss.
            return
        default:
            break
        }

        // Open / default click: use the live pending alert so it is removed
        // from the menu too, or rebuild it from the notification metadata if
        // it has already expired or the app was relaunched.
        AlertCenter.shared.focus(liveAlert(id: alertID, info: info))
    }

    /// Resolves the live pending alert for a notification, or rebuilds it from
    /// the notification metadata if it has already expired or the app was
    /// relaunched since the notification was posted.
    private func liveAlert(id: UUID?, info: [AnyHashable: Any]) -> PendingAlert {
        if let id, let pending = AlertCenter.shared.alerts.first(where: { $0.id == id }) {
            return pending
        }
        return pendingAlert(from: info)
    }

    private func pendingAlert(from info: [AnyHashable: Any]) -> PendingAlert {
        func value(_ key: String) -> String? {
            (info[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        return PendingAlert(
            kind: value("kind").flatMap { AlertKind(rawValue: $0) } ?? .info,
            source: value("source") ?? "Terminal",
            title: value("title") ?? "",
            message: value("message") ?? "",
            sessionID: value("sessionID"),
            cwd: value("cwd"),
            bundleID: value("bundleID"),
            termProgram: value("termProgram"),
            itermSessionID: value("itermSessionID"),
            tty: value("tty"),
            warpFocusURL: value("warpFocusURL"),
            weztermPane: value("weztermPane"),
            kittyWindowID: value("kittyWindowID"),
            kittyListenOn: value("kittyListenOn"),
            tmuxPane: value("tmuxPane"),
            tmuxSocket: value("tmuxSocket"),
            zellijPane: value("zellijPane"),
            zellijSession: value("zellijSession")
        )
    }

    // MARK: - Status item

    private func setupStatusItem() {
        // Fixed square so switching between the bell and a CLI logo never
        // changes the item's width (and shifts neighbouring menu bar items).
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.imagePosition = .imageOnly

        let dot = NSView(frame: NSRect(x: 0, y: 0, width: 6, height: 6))
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        dot.layer?.cornerRadius = 3
        dot.isHidden = true
        statusItem.button?.addSubview(dot)
        countDot = dot

        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
    }

    private func refreshUI() {
        guard statusItem != nil else { return }
        HotKeyManager.shared.setEnabled(Settings.shared.hotKeyEnabled)
        let count = AlertCenter.shared.alerts.count

        if let button = statusItem.button {
            let accessibilityDescription: String
            if count == 0 {
                button.image = adjustStatusImage(idleStatusImage())
                button.title = ""
                button.contentTintColor = nil
                accessibilityDescription = "AgentPing, nothing pending"
            } else {
                // Prefer an alert that actually needs a decision over a
                // "finished" notification, so a waiting permission stays visible.
                let latest = AlertCenter.shared.alerts.first(where: { $0.kind.isActionable })
                    ?? AlertCenter.shared.alerts[0]
                button.image = adjustStatusImage(statusImage(for: latest))
                button.title = ""
                button.contentTintColor = nil
                accessibilityDescription = count == 1
                    ? "AgentPing, \(latest.source): \(latest.title)"
                    : "AgentPing, \(count) waiting (latest: \(latest.source))"
            }
            // Keep the status item free of a hover tooltip: macOS pops up the
            // tooltip window whenever the pointer briefly crosses the icon in
            // the menu bar. The menu and VoiceOver still get the description.
            button.toolTip = nil
            button.setAccessibilityLabel(accessibilityDescription)
            button.imagePosition = .imageOnly
            updateCountDot(count: count, in: button)
        }

        menuNeedsUpdate(menu)
    }

    private func updateCountDot(count: Int, in button: NSStatusBarButton) {
        guard let dot = countDot else { return }
        let show = count > 1
        dot.isHidden = !show
        if show {
            button.layoutSubtreeIfNeeded()
            let size: CGFloat = 6
            dot.frame = NSRect(
                x: button.bounds.width - size,
                y: button.bounds.height - size,
                width: size,
                height: size
            )
        }
    }

    private func statusImage(for alert: PendingAlert) -> NSImage? {
        if let logo = BrandIcon.menuBarImage(for: alert.source) {
            return logo
        }
        let symbol = NSImage(
            systemSymbolName: BrandIcon.fallbackSymbol(for: alert.source, kind: alert.kind),
            accessibilityDescription: nil
        )
        symbol?.isTemplate = true
        symbol?.size = NSSize(width: 18, height: 18)
        return symbol
    }

    private func idleStatusImage() -> NSImage? {
        BrandIcon.idleImage(for: Settings.shared.idleIcon)
    }

    /// Bakes a vertical offset into the image by padding the bottom, so the
    /// glyph shifts up `statusIconVerticalOffset` points once the button
    /// centers it.
    private func adjustStatusImage(_ image: NSImage?) -> NSImage? {
        guard let image, statusIconVerticalOffset != 0 else { return image }
        let width = image.size.width
        let height = image.size.height
        let canvas = NSImage(size: NSSize(width: width, height: height + statusIconVerticalOffset * 2))
        canvas.lockFocus()
        image.draw(in: NSRect(x: 0, y: canvas.size.height - height, width: width, height: height))
        canvas.unlockFocus()
        canvas.isTemplate = true
        return canvas
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let alerts = AlertCenter.shared.alerts

        if alerts.isEmpty {
            addItem(menu, "Nothing waiting", nil, enabled: false)
        } else {
            addItem(menu, alerts.count == 1 ? "1 agent waiting for you" : "\(alerts.count) agents waiting for you",
                    nil, enabled: false)
            for alert in alerts.prefix(6) {
                let item = NSMenuItem(title: "", action: #selector(focusAlert(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = alert.id.uuidString
                item.attributedTitle = menuTitle(for: alert)
                item.toolTip = tooltip(for: alert)
                item.image = BrandIcon.menuBarImage(for: alert.source)
                    ?? NSImage(
                        systemSymbolName: BrandIcon.fallbackSymbol(for: alert.source, kind: alert.kind),
                        accessibilityDescription: nil
                    )
                item.image?.isTemplate = true
                menu.addItem(item)
            }
            if alerts.count > 6 {
                addItem(menu, "…and \(alerts.count - 6) more", nil, enabled: false)
            }
        }

        menu.addItem(.separator())
        addItem(menu, "Settings…", #selector(showSettings))
        addItem(menu, "Clear All", #selector(clearAll), enabled: !alerts.isEmpty)
        addItem(menu, "Test Alert", #selector(testAlert))
        menu.addItem(makeHistoryItem())

        menu.addItem(.separator())
        addItem(menu, "Play Sound", #selector(toggleSound), enabled: true,
                state: Settings.shared.soundEnabled)

        let soundItem = NSMenuItem(title: "Alert Sound", action: nil, keyEquivalent: "")
        let soundMenu = NSMenu()
        for mode in SoundMode.allCases {
            let item = NSMenuItem(title: mode.rawValue,
                                  action: #selector(setSoundMode(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = Settings.shared.soundMode == mode ? .on : .off
            soundMenu.addItem(item)
        }
        soundItem.submenu = soundMenu
        menu.addItem(soundItem)

        addItem(menu, "Only Alert When Terminal Isn't Focused", #selector(toggleOnlyUnfocused),
                enabled: true, state: Settings.shared.onlyWhenUnfocused)
        addItem(menu, quietHoursTitle(), #selector(toggleDND),
                enabled: true, state: Settings.shared.dndEnabled)
        addItem(menu, snoozeTitle(), #selector(toggleSnooze), enabled: true,
                state: Settings.shared.snoozeUntil.map { Date() < $0 } == true)
        addItem(menu, "Launch at Login", #selector(toggleLaunchAtLogin), enabled: true,
                state: launchAtLoginEnabled)

        let muteItem = NSMenuItem(title: "Mute", action: nil, keyEquivalent: "")
        let muteMenu = NSMenu()
        for (name, slug) in [("Claude Code", "claude"), ("Copilot CLI", "copilot"), ("OpenCode", "opencode")] {
            let item = NSMenuItem(title: name, action: #selector(toggleMuteSource(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = slug
            item.state = Settings.shared.mutedSources.contains(slug) ? .on : .off
            muteMenu.addItem(item)
        }
        muteItem.submenu = muteMenu
        menu.addItem(muteItem)

        let styleItem = NSMenuItem(title: "Notification Style", action: nil, keyEquivalent: "")
        let styleMenu = NSMenu()
        for style in NotificationStyle.allCases {
            let item = NSMenuItem(title: style.rawValue,
                                  action: #selector(setNotificationStyle(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = Settings.shared.notificationStyle == style ? .on : .off
            styleMenu.addItem(item)
        }
        styleItem.submenu = styleMenu
        menu.addItem(styleItem)

        let idleIconItem = NSMenuItem(title: "Idle Icon", action: nil, keyEquivalent: "")
        let idleIconMenu = NSMenu()
        for icon in IdleIcon.allCases {
            let item = NSMenuItem(title: icon.rawValue,
                                  action: #selector(setIdleIcon(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = icon.rawValue
            item.state = Settings.shared.idleIcon == icon ? .on : .off
            item.image = BrandIcon.idleImage(for: icon, size: 16)
            item.image?.isTemplate = true
            idleIconMenu.addItem(item)
        }
        idleIconItem.submenu = idleIconMenu
        menu.addItem(idleIconItem)

        let durationItem = NSMenuItem(title: "Banner Duration", action: nil, keyEquivalent: "")
        let durationMenu = NSMenu()
        for seconds in [5.0, 10.0, 20.0] {
            let item = NSMenuItem(title: "\(Int(seconds)) seconds",
                                  action: #selector(setBannerDuration(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            item.state = abs(Settings.shared.bannerSeconds - seconds) < 0.5 ? .on : .off
            durationMenu.addItem(item)
        }
        durationItem.submenu = durationMenu
        menu.addItem(durationItem)

        addItem(menu, "Reply from Banner", #selector(toggleReplyEnabled), enabled: true,
                state: Settings.shared.replyEnabled)

        let previewItem = NSMenuItem(title: "Answer Preview", action: nil, keyEquivalent: "")
        let previewMenu = NSMenu()
        for style in AnswerStyle.allCases {
            let item = NSMenuItem(title: style.rawValue,
                                  action: #selector(setAnswerStyle(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = Settings.shared.answerStyle == style ? .on : .off
            previewMenu.addItem(item)
        }
        previewItem.submenu = previewMenu
        menu.addItem(previewItem)

        menu.addItem(.separator())
        let listening = EventServer.shared.port
        addItem(menu, listening > 0 ? "Listening on 127.0.0.1:\(listening)" : "Listener not running",
                nil, enabled: false)
        addItem(menu, "Setup Instructions…", #selector(showSetup))

        if let release = UpdateChecker.availableRelease {
            addItem(menu, "Update Available — \(release.tagName)", #selector(openUpdate))
        }
        addItem(menu, "Check for Updates…", #selector(checkForUpdates))
        addItem(menu, "Check for Updates Automatically", #selector(toggleAutoUpdate),
                enabled: true, state: Settings.shared.autoCheckForUpdates)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit AgentPing", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    private func makeHistoryItem() -> NSMenuItem {
        let historyItem = NSMenuItem(title: "History", action: nil, keyEquivalent: "")
        let historyMenu = NSMenu()
        let entries = HistoryStore.shared.entries

        if entries.isEmpty {
            let empty = NSMenuItem(title: "No recent alerts", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            historyMenu.addItem(empty)
        } else {
            for entry in entries.prefix(HistoryStore.maxMenuItems) {
                let item = NSMenuItem(title: "", action: #selector(focusHistory(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.id.uuidString
                item.attributedTitle = historyMenuTitle(for: entry)
                item.toolTip = historyTooltip(for: entry)
                item.image = BrandIcon.menuBarImage(for: entry.source)
                    ?? NSImage(
                        systemSymbolName: BrandIcon.fallbackSymbol(for: entry.source, kind: entry.alertKind),
                        accessibilityDescription: nil
                    )
                item.image?.isTemplate = true
                historyMenu.addItem(item)
            }
            if entries.count > HistoryStore.maxMenuItems {
                let more = NSMenuItem(
                    title: "…and \(entries.count - HistoryStore.maxMenuItems) earlier",
                    action: nil,
                    keyEquivalent: ""
                )
                more.isEnabled = false
                historyMenu.addItem(more)
            }
            historyMenu.addItem(.separator())
            let clear = NSMenuItem(title: "Clear History", action: #selector(clearHistory), keyEquivalent: "")
            clear.target = self
            historyMenu.addItem(clear)
        }

        historyItem.submenu = historyMenu
        return historyItem
    }

    private func historyMenuTitle(for entry: HistoryEntry) -> NSAttributedString {
        let title = NSMutableAttributedString()
        title.append(NSAttributedString(
            string: "\(entry.source)  ",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        ))
        title.append(NSAttributedString(
            string: entry.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.labelColor,
            ]
        ))
        title.append(NSAttributedString(
            string: "  \(historyTimeString(entry.receivedAt))",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor.tertiaryLabelColor,
            ]
        ))
        return title
    }

    private func historyTooltip(for entry: HistoryEntry) -> String {
        var parts = [entry.message]
        if let cwd = entry.cwd { parts.append(cwd) }
        return parts.joined(separator: "\n")
    }

    private func historyTimeString(_ date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 10 { return "just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func menuTitle(for alert: PendingAlert) -> NSAttributedString {
        let title = NSMutableAttributedString()
        title.append(NSAttributedString(
            string: "\(alert.source)  ",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        ))
        title.append(NSAttributedString(
            string: alert.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.labelColor,
            ]
        ))
        return title
    }

    private func tooltip(for alert: PendingAlert) -> String {
        var parts = [alert.message]
        if let cwd = alert.cwd { parts.append(cwd) }
        return parts.joined(separator: "\n")
    }

    private func addItem(_ menu: NSMenu,
                         _ title: String,
                         _ action: Selector?,
                         enabled: Bool = true,
                         state: Bool = false) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        item.state = state ? .on : .off
        menu.addItem(item)
    }

    private var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    // MARK: - Actions

    @objc private func focusAlert(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString),
              let alert = AlertCenter.shared.alerts.first(where: { $0.id == id }) else { return }
        AlertCenter.shared.focus(alert)
    }

    @objc private func clearAll() {
        AlertCenter.shared.clearAll()
    }

    @objc private func focusHistory(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString),
              let entry = HistoryStore.shared.entries.first(where: { $0.id == id }) else { return }
        TerminalFocuser.focus(entry.pendingAlert(),
                              fallbackBundleID: AlertCenter.shared.lastTerminalBundleID,
                              resolveOpenCode: true)
    }

    @objc private func clearHistory() {
        HistoryStore.shared.clear()
    }

    @objc private func testAlert() {
        AlertCenter.shared.testAlert()
    }

    /// ⌃⌥A: jump straight to the newest pending alert's terminal.
    private func jumpToLatestWaiting() {
        guard let latest = AlertCenter.shared.alerts.first else {
            NSSound.beep()
            return
        }
        Log.write("hotkey: focusing \(latest.source) — \(latest.title)")
        AlertCenter.shared.focus(latest)
    }

    @objc private func toggleSound() {
        Settings.shared.soundEnabled.toggle()
        refreshUI()
    }

    @objc private func setSoundMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = SoundMode(rawValue: raw) else { return }
        Settings.shared.soundMode = mode
        if Settings.shared.soundEnabled { AlertSoundPlayer.preview(mode: mode) }
        refreshUI()
    }

    private func quietHoursTitle() -> String {
        let start = Settings.shared.dndStartMinutes
        let end = Settings.shared.dndEndMinutes
        return String(format: "Do Not Disturb (%02d:%02d–%02d:%02d)",
                      start / 60, start % 60, end / 60, end % 60)
    }

    @objc private func toggleOnlyUnfocused() {
        Settings.shared.onlyWhenUnfocused.toggle()
        refreshUI()
    }

    @objc private func setNotificationStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = NotificationStyle(rawValue: raw) else { return }
        Settings.shared.notificationStyle = style
        if style != .banner {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        refreshUI()
    }

    @objc private func toggleDND() {
        Settings.shared.dndEnabled.toggle()
        refreshUI()
    }

    @objc private func toggleSnooze() {
        if Settings.shared.snoozeUntil.map({ Date() < $0 }) == true {
            Settings.shared.snoozeUntil = nil
        } else {
            Settings.shared.snoozeUntil = Date().addingTimeInterval(3600)
        }
        refreshUI()
    }

    @objc private func toggleMuteSource(_ sender: NSMenuItem) {
        guard let slug = sender.representedObject as? String else { return }
        var muted = Settings.shared.mutedSources
        if muted.contains(slug) { muted.remove(slug) } else { muted.insert(slug) }
        Settings.shared.mutedSources = muted
        refreshUI()
    }

    private func snoozeTitle() -> String {
        if let until = Settings.shared.snoozeUntil, Date() < until {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return "Snoozed until \(formatter.string(from: until))"
        }
        return "Snooze all 1 hour"
    }

    @objc private func setBannerDuration(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? Double else { return }
        Settings.shared.bannerSeconds = seconds
        refreshUI()
    }

    @objc private func toggleReplyEnabled() {
        Settings.shared.replyEnabled.toggle()
        refreshUI()
    }

    @objc private func setAnswerStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = AnswerStyle(rawValue: raw) else { return }
        Settings.shared.answerStyle = style
        refreshUI()
    }

    @objc private func setIdleIcon(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let icon = IdleIcon(rawValue: raw) else { return }
        Settings.shared.idleIcon = icon
        refreshUI()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if launchAtLoginEnabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't update the login item"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
        refreshUI()
    }

    @objc private func showSettings() {
        if let window = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingView(rootView: SettingsView(onCheckForUpdates: { [weak self] in
            self?.checkForUpdates()
        }))
        hosting.frame = NSRect(x: 0, y: 0, width: 520, height: 660)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 660),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "AgentPing Settings"
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        window.center()
        settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func showSetup() {
        if let window = setupWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingView(rootView: SetupView(onClose: { [weak self] in
            self?.setupWindow?.close()
        }))
        hosting.frame = NSRect(x: 0, y: 0, width: 580, height: 660)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 660),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "AgentPing Setup"
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        window.center()
        setupWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Helpers

    @objc private func checkForUpdates() {
        UpdateChecker.check { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let release):
                    let newer = UpdateChecker.applyLatest(release)
                    self.refreshUI()
                    if newer {
                        self.presentUpdate(release)
                    } else {
                        self.presentUpToDate()
                    }
                case .failure:
                    self.presentUpdateError()
                }
            }
        }
    }

    @objc private func openUpdate() {
        if let url = URL(string: UpdateChecker.availableRelease?.htmlUrl ?? "") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleAutoUpdate() {
        Settings.shared.autoCheckForUpdates.toggle()
        if Settings.shared.autoCheckForUpdates {
            performAutomaticUpdateCheck()
        }
        refreshUI()
    }

    /// Quiet daily update check on launch. Surfacing is non-intrusive: a menu
    /// item plus a single native notification per new version.
    private func performAutomaticUpdateCheck() {
        guard Settings.shared.autoCheckForUpdates else { return }
        let now = Date()
        if let last = Settings.shared.lastUpdateCheck, now.timeIntervalSince(last) < 86_400 {
            return
        }
        Settings.shared.lastUpdateCheck = now
        UpdateChecker.check { [weak self] result in
            DispatchQueue.main.async {
                guard case .success(let release) = result else { return }
                if UpdateChecker.applyLatest(release) {
                    self?.refreshUI()
                    self?.notifyUpdate(release)
                }
            }
        }
    }

    private func notifyUpdate(_ release: UpdateChecker.Release) {
        guard Settings.shared.lastNotifiedVersion != release.tagName else { return }
        Settings.shared.lastNotifiedVersion = release.tagName

        let content = UNMutableNotificationContent()
        content.title = "AgentPing update available"
        content.body = "Version \(release.tagName) is ready — click to download."
        content.sound = .default
        content.userInfo = ["updateUrl": release.htmlUrl]
        let request = UNNotificationRequest(identifier: "agentping-update-\(release.tagName)",
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func presentUpdate(_ release: UpdateChecker.Release) {
        let notes = release.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = notes.count > 600 ? String(notes.prefix(600)) + "…" : notes
        let alert = NSAlert()
        alert.messageText = "Update available"
        alert.informativeText = "AgentPing \(release.tagName) is available — you have \(UpdateChecker.currentVersion()).\n\n\(preview)"
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: release.htmlUrl) {
            NSWorkspace.shared.open(url)
        }
    }

    private func presentUpToDate() {
        let alert = NSAlert()
        alert.messageText = "You're up to date"
        alert.informativeText = "AgentPing \(UpdateChecker.currentVersion()) is the latest release."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func presentUpdateError() {
        let alert = NSAlert()
        alert.messageText = "Couldn't check for updates"
        alert.informativeText = "Make sure you're online, or visit https://github.com/vtaxiarchis/agentping/releases"
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func observeActivations() {
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else { return }
            AlertCenter.shared.terminalActivated(bundleID)
        }
    }

    private func writePortFile(_ port: UInt16) {
        Log.ensurePrivateDirectory()
        let url = Log.directory.appendingPathComponent("port")
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: Data("\(port)\n".utf8),
                                       attributes: [.posixPermissions: 0o600])
    }

    /// Write our PID so hooks can skip posting when the app has crashed and the
    /// port file is stale (which would otherwise leak the token to whoever
    /// happens to be listening on that port).
    private func writePidFile() {
        Log.ensurePrivateDirectory()
        let url = Log.directory.appendingPathComponent("pid")
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path,
                                       contents: Data("\(ProcessInfo.processInfo.processIdentifier)\n".utf8),
                                       attributes: [.posixPermissions: 0o600])
    }
}
