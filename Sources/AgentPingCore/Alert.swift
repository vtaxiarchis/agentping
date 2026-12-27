import Foundation

// MARK: - Alert kind

public enum AlertKind: String {
    case permission
    case question
    case idle
    case done
    case info

    public var title: String {
        switch self {
        case .permission: return "Permission needed"
        case .question: return "Waiting for your answer"
        case .idle: return "Waiting for your input"
        case .done: return "Finished"
        case .info: return "Needs your attention"
        }
    }

    public var symbolName: String {
        switch self {
        case .permission: return "lock.shield.fill"
        case .question: return "questionmark.bubble.fill"
        case .idle: return "ellipsis.bubble.fill"
        case .done: return "checkmark.circle.fill"
        case .info: return "bell.fill"
        }
    }

    /// Tiny glyph shown in the corner of a source badge.
    public var badgeSymbol: String {
        switch self {
        case .permission: return "lock.fill"
        case .question: return "questionmark"
        case .idle: return "ellipsis"
        case .done: return "checkmark"
        case .info: return "i"
        }
    }

    public var isActionable: Bool {
        self == .permission || self == .question
    }

    public static func fromToken(_ token: String) -> AlertKind {
        switch token.lowercased() {
        case "permission", "permission_prompt", "permission.asked", "permission.updated",
             "permissionrequest", "permission_request":
            return .permission
        case "question", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input",
             "session.form", "ask":
            return .question
        case "idle", "idle_prompt", "agent_idle", "session.idle", "session.execution.succeeded",
             "session.execution.interrupted", "waiting":
            return .idle
        case "done", "agent_completed", "stop", "finished", "complete", "completed":
            return .done
        default:
            return .info
        }
    }
}

// MARK: - Pending alert

public struct PendingAlert: Identifiable {
    public let id: UUID
    public var kind: AlertKind
    public var source: String
    public var title: String
    public var message: String
    public var sessionID: String?
    public var cwd: String?
    public var bundleID: String?
    public var termProgram: String?
    public var itermSessionID: String?
    public var tty: String?
    /// Per-surface identifiers for other terminals, captured by the hooks.
    public var warpFocusURL: String?
    public var weztermPane: String?
    public var kittyWindowID: String?
    public var kittyListenOn: String?
    public var tmuxPane: String?
    public var tmuxSocket: String?
    public var zellijPane: String?
    public var zellijSession: String?
    public var receivedAt: Date
    public var silentlyDelivered: Bool

    public init(kind: AlertKind,
                source: String,
                title: String,
                message: String,
                sessionID: String? = nil,
                cwd: String? = nil,
                bundleID: String? = nil,
                termProgram: String? = nil,
                itermSessionID: String? = nil,
                tty: String? = nil,
                warpFocusURL: String? = nil,
                weztermPane: String? = nil,
                kittyWindowID: String? = nil,
                kittyListenOn: String? = nil,
                tmuxPane: String? = nil,
                tmuxSocket: String? = nil,
                zellijPane: String? = nil,
                zellijSession: String? = nil,
                receivedAt: Date = Date(),
                silentlyDelivered: Bool = false) {
        self.id = UUID()
        self.kind = kind
        self.source = source
        self.title = title
        self.message = message
        self.sessionID = sessionID
        self.cwd = cwd
        self.bundleID = bundleID
        self.termProgram = termProgram
        self.itermSessionID = itermSessionID
        self.tty = tty
        self.warpFocusURL = warpFocusURL
        self.weztermPane = weztermPane
        self.kittyWindowID = kittyWindowID
        self.kittyListenOn = kittyListenOn
        self.tmuxPane = tmuxPane
        self.tmuxSocket = tmuxSocket
        self.zellijPane = zellijPane
        self.zellijSession = zellijSession
        self.receivedAt = receivedAt
        self.silentlyDelivered = silentlyDelivered
    }
}

// MARK: - Incoming hook payload

public struct HookPayload {
    public var source: String = "Terminal"
    public var kind: AlertKind = .info
    public var title: String = ""
    public var message: String = ""
    public var sessionID: String?
    public var cwd: String?
    public var bundleID: String?
    public var termProgram: String?
    public var itermSessionID: String?
    public var tty: String?
    public var warpFocusURL: String?
    public var weztermPane: String?
    public var kittyWindowID: String?
    public var kittyListenOn: String?
    public var tmuxPane: String?
    public var tmuxSocket: String?
    public var zellijPane: String?
    public var zellijSession: String?
    public var transcriptPath: String?

    public init() {}

