import Foundation

/// Identifiers shared by the native notifications and the delegate that
/// handles their Open / Dismiss / Snooze 1h buttons.
enum NotificationActionID {
    static let category = "AGENTPING_ALERT"
    static let open = "AGENTPING_OPEN"
    static let dismiss = "AGENTPING_DISMISS"
    static let snooze = "AGENTPING_SNOOZE"
}
