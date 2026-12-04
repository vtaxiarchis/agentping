import Foundation

final class Settings {
    static let shared = Settings()

    private let defaults = UserDefaults.standard
    private init() {}

    /// Called after any value changes so the menu can refresh its checkmarks.
    var onChange: (() -> Void)?

    var soundEnabled: Bool {
        get { defaults.object(forKey: "soundEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "soundEnabled"); onChange?() }
    }

    var onlyWhenUnfocused: Bool {
        get { defaults.object(forKey: "onlyWhenUnfocused") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "onlyWhenUnfocused"); onChange?() }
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
}
