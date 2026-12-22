#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/Glossa.app"
PLIST_PATH="$APP_DIR/Contents/Info.plist"

if [[ ! -d "$APP_DIR" ]]; then
    echo "Error: missing $APP_DIR. Run scripts/build_app.sh --no-launch first." >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST_PATH")"
DMG_NAME="Glossa-v${VERSION}-macos.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/glossa-dmg.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT

# Copy with ditto to preserve signatures, symlinks, and bundle metadata.
ditto "$APP_DIR" "$STAGING_DIR/Glossa.app"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$DMG_PATH"
hdiutil create \
    -volname "Glossa" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH" >/dev/null

echo "Built DMG at: $DMG_PATH"
