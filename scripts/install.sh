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

# Warn about other installed copies (e.g. an older Homebrew cask in
# /Applications). macOS Notification Center can resolve the icon from any
# registered bundle with this identifier, which makes an old icon linger.
if command -v mdfind >/dev/null 2>&1; then
    while IFS= read -r other; do
        [ -z "$other" ] && continue
        case "$other" in
            "$DEST"|"$ROOT/build/AgentPing.app") ;;
            *)
                echo "warning: another copy of AgentPing.app exists at:"
                echo "         $other"
                echo "         Remove it so notifications use this version and its icon."
                ;;
        esac
    done < <(mdfind "kMDItemCFBundleIdentifier == 'com.vtaxiarchis.agentping'" 2>/dev/null || true)
fi

"$ROOT/scripts/install-hooks.sh"

open "$DEST"

echo
echo "AgentPing installed at $DEST and launched."
echo "Look for the bell in the menu bar."
