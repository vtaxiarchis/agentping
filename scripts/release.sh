#!/bin/bash
# Builds a distributable AgentPing.app, optionally signs + notarizes it, and
# prints the exact `gh release create` command to publish it.
#
# Without any credentials this produces an ad-hoc-signed, universal .app zip
# (Gatekeeper will prompt the first time it's opened).
#
# Notarization (optional) uses either a Developer ID identity and an App Store
# Connect API key, or an Apple ID + app-specific password:
#   export CODE_SIGN_IDENTITY="Developer ID Application: You (TEAMID)"
#   # App Store Connect API key route (recommended):
#   export APPSTORE_CONNECT_KEY_ID="ABCDE12345"
#   export APPSTORE_CONNECT_ISSUER="xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
#   export APPSTORE_CONNECT_KEY_PATH="/path/to/AuthKey_ABCDE12345.p8"
#   # ...or Apple ID route:
#   export APPLE_ID="you@example.com"
#   export APPLE_APP_PASSWORD="xxxx-xxxx-xxxx-xxxx"
#   export APPLE_TEAM_ID="TEAMID12345"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
ZIP="build/AgentPing-macOS-universal.zip"
APP="build/AgentPing.app"

./scripts/build.sh >/dev/null

# --- Optional Developer ID signing -------------------------------------------
if [ -n "${CODE_SIGN_IDENTITY:-}" ]; then
    echo "Signing with $CODE_SIGN_IDENTITY"
    codesign --force --deep --options runtime \
        --timestamp --sign "$CODE_SIGN_IDENTITY" "$APP"
fi

# --- Optional notarization ---------------------------------------------------
notarize() {
    local opts=()
    if [ -n "${APPSTORE_CONNECT_KEY_ID:-}" ]; then
        # App Store Connect API key route.
        opts+=(--key "$APPSTORE_CONNECT_KEY_PATH" --key-id "$APPSTORE_CONNECT_KEY_ID" --issuer "$APPSTORE_CONNECT_ISSUER")
    else
        # Apple ID + app-specific password route.
        opts+=(--apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD" --team-id "$APPLE_TEAM_ID")
    fi
    xcrun notarytool submit "$ZIP" "${opts[@]}" --wait
    xcrun stapler staple "$APP"
    echo "Notarized and stapled."
}

# Zip first (notarization submits the zip).
rm -f "$ZIP"
(cd build && zip -r -q AgentPing-macOS-universal.zip AgentPing.app)

if [ -n "${CODE_SIGN_IDENTITY:-}" ] && \
   { [ -n "${APPLE_ID:-}" ] || [ -n "${APPSTORE_CONNECT_KEY_ID:-}" ]; }; then
    notarize
fi

SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"

echo
echo "Built:      $ZIP ($VERSION)"
echo "SHA256:     $SHA"
echo
echo "Publish with:"
echo "  gh release create v$VERSION $ZIP --title \"v$VERSION\" --generate-notes"
