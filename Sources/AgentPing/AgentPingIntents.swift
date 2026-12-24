import AgentPingCore
import AppIntents
import Foundation

// MARK: - Test Alert

struct TestAlertIntent: AppIntent {
    static var title: LocalizedStringResource = "Test Alert"
    static var description = IntentDescription(
        "Sends a sample AgentPing alert so you can preview its banner or notification."
    )
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await MainActor.run {
            AlertCenter.shared.testAlert()
        }
        return .result(dialog: "Sent a test alert.")
    }
}

// MARK: - Jump to Latest Alert

struct JumpToLatestAlertIntent: AppIntent {
    static var title: LocalizedStringResource = "Jump to Latest Alert"
    static var description = IntentDescription(
        "Brings the terminal tab of the newest pending AgentPing alert to the front."
    )
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let source: String? = await MainActor.run {
            guard let latest = AlertCenter.shared.alerts.first else { return nil }
            AlertCenter.shared.focus(latest)
            return latest.source
        }
        if let source {
            return .result(dialog: "Jumped to the latest alert from \(source).")
        }
        return .result(dialog: "Nothing is waiting right now.")
    }
}

// MARK: - Toggle Do Not Disturb

struct ToggleDoNotDisturbIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Do Not Disturb"
    static var description = IntentDescription(
        "Turns AgentPing's Do Not Disturb quiet hours on or off."
    )
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let enabled = await MainActor.run {
            let settings = Settings.shared
            settings.dndEnabled.toggle()
            return settings.dndEnabled
        }
        if enabled {
            return .result(dialog: "Do Not Disturb is on.")
        }
        return .result(dialog: "Do Not Disturb is off.")
    }
}

// MARK: - Mute CLI

enum MuteCLITarget: String, AppEnum, CaseIterable {
    case claude
    case copilot
    case opencode

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "CLI"
    static var caseDisplayRepresentations: [MuteCLITarget: DisplayRepresentation] = [
        .claude: DisplayRepresentation(title: "Claude Code"),
        .copilot: DisplayRepresentation(title: "Copilot CLI"),
        .opencode: DisplayRepresentation(title: "OpenCode"),
    ]

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .copilot: return "Copilot CLI"
        case .opencode: return "OpenCode"
        }
    }
}

struct MuteCLIIntent: AppIntent {
    static var title: LocalizedStringResource = "Mute CLI"
    static var description = IntentDescription(
        "Mutes or unmutes AgentPing notifications from Claude Code, Copilot CLI or OpenCode."
    )
    static var openAppWhenRun: Bool = false

    @Parameter(title: "CLI", default: .claude)
    var cli: MuteCLITarget

    static var parameterSummary: some ParameterSummary {
        Summary("Toggle mute for \(\.$cli)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome: (muted: Bool, name: String) = await MainActor.run {
            var muted = Settings.shared.mutedSources
            let slug = cli.rawValue
            let nowMuted: Bool
            if muted.contains(slug) {
                muted.remove(slug)
                nowMuted = false
            } else {
                muted.insert(slug)
                nowMuted = true
            }
            Settings.shared.mutedSources = muted
            return (nowMuted, cli.displayName)
        }
        if outcome.muted {
            return .result(dialog: "\(outcome.name) is muted.")
        }
        return .result(dialog: "\(outcome.name) is unmuted.")
    }
}

// MARK: - Spotlight / Siri phrases

struct AgentPingShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TestAlertIntent(),
            phrases: ["Send a test alert in \(.applicationName)"],
            shortTitle: "Test Alert",
            systemImageName: "bell.badge"
        )
        AppShortcut(
            intent: JumpToLatestAlertIntent(),
            phrases: ["Jump to my latest alert in \(.applicationName)"],
            shortTitle: "Jump to Latest Alert",
            systemImageName: "arrow.up.right.square"
        )
        AppShortcut(
            intent: ToggleDoNotDisturbIntent(),
            phrases: ["Toggle Do Not Disturb in \(.applicationName)"],
            shortTitle: "Toggle Do Not Disturb",
            systemImageName: "moon.fill"
        )
        AppShortcut(
            intent: MuteCLIIntent(),
            phrases: ["Mute a CLI in \(.applicationName)"],
            shortTitle: "Mute CLI",
            systemImageName: "speaker.slash.fill"
        )
    }
}
