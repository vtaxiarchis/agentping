import AppKit
import AgentPingCore
import ServiceManagement
import SwiftUI

/// Mirrors `Settings` for SwiftUI. Every `@Published` value writes through to
/// `Settings.shared` (which triggers the menu bar's `onChange` refresh).
final class SettingsModel: ObservableObject {
    @Published var soundEnabled: Bool { didSet { Settings.shared.soundEnabled = soundEnabled } }
    @Published var soundMode: SoundMode { didSet { Settings.shared.soundMode = soundMode } }
    @Published var onlyWhenUnfocused: Bool { didSet { Settings.shared.onlyWhenUnfocused = onlyWhenUnfocused } }
    @Published var bannerSeconds: Double { didSet { Settings.shared.bannerSeconds = bannerSeconds } }
    @Published var answerStyle: AnswerStyle { didSet { Settings.shared.answerStyle = answerStyle } }
    @Published var notificationStyle: NotificationStyle { didSet { Settings.shared.notificationStyle = notificationStyle } }
    @Published var idleIcon: IdleIcon { didSet { Settings.shared.idleIcon = idleIcon } }
    @Published var dndEnabled: Bool { didSet { Settings.shared.dndEnabled = dndEnabled } }
    @Published var dndStartHour: Int { didSet { Settings.shared.dndStartMinutes = dndStartHour * 60 } }
    @Published var dndEndHour: Int { didSet { Settings.shared.dndEndMinutes = dndEndHour * 60 } }
    @Published var autoUpdate: Bool { didSet { Settings.shared.autoCheckForUpdates = autoUpdate } }
    @Published var muteClaude: Bool { didSet { setMuted("claude", muteClaude) } }
    @Published var muteCopilot: Bool { didSet { setMuted("copilot", muteCopilot) } }
    @Published var muteOpenCode: Bool { didSet { setMuted("opencode", muteOpenCode) } }
    @Published var launchAtLogin: Bool { didSet { setLaunchAtLogin(launchAtLogin) } }

    init() {
        let s = Settings.shared
        soundEnabled = s.soundEnabled
        soundMode = s.soundMode
        onlyWhenUnfocused = s.onlyWhenUnfocused
        bannerSeconds = s.bannerSeconds
        answerStyle = s.answerStyle
        notificationStyle = s.notificationStyle
        idleIcon = s.idleIcon
        dndEnabled = s.dndEnabled
        dndStartHour = s.dndStartMinutes / 60
        dndEndHour = s.dndEndMinutes / 60
        autoUpdate = s.autoCheckForUpdates
        muteClaude = s.mutedSources.contains("claude")
        muteCopilot = s.mutedSources.contains("copilot")
        muteOpenCode = s.mutedSources.contains("opencode")
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func reset() {
        soundEnabled = true
        soundMode = .distinct
        onlyWhenUnfocused = true
        bannerSeconds = 10
        answerStyle = .firstLine
        notificationStyle = .system
        idleIcon = .agentping
        dndEnabled = false
        dndStartHour = 22
        dndEndHour = 7
        autoUpdate = true
        muteClaude = false
        muteCopilot = false
        muteOpenCode = false
        // `launchAtLogin` is left untouched — resetting it would change the
        // login item, which should be an explicit choice.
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
                } header: {
                    Text("Floating banner")
                }

                Section {
                    Toggle("Quiet hours", isOn: $model.dndEnabled)

                    HStack {
                        Picker("From", selection: $model.dndStartHour) {
                            ForEach(0..<24, id: \.self) { Text(hour($0)).tag($0) }
                        }
                        .pickerStyle(.menu)

                        Picker("To", selection: $model.dndEndHour) {
                            ForEach(0..<24, id: \.self) { Text(hour($0)).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                    .disabled(!model.dndEnabled)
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

    private func hour(_ value: Int) -> String {
        String(format: "%02d:00", value)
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
