import AppKit
import AgentPingCore
import SwiftUI

/// Detection and one-click install state for the Setup window.
final class SetupModel: ObservableObject {
    @Published private(set) var statuses: [CLIToolStatus] = []
    @Published private(set) var workingID: String?
    @Published var message: String?
    @Published var errorMessage: String?

    private let home = FileManager.default.homeDirectoryForCurrentUser

    init() {
        refresh()
    }

    /// Adapters are copied into Contents/Resources/adapters at build time.
    /// When running a raw SwiftPM binary from a checkout we also look next to
    /// the working directory or an explicit AGENTPING_ADAPTERS_DIR override.
    var adaptersDir: URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("adapters") {
            candidates.append(bundled)
        }
        if let override = ProcessInfo.processInfo.environment["AGENTPING_ADAPTERS_DIR"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override))
        }
        candidates.append(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("adapters"))
        let executableDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        candidates.append(executableDir.appendingPathComponent("adapters"))
        candidates.append(executableDir.deletingLastPathComponent().appendingPathComponent("adapters"))
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("agentping-hook").path) }
    }

    var installedCount: Int {
        statuses.filter(\.hooksInstalled).count
    }

    var isBusy: Bool { workingID != nil }

    func refresh() {
        statuses = HookInstaller.statuses(home: home)
    }

    func name(for id: String) -> String {
        statuses.first(where: { $0.id == id })?.name ?? id
    }

    func install(_ id: String) {
        guard !isBusy else { return }
        guard let adaptersDir else {
            message = nil
            errorMessage = "The bundled hook adapters are missing. Rebuild or reinstall AgentPing, then try again."
            return
        }
        workingID = id
        errorMessage = nil
        message = nil
        defer {
            workingID = nil
            refresh()
        }
        do {
            try HookInstaller.install(id, home: home, adaptersDir: adaptersDir)
            message = "Hooks installed for \(name(for: id)). Restart any open \(name(for: id)) sessions."
        } catch {
            errorMessage = "Couldn't install \(name(for: id)) hooks: \(error.localizedDescription)"
        }
    }

    func uninstall(_ id: String) {
        guard !isBusy else { return }
        workingID = id
        errorMessage = nil
        message = nil
        defer {
            workingID = nil
            refresh()
        }
        do {
            try HookInstaller.uninstall(id, home: home)
            message = "Hooks removed for \(name(for: id))."
        } catch {
            errorMessage = "Couldn't remove \(name(for: id)) hooks: \(error.localizedDescription)"
        }
    }

    func installAll() {
        guard !isBusy else { return }
        guard let adaptersDir else {
            message = nil
            errorMessage = "The bundled hook adapters are missing. Rebuild or reinstall AgentPing, then try again."
            return
        }
        workingID = "all"
        errorMessage = nil
        message = nil
        defer {
            workingID = nil
            refresh()
        }
        do {
            try HookInstaller.installAll(home: home, adaptersDir: adaptersDir)
            message = "Hooks installed for Claude Code, Copilot CLI and OpenCode. Restart open CLI sessions to pick them up."
        } catch {
            errorMessage = "Couldn't install every hook: \(error.localizedDescription)"
        }
    }
}

struct SetupView: View {
    let onClose: () -> Void
    @StateObject private var model = SetupModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AgentPing Setup")
                        .font(.system(size: 22, weight: .bold))
                    Text("AgentPing watches Claude Code, Copilot CLI and OpenCode for prompts that need your attention. Each CLI needs a small hook so it can tell AgentPing when it's waiting.")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                hookSetupCard

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("Manual setup (optional)")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Prefer to wire things up yourself, or installing for another user? Use the commands below.")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }

                SectionCard(title: "Claude Code") {
                    Text("Add these hooks to `~/.claude/settings.json`:")
                        .font(.system(size: 12.5))
                    CodeBlock(title: "~/.claude/settings.json", code: claudeSnippet)
                }

                SectionCard(title: "GitHub Copilot CLI") {
                    Text("Create `~/.copilot/hooks/agentping.json`:")
                        .font(.system(size: 12.5))
                    CodeBlock(title: "~/.copilot/hooks/agentping.json", code: copilotSnippet)
                }

                SectionCard(title: "OpenCode") {
                    Text("Copy the plugin into the global plugins directory (OpenCode discovers it automatically):")
                        .font(.system(size: 12.5))
                    CodeBlock(title: "shell", code: opencodeSnippet)
                }

                Divider()

                SectionCard(title: "Anything else") {
                    Text("Send an alert from any script:")
                        .font(.system(size: 12.5))
                    CodeBlock(title: "shell", code: manualSnippet)
                }

