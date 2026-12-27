import Foundation

/// Detection/installation status for the companion extension that lets
/// AgentPing focus exact integrated terminal tabs in VS Code-family editors.
public struct EditorExtensionStatus: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let editorInstalled: Bool
    public let extensionInstalled: Bool

    public init(id: String, name: String, editorInstalled: Bool, extensionInstalled: Bool) {
        self.id = id
        self.name = name
        self.editorInstalled = editorInstalled
        self.extensionInstalled = extensionInstalled
    }
}

public enum EditorExtensionInstallerError: Error, LocalizedError, Equatable {
    case missingExtension
    case unknownEditor(String)

    public var errorDescription: String? {
        switch self {
        case .missingExtension:
            return "The bundled AgentPing Focus editor extension is missing."
        case .unknownEditor(let id):
            return "Unsupported editor: \(id)"
        }
    }
}

/// Installs the tiny AgentPing Focus companion extension into VS Code-family
/// editors. The extension watches `~/.agentping/editor-requests` and focuses
/// the exact terminal whose shell TTY matches an alert.
public enum EditorExtensionInstaller {
    public static let extensionID = "vtaxiarchis.agentping-focus"
    public static let extensionVersion = "1.0.0"
    public static let extensionFolderName = "\(extensionID)-\(extensionVersion)"

    private struct Target {
        let id: String
        let name: String
        let configDirectory: String
        let appNames: [String]
    }

    private static let targets: [Target] = [
        Target(id: "vscode", name: "Visual Studio Code", configDirectory: ".vscode",
               appNames: ["Visual Studio Code.app"]),
        Target(id: "vscode-insiders", name: "VS Code Insiders", configDirectory: ".vscode-insiders",
               appNames: ["Visual Studio Code - Insiders.app"]),
        Target(id: "cursor", name: "Cursor", configDirectory: ".cursor",
               appNames: ["Cursor.app"]),
        Target(id: "vscodium", name: "VSCodium", configDirectory: ".vscode-oss",
               appNames: ["VSCodium.app"]),
        Target(id: "windsurf", name: "Windsurf", configDirectory: ".windsurf",
               appNames: ["Windsurf.app"]),
    ]

    private static func target(_ id: String) -> Target? {
        targets.first { $0.id == id }
    }

    private static func defaultApplicationsDirs(home: URL) -> [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
        ]
    }

    private static func extensionsDirectory(home: URL, target: Target) -> URL {
        home.appendingPathComponent(target.configDirectory, isDirectory: true)
            .appendingPathComponent("extensions", isDirectory: true)
    }

    private static func installedExtensionDirs(home: URL, target: Target) -> [URL] {
        let fm = FileManager.default
        let dir = extensionsDirectory(home: home, target: target)
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        return names
            .filter { $0 == extensionID || $0.hasPrefix(extensionID + "-") }
            .map { dir.appendingPathComponent($0, isDirectory: true) }
            .filter { fm.fileExists(atPath: $0.appendingPathComponent("package.json").path) }
    }

    public static func statuses(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                applicationsDirs: [URL]? = nil) -> [EditorExtensionStatus] {
        let fm = FileManager.default
        let apps = applicationsDirs ?? defaultApplicationsDirs(home: home)
        return targets.map { target in
            let configExists = fm.fileExists(atPath: home.appendingPathComponent(target.configDirectory).path)
            let appExists = apps.contains { fm.fileExists(atPath: $0.appendingPathComponent(target.appNames[0]).path) }
            return EditorExtensionStatus(
                id: target.id,
                name: target.name,
                editorInstalled: configExists || appExists,
                extensionInstalled: !installedExtensionDirs(home: home, target: target).isEmpty
            )
        }
    }

    public static func install(_ id: String,
                               home: URL = FileManager.default.homeDirectoryForCurrentUser,
                               adaptersDir: URL,
                               applicationsDirs: [URL]? = nil) throws {
        guard let target = target(id) else {
            throw EditorExtensionInstallerError.unknownEditor(id)
        }
        let fm = FileManager.default
        let source = adaptersDir.appendingPathComponent("editor/agentping-focus", isDirectory: true)
        guard fm.fileExists(atPath: source.appendingPathComponent("package.json").path),
              fm.fileExists(atPath: source.appendingPathComponent("extension.js").path) else {
            throw EditorExtensionInstallerError.missingExtension
        }

        let extensionsDir = extensionsDirectory(home: home, target: target)
        try fm.createDirectory(at: extensionsDir, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o755])
        for existing in installedExtensionDirs(home: home, target: target) {
            try fm.removeItem(at: existing)
        }
        let destination = extensionsDir.appendingPathComponent(extensionFolderName, isDirectory: true)
        try fm.copyItem(at: source, to: destination)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        for name in ["package.json", "extension.js"] {
            try? fm.setAttributes([.posixPermissions: 0o644],
                                  ofItemAtPath: destination.appendingPathComponent(name).path)
        }
    }

    public static func uninstall(_ id: String,
                                 home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        guard let target = target(id) else {
            throw EditorExtensionInstallerError.unknownEditor(id)
        }
        for existing in installedExtensionDirs(home: home, target: target) {
            try FileManager.default.removeItem(at: existing)
        }
    }

    /// Installs (or updates) the extension in every detected VS Code-family
    /// editor. Returns the display names of the editors that were updated.
    @discardableResult
    public static func installDetected(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                       adaptersDir: URL,
                                       applicationsDirs: [URL]? = nil) throws -> [String] {
        let apps = applicationsDirs ?? defaultApplicationsDirs(home: home)
        var installed: [String] = []
        for status in statuses(home: home, applicationsDirs: apps) where status.editorInstalled {
            try install(status.id, home: home, adaptersDir: adaptersDir, applicationsDirs: apps)
            installed.append(status.name)
        }
        return installed
    }
}
