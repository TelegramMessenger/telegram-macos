#!/bin/bash
set -euo pipefail
if [ "$#" -ne 1 ]; then
    echo 'Usage: signed-run.sh OUTPUT_DIRECTORY' >&2
    exit 2
fi
: "${IMAGE_LAB_SIGN_IDENTITY:?Set IMAGE_LAB_SIGN_IDENTITY to the lab signing identity}"
lab_root="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
lab_output="$(cd "$1" && pwd)"
lab_checks_status=0
python3 -m unittest discover -s "$lab_root/tests" -v > "$lab_output/checks.log" 2>&1 || lab_checks_status=$?
python3 "$lab_root/callers.py" "$lab_output/callers" > "$lab_output/callers.log" 2>&1
python3 "$lab_root/prepare.py" "$lab_output"
export CLANG_MODULE_CACHE_PATH="$lab_output/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$lab_output/module-cache"
swift build --package-path "$lab_output/package" --scratch-path "$lab_output/build" --cache-path "$lab_output/cache" --config-path "$lab_output/config" --security-path "$lab_output/security" --disable-sandbox --build-system native -c release --jobs 6 > "$lab_output/build.log" 2>&1
lab_binary="$(swift build --package-path "$lab_output/package" --scratch-path "$lab_output/build" --disable-sandbox --build-system native -c release --show-bin-path)"
python3 "$lab_root/typecheck.py" "$lab_binary" "$lab_output/typecheck" "$lab_output/callers" "$lab_output/package" > "$lab_output/typecheck.log" 2>&1
lab_app="$lab_output/DocsP2Lab.app"
mkdir -p "$lab_app/Contents/MacOS" "$lab_app/Contents/XPCServices/DocumentFastService.xpc/Contents/MacOS"
cp "$lab_binary/DocsP2Lab" "$lab_app/Contents/MacOS/DocsP2Lab"
cp "$lab_binary/DocsP2Service" "$lab_app/Contents/XPCServices/DocumentFastService.xpc/Contents/MacOS/DocumentFastService"
lab_resources="$lab_app/Contents/XPCServices/DocumentFastService.xpc/Contents/Resources"
mkdir -p "$lab_resources"
rm -rf "$lab_app/Contents/XPCServices/DocumentFastService.xpc/SwiftMath_SwiftMath.bundle" "$lab_resources/SwiftMath_SwiftMath.bundle"
cp -R "$lab_binary/SwiftMath_SwiftMath.bundle" "$lab_resources/SwiftMath_SwiftMath.bundle"
codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" --entitlements "$lab_root/../../../Telegram-Mac/DocumentFastService/DocumentFastService.entitlements" "$lab_app/Contents/XPCServices/DocumentFastService.xpc"
codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" "$lab_app"
codesign --verify --deep --strict "$lab_app"
rm -f "$lab_output/metrics.json" "$lab_output/budget.json"
"$lab_app/Contents/MacOS/DocsP2Lab" "$lab_output" > "$lab_output/run.log" 2>&1
"$lab_app/Contents/XPCServices/DocumentFastService.xpc/Contents/MacOS/DocumentFastService" --resource-check > "$lab_output/resource-check.log" 2>&1
lab_budget_status=0
python3 "$lab_root/budget.py" "$lab_output/metrics.json" || lab_budget_status=$?
if [ "$lab_checks_status" -ne 0 ] || [ "$lab_budget_status" -ne 0 ]; then
    echo "Failed gates: source checks=$lab_checks_status, runtime budgets=$lab_budget_status" >&2
    exit 1
fi
