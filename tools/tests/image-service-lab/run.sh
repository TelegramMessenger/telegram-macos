#!/bin/bash
set -euo pipefail
scratch="${1:?Provide a writable scratch directory}"
fixtures="${2:?Provide the original imgsvc-lab fixtures directory}"
shift 2
lab_dir="$(cd "$(dirname "$0")" && pwd)"
repo_dir="$(cd "$lab_dir/../../.." && pwd)"
mkdir -p "$scratch"
scratch="$(cd "$scratch" && pwd)"
fixtures="$(cd "$fixtures" && pwd)"
python3 "$lab_dir/prepare_local_head.py" "$scratch/local-head"
python3 "$lab_dir/prepare_production.py" "$scratch/production"
mkdir -p "$scratch/lab-sources"
cp "$lab_dir/pkg/Sources/Host/main.swift" "$scratch/lab-sources/Host.swift"
cp "$lab_dir/pkg/Package.swift" "$lab_dir/run.sh" "$lab_dir/summarize.py" "$lab_dir/prepare_local_head.py" "$lab_dir/prepare_production.py" "$scratch/lab-sources/"
export CLANG_MODULE_CACHE_PATH="$scratch/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch/clang"
export LOOM_BENCH=1
swift build --package-path "$lab_dir/pkg" --scratch-path "$scratch/build" --disable-sandbox -c release -debug-info-format none
bin_dir="$(swift build --package-path "$lab_dir/pkg" --scratch-path "$scratch/build" --disable-sandbox -c release --show-bin-path)"
if [[ "${1:-}" == "--build-only" ]]; then
    printf 'Built host: %s\nBuilt service: %s\n' "$bin_dir/Host" "$bin_dir/Service"
    exit 0
fi
if [[ "${1:-}" == "--anonymous" ]]; then
    shift
    "$bin_dir/Host" --fixtures "$fixtures" --anonymous "$@" 2>&1 | tee "$scratch/anonymous.txt"
    exit
fi
otool -L "$bin_dir/Service" | tee "$scratch/service-linkage.txt"
if /usr/bin/grep -Eq '/(AppKit|Cocoa)\.framework/' "$scratch/service-linkage.txt"; then
    printf 'ImageDecodeService links AppKit or Cocoa\n' >&2
    exit 4
fi
identity="${IMAGE_LAB_SIGN_IDENTITY:?Set IMAGE_LAB_SIGN_IDENTITY to a local signing identity for the signed lab}"
app="$scratch/ImageDecodeLab.app"
service="$app/Contents/XPCServices/ImageDecodeService.xpc"
mkdir -p "$app/Contents/MacOS" "$service/Contents/MacOS"
cp "$bin_dir/Host" "$app/Contents/MacOS/Host"
cp "$bin_dir/Service" "$service/Contents/MacOS/ImageDecodeService"
python3 - "$app" "$service" <<'PY'
import plistlib
import sys
from pathlib import Path
app, service = map(Path, sys.argv[1:])
host = dict(CFBundleIdentifier="ru.keepcoder.test.ImageDecodeLabHost", CFBundleName="ImageDecodeLab", CFBundleExecutable="Host", CFBundlePackageType="APPL", CFBundleVersion="1", LSMinimumSystemVersion="10.13", NSPrincipalClass="NSApplication")
helper = dict(CFBundleIdentifier="ru.keepcoder.test.ImageDecodeLab", CFBundleName="ImageDecodeService", CFBundleExecutable="ImageDecodeService", CFBundlePackageType="XPC!", CFBundleVersion="1", LSMinimumSystemVersion="10.13", XPCService=dict(ProcessType="Interactive", ServiceType="Application"))
(app / "Contents/Info.plist").write_bytes(plistlib.dumps(host))
(service / "Contents/Info.plist").write_bytes(plistlib.dumps(helper))
PY
codesign --force --timestamp=none --options runtime --sign "$identity" --entitlements "$repo_dir/Telegram-Mac/ImageDecodeService/ImageDecodeService.entitlements" "$service"
codesign --force --timestamp=none --options runtime --sign "$identity" "$app"
codesign --verify --strict "$service"
codesign --verify --strict "$app"
codesign -d --entitlements - --xml "$service" 2>&1 | tee "$scratch/entitlements.txt"
codesign -d --verbose=4 "$service" 2>&1 | tee "$scratch/service-signature.txt"
python3 - "$scratch/service-signature.txt" "$scratch/entitlements.txt" <<'PYCODE'
import pathlib
import sys
signature, entitlements = (pathlib.Path(path).read_text() for path in sys.argv[1:])
assert "runtime" in signature, "Hardened runtime is disabled"
assert "com.apple.security.app-sandbox" in entitlements and "<true/>" in entitlements, "Sandbox entitlement missing"
assert "com.apple.security.cs.disable-library-validation" not in entitlements, "Library validation disabled"
assert "com.apple.security.cs.allow-jit" not in entitlements, "Unexpected JIT entitlement"
PYCODE
"$app/Contents/MacOS/Host" --fixtures "$fixtures" --mode service --cold 2>&1 | tee "$scratch/cold.txt"
"$app/Contents/MacOS/Host" --fixtures "$fixtures" --mode service --cold --prewarm 2>&1 | tee "$scratch/prewarm.txt"
"$app/Contents/MacOS/Host" --fixtures "$fixtures" --mode local --cold 2>&1 | tee "$scratch/local-cold.txt"
service_status=0
"$app/Contents/MacOS/Host" --fixtures "$fixtures" --mode service "$@" 2>&1 | tee "$scratch/service.txt" || service_status=$?
local_status=0
"$app/Contents/MacOS/Host" --fixtures "$fixtures" --mode local "$@" 2>&1 | tee "$scratch/local.txt" || local_status=$?
summary_status=0
python3 "$lab_dir/summarize.py" "$scratch" "$@" | tee "$scratch/summary.txt" || summary_status=$?
if (( service_status != 0 || local_status != 0 || summary_status != 0 )); then
    printf 'Lab failed: service=%d local=%d summary=%d\n' "$service_status" "$local_status" "$summary_status" >&2
    exit 3
fi
