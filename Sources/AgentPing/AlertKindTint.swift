import AppKit
import AgentPingCore

extension AlertKind {
    var tint: NSColor {
        switch self {
        case .permission: return .systemOrange
        case .question: return .systemBlue
        case .idle: return .systemPurple
        case .done: return .systemGreen
        case .info: return .systemGray
        }
    }
}
