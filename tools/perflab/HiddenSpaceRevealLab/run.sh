#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
OUT="${1:-${TMPDIR:-/tmp}/HiddenSpaceRevealLab}"
mkdir -p "$OUT/build"
SDK=$(xcrun --show-sdk-path --sdk macosx)
TARGET="$(uname -m)-apple-macos12.0"
swiftc -sdk "$SDK" -target "$TARGET" -O -parse-as-library -module-name RadialDust -emit-library -static -emit-module -emit-module-path "$OUT/build/RadialDust.swiftmodule" -o "$OUT/build/libRadialDust.a" "$REPO/packages/DustLayer/Sources/RadialDust/RadialDustView.swift"
swiftc -sdk "$SDK" -target "$TARGET" -O -parse-as-library -module-name HiddenSpaceUI -emit-library -static -emit-module -emit-module-path "$OUT/build/HiddenSpaceUI.swiftmodule" -I "$OUT/build" -o "$OUT/build/libHiddenSpaceUI.a" "$REPO/packages/HiddenSpaceUI/Sources/HiddenSpaceUI/HiddenSpaceRevealTransition.swift"
swiftc -sdk "$SDK" -target "$TARGET" -O -I "$OUT/build" -L "$OUT/build" -lRadialDust -lHiddenSpaceUI -framework Metal -framework MetalKit -o "$OUT/build/HiddenSpaceRevealLab" "$HERE/main.swift"
"$OUT/build/HiddenSpaceRevealLab" "$OUT"
