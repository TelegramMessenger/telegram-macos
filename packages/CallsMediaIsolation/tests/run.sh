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
    -framework Foundation -framework IOSurface -framework CoreVideo \
    -o "$output/transport-tests"
xcrun clang++ -std=c++20 -O2 -Wall -Wextra -Werror "$directory/reconnect_tests.cpp" -o "$output/reconnect-tests"
suites=("$output/transport-tests" "$output/reconnect-tests")
webrtc="$root/core-xprojects/webrtc/build/webrtc/libmac_framework_objc_static.a"
opus="$root/core-xprojects/libopus/build/libopus/lib/libopus.a"
if [[ -f "$webrtc" && -f "$opus" ]]; then
    owt="$root/submodules/tg_owt/src"
    headers=(-I"$package/include" -I"$package/audio" -I"$owt" -I"$owt/third_party/abseil-cpp" -I"$root/core-xprojects/libopus/build/libopus/include/opus")
    defines=(-DWEBRTC_POSIX=1 -DWEBRTC_MAC=1 -DNDEBUG=1)
    xcrun clang++ -std=c++20 -O2 -w "${defines[@]}" -DHAVE_SCTP -DABSL_ALLOCATOR_NOTHROW=1 -DWEBRTC_APM_DEBUG_DUMP=0 -DWEBRTC_LIBRARY_IMPL -DWEBRTC_NON_STATIC_TRACE_EVENT_HANDLERS=1 \
        -I"$owt" -I"$owt/third_party/abseil-cpp" -c "$owt/modules/audio_coding/neteq/neteq_impl.cc" -o "$output/neteq_impl.o"
    xcrun clang++ -std=c++20 -O2 -fobjc-arc -Wno-deprecated-builtins "${defines[@]}" -DCALLS_REMOTE_AUDIO_LAB=1 "${headers[@]}" \
        "$directory/audio_tests.mm" "$package/audio/Proxy.mm" "$package/audio/XpcTransport.mm" "$package/audio/Playout.mm" "$package/audio/Mixer.mm" \
        "$output/neteq_impl.o" "$webrtc" "$opus" \
        -framework Foundation -framework AppKit -framework AudioToolbox -framework CoreAudio -framework CoreMedia -framework CoreVideo -framework VideoToolbox \
        -framework AVFoundation -framework Metal -framework MetalKit -framework QuartzCore -framework IOSurface -framework Security -framework SystemConfiguration \
        -framework CoreGraphics -framework ApplicationServices -framework IOKit -Wl,-dead_strip -o "$output/audio-tests"
    suites+=("$output/audio-tests")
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
