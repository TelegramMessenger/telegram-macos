#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../../.." && pwd)"
OUT="${1:?usage: build.sh <work dir>}"
SRC="$ROOT/packages/ChatExportUI/Sources"
rm -rf "$OUT/src"
mkdir -p "$OUT/src"
cp "$SRC"/ExportArchive/*.swift "$ROOT"/packages/BoundedInflate/Sources/ContentDigest/*.swift "$OUT/src/"
sed -i '' '/^import ContentDigest$/d' "$OUT"/src/*.swift
cp "$SRC/ChatExportUI/ChatExportHtmlAssets.swift" "$SRC/ChatExportUI/ExportOverviewWriter.swift" "$SRC/ChatExportUI/ExportJsonWriter.swift" "$OUT/src/"
python3 -I - "$SRC/ChatExportUI/ChatExportHtmlWriter.swift" "$OUT/src/ChatExportHtmlWriter.swift" <<'PY'
import sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
out = []
skipping = False
for line in lines:
    if line.strip() in ("import Postbox", "import TelegramCore"):
        continue
    if line.startswith("    public static func textEntitiesJSON"):
        skipping = True
    if skipping and line.startswith("    private static func normalizeUrl"):
        skipping = False
    if not skipping:
        out.append(line)
if skipping:
    sys.exit("ChatExportHtmlWriter.swift layout changed")
open(sys.argv[2], "w", encoding="utf-8").write("\n".join(out))
PY
cp "$HERE/main.swift" "$OUT/src/main.swift"
xcrun swiftc -O -module-name TGXFixture -target "$(uname -m)-apple-macos12.0" -sdk "$(xcrun --show-sdk-path --sdk macosx)" "$OUT"/src/*.swift -o "$OUT/tgx-fixture" 2>&1 | grep -E "error|warning: .*(deprecated|never used)" || true
test -x "$OUT/tgx-fixture"
