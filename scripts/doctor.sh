#!/bin/bash
# Prints a quick health check for AgentPing and its CLI integrations.
# Usage: ./scripts/doctor.sh [--test]
set -u

ok()   { printf '  ok    %s\n' "$1"; }
warn() { printf '  warn  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; }

echo "AgentPing doctor"
echo

if pgrep -x AgentPing >/dev/null 2>&1; then
    ok "AgentPing is running"
else
    fail "AgentPing is not running (expected ~/Applications/AgentPing.app)"
fi

PORT="$(tr -dc '0-9' < "$HOME/.agentping/port" 2>/dev/null || true)"
if [ -n "$PORT" ]; then
    ok "Port file: $PORT"
else
    fail "No readable port file at ~/.agentping/port"
    PORT=45731
fi

if curl -s --max-time 1 "http://127.0.0.1:$PORT/health" | grep -q '"ok":true'; then
    ok "Listener responds on 127.0.0.1:$PORT"
else
    fail "Listener does not respond on 127.0.0.1:$PORT"
fi

if [ -x "$HOME/.agentping/bin/agentping-hook" ]; then
    ok "Hook script installed"
else
    fail "Hook script missing at ~/.agentping/bin/agentping-hook"
fi

CLAUDE_SETTINGS="$HOME/.claude/settings.json"
if [ -f "$CLAUDE_SETTINGS" ] && \
   jq -r '.hooks.Notification[]?.hooks[]?.command // empty' "$CLAUDE_SETTINGS" 2>/dev/null | grep -q "agentping-hook"; then
    ok "Claude Code Notification hook configured"
else
    warn "Claude Code hook not found (run scripts/install-hooks.sh)"
fi

if [ -f "$HOME/.copilot/hooks/agentping.json" ]; then
    ok "Copilot CLI hook configured"
else
    warn "Copilot CLI hook not found"
fi

if [ -f "$HOME/.config/opencode/plugins/agentping/index.ts" ]; then
    ok "OpenCode plugin installed"
else
    warn "OpenCode plugin not found"
fi

if [ -f "$HOME/.agentping/opencode-plugin.log" ]; then
    ok "OpenCode plugin has logged activity"
else
    warn "OpenCode plugin has not logged anything yet (restart OpenCode)"
fi

echo
echo "Recent AgentPing events:"
tail -n 8 "$HOME/.agentping/agentping.log" 2>/dev/null || echo "  (no log yet)"

if [ "${1:-}" = "--test" ]; then
    echo
    echo "Sending a test alert..."
    TOKEN="$(tr -d '[:space:]' < "$HOME/.agentping/token" 2>/dev/null || true)"
    if curl -s --max-time 2 -X POST "http://127.0.0.1:$PORT/notify" \
        -H "X-AgentPing-Token: $TOKEN" \
        -H 'X-AgentPing-Source: Doctor' \
        -H 'X-AgentPing-Kind: permission' \
        --data-binary 'Test alert from doctor.sh' >/dev/null; then
        echo "  sent"
    else
        echo "  failed"
    fi
fi
