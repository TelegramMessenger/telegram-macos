#!/bin/bash
set -euo pipefail
if [ "$#" -ne 1 ]; then
    echo 'Usage: signed-run.sh OUTPUT_DIRECTORY' >&2
    exit 2
fi
: "${IMAGE_LAB_SIGN_IDENTITY:?Set IMAGE_LAB_SIGN_IDENTITY to a signing identity for the signed lab}"
lab_root="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
lab_output="$(cd "$1" && pwd)"
rm -f "$lab_output/metrics.json" "$lab_output/budget.json" "$lab_output/stages.json"
rm -f "$lab_output/ocr-diagnostic.json" "$lab_output/ocr-diagnostic-capture.json" "$lab_output/ocr-diagnostic-sample.txt" "$lab_output/ocr-diagnostic-pid"
rm -f "$lab_output/ocr-diagnostic-poison.json" "$lab_output/ocr-diagnostic-poison.json.sqlite3" "$lab_output/ocr-diagnostic-poison.json.sqlite3-journal" "$lab_output/ocr-diagnostic-poison.json.sqlite3-wal" "$lab_output/ocr-diagnostic-poison.json.sqlite3-shm"
for lab_journal in poison.json recovery-poison.json fast-poison.json deferred-poison.json; do
    rm -f "$lab_output/$lab_journal" "$lab_output/$lab_journal.sqlite3" "$lab_output/$lab_journal.sqlite3-journal" "$lab_output/$lab_journal.sqlite3-wal" "$lab_output/$lab_journal.sqlite3-shm"
done
python3 "$lab_root/prepare.py" "$lab_output"
export CLANG_MODULE_CACHE_PATH="$lab_output/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$lab_output/module-cache"
swift build --package-path "$lab_output/lab-package" --scratch-path "$lab_output/build" --cache-path "$lab_output/cache" --config-path "$lab_output/config" --security-path "$lab_output/security" --disable-sandbox --build-system native -debug-info-format none -c release -Xswiftc -O -Xswiftc -Xfrontend -Xswiftc -disable-reflection-metadata > "$lab_output/build.log" 2>&1
lab_binary="$(swift build --package-path "$lab_output/lab-package" --scratch-path "$lab_output/build" --cache-path "$lab_output/cache" --config-path "$lab_output/config" --security-path "$lab_output/security" --disable-sandbox --build-system native -debug-info-format none -c release --show-bin-path)"
lab_app="$lab_output/DocsLab.app"
mkdir -p "$lab_app/Contents/MacOS"
cp "$lab_binary/DocsLab" "$lab_app/Contents/MacOS/DocsLab"
cp "$lab_binary/DocsLabStages" "$lab_app/Contents/MacOS/DocsLabStages"
for lab_service in DocumentService DocumentFastService DocumentDiagnosticService; do
    mkdir -p "$lab_app/Contents/XPCServices/$lab_service.xpc/Contents/MacOS"
    cp "$lab_binary/DocsLabService" "$lab_app/Contents/XPCServices/$lab_service.xpc/Contents/MacOS/$lab_service"
done
python3 "$lab_root/bundle.py" "$lab_app"
for lab_service in DocumentService DocumentFastService DocumentDiagnosticService; do
    codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" --entitlements "$lab_root/service.entitlements" "$lab_app/Contents/XPCServices/$lab_service.xpc"
done
codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" "$lab_app/Contents/MacOS/DocsLabStages"
codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" "$lab_app"
codesign --verify --deep --strict "$lab_app"
if "$lab_app/Contents/MacOS/DocsLab" "$lab_output" > "$lab_output/run.log" 2>&1; then
    cat "$lab_output/run.log"
else
    cat "$lab_output/run.log" >&2
    exit 1
fi
lab_diagnostic_status=0
python3 "$lab_root/cold-ocr.py" "$lab_app/Contents/MacOS/DocsLab" "$lab_output" || lab_diagnostic_status=$?
if [ "$lab_diagnostic_status" -ne 0 ]; then
    cat "$lab_output/ocr-diagnostic.log" >&2
fi
lab_stages_status=0
"$lab_app/Contents/MacOS/DocsLabStages" "$lab_output" > "$lab_output/stages.log" 2>&1 || lab_stages_status=$?
if [ "$lab_stages_status" -ne 0 ]; then
    cat "$lab_output/stages.log" >&2
fi
lab_budget_status=0
python3 "$lab_root/budget.py" "$lab_output/metrics.json" || lab_budget_status=$?
if [ "$lab_budget_status" -ne 0 ]; then
    exit 1
fi
