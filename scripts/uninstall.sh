#!/bin/bash
# Removes AgentPing, its login item and the CLI hooks it installed.
set -euo pipefail

HOOK="$HOME/.agentping/bin/agentping-hook"
CLAUDE_SETTINGS="$HOME/.claude/settings.json"

pkill -x AgentPing 2>/dev/null || true
rm -rf "$HOME/Applications/AgentPing.app"

if [ -f "$CLAUDE_SETTINGS" ] && jq -e . "$CLAUDE_SETTINGS" >/dev/null 2>&1; then
    cmd="\"$HOOK\" claude"
    tmp="$(mktemp)"
    jq --arg cmd "$cmd" '
        if .hooks?.Notification then
            .hooks.Notification |= map(
                select(((.hooks // []) | map(.command // "") | index($cmd)) == null)
            )
        else . end
    ' "$CLAUDE_SETTINGS" > "$tmp" && mv "$tmp" "$CLAUDE_SETTINGS"
    echo "Removed Claude Code hook"
fi

rm -f "$HOME/.copilot/hooks/agentping.json"
rm -rf "$HOME/.config/opencode/plugins/agentping"
for config in .vscode .vscode-insiders .cursor .vscode-oss .windsurf; do
    rm -rf "$HOME/$config/extensions"/vtaxiarchis.agentping-focus \
           "$HOME/$config/extensions"/vtaxiarchis.agentping-focus-*
done
rm -f "$HOOK" "$HOME/.agentping/bin/agentping"
rm -f "$HOME/.agentping/port" "$HOME/.agentping/token"

echo "AgentPing removed. Logs remain in ~/.agentping/agentping.log"
