import Foundation

/// Detection/installation status for one supported CLI.
public struct CLIToolStatus: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let cliInstalled: Bool
    public let hooksInstalled: Bool

    public init(id: String, name: String, cliInstalled: Bool, hooksInstalled: Bool) {
        self.id = id
        self.name = name
        self.cliInstalled = cliInstalled
        self.hooksInstalled = hooksInstalled
    }
}

public enum HookInstallerError: Error, LocalizedError, Equatable {
    case missingAdapter(String)
    case invalidClaudeSettings

    public var errorDescription: String? {
        switch self {
        case .missingAdapter(let name):
            return "Bundled adapter is missing: \(name)"
        case .invalidClaudeSettings:
            return "~/.claude/settings.json is not valid JSON; refusing to overwrite it."
        }
    }
}

/// Installs and removes AgentPing's CLI hooks directly from the app, using the
/// adapters bundled in `Contents/Resources/adapters`.
public enum HookInstaller {
    public static let supportedIDs = ["claude", "copilot", "opencode"]

    // MARK: - Paths

    private static func claudeSettingsURL(_ home: URL) -> URL {
        home.appendingPathComponent(".claude/settings.json")
    }

    private static func copilotHooksURL(_ home: URL) -> URL {
        home.appendingPathComponent(".copilot/hooks/agentping.json")
    }

    private static func opencodePluginURL(_ home: URL) -> URL {
        home.appendingPathComponent(".config/opencode/plugins/agentping/index.ts")
    }

    private static func hookCommand(_ home: URL, _ cli: String) -> String {
        let hook = home.appendingPathComponent(".agentping/bin/agentping-hook").path
        return "\"\(hook)\" \(cli)"
    }

    // MARK: - Status

    public static func statuses(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [CLIToolStatus] {
        let fm = FileManager.default
        let claudeSettings = claudeSettingsURL(home)
        let claudeHooks = fm.fileExists(atPath: claudeSettings.path)
            && claudeSettingsContainsAgentPingHooks(claudeSettings)
        let claudeInstalled = fm.fileExists(atPath: home.appendingPathComponent(".claude").path)
            || binaryExists("claude", home: home)

        let copilotInstalled = fm.fileExists(atPath: home.appendingPathComponent(".copilot").path)
            || binaryExists("copilot", home: home)
        let copilotHooks = fm.fileExists(atPath: copilotHooksURL(home).path)

        let opencodeInstalled = fm.fileExists(atPath: home.appendingPathComponent(".config/opencode").path)
            || binaryExists("opencode", home: home)
        let opencodeHooks = fm.fileExists(atPath: opencodePluginURL(home).path)

        return [
            CLIToolStatus(id: "claude", name: "Claude Code", cliInstalled: claudeInstalled, hooksInstalled: claudeHooks),
            CLIToolStatus(id: "copilot", name: "GitHub Copilot CLI", cliInstalled: copilotInstalled, hooksInstalled: copilotHooks),
            CLIToolStatus(id: "opencode", name: "OpenCode", cliInstalled: opencodeInstalled, hooksInstalled: opencodeHooks),
        ]
    }

    private static func binaryExists(_ name: String, home: URL) -> Bool {
        let fm = FileManager.default
        let dirs = [
            home.appendingPathComponent(".local/bin"),
            home.appendingPathComponent(".opencode/bin"),
            home.appendingPathComponent(".bun/bin"),
            home.appendingPathComponent(".npm-global/bin"),
            URL(fileURLWithPath: "/opt/homebrew/bin"),
            URL(fileURLWithPath: "/usr/local/bin"),
            URL(fileURLWithPath: "/usr/bin"),
            URL(fileURLWithPath: "/bin"),
        ]
        return dirs.contains { fm.isExecutableFile(atPath: $0.appendingPathComponent(name).path) }
    }

    private static func claudeSettingsContainsAgentPingHooks(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else { return false }
        for key in ["Notification", "Stop"] {
            if let entries = hooks[key] as? [[String: Any]], entriesContainAgentPing(entries) {
                return true
            }
        }
        return false
    }

    private static func entriesContainAgentPing(_ entries: [[String: Any]]) -> Bool {
        for entry in entries {
            guard let inner = entry["hooks"] as? [[String: Any]] else { continue }
            if inner.contains(where: { commandContainsAgentPing($0["command"] as? String) }) {
                return true
            }
        }
        return false
    }

    private static func commandContainsAgentPing(_ command: String?) -> Bool {
        command?.contains("agentping-hook") == true
    }

    // MARK: - Install

    public static func install(_ id: String,
                               home: URL = FileManager.default.homeDirectoryForCurrentUser,
                               adaptersDir: URL) throws {
        guard supportedIDs.contains(id) else { return }
        try installHookBinaries(home: home, adaptersDir: adaptersDir)
        switch id {
        case "claude":
            try installClaudeHooks(home: home)
        case "copilot":
            try installCopilotHooks(home: home)
        case "opencode":
            try installOpenCodePlugin(home: home, adaptersDir: adaptersDir)
        default:
            return
        }
    }

    public static func installAll(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                  adaptersDir: URL) throws {
        for id in supportedIDs {
            try install(id, home: home, adaptersDir: adaptersDir)
        }
    }

    private static func installHookBinaries(home: URL, adaptersDir: URL) throws {
        let fm = FileManager.default
        let binDir = home.appendingPathComponent(".agentping/bin", isDirectory: true)
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o755])
        for name in ["agentping", "agentping-hook"] {
            let source = adaptersDir.appendingPathComponent(name)
            guard fm.fileExists(atPath: source.path) else {
                throw HookInstallerError.missingAdapter(name)
            }
            let dest = binDir.appendingPathComponent(name)
            let data = try Data(contentsOf: source)
            try data.write(to: dest, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
        }
    }

