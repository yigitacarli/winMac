#!/bin/bash
# Build a local .app without installing it, creating signing identities, or notarizing.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
SCRATCH_PATH="${WINMAC_SCRATCH_PATH:-$ROOT/.build}"
OUTPUT_DIR="${WINMAC_OUTPUT_DIR:-$ROOT/build}"
SIGN_ID="${WINMAC_SIGN_ID:--}"
mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
APP="$OUTPUT_DIR/WinMac.app"
if [ -e "$APP" ] || [ -L "$APP" ]; then
    echo "Output already exists: $APP. Choose a new WINMAC_OUTPUT_DIR." >&2
    exit 1
fi
swift build -c release --scratch-path "$SCRATCH_PATH" --product WinMac
BIN_DIR="$(swift build -c release --scratch-path "$SCRATCH_PATH" --show-bin-path)"
STAGING="$(mktemp -d "$OUTPUT_DIR/.winmac-package.XXXXXX")"
trap 'rm -rf -- "$STAGING"' EXIT
BUNDLE="$STAGING/WinMac.app"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources/LICENSES"
install -m 755 "$BIN_DIR/WinMac" "$BUNDLE/Contents/MacOS/WinMac"
cp Resources/Info.plist "$BUNDLE/Contents/Info.plist"
cp Resources/AppIcon.icns LICENSE NOTICE "$BUNDLE/Contents/Resources/"
# Main-bundle native permission text and SwiftPM localization resources.
for dir in Resources/en.lproj Resources/tr.lproj; do ditto "$dir" "$BUNDLE/Contents/Resources/$(basename "$dir")"; done
RESOURCE_BUNDLE="$BIN_DIR/WinMac_WinMac.bundle"
[ -d "$RESOURCE_BUNDLE" ] || { echo "Missing SwiftPM localization resources: $RESOURCE_BUNDLE" >&2; exit 1; }
ditto "$RESOURCE_BUNDLE" "$BUNDLE/Contents/Resources/WinMac_WinMac.bundle"
cp LICENSES/*.txt "$BUNDLE/Contents/Resources/LICENSES/"
codesign --force --sign "$SIGN_ID" --entitlements Resources/WinMac.entitlements "$BUNDLE"
codesign --verify --strict "$BUNDLE"
mv "$BUNDLE" "$APP"
echo "Local app built: $APP (not notarized; not a Gatekeeper distribution build)."
