#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE="${1:-3793D1F0-93AC-4CC4-9E91-53D6DA9A62D8}"
OUT="${2:-/tmp/lantern-smoke}"
APP="${LANtern_APP:-$(xcodebuild -project LANtern.xcodeproj -scheme LANtern -destination 'generic/platform=iOS Simulator' -showBuildSettings 2>/dev/null | awk '/ BUILT_PRODUCTS_DIR = / { print $3; exit }')/LANtern.app}"
mkdir -p "$OUT"
xcrun simctl boot "$DEVICE" >/dev/null 2>&1 || true
xcrun simctl install "$DEVICE" "$APP"
for tab in 0 1 2 3 4; do
  xcrun simctl terminate "$DEVICE" com.cwardcode.lantern >/dev/null 2>&1 || true
  SIMCTL_CHILD_LANTERN_DOCS=1 SIMCTL_CHILD_LANTERN_DOCS_TAB="$tab" \
    xcrun simctl launch "$DEVICE" com.cwardcode.lantern
  sleep 5
  xcrun simctl io "$DEVICE" screenshot "$OUT/$tab.png"
  test -s "$OUT/$tab.png"
done
