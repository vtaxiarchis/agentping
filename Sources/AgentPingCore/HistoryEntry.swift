import Foundation

/// A snapshot of an alert that was delivered, persisted so the menu can show
/// recent alerts after they expire or the app restarts. Codable so it can be
/// written to `~/.agentping/history.json` and unit-tested.
public struct HistoryEntry: Codable, Identifiable {
    public let id: UUID
    public let kind: String
    public let source: String
    public let title: String
    public let message: String
    public let receivedAt: Date
    public let sessionID: String?
    public let cwd: String?
    public let bundleID: String?
    public let termProgram: String?
    public let itermSessionID: String?
    public let tty: String?
    public let warpFocusURL: String?
    public let weztermPane: String?
    public let kittyWindowID: String?
    public let kittyListenOn: String?
    public let tmuxPane: String?
    public let tmuxSocket: String?
    public let zellijPane: String?
    public let zellijSession: String?

    public init(alert: PendingAlert) {
        self.id = alert.id
        self.kind = alert.kind.rawValue
        self.source = alert.source
        self.title = alert.title
        self.message = alert.message
        self.receivedAt = alert.receivedAt
        self.sessionID = alert.sessionID
        self.cwd = alert.cwd
        self.bundleID = alert.bundleID
        self.termProgram = alert.termProgram
        self.itermSessionID = alert.itermSessionID
        self.tty = alert.tty
        self.warpFocusURL = alert.warpFocusURL
        self.weztermPane = alert.weztermPane
        self.kittyWindowID = alert.kittyWindowID
        self.kittyListenOn = alert.kittyListenOn
        self.tmuxPane = alert.tmuxPane
        self.tmuxSocket = alert.tmuxSocket
        self.zellijPane = alert.zellijPane
        self.zellijSession = alert.zellijSession
    }

    public var alertKind: AlertKind {
        AlertKind(rawValue: kind) ?? .info
    }

    /// Rebuilds an alert for focusing the terminal that produced it.
    public func pendingAlert() -> PendingAlert {
        PendingAlert(
            kind: alertKind,
            source: source,
            title: title,
            message: message,
            sessionID: sessionID,
            cwd: cwd,
            bundleID: bundleID,
            termProgram: termProgram,
            itermSessionID: itermSessionID,
            tty: tty,
            warpFocusURL: warpFocusURL,
            weztermPane: weztermPane,
            kittyWindowID: kittyWindowID,
            kittyListenOn: kittyListenOn,
            tmuxPane: tmuxPane,
            tmuxSocket: tmuxSocket,
            zellijPane: zellijPane,
            zellijSession: zellijSession,
            receivedAt: receivedAt
        )
    }
}
