#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/../../.." && pwd)"
derived_data="$repo_root/.build"
arguments=("$@")
for index in "${!arguments[@]}"; do
    if [[ "${arguments[$index]}" = "-derivedDataPath" ]] && (( index + 1 < ${#arguments[@]} )); then
        derived_data="${arguments[$((index + 1))]}"
    fi
done
speech="$derived_data/on-device-speech"
/bin/bash "$repo_root/scripts/build-on-device-speech.sh" "$speech" arm64
flags=(-lbz2 -liconv "$(cd "$speech" && pwd)/libtelegram_speech.a")
for directory in \
    libvpx/build/libvpx/lib ffmpeg/build/ffmpeg/lib libopus/build/libopus/lib \
    libwebp/build/libwebp/lib Mozjpeg/build openssl/build/openssl/lib \
    webrtc/build/webrtc OpenH264/build/output/lib dav1d/build/dav1d/lib tde2e/build/tde2e/lib
do
    for library in "$repo_root/core-xprojects/$directory"/*.a; do
        [[ -f "$library" ]] || { echo "Missing native libraries: $directory" >&2; exit 1; }
        flags+=("$library")
    done
done
plugin_flags=(-skipPackagePluginValidation)
for argument in "$@"; do
    if [[ "$argument" = "-skipPackagePluginValidation" ]]; then
        plugin_flags=()
        break
    fi
done
cd "$repo_root"
exec xcodebuild test ${plugin_flags[@]+"${plugin_flags[@]}"} -workspace Telegram-Mac.xcworkspace -scheme StoriesUITests -destination 'platform=macOS,arch=arm64' "OTHER_LDFLAGS=\$(inherited) ${flags[*]}" "$@"
