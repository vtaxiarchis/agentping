import Foundation
import AgentPingCore

/// Persists the most recent alerts to `~/.agentping/history.json` (0600) so
/// the menu's History submenu survives restarts and expired alerts.
final class HistoryStore {
    static let shared = HistoryStore()

    /// How many alerts to keep on disk.
    static let maxEntries = 50
    /// How many to show in the menu.
    static let maxMenuItems = 20

    private(set) var entries: [HistoryEntry] = []
    private let fileURL = Log.directory.appendingPathComponent("history.json")

    private init() {
        load()
    }

    func record(_ alert: PendingAlert) {
        // HistoryEntry uses the alert's id; replace instead of duplicating if
        // the same alert is somehow ingested again.
        entries.removeAll { $0.id == alert.id }
        entries.insert(HistoryEntry(alert: alert), at: 0)
        if entries.count > Self.maxEntries {
            entries = Array(entries.prefix(Self.maxEntries))
        }
        save()
    }

    func clear() {
        entries.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([HistoryEntry].self, from: data) else {
            Log.write("history: ignoring unreadable history.json")
            return
        }
        entries = Array(decoded.prefix(Self.maxEntries))
    }

    private func save() {
        Log.ensurePrivateDirectory()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(entries) else { return }

        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? data.write(to: fileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
