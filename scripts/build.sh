#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

swift build -c release --product AgentPing --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --product AgentPing --arch arm64 --arch x86_64 --show-bin-path)"

APP="$ROOT/build/AgentPing.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/AgentPing" "$APP/Contents/MacOS/AgentPing"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp -R "$ROOT/Resources/logos" "$APP/Contents/Resources/logos"
cp "$ROOT/Resources/AppIcon-v2.icns" "$APP/Contents/Resources/AppIcon-v2.icns"

# Ad-hoc signing keeps macOS Automation permissions stable across rebuilds.
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || \
    echo "warning: ad-hoc codesign failed (the app will still run)"

echo "$APP"
