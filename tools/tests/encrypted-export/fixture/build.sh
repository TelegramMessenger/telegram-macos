#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../../.." && pwd)"
OUT="${1:?usage: build.sh <work dir>}"
SRC="$ROOT/packages/ChatExportUI/Sources"
RUST="${TGX_RUST:-$ROOT/rust}/app"
"$RUST/build.sh"
rm -rf "$OUT/src"
mkdir -p "$OUT/src"
cp "$SRC"/ExportArchive/*.swift "$ROOT"/packages/TelegramRust/Sources/TelegramRust/*.swift "$OUT/src/"
cp "$SRC/ChatExport/ChatExportHtmlAssets.swift" "$SRC/ChatExport/ExportOverviewWriter.swift" "$SRC/ChatExport/ExportJsonWriter.swift" "$SRC/ChatExport/ExportHTMLTemplate.swift" "$SRC/ChatExport/ExportText.swift" "$OUT/src/"
rm -rf "$OUT/Templates"
cp -R "$SRC/ChatExport/Templates" "$OUT/Templates"
cat > "$OUT/src/FixtureTemplates.swift" <<SWIFT
import Foundation
extension Bundle { static var module: Bundle { Bundle(path: "$(cd "$OUT" && pwd)")! } }
SWIFT
sed -i '' -E '/^import (ExportArchive|TelegramRust)$/d' "$OUT"/src/*.swift
python3 -I - "$SRC/ChatExport/ChatExportHtmlWriter.swift" "$OUT/src/ChatExportHtmlWriter.swift" <<'PY'
import sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
out = []
skipping = False
for line in lines:
    if line.strip() in ("import PlatformServices", "import Postbox", "import TelegramCore"):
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
xcrun swiftc -O -module-name TGXFixture -package-name TGXFixture -target "$(uname -m)-apple-macos12.0" -sdk "$(xcrun --show-sdk-path --sdk macosx)" -I "$ROOT/packages/TelegramRust/Sources/CTelegramRust" -L "$RUST/build" -Xlinker -rpath -Xlinker "$RUST/build" "$OUT"/src/*.swift -lloom_bridge -o "$OUT/tgx-fixture" 2>&1 | grep -E "error|warning: .*(deprecated|never used)" || true
test -x "$OUT/tgx-fixture"