    private static func installClaudeHooks(home: URL) throws {
        let fm = FileManager.default
        let url = claudeSettingsURL(home)
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])

        if fm.fileExists(atPath: url.path) {
            let stamp = DateFormatter.agentPingStamp.string(from: Date())
            var backup = dir.appendingPathComponent("settings.json.agentping-backup-\(stamp)")
            var suffix = 2
            while fm.fileExists(atPath: backup.path) {
                backup = dir.appendingPathComponent("settings.json.agentping-backup-\(stamp)-\(suffix)")
                suffix += 1
            }
            try fm.copyItem(at: url, to: backup)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }

        var root = try readJSONDict(url) ?? [:]
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        let command = hookCommand(home, "claude")

        var notifications = hooks["Notification"] as? [[String: Any]] ?? []
        notifications.removeAll { entryContainsAgentPing($0) }
        notifications.append([
            "matcher": "permission_prompt|agent_needs_input|elicitation_dialog|elicitation_url_dialog|agent_completed",
            "hooks": [[
                "type": "command",
                "command": command,
                "timeout": 5,
            ]],
        ])
        hooks["Notification"] = notifications

        var stops = hooks["Stop"] as? [[String: Any]] ?? []
        stops.removeAll { entryContainsAgentPing($0) }
        stops.append([
            "hooks": [[
                "type": "command",
                "command": command,
                "timeout": 5,
            ]],
        ])
        hooks["Stop"] = stops

        root["hooks"] = hooks
        try writeJSON(root, to: url, permissions: 0o600)
    }

    private static func installCopilotHooks(home: URL) throws {
        let url = copilotHooksURL(home)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let command = hookCommand(home, "copilot")
        let root: [String: Any] = [
            "version": 1,
            "hooks": [
                "notification": [[
                    "type": "command",
                    "matcher": "permission_prompt|elicitation_dialog",
                    "bash": command,
                    "timeoutSec": 5,
                ]],
                "agentStop": [[
                    "type": "command",
                    "bash": command,
                    "timeoutSec": 5,
                ]],
            ],
        ]
        try writeJSON(root, to: url, permissions: 0o600)
    }

    private static func installOpenCodePlugin(home: URL, adaptersDir: URL) throws {
        let fm = FileManager.default
        let source = adaptersDir.appendingPathComponent("opencode/agentping/index.ts")
        guard fm.fileExists(atPath: source.path) else {
            throw HookInstallerError.missingAdapter("opencode/agentping/index.ts")
        }
        let dest = opencodePluginURL(home)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try Data(contentsOf: source)
        try data.write(to: dest, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dest.path)
    }

    // MARK: - Uninstall

    public static func uninstall(_ id: String,
                                 home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        switch id {
        case "claude":
            try uninstallClaudeHooks(home: home)
        case "copilot":
            let url = copilotHooksURL(home)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        case "opencode":
            let dir = home.appendingPathComponent(".config/opencode/plugins/agentping")
            if FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.removeItem(at: dir)
            }
        default:
            return
        }
    }

    public static func uninstallAll(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        for id in supportedIDs {
            try uninstall(id, home: home)
        }
    }

    private static func uninstallClaudeHooks(home: URL) throws {
        let fm = FileManager.default
        let url = claudeSettingsURL(home)
        guard fm.fileExists(atPath: url.path) else { return }
        guard var root = try readJSONDict(url) else { return }
        guard var hooks = root["hooks"] as? [String: Any] else { return }

        for key in ["Notification", "Stop"] {
            if var entries = hooks[key] as? [[String: Any]] {
                entries.removeAll { entryContainsAgentPing($0) }
                if entries.isEmpty {
                    hooks.removeValue(forKey: key)
                } else {
                    hooks[key] = entries
                }
            }
        }
        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }
        try writeJSON(root, to: url, permissions: 0o600)
    }

    // MARK: - JSON helpers

    private static func entryContainsAgentPing(_ entry: [String: Any]) -> Bool {
        guard let inner = entry["hooks"] as? [[String: Any]] else { return false }
        return inner.contains { commandContainsAgentPing($0["command"] as? String) }
    }

    private static func readJSONDict(_ url: URL) throws -> [String: Any]? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        if data.isEmpty { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw HookInstallerError.invalidClaudeSettings
        }
        return dict
    }

    private static func writeJSON(_ object: [String: Any], to url: URL, permissions: Int) throws {
        let data = try JSONSerialization.data(withJSONObject: object,
                                              options: [.prettyPrinted, .sortedKeys])
        var output = data
        output.append(0x0A)
        try output.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }
}

private extension DateFormatter {
    static let agentPingStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}
