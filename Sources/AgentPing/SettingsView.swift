import AppKit
import AgentPingCore
import Combine
import ServiceManagement
import SwiftUI

/// Mirrors `Settings` for SwiftUI. Every `@Published` value writes through to
/// `Settings.shared` (which triggers the menu bar's `onChange` refresh).
final class SettingsModel: ObservableObject {
    @Published var soundEnabled: Bool { didSet { Settings.shared.soundEnabled = soundEnabled } }
    @Published var soundMode: SoundMode {
        didSet {
            Settings.shared.soundMode = soundMode
            if soundEnabled && !isResetting {
                AlertSoundPlayer.preview(mode: soundMode)
            }
        }
    }
    @Published var onlyWhenUnfocused: Bool { didSet { Settings.shared.onlyWhenUnfocused = onlyWhenUnfocused } }
    @Published var bannerSeconds: Double { didSet { Settings.shared.bannerSeconds = bannerSeconds } }
    @Published var replyEnabled: Bool { didSet { Settings.shared.replyEnabled = replyEnabled } }
    @Published var answerStyle: AnswerStyle { didSet { Settings.shared.answerStyle = answerStyle } }
    @Published var notificationStyle: NotificationStyle { didSet { Settings.shared.notificationStyle = notificationStyle } }
    @Published var idleIcon: IdleIcon { didSet { Settings.shared.idleIcon = idleIcon } }
    @Published var hotKeyEnabled: Bool { didSet { Settings.shared.hotKeyEnabled = hotKeyEnabled } }
    @Published var hotKeyShortcut: HotKeyShortcut {
        didSet {
            Settings.shared.hotKeyShortcut = hotKeyShortcut
            if !isInitializing && !isResetting && hotKeyEnabled {
                HotKeyManager.shared.setEnabled(true, shortcut: hotKeyShortcut)
            }
        }
    }
    @Published private(set) var isRecordingHotKey = false
    @Published var hotKeyRegistrationFailed: Bool = HotKeyManager.shared.registrationFailed
    @Published var dndEnabled: Bool { didSet { Settings.shared.dndEnabled = dndEnabled } }
    @Published var dndStartMinutes: Int { didSet { Settings.shared.dndStartMinutes = dndStartMinutes } }
    @Published var dndEndMinutes: Int { didSet { Settings.shared.dndEndMinutes = dndEndMinutes } }
    @Published var snoozeUntil: Date? { didSet { Settings.shared.snoozeUntil = snoozeUntil } }
    @Published var autoUpdate: Bool { didSet { Settings.shared.autoCheckForUpdates = autoUpdate } }
    @Published var muteClaude: Bool { didSet { setMuted("claude", muteClaude) } }
    @Published var muteCopilot: Bool { didSet { setMuted("copilot", muteCopilot) } }
    @Published var muteOpenCode: Bool { didSet { setMuted("opencode", muteOpenCode) } }
    @Published var launchAtLogin: Bool { didSet { setLaunchAtLogin(launchAtLogin) } }

    private var isResetting = false
    private var isInitializing = true
    private var keyMonitor: Any?
    private var globalKeyMonitor: Any?

    init() {
        let s = Settings.shared
        soundEnabled = s.soundEnabled
        soundMode = s.soundMode
        onlyWhenUnfocused = s.onlyWhenUnfocused
        bannerSeconds = s.bannerSeconds
        replyEnabled = s.replyEnabled
        answerStyle = s.answerStyle
        notificationStyle = s.notificationStyle
        idleIcon = s.idleIcon
        hotKeyEnabled = s.hotKeyEnabled
        hotKeyShortcut = s.hotKeyShortcut
        dndEnabled = s.dndEnabled
        dndStartMinutes = s.dndStartMinutes
        dndEndMinutes = s.dndEndMinutes
        snoozeUntil = s.snoozeUntil
        autoUpdate = s.autoCheckForUpdates
        muteClaude = s.mutedSources.contains("claude")
        muteCopilot = s.mutedSources.contains("copilot")
        muteOpenCode = s.mutedSources.contains("opencode")
        launchAtLogin = SMAppService.mainApp.status == .enabled
        isInitializing = false
    }

    func reset() {
        isResetting = true
        defer {
            isResetting = false
            HotKeyManager.shared.setEnabled(Settings.shared.hotKeyEnabled,
                                            shortcut: Settings.shared.hotKeyShortcut)
        }
        stopRecording()
        soundEnabled = true
        soundMode = .distinct
        onlyWhenUnfocused = true
        bannerSeconds = 10
        replyEnabled = true
        answerStyle = .firstLine
        notificationStyle = .system
        idleIcon = .agentping
        hotKeyEnabled = true
        hotKeyShortcut = .default
        dndEnabled = false
        dndStartMinutes = 22 * 60
        dndEndMinutes = 7 * 60
        snoozeUntil = nil
        Settings.shared.snoozedSessions = [:]
        autoUpdate = true
        muteClaude = false
        muteCopilot = false
        muteOpenCode = false
        // `launchAtLogin` is left untouched — resetting it would change the
        // login item, which should be an explicit choice.
    }

