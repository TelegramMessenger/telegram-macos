#!/bin/bash
set -euo pipefail
scheme="${1:?pass an Xcode test scheme}"
shift
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
derived_data="$repo_root/.build"
if (( $# > 0 )); then
    arguments=("$@")
    for index in "${!arguments[@]}"; do
        if [[ "${arguments[$index]}" = "-derivedDataPath" ]] && (( index + 1 < ${#arguments[@]} )); then
            derived_data="${arguments[$((index + 1))]}"
        fi
    done
fi
products="$derived_data/Build/Products"
for argument in "$@"; do
    if [[ "$argument" = SYMROOT=* ]]; then
        products="${argument#SYMROOT=}"
    fi
done
export TEST_RUNNER_PACKAGE_RESOURCE_BUNDLE_PATH="${TEST_RUNNER_PACKAGE_RESOURCE_BUNDLE_PATH:-$products/Debug}"
flags=(-lbz2 -liconv)
for directory in \
    speech-native/build \
    libvpx/build/libvpx/lib ffmpeg/build/ffmpeg/lib libopus/build/libopus/lib \
    libwebp/build/libwebp/lib Mozjpeg/build openssl/build/openssl/lib \
    webrtc/build/webrtc OpenH264/build/output/lib dav1d/build/dav1d/lib tde2e/build/tde2e/lib
do
    for library in "$repo_root/core-xprojects/$directory"/*.a; do
        [[ -f "$library" ]] || { echo "Missing native libraries: $directory" >&2; exit 1; }
        flags+=("$library")
    done
done
cd "$repo_root"
exec /bin/bash "$repo_root/scripts/xcodebuild-test-with-metallibs.sh" \
    -workspace Telegram-Mac.xcworkspace \
    -scheme "$scheme" \
    -destination 'platform=macOS,arch=arm64' \
    "OTHER_LDFLAGS=\$(inherited) ${flags[*]}" \
    "$@"
