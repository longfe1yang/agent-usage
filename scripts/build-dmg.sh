#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
APP_DIR="$DIST_DIR/Agent用量看板.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PROJECT_DIR/Resources/Info.plist")
ARCH_TAG="arm64"
if [[ "${AGENTUSAGE_UNIVERSAL:-1}" == "1" ]]; then
    ARCH_TAG="universal"
fi
DMG_NAME="Agent用量看板-$VERSION-$ARCH_TAG.dmg"
FINAL_DMG="$DIST_DIR/$DMG_NAME"
STAGING_DIR="/tmp/agentusage-dmg-stage"

cd "$PROJECT_DIR"
AGENTUSAGE_UNIVERSAL="${AGENTUSAGE_UNIVERSAL:-1}" bash "$PROJECT_DIR/scripts/build-app.sh"

rm -rf "$STAGING_DIR" "$FINAL_DMG"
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

rm -rf "$STAGING_DIR"
echo "$FINAL_DMG"
