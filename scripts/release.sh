#!/bin/bash
# Builds a distributable AgentPing.app, optionally signs + notarizes it, and
# prints the exact `gh release create` command to publish it.
#
# Without any credentials this produces an ad-hoc-signed, universal .app zip
# (Gatekeeper will prompt the first time it's opened).
#
# Notarization (optional) uses either a Developer ID identity or an App Store
# Connect API key:
#   export CODE_SIGN_IDENTITY="Developer ID Application: You (TEAMID)"
#   export APPLE_ID="you@example.com"
#   export APPLE_APP_PASSWORD="xxxx-xxxx-xxxx-xxxx"
#     # or, for the API-key route:
#     export APPSTORE_CONNECT_KEY_ID="..." APPSTORE_CONNECT_ISSUER="..." \
#            APPSTORE_CONNECT_KEY_PATH="/path/to/AuthKey_....p8"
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
        opts+=(--key "$APPSTORE_CONNECT_KEY_ID" --issuer "$APPSTORE_CONNECT_ISSUER" --key-id "$APPSTORE_CONNECT_KEY_ID")
        opts+=(--key-path "$APPSTORE_CONNECT_KEY_PATH")
    else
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