    /// Re-evaluates time-dependent bindings (e.g. a snooze expiring while the
    /// window stays open).
    func refresh() {
        hotKeyRegistrationFailed = HotKeyManager.shared.registrationFailed
        objectWillChange.send()
    }

    // MARK: - Hotkey recording

    /// Captures the next non-modifier keystroke while the Settings window is
    /// active. Escape or typing outside the window cancels recording.
    func startRecordingHotKey() {
        if isRecordingHotKey { stopRecording(); return }
        isRecordingHotKey = true
        HotKeyManager.shared.setEnabled(false)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Escape
                self.stopRecording()
                return nil
            }
            let mods = Self.carbonModifiers(from: event.modifierFlags)
            if let shortcut = HotKeyShortcut(keyCode: UInt32(event.keyCode), modifiers: mods) {
                self.hotKeyShortcut = shortcut
                self.stopRecording()
            }
            return nil
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] _ in
            self?.stopRecording()
        }
    }

    func stopRecording() {
        isRecordingHotKey = false
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }
        if !isInitializing && hotKeyEnabled {
            HotKeyManager.shared.setEnabled(true, shortcut: Settings.shared.hotKeyShortcut)
        }
    }

    private static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.control) { mods |= HotKeyModifier.control.rawValue }
        if flags.contains(.option) { mods |= HotKeyModifier.option.rawValue }
        if flags.contains(.shift) { mods |= HotKeyModifier.shift.rawValue }
        if flags.contains(.command) { mods |= HotKeyModifier.command.rawValue }
        return mods
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor) }
    }

    private func setMuted(_ slug: String, _ muted: Bool) {
        var current = Settings.shared.mutedSources
        if muted { current.insert(slug) } else { current.remove(slug) }
        Settings.shared.mutedSources = current
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.write("launch at login toggle failed: \(error)")
        }
    }
}

/// A native-looking settings window exposing every preference.
struct SettingsView: View {
    @ObservedObject private var model = SettingsModel()
    @ObservedObject private var permissions = PermissionMonitor()
    private let onCheckForUpdates: () -> Void

