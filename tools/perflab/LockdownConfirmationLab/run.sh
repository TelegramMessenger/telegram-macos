#!/bin/bash
set -euo pipefail

lab_dir="$(cd "$(dirname "$0")" && pwd)"
cd "$lab_dir"
mkdir -p Sources/Resources/en-catalog.lproj
cp "$lab_dir/../../../Telegram-Mac/en.lproj/Localizable.strings" Sources/Resources/en-catalog.lproj/Localizable.strings
export CLANG_MODULE_CACHE_PATH="$lab_dir/.build/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$lab_dir/.build/swift-cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE" .build/cache .build/config .build/security
build_options=(-c debug --build-system native --disable-sandbox --cache-path "$lab_dir/.build/cache" --config-path "$lab_dir/.build/config" --security-path "$lab_dir/.build/security")
swift build "${build_options[@]}" 2>&1 | tee "$lab_dir/build.log"
binary_dir="$(swift build "${build_options[@]}" --show-bin-path)"
binary="$binary_dir/LockdownConfirmationLab"
printf 'Binary: %s\n' "$binary"
nohup "$binary" "$@" > "$lab_dir/.build/run.log" 2>&1 < /dev/null &
printf 'Launched PID %s; log: %s\n' "$!" "$lab_dir/.build/run.log"
