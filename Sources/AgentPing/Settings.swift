import Foundation
import AgentPingCore

enum NotificationStyle: String, CaseIterable {
    case banner = "Floating banner"
    case system = "Notification Center"
    case both = "Both"
}

enum SoundMode: String, CaseIterable {
    case distinct = "Distinct per kind"
    case uniform = "Same for all"
}

enum IdleIcon: String, CaseIterable {
    case agentping = "AgentPing"
    case terminal = "Terminal"
    case bolt = "Bolt"
    case radiowaves = "Radiowaves"
    case bell = "Bell"
    case eye = "Eye"
    case waveform = "Waveform"

    var symbolName: String {
        switch self {
        case .agentping: return ""
        case .terminal: return "terminal.fill"
        case .bolt: return "bolt.fill"
        case .radiowaves: return "dot.radiowaves.left.and.right"
        case .bell: return "bell.fill"
        case .eye: return "eye.fill"
        case .waveform: return "waveform"
        }
    }

    var pointSize: CGFloat {
        switch self {
        case .agentping: return 0
        case .terminal: return 15
        case .bolt: return 16
        case .radiowaves: return 14
        case .bell: return 16
        case .eye: return 15
        case .waveform: return 15
        }
    }
}

final class Settings {
    static let shared = Settings()

    private let defaults = UserDefaults.standard

    private init() {
        Self.migrateLegacyDefaultsIfNeeded()
    }

    /// Copies preferences from the old `com.agentping.app` domain the first
    /// time the app runs under its new bundle identifier.
    private static func migrateLegacyDefaultsIfNeeded() {
        let defaults = UserDefaults.standard
        let marker = "migratedFromLegacyBundleID"
        guard defaults.object(forKey: marker) == nil else { return }
        defaults.set(true, forKey: marker)
        guard let legacy = defaults.persistentDomain(forName: "com.agentping.app") else { return }
        for (key, value) in legacy where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }

    /// Called after any value changes so the menu can refresh its checkmarks.
    var onChange: (() -> Void)?

