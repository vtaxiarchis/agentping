import Foundation

enum Log {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".agentping", isDirectory: true)
    }

    static var fileURL: URL { directory.appendingPathComponent("agentping.log") }

    private static let queue = DispatchQueue(label: "com.agentping.log")

    /// Create `~/.agentping` (0700) if needed. Everything we persist there is
    /// private to this user: the auth token, the port file and the logs.
    static func ensurePrivateDirectory() {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    static func write(_ message: String) {
        queue.async {
            let fm = FileManager.default
            ensurePrivateDirectory()

            // Logs can contain assistant output; keep them 0600 and, if a stale
            // copy exists with looser permissions, tighten it on every write.
            if !fm.fileExists(atPath: fileURL.path) {
                fm.createFile(atPath: fileURL.path, contents: nil,
                              attributes: [.posixPermissions: 0o600])
            }
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)

            let stamp = ISO8601DateFormatter().string(from: Date())
            guard let data = "[\(stamp)] \(sanitized(message))\n".data(using: .utf8) else { return }

            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                if let size = try? handle.seekToEnd(), size > 2_000_000 {
                    try? handle.truncate(atOffset: 0)
                }
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: fileURL)
            }
        }
    }

    /// Strip control characters so a crafted message can't forge log lines.
    private static func sanitized(_ message: String) -> String {
        let allowed = CharacterSet.controlCharacters.inverted
        return String(message.unicodeScalars.filter { allowed.contains($0) })
    }
}
