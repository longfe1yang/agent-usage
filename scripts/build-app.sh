#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$PROJECT_DIR/dist/Agent用量看板.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

export TMPDIR="${TMPDIR_OVERRIDE:-/tmp}"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/agentusage-modcache}"

cd "$PROJECT_DIR"

SWIFT_OPTIONS=()
if [[ -n "${AGENTUSAGE_SDK:-}" ]]; then
    SWIFT_OPTIONS+=(--sdk "$AGENTUSAGE_SDK")
fi
if [[ -n "${AGENTUSAGE_BUILD_SYSTEM:-}" ]]; then
    SWIFT_OPTIONS+=(--build-system "$AGENTUSAGE_BUILD_SYSTEM")
fi
if [[ "${AGENTUSAGE_DISABLE_BUILD_SANDBOX:-0}" == "1" ]]; then
    SWIFT_OPTIONS+=(--disable-sandbox)
fi
SWIFT_OPTIONS+=(--cache-path "$PROJECT_DIR/.build-cache" --scratch-path "$PROJECT_DIR/.build-native")

swift build -c release --arch arm64 "${SWIFT_OPTIONS[@]}"
BIN_DIR="$(swift build -c release --arch arm64 "${SWIFT_OPTIONS[@]}" --show-bin-path)"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_DIR/AgentUsage" "$MACOS_DIR/AgentUsage"
cp "$PROJECT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

# Generate crisp app icon (.icns) directly via CoreGraphics
xcrun swift "$PROJECT_DIR/scripts/make-icon.swift" "$RESOURCES_DIR/AppIcon.icns"

codesign --force --deep --sign - "$APP_DIR"

echo "$APP_DIR"