    init(onCheckForUpdates: @escaping () -> Void = {}) {
        self.onCheckForUpdates = onCheckForUpdates
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            Form {
                Section {
                    LabeledContent("Notifications") {
                        HStack(spacing: 8) {
                            Text(permissions.notifications.label)
                                .foregroundColor(permissions.notifications.isGranted ? .secondary : .orange)
                            if permissions.notifications.isGranted {
                                Button("Settings") { PermissionMonitor.openNotificationSettings() }
                            } else {
                                Button("Grant") { permissions.requestNotifications() }
                            }
                        }
                    }
                    if let hint = permissions.notifications.hint {
                        Text(hint).font(.system(size: 11)).foregroundColor(.orange)
                    }

                    LabeledContent("Accessibility") {
                        HStack(spacing: 8) {
                            Text(permissions.accessibility.label)
                                .foregroundColor(permissions.accessibility == .notGranted ? .orange : .secondary)
                            if permissions.accessibility == .full {
                                Button("Settings") { PermissionMonitor.openAccessibilitySettings() }
                            } else {
                                Button("Grant") { permissions.requestAccessibility() }
                            }
                        }
                    }
                    if let hint = permissions.accessibility.hint {
                        Text(hint).font(.system(size: 11)).foregroundColor(.orange)
                    }
                } header: {
                    Text("Permissions")
                }

                Section {
                    Picker("Style", selection: $model.notificationStyle) {
                        ForEach(NotificationStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)

                    Toggle("Play Sound", isOn: $model.soundEnabled)

                    Picker("Alert Sound", selection: $model.soundMode) {
                        ForEach(SoundMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)

                    Toggle("Only alert when tab isn't focused", isOn: $model.onlyWhenUnfocused)
                } header: {
                    Text("Notifications")
                }

                Section {
                    Picker("Duration", selection: $model.bannerSeconds) {
                        ForEach([5.0, 10.0, 20.0], id: \.self) { Text("\(Int($0)) seconds").tag($0) }
                    }
                    .pickerStyle(.menu)

                    Picker("Answer Preview", selection: $model.answerStyle) {
                        ForEach(AnswerStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)

                    Toggle("Reply from banner", isOn: $model.replyEnabled)
                } header: {
                    Text("Floating banner")
                }

                Section {
                    Toggle("Quiet hours", isOn: $model.dndEnabled)

                    HStack(spacing: 6) {
                        Text("From").foregroundColor(.secondary)
                        Picker("From hour", selection: startHourBinding) {
                            ForEach(0..<24, id: \.self) { Text(twoDigit($0)).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        Text(":").foregroundColor(.secondary)
                        Picker("From minute", selection: startMinuteBinding) {
                            ForEach(0..<60, id: \.self) { Text(twoDigit($0)).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)

                        Spacer(minLength: 12)

                        Text("To").foregroundColor(.secondary)
                        Picker("To hour", selection: endHourBinding) {
                            ForEach(0..<24, id: \.self) { Text(twoDigit($0)).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        Text(":").foregroundColor(.secondary)
                        Picker("To minute", selection: endMinuteBinding) {
                            ForEach(0..<60, id: \.self) { Text(twoDigit($0)).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    .disabled(!model.dndEnabled)

                    Toggle("Snooze for 1 hour", isOn: snoozeBinding)

                    if let until = model.snoozeUntil, until > Date() {
                        Text("Snoozed until \(clockString(until))")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                } header: {
                    Text("Do Not Disturb")
                }

                Section {
                    LabeledContent("Idle Icon") {
                        HStack(spacing: 10) {
                            Picker("Idle Icon", selection: $model.idleIcon) {
                                ForEach(IdleIcon.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)

                            IdleIconPreview(icon: model.idleIcon)
                        }
                    }

                    Toggle("Launch at Login", isOn: $model.launchAtLogin)
                } header: {
                    Text("Menu bar")
                }

                Section {
                    Toggle("Jump to latest alert", isOn: $model.hotKeyEnabled)
                        .disabled(model.isRecordingHotKey)

                    LabeledContent("Shortcut") {
                        HStack(spacing: 8) {
                            if model.isRecordingHotKey {
                                Text("Press keys…").foregroundColor(.accentColor)
                                Button("Cancel") { model.stopRecording() }
                            } else {
                                Button(model.hotKeyShortcut.label) { model.startRecordingHotKey() }
                                    .help("Click, then press the shortcut you want (Escape cancels)")
                            }
                        }
                    }

                    if model.hotKeyRegistrationFailed {
                        Text("\(model.hotKeyShortcut.label) couldn't be registered — another app may be using it. Click the shortcut to choose another.")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                    }
                } header: {
                    Text("Global hotkey")
                }

                Section {
                    Toggle("Claude Code", isOn: $model.muteClaude)
                    Toggle("Copilot CLI", isOn: $model.muteCopilot)
                    Toggle("OpenCode", isOn: $model.muteOpenCode)
                } header: {
                    Text("Mute")
                }

                Section {
                    Toggle("Check for updates automatically", isOn: $model.autoUpdate)
                } header: {
                    Text("Updates")
                }
            }
            .formStyle(.grouped)

            Divider()

            footer
        }
        .frame(width: 520, height: 660)
        .onAppear { permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .agentpingHotKeyStatusChanged)) { _ in
            model.refresh()
        }
        .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { _ in
            model.refresh()
            permissions.refresh()
        }
    }

    // MARK: - Header & footer

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text("AgentPing").font(.system(size: 17, weight: .semibold))
                Text("Version \(UpdateChecker.currentVersion())")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button("Check for Updates") { onCheckForUpdates() }
        }
        .padding(16)
    }

    private var footer: some View {
        HStack {
            Button("Reset to Defaults") {
                if confirmReset() { model.reset() }
            }

            Spacer()

            Button("Send Test Alert") { AlertCenter.shared.testAlert() }
        }
        .padding(12)
    }

    // MARK: - Helpers

    private func confirmReset() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Reset all settings to defaults?"
        alert.informativeText = "Your AgentPing preferences will be cleared."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func twoDigit(_ value: Int) -> String {
        String(format: "%02d", value)
    }

    private func clockString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    // MARK: - Minute-precision time bindings

    private var startHourBinding: Binding<Int> {
        Binding(
            get: { model.dndStartMinutes / 60 },
            set: { model.dndStartMinutes = ($0 * 60) + (model.dndStartMinutes % 60) }
        )
    }

    private var startMinuteBinding: Binding<Int> {
        Binding(
            get: { model.dndStartMinutes % 60 },
            set: { model.dndStartMinutes = (model.dndStartMinutes / 60) * 60 + $0 }
        )
    }

    private var endHourBinding: Binding<Int> {
        Binding(
            get: { model.dndEndMinutes / 60 },
            set: { model.dndEndMinutes = ($0 * 60) + (model.dndEndMinutes % 60) }
        )
    }

    private var endMinuteBinding: Binding<Int> {
        Binding(
            get: { model.dndEndMinutes % 60 },
            set: { model.dndEndMinutes = (model.dndEndMinutes / 60) * 60 + $0 }
        )
    }

    private var snoozeBinding: Binding<Bool> {
        Binding(
            get: { model.snoozeUntil.map { $0 > Date() } ?? false },
            set: { on in
                model.snoozeUntil = on ? Date().addingTimeInterval(3600) : nil
            }
        )
    }
}

/// A miniature "menu bar" chip showing how the chosen idle icon will look in
/// the status item. Updates live as the picker changes.
private struct IdleIconPreview: View {
    let icon: IdleIcon

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)

            if let image = BrandIcon.idleImage(for: icon, size: 18) {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .foregroundColor(.primary)
            } else {
                Image(systemName: "questionmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
            }
        }
        .frame(width: 36, height: 26)
        .help("Menu bar preview: \(icon.rawValue)")
        .accessibilityLabel("Menu bar preview of \(icon.rawValue)")
        .animation(.easeInOut(duration: 0.12), value: icon)
    }
}
