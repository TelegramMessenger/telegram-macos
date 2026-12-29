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
cp "$SRC/ChatExport/ChatExportHtmlAssets.swift" "$SRC/ChatExport/ExportOverviewWriter.swift" "$SRC/ChatExport/ExportJsonWriter.swift" "$OUT/src/"
python3 -I - "$SRC/ChatExport/ChatExportHtmlWriter.swift" "$OUT/src/ChatExportHtmlWriter.swift" <<'PY'
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
out = []
skipping = False
for line in lines:
    if re.match(r" {4}[a-z ]*(func|init)\b.*\b(TelegramMedia|MessageText|InstantPage|RichText)", line):
        skipping = True
    if not skipping and line != "import TelegramCore":
        out.append(line)
    if line == "    }":
        skipping = False
open(sys.argv[2], "w", encoding="utf-8").write("\n".join(out))
PY
cp "$HERE/main.swift" "$OUT/src/main.swift"
OPTIONS=(-O -package-name TGXFixture -target "$(uname -m)-apple-macos12.0" -sdk "$(xcrun --show-sdk-path --sdk macosx)" -I "$ROOT/packages/TelegramRust/Sources/CTelegramRust" -I "$OUT")
module() {
    xcrun swiftc "${OPTIONS[@]}" -parse-as-library -static -emit-library -emit-module -emit-module-path "$OUT/$1.swiftmodule" -module-name "$1" "${@:2}" -o "$OUT/lib$1.a"
}
module TelegramRust "$ROOT"/packages/TelegramRust/Sources/TelegramRust/*.swift
module ExportArchive "$SRC"/ExportArchive/*.swift
xcrun swiftc "${OPTIONS[@]}" -module-name TGXFixture -L "$OUT" -L "$RUST/build" -Xlinker -rpath -Xlinker "$RUST/build" "$OUT"/src/*.swift -lExportArchive -lTelegramRust -lloom_bridge -o "$OUT/tgx-fixture"
