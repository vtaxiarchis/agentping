import AppKit
import AgentPingCore

/// Plays alert sounds according to the user's Alert Sound setting. Shared by
/// real alerts (AlertCenter) and the preview shown when changing the setting.
enum AlertSoundPlayer {
    /// System sound name for an alert kind in the chosen mode.
    static func soundName(for kind: AlertKind, mode: SoundMode) -> String {
        switch mode {
        case .distinct:
            switch kind {
            case .permission: return "Sosumi"
            case .question: return "Ping"
            case .done: return "Glass"
            case .idle, .info: return "Pop"
            }
        case .uniform:
            // Banner mode has no native notification to carry the system
            // default sound, so play the default alert sound ("Basso") directly.
            return "Basso"
        }
    }

    static func play(for kind: AlertKind, mode: SoundMode) {
        play(named: soundName(for: kind, mode: mode))
    }

    /// Play a quick preview when the Alert Sound picker changes. "Distinct per
    /// kind" plays a representative finished tone; "Same for all" plays the
    /// shared system default.
    static func preview(mode: SoundMode) {
        play(for: .done, mode: mode)
    }

    private static func play(named name: String) {
        if let sound = NSSound(named: NSSound.Name(name)) {
            sound.play()
        } else {
            NSSound.beep()
        }
    }
}
