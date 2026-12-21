#!/bin/bash
set -euo pipefail
scratch="${1:?Provide a writable scratch directory}"
harness="$(cd "$(dirname "$0")" && pwd)"
package="$(cd "$harness/../.." && pwd)"
repo="$(cd "$package/../.." && pwd)"
identity="${BOOTSTRAP_LAB_SIGN_IDENTITY:--}"
label="org.telegram.lab.bootstrapprobe.lottie.$(date +%s).$RANDOM"
mkdir -p "$scratch/pkg/Service" "$scratch/pkg/Host"
scratch="$(cd "$scratch" && pwd)"
cp "$repo/Telegram-Mac/LottieRenderService/main.swift" "$scratch/pkg/Service/main.swift"
cp "$harness/Host.swift" "$scratch/pkg/Host/main.swift"
cat > "$scratch/pkg/Package.swift" <<MANIFEST
// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "LottieBootstrapLab",
    platforms: [.macOS(.v10_13)],
    dependencies: [.package(name: "LottieRenderXPC", path: "$package")],
    targets: [
        .executableTarget(name: "LottieBootstrapLab", dependencies: [.product(name: "LottieRenderServer", package: "LottieRenderXPC")], path: "Service"),
        .executableTarget(name: "LottieBootstrapHost", dependencies: [.product(name: "LottieRenderXPC", package: "LottieRenderXPC")], path: "Host"),
    ]
)
MANIFEST
export CLANG_MODULE_CACHE_PATH="$scratch/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch/clang"
swift build --package-path "$scratch/pkg" --scratch-path "$scratch/build" --disable-sandbox -c debug
bin="$(swift build --package-path "$scratch/pkg" --scratch-path "$scratch/build" --disable-sandbox -c debug --show-bin-path)"
app="$scratch/LottieBootstrapLab.app"
service="$app/Contents/XPCServices/LottieBootstrapLab.xpc"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$service/Contents/MacOS"
cp "$bin/LottieBootstrapHost" "$app/Contents/MacOS/LottieBootstrapHost"
cp "$bin/LottieBootstrapLab" "$service/Contents/MacOS/LottieBootstrapLab"
python3 -I - "$app" "$service" "$label" <<'PY'
import plistlib
import sys
from pathlib import Path
app, service = map(Path, sys.argv[1:3])
label = sys.argv[3]
(app / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier=label + ".host", CFBundleName="LottieBootstrapLab Host", CFBundleExecutable="LottieBootstrapHost", CFBundlePackageType="APPL", CFBundleVersion="1", LSMinimumSystemVersion="10.13")))
(service / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier=label, CFBundleName="LottieBootstrapLab Probe", CFBundleExecutable="LottieBootstrapLab", CFBundlePackageType="XPC!", CFBundleVersion="1", LSMinimumSystemVersion="10.13", XPCService=dict(ProcessType="Interactive", ServiceType="Application"))))
PY
codesign --force --timestamp=none --options runtime --sign "$identity" --entitlements "$repo/Telegram-Mac/LottieRenderService/LottieRenderService.entitlements" "$service"
codesign --force --timestamp=none --options runtime --sign "$identity" "$app"
started="$(date '+%Y-%m-%d %H:%M:%S')"
status=0
"$app/Contents/MacOS/LottieBootstrapHost" "$label" "$repo/Resources/tgs/menu_bookmark.tgs" 2>&1 | tee "$scratch/host.txt" || status=$?
/usr/bin/log show --info --start "$started" --predicate 'process == "LottieBootstrapLab" AND eventMessage CONTAINS "bootstrap"' --style compact 2>/dev/null | tee "$scratch/log.txt" || true
if ! /usr/bin/grep -q "LottieRenderService: bootstrap dropped=1" "$scratch/log.txt"; then
    printf 'FAIL the service did not log "bootstrap dropped=1"\n'
    status=1
fi
exit "$status"
