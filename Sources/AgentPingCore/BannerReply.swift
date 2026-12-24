import Foundation

/// Rules for the banner's quick-reply field.
///
/// Only alerts where the agent is explicitly waiting on the user (a question
/// or an idle prompt) offer a reply. Replies are sent to the terminal as a
/// single line followed by Return, so embedded newlines are folded into
/// spaces and empty input is rejected.
public enum BannerReply {
    public static let maxLength = 2000

    public static func supports(_ kind: AlertKind) -> Bool {
        kind == .question || kind == .idle
    }

    /// Collapses whitespace/newlines into a single trimmed line, or nil when
    /// there is nothing to send. Very long input is clamped to `maxLength`.
    public static func normalize(_ text: String) -> String? {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let joined = lines.joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return nil }
        if joined.count > maxLength {
            return String(joined.prefix(maxLength))
        }
        return joined
    }
}

public extension AlertKind {
    /// Whether the floating banner should show the inline reply field.
    var supportsBannerReply: Bool { BannerReply.supports(self) }
}
