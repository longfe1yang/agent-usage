#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
APP_DIR="$DIST_DIR/Agent用量看板.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PROJECT_DIR/Resources/Info.plist")
DMG_NAME="Agent用量看板-$VERSION-arm64.dmg"
FINAL_DMG="$DIST_DIR/$DMG_NAME"
STAGING_DIR="/tmp/agentusage-dmg-stage"

cd "$PROJECT_DIR"
bash "$PROJECT_DIR/scripts/build-app.sh"

rm -rf "$STAGING_DIR" "$DIST_DIR"/*.dmg
mkdir -p "$STAGING_DIR"

ditto "$APP_DIR" "$STAGING_DIR/Agent用量看板.app"
ln -s /Applications "$STAGING_DIR/Applications"

hdiutil create \
    -volname "Agent 用量看板" \
    -srcfolder "$STAGING_DIR" \
    -format UDZO \
    -imagekey zlib-level=9 \
    -ov \
    -o "$FINAL_DMG" \
    -quiet

rm -rf "$STAGING_DIR" "$APP_DIR"
echo "$FINAL_DMG"