                HStack {
                    Button {
                        NSWorkspace.shared.open(Log.directory)
                    } label: {
                        Label("Reveal ~/.agentping", systemImage: "folder")
                    }

                    Spacer()

                    Button(action: onClose) {
                        Text("Done")
                            .padding(.horizontal, 8)
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 4)
            }
            .padding(20)
        }
        .frame(width: 580, height: 660)
        .onAppear { model.refresh() }
    }

    // MARK: - One-click hook setup

    private var hookSetupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Automatic install")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Let AgentPing detect each CLI and install or remove its hooks for you.")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }

                Spacer(minLength: 8)

                if model.isBusy && model.workingID == "all" {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Install All") { model.installAll() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isBusy || model.adaptersDir == nil)
                        .help("Install hooks for Claude Code, Copilot CLI and OpenCode")
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(model.statuses.enumerated()), id: \.element.id) { index, status in
                    if index > 0 {
                        Divider()
                            .padding(.vertical, 2)
                    }
                    HookStatusRow(
                        status: status,
                        busy: model.workingID == status.id || model.workingID == "all",
                        actionsDisabled: model.isBusy,
                        onInstall: { model.install(status.id) },
                        onUninstall: { model.uninstall(status.id) }
                    )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            )

            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)
                Text("\(model.installedCount) of \(model.statuses.count) hooks installed")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                Spacer()
                Button("Refresh") { model.refresh() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .medium))
                    .disabled(model.isBusy)
            }

            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let message = model.message {
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11.5))
                    .foregroundColor(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.adaptersDir == nil {
                Label("Bundled adapters weren't found. Run scripts/build.sh and reinstall the app, or use the manual setup below.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Restart any open CLI sessions after installing or removing hooks. Clicking Open or sending a reply may ask macOS for permission to control your terminal — allow it once.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private let claudeSnippet = """
    {
      "hooks": {
        "Notification": [
          {
            "matcher": "permission_prompt|agent_needs_input|elicitation_dialog|elicitation_url_dialog|agent_completed",
            "hooks": [
              { "type": "command", "command": "\\"$HOME/.agentping/bin/agentping-hook\\" claude", "timeout": 5 }
            ]
          }
        ],
        "Stop": [
          {
            "hooks": [
              { "type": "command", "command": "\\"$HOME/.agentping/bin/agentping-hook\\" claude", "timeout": 5 }
            ]
          }
        ]
      }
    }
    """

    private let copilotSnippet = """
    {
      "version": 1,
      "hooks": {
        "notification": [
          {
            "type": "command",
            "matcher": "permission_prompt|elicitation_dialog",
            "bash": "\\"$HOME/.agentping/bin/agentping-hook\\" copilot",
            "timeoutSec": 5
          }
        ],
        "agentStop": [
          {
            "type": "command",
            "bash": "\\"$HOME/.agentping/bin/agentping-hook\\" copilot",
            "timeoutSec": 5
          }
        ]
      }
    }
    """

    private let opencodeSnippet = """
    mkdir -p ~/.config/opencode/plugins/agentping
    cp ~/Repos/AgentPing/adapters/opencode/agentping/index.ts \\
       ~/.config/opencode/plugins/agentping/
    """

    private let manualSnippet = """
    ~/.agentping/bin/agentping "Build finished"
    ~/.agentping/bin/agentping --kind permission --source "Deploy" "Approve production?"
    """
}

/// One CLI row in the automatic installer: detection state, hook state and
/// install / reinstall / uninstall buttons.
private struct HookStatusRow: View {
    let status: CLIToolStatus
    let busy: Bool
    let actionsDisabled: Bool
    let onInstall: () -> Void
    let onUninstall: () -> Void

    private var accent: Color {
        Color(nsColor: BrandIcon.accentColor(for: status.name))
    }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let logo = BrandIcon.menuBarImage(for: status.name, size: 18) {
                    Image(nsImage: logo)
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .foregroundColor(accent)
                } else {
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(accent)
                }
            }
            .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text(status.name)
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 5) {
                    StatusPill(ok: status.cliInstalled,
                               text: status.cliInstalled ? "CLI found" : "CLI not found")
                    StatusPill(ok: status.hooksInstalled,
                               text: status.hooksInstalled ? "Hooks installed" : "Hooks not installed")
                }
            }

            Spacer(minLength: 8)

            if busy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 74)
            } else if status.hooksInstalled {
                HStack(spacing: 6) {
                    Button("Reinstall") { onInstall() }
                        .controlSize(.small)
                        .disabled(actionsDisabled)
                    Button("Uninstall") { onUninstall() }
                        .controlSize(.small)
                        .disabled(actionsDisabled)
                }
            } else {
                Button("Install") { onInstall() }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .disabled(actionsDisabled)
            }
        }
        .padding(.vertical, 5)
    }
}

private struct StatusPill: View {
    let ok: Bool
    let text: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 8.5, weight: .semibold))
            Text(text)
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundColor(ok ? .green : .secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill((ok ? Color.green : Color.secondary).opacity(0.12)))
        .accessibilityElement(children: .combine)
    }
}

/// A titled group of related setup content.
private struct SectionCard<Content: View>: View {
    let title: String
    private let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            content
        }
    }
}

/// A monospace block with a copy button.
private struct CodeBlock: View {
    let title: String?
    let code: String

    init(_ code: String) {
        self.title = nil
        self.code = code
    }

    init(title: String, code: String) {
        self.title = title
        self.code = code
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let title {
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("Copy", action: copy)
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.borderless)
            }

            Text(code)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                )
        }
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(code, forType: .string)
    }
}
