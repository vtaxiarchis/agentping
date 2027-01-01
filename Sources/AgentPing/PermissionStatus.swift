import ApplicationServices
import AppKit
import Foundation
import UserNotifications

/// Live state of the system permissions AgentPing depends on, surfaced in
/// Settings so failures are visible instead of silently dropping alerts.
enum NotificationPermission {
    case authorized
    case provisional
    case ephemeral
    case denied
    case notDetermined
    case checking

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized: self = .authorized
        case .provisional: self = .provisional
        case .ephemeral: self = .ephemeral
        case .denied: self = .denied
        case .notDetermined: self = .notDetermined
        @unknown default: self = .notDetermined
        }
    }

    var isGranted: Bool {
        self == .authorized || self == .provisional || self == .ephemeral
    }

    var label: String {
        switch self {
        case .authorized: return "Allowed"
        case .provisional: return "Provisional"
        case .ephemeral: return "Temporary"
        case .denied: return "Not allowed"
        case .notDetermined: return "Not requested"
        case .checking: return "Checking…"
        }
    }

    var hint: String? {
        switch self {
        case .denied:
            return "Notification Center alerts won't appear until AgentPing is allowed in System Settings."
        case .notDetermined:
            return "Click Grant to allow Notification Center alerts."
        default:
            return nil
        }
    }
}

enum AccessibilityPermission {
    /// Override System Protections (all apps), or pre-27.3 full Accessibility.
    case full
    /// macOS 27.3+ "Choose Apps" — only the selected terminals can be typed into.
    case chosenApps
    case notGranted

    var label: String {
        switch self {
        case .full: return "Full access"
        case .chosenApps: return "Choose Apps only"
        case .notGranted: return "Not granted"
        }
    }

    var hint: String? {
        switch self {
        case .chosenApps:
            return "Replies only work in the terminals selected under Choose Apps in System & App Protection Override."
        case .notGranted:
            return "Accessibility access is needed to focus the exact tab and paste banner replies."
        case .full:
            return nil
        }
    }
}

/// Refreshes permission state on demand; SettingsView observes this object.
final class PermissionMonitor: ObservableObject {
    @Published private(set) var notifications: NotificationPermission = .checking
    @Published private(set) var accessibility: AccessibilityPermission = .notGranted

    func refresh() {
        accessibility = Self.checkAccessibility()
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let state = NotificationPermission(settings.authorizationStatus)
            DispatchQueue.main.async { self?.notifications = state }
        }
    }

    func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(
            [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        )
        // macOS 27.3's System & App Protection Override has no prompt API;
        // open its pane when the limited grant doesn't cover the terminal.
        if Self.usesProtectionOverride {
            Self.openAccessibilitySettings()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refresh() }
    }

    static func checkAccessibility() -> AccessibilityPermission {
        guard AXIsProcessTrusted() else { return .notGranted }
        guard usesProtectionOverride else { return .full }
        let full = AXIsProcessTrustedWithOptions(
            ["AXTrustedCheckOptionTargetBundleIdentifier": "*"] as CFDictionary
        )
        return full ? .full : .chosenApps
    }

    /// True on macOS 27.3+, where Accessibility was split into "System & App
    /// Protection Override" (controlling other apps) and assistive-only list.
    private static var usesProtectionOverride: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return version.majorVersion > 27
            || (version.majorVersion == 27 && version.minorVersion >= 3)
    }

    static func openNotificationSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.notifications")!
        )
    }

    static func openAccessibilitySettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        )
    }
}
