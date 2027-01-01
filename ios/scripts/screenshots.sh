#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE="${1:-3793D1F0-93AC-4CC4-9E91-53D6DA9A62D8}"
OUT="${2:-../docs/screenshots}"
mkdir -p "$OUT"
APP=/tmp/lantern-docs-sim/Build/Products/Debug-iphonesimulator/LANtern.app
xcrun simctl boot "$DEVICE" >/dev/null 2>&1 || true
xcrun simctl install "$DEVICE" "$APP"
capture() {
  local tab="$1" name="$2" files="${3:-History}" recovery="${4:-0}"
  xcrun simctl terminate "$DEVICE" com.cwardcode.lantern >/dev/null 2>&1 || true
  SIMCTL_CHILD_LANTERN_DOCS=1 SIMCTL_CHILD_LANTERN_DOCS_TAB="$tab" SIMCTL_CHILD_LANTERN_DOCS_FILES="$files" SIMCTL_CHILD_LANTERN_DOCS_RECOVERY="$recovery" \
    xcrun simctl launch "$DEVICE" com.cwardcode.lantern >/dev/null
  sleep 5
  xcrun simctl io "$DEVICE" screenshot "$OUT/$name.png"
}
capture 0 printer
capture 1 filament
capture 3 files
capture 3 queue Queue
capture 3 library Library
capture 4 settings
capture 3 downloads Downloads
capture 0 recovery History 1
