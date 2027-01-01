import Foundation

/// Identifiers shared by the native notifications and the delegate that
/// handles their Open / Dismiss / Snooze 1h buttons.
enum NotificationActionID {
    /// Alerts that don't accept a reply (permission / finished / info).
    static let category = "AGENTPING_ALERT"
    /// Question / idle alerts when inline replies are enabled.
    static let replyCategory = "AGENTPING_REPLY_ALERT"
    static let open = "AGENTPING_OPEN"
    static let reply = "AGENTPING_REPLY"
    static let dismiss = "AGENTPING_DISMISS"
    static let snooze = "AGENTPING_SNOOZE"
}

extension Notification.Name {
    /// Posted when the global hotkey's registration succeeds or fails.
    static let agentpingHotKeyStatusChanged = Notification.Name("agentpingHotKeyStatusChanged")
}
