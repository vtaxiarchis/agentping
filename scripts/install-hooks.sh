#!/bin/bash
# Installs the AgentPing adapters for Claude Code, Copilot CLI and OpenCode.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK_DIR="$HOME/.agentping/bin"
HOOK="$HOOK_DIR/agentping-hook"

mkdir -p "$HOOK_DIR"
install -m 0755 "$ROOT/adapters/agentping-hook" "$HOOK"
install -m 0755 "$ROOT/adapters/agentping" "$HOOK_DIR/agentping"

echo "Installed $HOOK"

# ---------------------------------------------------------------------------
# VS Code-family editor extension (exact integrated terminal tabs)
# ---------------------------------------------------------------------------
EXT_SRC="$ROOT/adapters/editor/agentping-focus"
EXT_FOLDER="vtaxiarchis.agentping-focus-1.0.0"
if [ -d "$EXT_SRC" ]; then
    for config in .vscode .vscode-insiders .cursor .vscode-oss .windsurf; do
        if [ -d "$HOME/$config" ]; then
            ext_root="$HOME/$config/extensions"
            mkdir -p "$ext_root"
            rm -rf "$ext_root"/vtaxiarchis.agentping-focus "$ext_root"/vtaxiarchis.agentping-focus-*
            cp -R "$EXT_SRC" "$ext_root/$EXT_FOLDER"
            echo "Editor extension installed in ~/$config/extensions/$EXT_FOLDER"
        fi
    done
fi

# ---------------------------------------------------------------------------
# Claude Code
# ---------------------------------------------------------------------------
CLAUDE_SETTINGS="$HOME/.claude/settings.json"
if [ -d "$HOME/.claude" ] || command -v claude >/dev/null 2>&1; then
    mkdir -p "$HOME/.claude"

    if ! command -v jq >/dev/null 2>&1; then
        echo "warning: jq is required to patch $CLAUDE_SETTINGS; install it with 'brew install jq'"
        echo "         and re-run this script, or add the hook from README.md manually."
    elif [ ! -f "$CLAUDE_SETTINGS" ]; then
        printf '{}\n' > "$CLAUDE_SETTINGS"
    fi

    if command -v jq >/dev/null 2>&1 && jq -e . "$CLAUDE_SETTINGS" >/dev/null 2>&1; then
        backup="$CLAUDE_SETTINGS.agentping-backup-$(date +%Y%m%d-%H%M%S)"
        cp "$CLAUDE_SETTINGS" "$backup"

        cmd="\"$HOOK\" claude"
        tmp="$(mktemp)"
        jq --arg cmd "$cmd" '
            .hooks = (.hooks // {}) |
            .hooks.Notification = (
                ((.hooks.Notification // [])
                    | map(select(((.hooks // []) | map(.command // "") | index($cmd)) == null)))
                + [{
                    "matcher": "permission_prompt|agent_needs_input|elicitation_dialog|elicitation_url_dialog|agent_completed",
                    "hooks": [{
                        "type": "command",
                        "command": $cmd,
                        "timeout": 5
                    }]
                }]
            ) |
            .hooks.Stop = (
                ((.hooks.Stop // [])
                    | map(select(((.hooks // []) | map(.command // "") | index($cmd)) == null)))
                + [{
                    "hooks": [{
                        "type": "command",
                        "command": $cmd,
                        "timeout": 5
                    }]
                }]
            )
        ' "$CLAUDE_SETTINGS" > "$tmp"

        mv "$tmp" "$CLAUDE_SETTINGS"
        chmod 600 "$CLAUDE_SETTINGS"
        echo "Claude Code: Notification hook installed (backup: $backup)"
    elif command -v jq >/dev/null 2>&1; then
        echo "warning: $CLAUDE_SETTINGS is not valid JSON, skipping Claude Code hook"
    fi
else
    echo "Claude Code: not installed, skipped"
fi

# ---------------------------------------------------------------------------
# GitHub Copilot CLI
# ---------------------------------------------------------------------------
COPILOT_HOME="${COPILOT_HOME:-$HOME/.copilot}"
if command -v copilot >/dev/null 2>&1 || [ -d "$COPILOT_HOME" ]; then
    mkdir -p "$COPILOT_HOME/hooks"
    cat > "$COPILOT_HOME/hooks/agentping.json" <<EOF
{
  "version": 1,
  "hooks": {
    "notification": [
      {
        "type": "command",
        "matcher": "permission_prompt|elicitation_dialog",
        "bash": "\"$HOOK\" copilot",
        "timeoutSec": 5
      }
    ],
    "agentStop": [
      {
        "type": "command",
        "bash": "\"$HOOK\" copilot",
        "timeoutSec": 5
      }
    ]
  }
}
EOF
    echo "Copilot CLI: hook installed at $COPILOT_HOME/hooks/agentping.json"
else
    echo "Copilot CLI: not installed, skipped"
fi

# ---------------------------------------------------------------------------
# OpenCode
# ---------------------------------------------------------------------------
OPENCODE_PLUGIN_DIR="$HOME/.config/opencode/plugins/agentping"
mkdir -p "$OPENCODE_PLUGIN_DIR"
install -m 0644 "$ROOT/adapters/opencode/agentping/index.ts" "$OPENCODE_PLUGIN_DIR/index.ts"
echo "OpenCode: plugin installed at $OPENCODE_PLUGIN_DIR"

cat <<'EOF'

Restart any open CLI sessions so they pick up the hooks.

If macOS asks for permission to control your terminal, allow it — that is
AgentPing selecting the exact tab when you click an alert.
EOF
