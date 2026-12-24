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
build=(swift build -c release --package-path "$harness" --scratch-path "$scratch/build" -Xlinker "$repo/core-xprojects/tlottie/build/libtlottie.a")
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
for name in CodeHighlightService AudioDecodeService LoomCompileService LoomAssetService LoomCMSVerifier ModelPreviewService LiveCaptionsService LottieRenderService ImageDecodeService MediaDecodeService MediaDecodeStandbyService DocumentService DocumentFastService DocumentRecognitionService WidgetService IsolatedFixtureHelper Unsandboxed; do
    source="$name"; settings="$name"
    case "$name" in IsolatedFixtureHelper|Unsandboxed) source=XPCFixtureHelper ;; esac
    [[ -d "$repo/Telegram-Mac/$name" ]] || settings=CodeHighlightService
    service="$services/$name.xpc"
    mkdir -p "$service/Contents/MacOS" "$service/Contents/Resources"
    cp "$bin/$source" "$service/Contents/MacOS/$name"
    install_name_tool -add_rpath "@executable_path/../../../../Frameworks" "$service/Contents/MacOS/$name"
    info="$repo/Telegram-Mac/$settings/Info.plist"
    [[ -f "$info" ]] || info="$repo/Telegram-Mac/DocumentService/Info.plist"
    cp "$info" "$service/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string "org.telegram.lab.isolatedxpc.$name" "$service/Contents/Info.plist"
    plutil -replace CFBundleExecutable -string "$name" "$service/Contents/Info.plist"
    plutil -replace CFBundleName -string "$name" "$service/Contents/Info.plist"
    plutil -replace LSMinimumSystemVersion -string 10.13 "$service/Contents/Info.plist"
    entitlements=(--entitlements "$repo/Telegram-Mac/$settings/$settings.entitlements")
    [[ "$name" != Unsandboxed ]] || entitlements=()
    [[ "$name" != CodeHighlightService ]] || cp "$repo/submodules/libprisma/libprisma/grammars.dat" "$service/Contents/Resources/"
    [[ "$name" != LoomCompileService ]] || cp -R "$bin/LoomTelegram_LoomTelegram.bundle" "$bin/Loom_LoomCompiler.bundle" "$service/Contents/Resources/"
    [[ "$name" != WidgetService ]] || cp -R "$bin/WidgetSandbox_WidgetSandboxResources.bundle" "$service/Contents/Resources/"
    codesign "${options[@]}" ${entitlements[@]+"${entitlements[@]}"} "$service"
done
mkdir -p "$app/Contents/Resources"
cp "$repo/Resources/tgs/menu_bookmark.tgs" "$repo/tools/tests/video-playback/fixtures/"{h264,hevc,av1}.mp4 "$repo/packages/PlatformMac/Tests/PlatformMacTests/AudioFixtures/artist-only.m4a" "$app/Contents/Resources/"
for model in en-ru-uk.tzf silero_vad.onnx; do gunzip -c "$repo/submodules/tinyasr/models/$model.gz" > "$app/Contents/Resources/$model"; done
find "$app/Contents/Frameworks" -mindepth 1 -maxdepth 1 -exec codesign "${options[@]}" {} \;
codesign "${options[@]}" "$app"
fi
[[ "$step" != build ]] || exit 0
private="$scratch/private.txt"
echo private > "$private"
signer="$scratch/signer"
rm -rf "$signer"
mkdir "$signer"
head -c 32 /dev/urandom > "$signer/digest"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=Harness -keyout "$signer/key.pem" -out "$signer/cert.pem" 2>/dev/null
/usr/bin/openssl x509 -in "$signer/cert.pem" -outform DER -out "$signer/cert.der"
/usr/bin/openssl cms -sign -binary -nodetach -md sha256 -in "$signer/digest" -signer "$signer/cert.pem" -inkey "$signer/key.pem" -outform DER -out "$signer/signature.cms"
say -o "$signer/speech.wav" --file-format=WAVE --data-format=LEF32@16000 "Good morning everyone. Today we are going to talk about the weather."
rm -f "$scratch/port"
python3 -c 'import socket, time; s = socket.create_server(("127.0.0.1", 0)); print(s.getsockname()[1], flush=True); time.sleep(300)' > "$scratch/port" &
listener=$!
trap 'kill $listener 2>/dev/null || true' EXIT
until [[ -s "$scratch/port" ]]; do sleep 0.1; done
started="$(date '+%Y-%m-%d %H:%M:%S')"
status=0
if nm "$app/Contents/MacOS/Host" | grep -q CHTokenize; then echo "FAIL the host contains the tokenizer"; status=1; else echo "PASS the host has no tokenizer"; fi
"$app/Contents/MacOS/Host" "$private" "$(cat "$scratch/port")" "$signer" || status=$?
for name in CodeHighlightService LottieRenderService; do
    drops="$(/usr/bin/log show --info --start "$started" --predicate "process == \"$name\" AND eventMessage CONTAINS \"bootstrap dropped=1\"" --style compact 2>/dev/null | grep -c "remaining=0" || true)"
    if [[ "$drops" -ge 2 ]]; then echo "PASS $drops $name helpers dropped the bootstrap port"; else echo "FAIL only $drops $name helpers dropped the bootstrap port"; status=1; fi
done
exit "$status"
