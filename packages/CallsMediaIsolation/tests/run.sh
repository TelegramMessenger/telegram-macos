#!/bin/bash
set -euo pipefail
directory=$(cd "$(dirname "$0")" && pwd)
package="$directory/.."
root=$(cd "$package/../.." && pwd)
output=$(mktemp -d "${TMPDIR:-/tmp}/calls-transport.XXXXXX")
trap 'rm -rf "$output"' EXIT
xcrun clang++ -std=c++20 -O2 -Wall -Wextra -Werror -fobjc-arc \
    -I"$directory/../include" "$directory/transport_tests.mm" \
    "$directory/../src/CallsMediaTransport.mm" \
    -framework Foundation -framework IOSurface \
    -o "$output/transport-tests"
xcrun clang++ -std=c++20 -O2 -Wall -Wextra -Werror "$directory/reconnect_tests.cpp" -o "$output/reconnect-tests"
suites=("$output/transport-tests" "$output/reconnect-tests")
webrtc="$root/core-xprojects/webrtc/build/webrtc/libmac_framework_objc_static.a"
opus="$root/core-xprojects/libopus/build/libopus/lib/libopus.a"
if [[ -f "$webrtc" && -f "$opus" ]]; then
    owt="$root/submodules/tg_owt/src"
    headers=(-I"$package/include" -I"$package/audio" -I"$root/submodules/tg_owt/deps/libyuv" -I"$root/submodules/tg_owt/deps/libsrtp" -I"$owt" -I"$root/submodules/tg_owt/deps/abseil-cpp" -I"$root/core-xprojects/libopus/build/libopus/include/opus" -I"$root/core-xprojects/libopus/build/libopus/webrtc")
    define_list=$(python3 -I "$directory/webrtc_defines.py" "$root")
    read -r -a defines <<< "$define_list"
    xcrun clang++ -std=c++20 -O2 -fobjc-arc -Wno-deprecated-builtins "${defines[@]}" -DCALLS_REMOTE_AUDIO_LAB=1 "${headers[@]}" \
        "$directory/audio_tests.mm" "$package/audio/Proxy.cpp" "$package/audio/MailboxTransport.cpp" "$package/audio/XpcTransport.mm" "$package/audio/Playout.cpp" "$package/audio/Mixer.cpp" \
        "$webrtc" "$opus" \
        -framework Foundation -framework AppKit -framework AudioToolbox -framework CoreAudio -framework CoreMedia -framework CoreVideo -framework VideoToolbox \
        -framework AVFoundation -framework Metal -framework MetalKit -framework QuartzCore -framework IOSurface -framework Security -framework SystemConfiguration \
        -framework CoreGraphics -framework ApplicationServices -framework IOKit -Wl,-dead_strip -o "$output/audio-tests"
    suites+=("$output/audio-tests")
    for helper in "$package/remote/Service.mm" "$package/service/MediaHelper.mm" "$package/remote/SoftwareDecoder.cpp"; do
        xcrun clang++ -x objective-c++ -std=c++20 -fobjc-arc -fsyntax-only -w "${defines[@]}" -DCALLS_REMOTE_VIDEO_SERVICE=1 -DRTC_ENABLE_VP9=1 "${headers[@]}" "$helper"
    done
    tarball="$root/submodules/telegram-ios/third-party/opus/opus-1.6.1.tar.gz"
    if [[ -z "${OPUS_DNN_WEIGHTS:-}" && -f "$tarball" ]]; then
        mkdir -p "$output/opus"
        tar -xzf "$tarball" -C "$output/opus"
        source="$output/opus/opus-1.6.1"
        xcrun clang -O1 -w -DENABLE_DRED -I"$source/include" -I"$source/celt" -I"$source/silk" -I"$source/dnn" \
            "$source/dnn/write_lpcnet_weights.c" "$source/dnn/parse_lpcnet_weights.c" -lm -o "$output/opus/write-weights"
        (cd "$output/opus" && ./write-weights)
        export OPUS_DNN_WEIGHTS="$output/opus/weights_blob.bin"
    fi
else
    echo "SKIP audio suite: build WebRTC and libopus in core-xprojects first"
fi
python3 - "${suites[@]}" <<'PY'
import os
import signal
import subprocess
import sys

result = 0
for suite in sys.argv[1:]:
    process = subprocess.Popen([suite], start_new_session=True)
    try:
        status = process.wait(timeout=30)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        process.wait()
        print(f"FAIL {os.path.basename(suite)} exceeded 30 seconds; process group terminated", file=sys.stderr)
        status = 124
    result = result or status
raise SystemExit(result)
PY
