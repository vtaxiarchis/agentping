#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# Emit App Intents compile-time constants so the metadata processor below can
# discover our intents under both the native SwiftPM build system and Swift Build.
SWIFT_FLAGS=(
    -Xswiftc -emit-const-values
    -Xswiftc -Xfrontend -Xswiftc -const-gather-protocols-file
    -Xswiftc -Xfrontend -Xswiftc "$ROOT/scripts/appintents-protocols.json"
)
swift build -c release --product AgentPing --arch arm64 --arch x86_64 "${SWIFT_FLAGS[@]}"
BIN_DIR="$(swift build -c release --product AgentPing --arch arm64 --arch x86_64 --show-bin-path "${SWIFT_FLAGS[@]}")"

APP="$ROOT/build/AgentPing.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/AgentPing" "$APP/Contents/MacOS/AgentPing"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp -R "$ROOT/Resources/logos" "$APP/Contents/Resources/logos"
cp "$ROOT/Resources/AppIcon-v2.icns" "$APP/Contents/Resources/AppIcon-v2.icns"

# Bundle the CLI hook adapters so Setup can install them with one click.
cp -R "$ROOT/adapters" "$APP/Contents/Resources/adapters"
chmod +x "$APP/Contents/Resources/adapters/agentping" "$APP/Contents/Resources/adapters/agentping-hook"

# Extract App Intents metadata so Shortcuts / Spotlight can discover the
# actions. Xcode's build system runs this automatically; SwiftPM builds need
# to invoke the processor explicitly. Best-effort: skip if the tool is absent
# (Command Line Tools only) and never fail the build over it.
if command -v xcrun >/dev/null 2>&1 && xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
    ARCH="$(uname -m)"
    PRIMARY="$(find "$ROOT/.build" -type f -path "*/Objects-normal/$ARCH/AgentPing-primary.swiftconstvalues" 2>/dev/null \
        | grep -E '/(Release|release)/' | head -n 1 || true)"
    OBJ_DIR="${PRIMARY:+$(dirname "$PRIMARY")}"
    if [ -n "$OBJ_DIR" ] && [ -f "$OBJ_DIR/AgentPing.SwiftFileList" ]; then
        CONST_LIST="$(mktemp)"
        find "$OBJ_DIR" -maxdepth 1 -type f -name '*.swiftconstvalues' | sort > "$CONST_LIST"
        XCODE_VERSION="$(xcodebuild -version 2>/dev/null | awk '/Build version/ {print $3}' || true)"
        [ -n "$XCODE_VERSION" ] || XCODE_VERSION="16.0"
        if xcrun appintentsmetadataprocessor \
            --output "$APP/Contents/Resources" \
            --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
            --module-name AgentPing \
            --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
            --xcode-version "$XCODE_VERSION" \
            --platform-family macOS \
            --deployment-target 13.0 \
            --bundle-identifier com.vtaxiarchis.agentping \
            --target-triple "$ARCH-apple-macos13.0" \
            --source-file-list "$OBJ_DIR/AgentPing.SwiftFileList" \
            --swift-const-vals-list "$CONST_LIST" \
            --binary-file "$APP/Contents/MacOS/AgentPing" \
            --compile-time-extraction \
            --deployment-aware-processing \
            --force >/dev/null 2>&1; then
            if [ -d "$APP/Contents/Resources/Metadata.appintents" ]; then
                echo "App Intents metadata extracted"
            else
                echo "warning: App Intents processor ran but produced no Metadata.appintents"
            fi
        else
            echo "warning: App Intents metadata extraction failed (Shortcuts actions may be unavailable)"
        fi
        rm -f "$CONST_LIST"
    else
        echo "warning: skipped App Intents metadata extraction (compiler const-values not found)"
    fi
fi

# Ad-hoc signing with an explicit, identifier-based designated requirement.
# A plain ad-hoc signature's requirement is tied to the build's cdhash, which
# makes macOS TCC forget Accessibility/Automation grants after every rebuild.
# Pinning the requirement to the bundle identifier keeps those grants stable
# across local rebuilds (a Developer ID identity overrides this in release.sh).
codesign --force --sign - \
    --identifier com.vtaxiarchis.agentping \
    -r '=designated => identifier "com.vtaxiarchis.agentping"' \
    --timestamp=none "$APP" >/dev/null 2>&1 || \
    echo "warning: ad-hoc codesign failed (the app will still run)"

echo "$APP"
