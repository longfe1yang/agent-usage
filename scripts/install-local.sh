#!/bin/bash
set -euo pipefail

# Fast local arm64 rebuild + replace /Applications/Agent用量看板.app + relaunch
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_SRC="$PROJECT_DIR/dist/Agent用量看板.app"
APP_DST="/Applications/Agent用量看板.app"

cd "$PROJECT_DIR"
bash "$PROJECT_DIR/scripts/build-app.sh"

# Gracefully terminate running instance if any
pkill -x AgentUsage 2>/dev/null || true
sleep 0.4

rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
rm -rf "$APP_SRC"

open "$APP_DST"
echo "Installed and relaunched: $APP_DST"
