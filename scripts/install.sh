#!/bin/bash
# Builds AgentPing, installs it to ~/Applications and installs the CLI hooks.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$HOME/Applications/AgentPing.app"

"$ROOT/scripts/build.sh" >/dev/null

mkdir -p "$HOME/Applications"
pkill -x AgentPing 2>/dev/null || true
sleep 0.3

rm -rf "$DEST"
cp -R "$ROOT/build/AgentPing.app" "$DEST"

"$ROOT/scripts/install-hooks.sh"

open "$DEST"

echo
echo "AgentPing installed at $DEST and launched."
echo "Look for the bell in the menu bar."
