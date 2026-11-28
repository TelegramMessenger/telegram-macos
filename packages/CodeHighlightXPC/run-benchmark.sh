#!/bin/bash
set -eu
scratch="${1:?Provide a writable scratch directory}"
shift
package_dir="$(cd "$(dirname "$0")" && pwd)"
repo_dir="$(cd "$package_dir/../.." && pwd)"
mkdir -p "$scratch"
export CLANG_MODULE_CACHE_PATH="$scratch/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch/clang"
swift build --package-path "$package_dir" --scratch-path "$scratch/build" --disable-sandbox -c release -debug-info-format none --product CodeHighlightBenchmark
binary_dir="$(swift build --package-path "$package_dir" --scratch-path "$scratch/build" --disable-sandbox -c release --show-bin-path)"
app="$scratch/CodeHighlightBenchmark.app"
service="$app/Contents/XPCServices/CodeHighlightService.xpc"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$service/Contents/MacOS" "$service/Contents/Resources"
cp "$binary_dir/CodeHighlightBenchmark" "$app/Contents/MacOS/CodeHighlightBenchmark"
cp "$binary_dir/CodeHighlightBenchmark" "$service/Contents/MacOS/CodeHighlightService"
cp "$repo_dir/submodules/libprisma/libprisma/grammars.dat" "$app/Contents/Resources/grammars.dat"
cp "$repo_dir/submodules/libprisma/libprisma/grammars.dat" "$service/Contents/Resources/grammars.dat"
python3 - "$app" "$service" <<'PY'
import plistlib
import sys
from pathlib import Path
app, service = map(Path, sys.argv[1:])
host = dict(CFBundleIdentifier="org.telegram.CodeHighlightBenchmark", CFBundleName="CodeHighlightBenchmark", CFBundleExecutable="CodeHighlightBenchmark", CFBundlePackageType="APPL", CFBundleVersion="1", LSBackgroundOnly=True)
helper = dict(CFBundleIdentifier="org.telegram.CodeHighlightBenchmark.Service", CFBundleName="CodeHighlightService", CFBundleExecutable="CodeHighlightService", CFBundlePackageType="XPC!", CFBundleVersion="1", XPCService=dict(ProcessType="Interactive", ServiceType="Application"))
(app / "Contents/Info.plist").write_bytes(plistlib.dumps(host))
(service / "Contents/Info.plist").write_bytes(plistlib.dumps(helper))
PY
codesign --force --sign - --options runtime --entitlements "$repo_dir/Telegram-Mac/CodeHighlightService/CodeHighlightService.entitlements" "$service"
codesign --force --sign - --options runtime "$app"
"$app/Contents/MacOS/CodeHighlightBenchmark" "$@"
