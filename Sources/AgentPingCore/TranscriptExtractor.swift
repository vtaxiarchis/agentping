import Foundation

/// Reads the last assistant answer out of a CLI transcript file.
public enum TranscriptExtractor {
    /// The first meaningful line of a block of text, with markdown markers
    /// stripped and truncated for the banner.
    public static func firstLine(of text: String) -> String {
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: "#>*`-"))
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let max = 140
            if line.count > max { return String(line.prefix(max)) + "…" }
            return line
        }
        return ""
    }

    /// The last assistant text found in a transcript file (JSONL).
    /// Supports Claude Code (`type: "assistant"`, `message.content[]`) and
    /// Copilot CLI (`type: "assistant.message"`, `data.content`).
    public static func lastAnswerText(from path: String) -> String? {
        guard isAllowedTranscriptPath(path) else { return nil }

        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size > 0 else { return nil }

        // Read only the tail — transcripts can be large.
        let maxRead = 2_000_000
        let offset = size > maxRead ? size - maxRead : 0

        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        try? handle.seek(toOffset: UInt64(offset))
        let data = handle.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) else { return nil }

        var last = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let lineData = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            if let answer = answer(from: object), !answer.isEmpty {
                last = answer
            }
        }
        return last.isEmpty ? nil : last
    }

    /// Only allow reading transcripts that look like Claude Code or Copilot CLI
    /// files, resolve `..`/symlinks so a crafted path can't escape, and match on
    /// whole path components (a `.claude`/`.copilot` directory, or an
    /// `events.jsonl` file) rather than substrings.
    private static func isAllowedTranscriptPath(_ path: String) -> Bool {
        let expanded = (path as NSString).expandingTildeInPath
        let standardized = URL(fileURLWithPath: expanded).standardizedFileURL
        let resolved = standardized.resolvingSymlinksInPath().path.lowercased()
        let components = resolved.split(separator: "/").map(String.init)
        if components.contains(".claude") || components.contains(".copilot") { return true }
        if components.last == "events.jsonl" { return true }
        return false
    }

    private static func answer(from object: [String: Any]) -> String? {
        guard let type = object["type"] as? String else { return nil }

        if type == "assistant" {
            guard let message = object["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { return nil }
            let parts = content.compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }
            let joined = parts.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }

        if type == "assistant.message" {
            guard let data = object["data"] as? [String: Any],
                  let content = data["content"] as? String else { return nil }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        return nil
    }
}
