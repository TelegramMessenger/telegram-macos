#!/bin/bash
set -euo pipefail
if [ "$#" -ne 1 ]; then
    echo 'usage: signed-run.sh OUTPUT_DIRECTORY' >&2
    exit 2
fi
: "${IMAGE_LAB_SIGN_IDENTITY:?IMAGE_LAB_SIGN_IDENTITY must name the signing identity}"
root="$(cd "$(dirname "$0")/../../.." && pwd)"
mkdir -p "$1"
out="$(cd "$1" && pwd)"
source_status=0
python3 "$root/tools/tests/widget-caps-lab/verify-source-inputs.py" "$out/source-inputs.json" || source_status=$?
export CLANG_MODULE_CACHE_PATH="$root/.build/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$root/.build/clang-cache"
stage="$(python3 "$root/tools/tests/widget-caps-lab/prepare.py")"
swift build --package-path "$stage" --cache-path "$root/.build/swift-cache" --disable-sandbox --configuration release -debug-info-format none > "$out/build.log" 2>&1
bin="$(swift build --package-path "$stage" --cache-path "$root/.build/swift-cache" --disable-sandbox --configuration release -debug-info-format none --show-bin-path)"
app="$(python3 "$root/tools/tests/widget-caps-lab/package.py" "$bin" "$out")"
for name in WidgetService ModelPreviewService; do
    codesign --force --options runtime --timestamp=none --sign "$IMAGE_LAB_SIGN_IDENTITY" --entitlements "$root/Telegram-Mac/$name/$name.entitlements" "$app/Contents/XPCServices/$name.xpc"
done
codesign --force --options runtime --timestamp=none --sign "$IMAGE_LAB_SIGN_IDENTITY" "$app"
codesign --verify --strict --deep "$app"
rm -f "$out/results.json"
status=0
"$app/Contents/MacOS/WidgetCapsLab" "$out" > "$out/run.log" 2>&1 || status=$?
if [ ! -f "$out/results.json" ]; then
    tail -80 "$out/run.log" >&2
    exit 1
fi
python3 - "$out/results.json" "$out/source-inputs.json" <<'PY'
import json
import sys
with open(sys.argv[1]) as file:
    result = json.load(file)
with open(sys.argv[2]) as file:
    sources = json.load(file)
result['sourceInputsVerified'] = sources['passed']
if not sources['passed']:
    result['passed'] = False
    result.setdefault('failures', []).append('required dependency sources are missing from the parent gitlinks')
with open(sys.argv[1], 'w') as file:
    json.dump(result, file, indent=2)
    file.write('\n')
print(json.dumps(result, indent=2), flush=True)
if result.get('mode') != 'signed-full' or not result.get('passed'):
    raise SystemExit('widget-caps lab failed its budgets')
PY
if [ "$source_status" -ne 0 ]; then
    echo 'Required dependency sources are missing from the parent gitlinks; commit both changed submodules before the parent.' >&2
    exit 1
fi
exit "$status"
