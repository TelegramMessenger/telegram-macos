#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(cd ../../.. && pwd)"
WORK="${READING_SPACE_LAB_WORK:-${TMPDIR:-/tmp}/reading-space-lab}"
mkdir -p "$WORK/Sources/ReadingSpaceLab"
cp Sources/main.swift "$WORK/Sources/ReadingSpaceLab/main.swift"
cp "${READING_SPACE_SOURCE:-$ROOT/packages/ChatUI/Sources/ChatUI/ChatReadingSpace.swift}" "$WORK/Sources/ReadingSpaceLab/ChatReadingSpace.swift"
cat > "$WORK/Package.swift" <<PACKAGE
// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "ReadingSpaceLab",
    platforms: [.macOS(.v12)],
    dependencies: [.package(name: "TGUIKit", path: "$ROOT/packages/TGUIKit")],
    targets: [.executableTarget(name: "ReadingSpaceLab", dependencies: [.product(name: "TGUIKit", package: "TGUIKit")], path: "Sources/ReadingSpaceLab")]
)
PACKAGE
swift build -c release --package-path "$WORK" >&2
[ "${1:-}" = "--build-only" ] && exit 0
exec "$(swift build -c release --package-path "$WORK" --show-bin-path)/ReadingSpaceLab" "$@"
