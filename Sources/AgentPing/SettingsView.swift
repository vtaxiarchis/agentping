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

/// A dedicated settings window exposing every preference in one place.
struct SettingsView: View {
    @ObservedObject private var model = SettingsModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox(label: Text("Notifications")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Style", selection: $model.notificationStyle) {
                            ForEach(NotificationStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.menu)

                        Toggle("Play Sound", isOn: $model.soundEnabled)

                        Picker("Alert Sound", selection: $model.soundMode) {
                            ForEach(SoundMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.menu)

                        Toggle("Only Alert When Terminal Tab Isn't Focused", isOn: $model.onlyWhenUnfocused)
                    }
                    .padding(6)
                }

                GroupBox(label: Text("Floating banner")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Duration", selection: $model.bannerSeconds) {
                            ForEach([5.0, 10.0, 20.0], id: \.self) { Text("\(Int($0)) seconds").tag($0) }
                        }
                        .pickerStyle(.menu)

                        Picker("Answer Preview", selection: $model.answerStyle) {
                            ForEach(AnswerStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                    .padding(6)
                }

                GroupBox(label: Text("Do Not Disturb")) {
                    VStack(alignment: .leading, spacing: 10) {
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
                    }
                    .padding(6)
                }

                GroupBox(label: Text("Menu bar")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Idle Icon", selection: $model.idleIcon) {
                            ForEach(IdleIcon.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.menu)

                        Toggle("Launch at Login", isOn: $model.launchAtLogin)
                    }
                    .padding(6)
                }

                GroupBox(label: Text("Mute")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Claude Code", isOn: $model.muteClaude)
                        Toggle("Copilot CLI", isOn: $model.muteCopilot)
                        Toggle("OpenCode", isOn: $model.muteOpenCode)
                    }
                    .padding(6)
                }

                GroupBox(label: Text("Updates")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Check for Updates Automatically", isOn: $model.autoUpdate)
                    }
                    .padding(6)
                }

                HStack {
                    Button("Send Test Alert") { AlertCenter.shared.testAlert() }
                    Spacer()
                }
                .padding(.top, 2)
            }
            .padding(20)
        }
        .frame(width: 460, height: 640)
    }

    private func hour(_ value: Int) -> String {
        String(format: "%02d:00", value)
    }
}
