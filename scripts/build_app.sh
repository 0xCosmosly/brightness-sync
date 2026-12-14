#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Monitor Control Sync.app"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME"
INSTALL_PATH="/Applications/$APP_NAME"
ICONSET_DIR="$DIST_DIR/AppIcon.iconset"

cd "$ROOT_DIR"

echo "Building release binary..."
swift build -c release --product MonitorControlSync

BIN_PATH="$(swift build -c release --show-bin-path)/MonitorControlSync"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

rm -rf "$APP_BUNDLE" "$ICONSET_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/MonitorControlSync"
chmod +x "$APP_BUNDLE/Contents/MacOS/MonitorControlSync"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

echo "Generating app icon..."
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "Signing app bundle..."
xattr -cr "$APP_BUNDLE"
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Installing to $INSTALL_PATH..."
if pgrep -x "MonitorControlSync" >/dev/null 2>&1; then
    pkill -x "MonitorControlSync" || true
    sleep 0.4
fi

rm -rf "$INSTALL_PATH"
ditto "$APP_BUNDLE" "$INSTALL_PATH"

echo "Installed: $INSTALL_PATH"
