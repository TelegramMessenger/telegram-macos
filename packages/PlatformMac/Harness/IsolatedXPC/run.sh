#!/bin/bash
set -euo pipefail
scratch="${1:?Provide a writable scratch directory, then optionally build or run}"
step="${2:-all}"
harness="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$harness/../../../.." && pwd)"
identity="${ISOLATED_XPC_SIGN_IDENTITY:--}"
options=(--force --timestamp=none --sign "$identity")
[[ "$identity" == "-" ]] || options+=(--options runtime)
mkdir -p "$scratch"
scratch="$(cd "$scratch" && pwd)"
app="$scratch/IsolatedXPCHarness.app"
if [[ "$step" != run ]]; then
build=(swift build -c release --package-path "$harness" --scratch-path "$scratch/build")
"${build[@]}"
bin="$("${build[@]}" --show-bin-path)"
services="$app/Contents/XPCServices"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks"
cp "$bin/Host" "$app/Contents/MacOS/Host"
find "$bin" -maxdepth 1 \( -name '*.dylib' -o -name '*.framework' \) -exec cp -R {} "$app/Contents/Frameworks/" \;
install_name_tool -add_rpath "@executable_path/../Frameworks" "$app/Contents/MacOS/Host"
plutil -create xml1 "$app/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string org.telegram.lab.isolatedxpc "$app/Contents/Info.plist"
plutil -insert CFBundleExecutable -string Host "$app/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app/Contents/Info.plist"
for name in CodeHighlightService AudioDecodeService LoomCompileService IsolatedFixtureHelper Unsandboxed; do
    source="$name"; settings="$name"
    case "$name" in IsolatedFixtureHelper|Unsandboxed) source=XPCFixtureHelper ;; esac
    [[ -d "$repo/Telegram-Mac/$name" ]] || settings=CodeHighlightService
    service="$services/$name.xpc"
    mkdir -p "$service/Contents/MacOS" "$service/Contents/Resources"
    cp "$bin/$source" "$service/Contents/MacOS/$name"
    install_name_tool -add_rpath "@executable_path/../../../../Frameworks" "$service/Contents/MacOS/$name"
    cp "$repo/Telegram-Mac/$settings/Info.plist" "$service/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string "org.telegram.lab.isolatedxpc.$name" "$service/Contents/Info.plist"
    plutil -replace CFBundleExecutable -string "$name" "$service/Contents/Info.plist"
    plutil -replace CFBundleName -string "$name" "$service/Contents/Info.plist"
    plutil -replace LSMinimumSystemVersion -string 10.13 "$service/Contents/Info.plist"
    entitlements=(--entitlements "$repo/Telegram-Mac/$settings/$settings.entitlements")
    [[ "$name" != Unsandboxed ]] || entitlements=()
    [[ "$name" != CodeHighlightService ]] || cp "$repo/submodules/libprisma/libprisma/grammars.dat" "$service/Contents/Resources/"
    [[ "$name" != LoomCompileService ]] || cp -R "$bin/LoomTelegram_LoomTelegram.bundle" "$bin/Loom_LoomCompiler.bundle" "$service/Contents/Resources/"
    codesign "${options[@]}" ${entitlements[@]+"${entitlements[@]}"} "$service"
done
find "$app/Contents/Frameworks" -mindepth 1 -maxdepth 1 -exec codesign "${options[@]}" {} \;
codesign "${options[@]}" "$app"
fi
[[ "$step" != build ]] || exit 0
private="$scratch/private.txt"
echo private > "$private"
rm -f "$scratch/port"
python3 -c 'import socket, time; s = socket.create_server(("127.0.0.1", 0)); print(s.getsockname()[1], flush=True); time.sleep(300)' > "$scratch/port" &
listener=$!
trap 'kill $listener 2>/dev/null || true' EXIT
until [[ -s "$scratch/port" ]]; do sleep 0.1; done
started="$(date '+%Y-%m-%d %H:%M:%S')"
status=0
if nm "$app/Contents/MacOS/Host" | grep -q CHTokenize; then echo "FAIL the host contains the tokenizer"; status=1; else echo "PASS the host has no tokenizer"; fi
"$app/Contents/MacOS/Host" "$private" "$(cat "$scratch/port")" || status=$?
drops="$(/usr/bin/log show --info --start "$started" --predicate 'process == "CodeHighlightService" AND eventMessage CONTAINS "bootstrap dropped=1"' --style compact 2>/dev/null | grep -c "remaining=0" || true)"
if [[ "$drops" -ge 2 ]]; then echo "PASS $drops highlighting helpers dropped the bootstrap port"; else echo "FAIL only $drops helpers dropped the bootstrap port"; status=1; fi
exit "$status"
