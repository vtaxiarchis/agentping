import Foundation

enum Log {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".agentping", isDirectory: true)
    }

    static var fileURL: URL { directory.appendingPathComponent("agentping.log") }

    private static let queue = DispatchQueue(label: "com.agentping.log")

    static func write(_ message: String) {
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)

            let stamp = ISO8601DateFormatter().string(from: Date())
            guard let data = "[\(stamp)] \(message)\n".data(using: .utf8) else { return }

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
}
