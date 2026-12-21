#!/bin/bash
set -euo pipefail
scratch="${1:?Provide a writable scratch directory}"
harness="$(cd "$(dirname "$0")" && pwd)"
package="$(cd "$harness/../.." && pwd)"
repo="$(cd "$package/../.." && pwd)"
identity="${BOOTSTRAP_LAB_SIGN_IDENTITY:--}"
label="org.telegram.lab.bootstrapprobe.highlight.$(date +%s).$RANDOM"
mkdir -p "$scratch/pkg/Service" "$scratch/pkg/Host"
scratch="$(cd "$scratch" && pwd)"
cp "$repo/Telegram-Mac/CodeHighlightService/main.swift" "$scratch/pkg/Service/main.swift"
cp "$harness/Host.swift" "$scratch/pkg/Host/main.swift"
cat > "$scratch/pkg/Package.swift" <<MANIFEST
// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "CodeHighlightBootstrapLab",
    platforms: [.macOS(.v10_13)],
    dependencies: [.package(name: "CodeHighlightXPC", path: "$package")],
    targets: [
        .executableTarget(name: "CodeHighlightBootstrapLab", dependencies: [.product(name: "CodeHighlightServer", package: "CodeHighlightXPC")], path: "Service"),
        .executableTarget(name: "CodeHighlightBootstrapHost", dependencies: [.product(name: "CodeHighlightXPC", package: "CodeHighlightXPC")], path: "Host"),
    ]
)
MANIFEST
export CLANG_MODULE_CACHE_PATH="$scratch/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch/clang"
swift build --package-path "$scratch/pkg" --scratch-path "$scratch/build" --disable-sandbox -c debug
bin="$(swift build --package-path "$scratch/pkg" --scratch-path "$scratch/build" --disable-sandbox -c debug --show-bin-path)"
app="$scratch/CodeHighlightBootstrapLab.app"
service="$app/Contents/XPCServices/CodeHighlightBootstrapLab.xpc"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$service/Contents/MacOS" "$service/Contents/Resources"
cp "$repo/submodules/libprisma/libprisma/grammars.dat" "$service/Contents/Resources/grammars.dat"
cp "$bin/CodeHighlightBootstrapHost" "$app/Contents/MacOS/CodeHighlightBootstrapHost"
cp "$bin/CodeHighlightBootstrapLab" "$service/Contents/MacOS/CodeHighlightBootstrapLab"
python3 -I - "$app" "$service" "$label" <<'PY'
import plistlib
import sys
from pathlib import Path
app, service = map(Path, sys.argv[1:3])
label = sys.argv[3]
(app / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier=label + ".host", CFBundleName="CodeHighlightBootstrapLab Host", CFBundleExecutable="CodeHighlightBootstrapHost", CFBundlePackageType="APPL", CFBundleVersion="1", LSMinimumSystemVersion="10.13")))
(service / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier=label, CFBundleName="CodeHighlightBootstrapLab Probe", CFBundleExecutable="CodeHighlightBootstrapLab", CFBundlePackageType="XPC!", CFBundleVersion="1", LSMinimumSystemVersion="10.13", XPCService=dict(ProcessType="Interactive", ServiceType="Application"))))
PY
codesign --force --timestamp=none --options runtime --sign "$identity" --entitlements "$repo/Telegram-Mac/CodeHighlightService/CodeHighlightService.entitlements" "$service"
codesign --force --timestamp=none --options runtime --sign "$identity" "$app"
started="$(date '+%Y-%m-%d %H:%M:%S')"
status=0
"$app/Contents/MacOS/CodeHighlightBootstrapHost" "$label" 2>&1 | tee "$scratch/host.txt" || status=$?
/usr/bin/log show --info --start "$started" --predicate 'process == "CodeHighlightBootstrapLab" AND eventMessage CONTAINS "bootstrap"' --style compact 2>/dev/null | tee "$scratch/log.txt" || true
if [[ "$(/usr/bin/grep -c "CodeHighlightService: bootstrap dropped=1" "$scratch/log.txt" || true)" -lt 2 ]]; then
    printf 'FAIL the original and the relaunched service did not both log "bootstrap dropped=1"\n'
    status=1
fi
exit "$status"
