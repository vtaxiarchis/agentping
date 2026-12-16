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

# Make LaunchServices prefer the installed bundle over a local build copy that
# may still carry an older icon under the same bundle identifier.
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$LSREGISTER" ]; then
    "$LSREGISTER" -u "$ROOT/build/AgentPing.app" >/dev/null 2>&1 || true
    "$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true
fi

"$ROOT/scripts/install-hooks.sh"

open "$DEST"

echo
echo "AgentPing installed at $DEST and launched."
echo "Look for the bell in the menu bar."
