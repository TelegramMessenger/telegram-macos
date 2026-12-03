#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
sh "$root/tools/loom/require-engine.sh" "$root"
export LOOM_BENCH="${LOOM_BENCH:-1}"

if ! xcrun -sdk macosx metal --version >/dev/null 2>&1; then
    printf '%s\n' 'screen-lab: Metal compiler unavailable. Install and select the Xcode Metal toolchain to build shaders for recording.' >&2
    exit 1
fi

/bin/bash "$root/scripts/build-on-device-speech.sh" "$here/.build/on-device-speech" "$(uname -m)"

build_args=(-c release -j "${LAB_JOBS:-4}" --package-path "$here" --multiroot-data-file "$here/Roots.xcworkspace" --product screen-lab "$@")
nice -n "${LAB_NICE:-10}" swift build "${build_args[@]}"
bin_path="$(nice -n "${LAB_NICE:-10}" swift build "${build_args[@]}" --show-bin-path)"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun -sdk macosx metal -mmacosx-version-min=10.15 -c "$root/submodules/telegram-ios/submodules/MetalEngine/Sources/MetalEngineShaders.metal" -o "$tmp/MetalEngineShaders.air"
xcrun -sdk macosx metallib "$tmp/MetalEngineShaders.air" -o "$bin_path/MetalEngine_MetalEngine.bundle/Contents/Resources/default.metallib"
cp "$root/Resources/data/currencies.json" "$bin_path/currencies.json"
