#!/bin/bash
set -euo pipefail
directory=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$directory/../../.." && pwd)
full=no
if [ "${1:-}" = "--full" ]; then full=yes; fi
work=$(mktemp -d "${TMPDIR:-/tmp}/webrtc-1013.XXXXXX")
trap 'rm -rf "$work"' EXIT
for header in core-xprojects/openssl/build/openssl/include core-xprojects/Mozjpeg/build core-xprojects/libvpx/build/libvpx/include core-xprojects/OpenH264/build/output/include/include core-xprojects/dav1d/build/dav1d/include core-xprojects/ffmpeg/build/ffmpeg/include; do
    if [ ! -d "$root/$header" ]; then
        echo "error: $header is missing; run scripts/configure_frameworks.sh first" >&2
        exit 1
    fi
done
mkdir -p "$work/opus"
ARCHS="arm64 x86_64" MACOSX_DEPLOYMENT_TARGET=10.13 bash "$root/core-xprojects/libopus/libopus/build.sh" - - "$work/opus/" > "$work/opus.log" 2>&1 || { tail -40 "$work/opus.log"; exit 1; }
opus="$work/opusbuild/libopus"
check_minimum() {
    local library="$1" arch="$2" expected="$3"
    local found
    found=$(otool -arch "$arch" -l "$library" | grep -A3 -E "LC_VERSION_MIN_MACOSX|LC_BUILD_VERSION" | awk '$1 == "version" || $1 == "minos" { print $2 }' | sort -u | tr '\n' ' ')
    echo "$(basename "$library") $arch: minimum macOS $found"
    [ "$found" = "$expected " ] || { echo "error: expected $expected" >&2; exit 1; }
}
check_minimum "$opus/lib/libopus.a" x86_64 10.13
check_minimum "$opus/lib/libopus.a" arm64 11.0
build="$work/tg_owt-x86_64"
mkdir -p "$build"
MACOSX_DEPLOYMENT_TARGET=10.13 cmake -S "$root/submodules/tg_owt" -B "$build" -G Ninja \
    -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET=10.13 -DCMAKE_EXPORT_COMPILE_COMMANDS=ON \
    -DTG_OWT_SPECIAL_TARGET=macstore -DCMAKE_BUILD_TYPE=Release -DNDEBUG=1 -DTG_OWT_BUILD_AUDIO_BACKENDS=ON \
    -DTG_OWT_LIBJPEG_INCLUDE_PATH="$root/core-xprojects/Mozjpeg/build" \
    -DTG_OWT_OPENSSL_INCLUDE_PATH="$root/core-xprojects/openssl/build/openssl/include" \
    -DTG_OWT_OPUS_INCLUDE_PATH="$opus/include/opus" \
    -DTG_OWT_LIBVPX_INCLUDE_PATH="$root/core-xprojects/libvpx/build/libvpx/include" \
    -DTG_OWT_OPENH264_INCLUDE_PATH="$root/core-xprojects/OpenH264/build/output/include/include" \
    -DTG_OWT_DAV1D_INCLUDE_PATH="$root/core-xprojects/dav1d/build/dav1d/include" \
    -DTG_OWT_FFMPEG_INCLUDE_PATH="$root/core-xprojects/ffmpeg/build/ffmpeg/include" > "$work/cmake.log" 2>&1 || { tail -40 "$work/cmake.log"; exit 1; }
python3 -I "$directory/availability.py" "$build"
if [ "$full" = yes ]; then
    ninja -C "$build" > "$work/ninja.log" 2>&1 || { grep -E "error:" "$work/ninja.log" | head -40; exit 1; }
    check_minimum "$build/libtg_owt.a" x86_64 10.13
fi
echo "WebRTC and libopus build for macOS 10.13"
