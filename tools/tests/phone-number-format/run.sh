#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
PACKAGE="$ROOT/packages/PhoneNumberUtils"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/phone-number-format.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/Sources/PhoneNumberFormat" "$WORK/Tests"
ln -s "$PACKAGE/Sources/PhoneNumberUtils/FormatPhoneNumber.swift" "$WORK/Sources/PhoneNumberFormat/FormatPhoneNumber.swift"
ln -s "$PACKAGE/Tests/FormatPhoneNumberTests" "$WORK/Tests/FormatPhoneNumberTests"
cat > "$WORK/Package.swift" <<MANIFEST
// swift-tools-version:5.5
import PackageDescription
let package = Package(
    name: "PhoneNumberFormatTests",
    platforms: [.macOS(.v10_13)],
    dependencies: [
        .package(name: "libphonenumber", path: "$ROOT/submodules/telegram-ios/submodules/libphonenumber"),
    ],
    targets: [
        .target(name: "PhoneNumberFormat", dependencies: [.product(name: "libphonenumber", package: "libphonenumber")], path: "Sources/PhoneNumberFormat"),
        .testTarget(name: "FormatPhoneNumberTests", dependencies: ["PhoneNumberFormat"], path: "Tests/FormatPhoneNumberTests"),
    ]
)
MANIFEST
cd "$WORK"
swift test "$@"
