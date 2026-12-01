#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NODE="${NODE:-/opt/homebrew/bin/node}"
PASSWORD='Kp7=mXq2!r'
WORK="$(mktemp -d "${TMPDIR:-/tmp}/encrypted-export-browser.XXXXXX")"
SHOTS="${1:-$WORK/screenshots}"
trap 'rm -rf "$WORK/build" "$WORK/out" "$WORK/wk-viewer-test" "$WORK/fixture.json"; rmdir "$WORK" 2>/dev/null || true' EXIT
"$HERE/fixture/build.sh" "$WORK/build"
"$WORK/build/tgx-fixture" "$WORK/out" "$PASSWORD" > "$WORK/fixture.json"
status=0
"$NODE" "$HERE/browser/chrome.mjs" "$WORK/fixture.json" "$PASSWORD" "$SHOTS" || status=1
xcrun swiftc -O -swift-version 5 "$HERE/browser/WKViewerTest.swift" -o "$WORK/wk-viewer-test"
"$WORK/wk-viewer-test" "$WORK/fixture.json" "$PASSWORD" "$SHOTS" 2>&1 | grep -v "sandbox_extension_issue_file" || status=1
FIREFOX="${FIREFOX:-$(ls -d "$HOME"/Library/Caches/ms-playwright/firefox-*/firefox/Nightly.app/Contents/MacOS/firefox 2>/dev/null | tail -1)}"
if [ -x "$FIREFOX" ]; then
  "$NODE" "$HERE/browser/firefox.mjs" "$WORK/fixture.json" "$PASSWORD" "$SHOTS" "$FIREFOX" 2>&1 | grep -v "sandbox_extension_issue_file" || status=1
else
  echo "firefox: skipped, set FIREFOX to a Firefox binary"
fi
echo "screenshots: $SHOTS"
exit $status
