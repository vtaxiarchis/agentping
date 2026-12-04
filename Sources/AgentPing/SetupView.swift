import AppKit
import SwiftUI

struct SetupView: View {
    let onClose: () -> Void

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

                SectionCard(title: "Automatic install") {
                    Text("Run this once to install every hook for you:")
                        .font(.system(size: 12.5))
                    CodeBlock("cd ~/Repos/AgentPing\n./scripts/install-hooks.sh")
                }

                Divider()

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
