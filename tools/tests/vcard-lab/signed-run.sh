#!/bin/bash
set -euo pipefail
if [ "$#" -ne 1 ]; then
    echo 'Usage: signed-run.sh OUTPUT_DIRECTORY' >&2
    exit 2
fi
: "${IMAGE_LAB_SIGN_IDENTITY:?Set IMAGE_LAB_SIGN_IDENTITY}"
lab_root="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$lab_root/../../.." && pwd)"
mkdir -p "$1"
lab_output="$(cd "$1" && pwd)"
rm -f "$lab_output/metrics.json" "$lab_output/budget.json"
python3 "$lab_root/prepare.py" "$lab_output"
export CLANG_MODULE_CACHE_PATH="$lab_output/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$lab_output/module-cache"
swift build --package-path "$lab_output/package" --scratch-path "$lab_output/build" --cache-path "$lab_output/cache" --config-path "$lab_output/config" --security-path "$lab_output/security" --disable-sandbox --build-system native -c release -Xswiftc -O -Xswiftc -DVCARD_LAB > "$lab_output/build.log" 2>&1
lab_binary="$(swift build --package-path "$lab_output/package" --scratch-path "$lab_output/build" --cache-path "$lab_output/cache" --config-path "$lab_output/config" --security-path "$lab_output/security" --disable-sandbox --build-system native -c release --show-bin-path)"
lab_app="$lab_output/VCardLab.app"
mkdir -p "$lab_app/Contents/MacOS" "$lab_app/Contents/XPCServices/DocumentService.xpc/Contents/MacOS"
mkdir -p "$lab_app/Contents/XPCServices/DocumentFastService.xpc/Contents/MacOS"
mkdir -p "$lab_app/Contents/XPCServices/DocumentRecognitionService.xpc/Contents/MacOS"
cp "$lab_binary/VCardLab" "$lab_app/Contents/MacOS/VCardLab"
cp "$lab_binary/VCardLabService" "$lab_app/Contents/XPCServices/DocumentService.xpc/Contents/MacOS/DocumentService"
cp "$lab_binary/VCardLabService" "$lab_app/Contents/XPCServices/DocumentFastService.xpc/Contents/MacOS/DocumentFastService"
cp "$lab_binary/VCardLabService" "$lab_app/Contents/XPCServices/DocumentRecognitionService.xpc/Contents/MacOS/DocumentRecognitionService"
codesign --force --options runtime --sign "$IMAGE_LAB_SIGN_IDENTITY" --entitlements "$repo_root/Telegram-Mac/DocumentService/DocumentService.entitlements" "$lab_app/Contents/XPCServices/DocumentService.xpc"
codesign --force --options runtime --sign "$IMAGE_LAB_SIGN_IDENTITY" --entitlements "$repo_root/Telegram-Mac/DocumentFastService/DocumentFastService.entitlements" "$lab_app/Contents/XPCServices/DocumentFastService.xpc"
codesign --force --options runtime --sign "$IMAGE_LAB_SIGN_IDENTITY" --entitlements "$repo_root/Telegram-Mac/DocumentRecognitionService/DocumentRecognitionService.entitlements" "$lab_app/Contents/XPCServices/DocumentRecognitionService.xpc"
for index in $(seq 0 19); do
    cold_service="$lab_app/Contents/XPCServices/DocumentFastServiceCold$index.xpc"
    mkdir -p "$cold_service/Contents/MacOS"
    cp "$lab_binary/VCardLabService" "$cold_service/Contents/MacOS/DocumentFastServiceCold$index"
    codesign --force --options runtime --sign "$IMAGE_LAB_SIGN_IDENTITY" --entitlements "$repo_root/Telegram-Mac/DocumentFastService/DocumentFastService.entitlements" "$cold_service"
done
codesign --force --options runtime --sign "$IMAGE_LAB_SIGN_IDENTITY" "$lab_app"
codesign --verify --deep --strict "$lab_app"
if ! "$lab_app/Contents/MacOS/VCardLab" "$lab_output" > "$lab_output/run.log" 2>&1; then
    cat "$lab_output/run.log" >&2
    exit 1
fi
cat "$lab_output/run.log"
python3 "$lab_root/budget.py" "$lab_output/metrics.json"