    var soundEnabled: Bool {
        get { defaults.object(forKey: "soundEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "soundEnabled"); onChange?() }
    }

    var soundMode: SoundMode {
        get {
            if let raw = defaults.object(forKey: "soundMode") as? String,
               let mode = SoundMode(rawValue: raw) {
                return mode
            }
            return .distinct
        }
        set { defaults.set(newValue.rawValue, forKey: "soundMode"); onChange?() }
    }

    var onlyWhenUnfocused: Bool {
        get { defaults.object(forKey: "onlyWhenUnfocused") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "onlyWhenUnfocused"); onChange?() }
    }

    /// Whether the global jump-to-alert shortcut is registered.
    var hotKeyEnabled: Bool {
        get { defaults.object(forKey: "hotKeyEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "hotKeyEnabled"); onChange?() }
    }

    /// User-rebindable global shortcut (defaults to ⌃⌥A).
    var hotKeyShortcut: HotKeyShortcut {
        get {
            if let raw = defaults.string(forKey: "hotKeyShortcut"),
               let shortcut = HotKeyShortcut(storage: raw) {
                return shortcut
            }
            return .default
        }
        set { defaults.set(newValue.storage, forKey: "hotKeyShortcut"); onChange?() }
    }

    /// Per-agent snoozes keyed by `AlertSnoozeKey.make(...)`, so "Snooze 1h"
    /// on one banner doesn't silence unrelated agents.
    var snoozedSessions: [String: Date] {
        get { defaults.dictionary(forKey: "snoozedSessions") as? [String: Date] ?? [:] }
        set { defaults.set(newValue, forKey: "snoozedSessions"); onChange?() }
    }

    func isSnoozed(key: String, at date: Date = Date()) -> Bool {
        guard let until = snoozedSessions[key] else { return false }
        return date < until
    }

    func snooze(key: String, until: Date) {
        let active = snoozedSessions.filter { $0.value > Date() }
        var updated = active
        updated[key] = until
        snoozedSessions = updated
    }

    func pruneExpiredSnoozes() {
        let active = snoozedSessions.filter { $0.value > Date() }
        if active.count != snoozedSessions.count { snoozedSessions = active }
    }

    /// Whether the floating banner shows the inline reply field and allows
    /// sending replies to the waiting agent.
    var replyEnabled: Bool {
        get { defaults.object(forKey: "replyEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "replyEnabled"); onChange?() }
    }

    var bannerSeconds: Double {
        get {
            let value = defaults.object(forKey: "bannerSeconds") as? Double ?? 10
            return min(max(value, 3), 60)
        }
        set { defaults.set(min(max(newValue, 3), 60), forKey: "bannerSeconds"); onChange?() }
    }

    var answerStyle: AnswerStyle {
        get {
            if let raw = defaults.object(forKey: "answerStyle") as? String,
               let style = AnswerStyle(rawValue: raw) {
                return style
            }
            return .firstLine
        }
        set { defaults.set(newValue.rawValue, forKey: "answerStyle"); onChange?() }
    }

    // MARK: - Notification gating

    var notificationStyle: NotificationStyle {
        get {
            if let raw = defaults.object(forKey: "notificationStyle") as? String,
               let style = NotificationStyle(rawValue: raw) {
                return style
            }
            return .system
        }
        set { defaults.set(newValue.rawValue, forKey: "notificationStyle"); onChange?() }
    }

    var idleIcon: IdleIcon {
        get {
            if let raw = defaults.object(forKey: "idleIcon") as? String,
               let icon = IdleIcon(rawValue: raw) {
                return icon
            }
            return .agentping
        }
        set { defaults.set(newValue.rawValue, forKey: "idleIcon"); onChange?() }
    }

    var dndEnabled: Bool {
        get { defaults.object(forKey: "dndEnabled") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "dndEnabled"); onChange?() }
    }

    /// Minutes from midnight. Default quiet hours are 22:00–07:00.
    var dndStartMinutes: Int {
        get { defaults.object(forKey: "dndStartMinutes") as? Int ?? 22 * 60 }
        set { defaults.set(newValue, forKey: "dndStartMinutes"); onChange?() }
    }

    var dndEndMinutes: Int {
        get { defaults.object(forKey: "dndEndMinutes") as? Int ?? 7 * 60 }
        set { defaults.set(newValue, forKey: "dndEndMinutes"); onChange?() }
    }

    var snoozeUntil: Date? {
        get { defaults.object(forKey: "snoozeUntil") as? Date }
        set { defaults.set(newValue, forKey: "snoozeUntil"); onChange?() }
    }

    var mutedSources: Set<String> {
        get { Set(defaults.stringArray(forKey: "mutedSources") ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: "mutedSources"); onChange?() }
    }

    func isSourceMuted(_ source: String) -> Bool {
        let slug = BrandIcon.slug(for: source) ?? source.lowercased()
        return mutedSources.contains(slug)
    }

    /// True during quiet hours, or while a one-off snooze is active.
    func isSilenced(at date: Date = Date()) -> Bool {
        if let until = snoozeUntil, date < until { return true }
        guard dndEnabled else { return false }

        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)

        if dndStartMinutes <= dndEndMinutes {
            return minutes >= dndStartMinutes && minutes < dndEndMinutes
        }
        return minutes >= dndStartMinutes || minutes < dndEndMinutes // wraps midnight
    }

    // MARK: - Update checking

    var autoCheckForUpdates: Bool {
        get { defaults.object(forKey: "autoCheckForUpdates") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoCheckForUpdates"); onChange?() }
    }

    var lastUpdateCheck: Date? {
        get { defaults.object(forKey: "lastUpdateCheck") as? Date }
        set { defaults.set(newValue, forKey: "lastUpdateCheck") }
    }

    /// Version string of the last update we already announced, so we don't nag.
    var lastNotifiedVersion: String? {
        get { defaults.string(forKey: "lastNotifiedVersion") }
        set { defaults.set(newValue, forKey: "lastNotifiedVersion") }
    }
}