    /// Parse the body of a hook request. Claude Code, Copilot CLI and the
    /// bundled OpenCode plugin all speak slightly different dialects, so we
    /// accept both snake_case notification hooks and our own flat schema.
    public static func parse(headers: [String: String], body: Data, path: String) -> HookPayload {
        var payload = HookPayload()

        if let raw = headers["x-agentping-source"], !raw.isEmpty {
            payload.source = displayName(forSourceToken: raw)
        }
        if let v = headers["x-agentping-kind"], !v.isEmpty {
            payload.kind = AlertKind.fromToken(v)
        }
        if let v = headers["x-agentping-termprogram"], !v.isEmpty { payload.termProgram = v }
        if let v = headers["x-agentping-bundleid"], !v.isEmpty { payload.bundleID = v }
        if let v = headers["x-agentping-itermsession"], !v.isEmpty { payload.itermSessionID = v }
        if let v = headers["x-agentping-tty"], !v.isEmpty { payload.tty = v }
        if let v = headers["x-agentping-warp-focus-url"], !v.isEmpty { payload.warpFocusURL = v }
        if let v = headers["x-agentping-wezterm-pane"], !v.isEmpty { payload.weztermPane = v }
        if let v = headers["x-agentping-kitty-window"], !v.isEmpty { payload.kittyWindowID = v }
        if let v = headers["x-agentping-kitty-listen-on"], !v.isEmpty { payload.kittyListenOn = v }
        if let v = headers["x-agentping-tmux-pane"], !v.isEmpty { payload.tmuxPane = v }
        if let v = headers["x-agentping-tmux-socket"], !v.isEmpty { payload.tmuxSocket = v }
        if let v = headers["x-agentping-zellij-pane"], !v.isEmpty { payload.zellijPane = v }
        if let v = headers["x-agentping-zellij-session"], !v.isEmpty { payload.zellijSession = v }

        if !body.isEmpty,
           let object = try? JSONSerialization.jsonObject(with: body),
           let json = object as? [String: Any] {

            if let v = string(json["source"]), !v.isEmpty {
                payload.source = displayName(forSourceToken: v)
            }
            if let title = string(json["title"]), !title.isEmpty {
                payload.title = title
            }
            if let v = string(json["kind"]), !v.isEmpty {
                payload.kind = AlertKind.fromToken(v)
            } else if let v = string(json["notification_type"]) ?? string(json["notificationType"]),
                      !v.isEmpty {
                // Claude Code / Copilot CLI notification hooks.
                payload.kind = AlertKind.fromToken(v)
            } else if let v = string(json["hook_event_name"]) ?? string(json["event"]),
                      !v.isEmpty, v.lowercased() != "notification" {
                payload.kind = AlertKind.fromToken(v)
            }

            // Copilot CLI agentStop (camelCase) has no hook_event_name.
            if string(json["stop_reason"]) != nil || string(json["stopReason"]) != nil {
                payload.kind = .done
            }
            if let v = string(json["transcript_path"]) ?? string(json["transcriptPath"]), !v.isEmpty {
                payload.transcriptPath = v
            }

            if let v = string(json["message"]), !v.isEmpty { payload.message = v }

            payload.sessionID = string(json["session_id"])
                ?? string(json["sessionId"])
                ?? string(json["sessionID"])
                ?? string(json["session"])

            payload.cwd = string(json["cwd"])
                ?? string(json["directory"])
                ?? string(json["worktree"])

            if payload.termProgram == nil { payload.termProgram = string(json["termProgram"]) }
            if payload.bundleID == nil { payload.bundleID = string(json["bundleID"]) }
            if payload.itermSessionID == nil { payload.itermSessionID = string(json["itermSessionID"]) }
            if payload.tty == nil { payload.tty = string(json["tty"]) }
            if payload.warpFocusURL == nil { payload.warpFocusURL = string(json["warpFocusURL"]) }
            if payload.weztermPane == nil { payload.weztermPane = string(json["weztermPane"]) }
            if payload.kittyWindowID == nil { payload.kittyWindowID = string(json["kittyWindowID"]) }
            if payload.kittyListenOn == nil { payload.kittyListenOn = string(json["kittyListenOn"]) }
            if payload.tmuxPane == nil { payload.tmuxPane = string(json["tmuxPane"]) }
            if payload.tmuxSocket == nil { payload.tmuxSocket = string(json["tmuxSocket"]) }
            if payload.zellijPane == nil { payload.zellijPane = string(json["zellijPane"]) }
            if payload.zellijSession == nil { payload.zellijSession = string(json["zellijSession"]) }
        } else if let text = String(data: body, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            payload.message = text
        }

        if path == "/test" {
            payload.source = payload.source == "Terminal" ? "AgentPing" : payload.source
            if payload.message.isEmpty { payload.message = "Sample alert: an agent needs your attention." }
            if payload.kind == .info { payload.kind = .permission }
        }

        if payload.title.isEmpty {
            payload.title = payload.kind.title
        }
        if payload.message.isEmpty {
            payload.message = payload.title
        }
        return payload
    }

    private static func string(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    private static func displayName(forSourceToken token: String) -> String {
        switch token.lowercased() {
        case "claude", "claude code", "claudecode": return "Claude Code"
        case "copilot", "copilot cli", "github copilot": return "Copilot CLI"
        case "opencode", "open code": return "OpenCode"
        case "codex": return "Codex CLI"
        case "terminal", "cli": return "Terminal"
        default: return token
        }
    }
}
