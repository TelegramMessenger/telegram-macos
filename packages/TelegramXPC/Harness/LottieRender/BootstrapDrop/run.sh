#!/bin/bash
set -euo pipefail
scratch="${1:?Provide a writable scratch directory, then optionally build or run}"
step="${2:-all}"
harness="$(cd "$(dirname "$0")" && pwd)"
package="$(cd "$harness/../../.." && pwd)"
repo="$(cd "$package/../.." && pwd)"
identity="${BOOTSTRAP_LAB_SIGN_IDENTITY:--}"
mkdir -p "$scratch"
scratch="$(cd "$scratch" && pwd)"
app="$scratch/LottieBootstrapLab.app"
service="$app/Contents/XPCServices/LottieBootstrapLab.xpc"
if [[ "$step" != run ]]; then
label="org.telegram.lab.bootstrapprobe.lottie.$(date +%s).$RANDOM"
mkdir -p "$scratch/pkg/Service" "$scratch/pkg/Host"
cp "$repo/Telegram-Mac/LottieRenderService/main.swift" "$scratch/pkg/Service/main.swift"
cp "$harness/Host.swift" "$scratch/pkg/Host/main.swift"
cat > "$scratch/pkg/Package.swift" <<MANIFEST
// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "LottieBootstrapLab",
    platforms: [.macOS(.v10_13)],
    dependencies: [
        .package(name: "PlatformMac", path: "$repo/packages/PlatformMac"),
        .package(name: "PlatformServices", path: "$repo/packages/PlatformServices"),
        .package(name: "TelegramXPC", path: "$package"),
    ],
    targets: [
        .executableTarget(name: "LottieBootstrapLab", dependencies: [.product(name: "LottieRenderServer", package: "TelegramXPC")], path: "Service"),
        .executableTarget(name: "LottieBootstrapHost", dependencies: [
            .product(name: "IsolatedXPC", package: "PlatformMac"),
            .product(name: "LottieRenderCore", package: "TelegramXPC"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ], path: "Host"),
    ]
)
MANIFEST
export CLANG_MODULE_CACHE_PATH="$scratch/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch/clang"
swift build --package-path "$scratch/pkg" --scratch-path "$scratch/build" --disable-sandbox -Xlinker "$repo/core-xprojects/tlottie/build/libtlottie.a" -c debug
bin="$(swift build --package-path "$scratch/pkg" --scratch-path "$scratch/build" --disable-sandbox -Xlinker "$repo/core-xprojects/tlottie/build/libtlottie.a" -c debug --show-bin-path)"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$service/Contents/MacOS"
cp "$bin/LottieBootstrapHost" "$app/Contents/MacOS/LottieBootstrapHost"
cp "$bin/LottieBootstrapLab" "$service/Contents/MacOS/LottieBootstrapLab"
find "$bin" -maxdepth 1 -name '*.dylib' -exec cp {} "$app/Contents/Frameworks/" \;
install_name_tool -add_rpath "@executable_path/../Frameworks" "$app/Contents/MacOS/LottieBootstrapHost"
install_name_tool -add_rpath "@executable_path/../../../../Frameworks" "$service/Contents/MacOS/LottieBootstrapLab"
cp "$repo/Resources/tgs/menu_bookmark.tgs" "$scratch/"
python3 -I - "$app" "$service" "$label" <<'PY'
import plistlib
import sys
from pathlib import Path
app, service = map(Path, sys.argv[1:3])
label = sys.argv[3]
(app / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier=label + ".host", CFBundleName="LottieBootstrapLab Host", CFBundleExecutable="LottieBootstrapHost", CFBundlePackageType="APPL", CFBundleVersion="1", LSMinimumSystemVersion="10.13")))
(service / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier=label, CFBundleName="LottieBootstrapLab Probe", CFBundleExecutable="LottieBootstrapLab", CFBundlePackageType="XPC!", CFBundleVersion="1", LSMinimumSystemVersion="10.13", XPCService=dict(ProcessType="Interactive", ServiceType="Application"))))
PY
options=(--force --timestamp=none --sign "$identity")
[[ "$identity" == "-" ]] || options+=(--options runtime)
find "$app/Contents/Frameworks" -name '*.dylib' -exec codesign "${options[@]}" {} \;
codesign "${options[@]}" --entitlements "$repo/Telegram-Mac/LottieRenderService/LottieRenderService.entitlements" "$service"
codesign "${options[@]}" "$app"
fi
[[ "$step" != build ]] || exit 0
label="$(plutil -extract CFBundleIdentifier raw "$service/Contents/Info.plist")"
started="$(date '+%Y-%m-%d %H:%M:%S')"
status=0
"$app/Contents/MacOS/LottieBootstrapHost" "$label" "$scratch/menu_bookmark.tgs" 2>&1 | tee "$scratch/host.txt" || status=$?
/usr/bin/log show --info --start "$started" --predicate 'process == "LottieBootstrapLab" AND eventMessage CONTAINS "bootstrap"' --style compact 2>/dev/null | tee "$scratch/log.txt" || true
if ! /usr/bin/grep -q "LottieRenderService: bootstrap dropped=1" "$scratch/log.txt"; then
    printf 'FAIL the service did not log "bootstrap dropped=1"\n'
    status=1
fi
exit "$status"
