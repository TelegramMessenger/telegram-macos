#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
PACKAGE="$ROOT/packages/ChatExportUI"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/encrypted-export.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
"$ROOT/rust/app/build.sh"
mkdir -p "$WORK/Sources" "$WORK/Tests"
ln -s "$PACKAGE/Sources/ExportArchive" "$WORK/Sources/ExportArchive"
ln -s "$PACKAGE/Tests/ExportArchiveTests" "$WORK/Tests/ExportArchiveTests"
cat > "$WORK/Package.swift" <<MANIFEST
// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "EncryptedExportTests",
    platforms: [.macOS(.v10_13)],
    dependencies: [
        .package(name: "BoundedInflate", path: "$ROOT/packages/BoundedInflate"),
        .package(name: "TelegramRust", path: "$ROOT/packages/TelegramRust"),
    ],
    targets: [
        .target(name: "ExportArchive", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")], path: "Sources/ExportArchive"),
        .testTarget(name: "ExportArchiveTests", dependencies: ["ExportArchive", .product(name: "ContentDigest", package: "BoundedInflate")], path: "Tests/ExportArchiveTests"),
    ]
)
MANIFEST
cd "$WORK"
export TGX_DECRYPTOR="$ROOT/tools/tests/encrypted-export/decrypt_export.py"
swift test "$@"
