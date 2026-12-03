#!/bin/bash
set -euo pipefail
scratch="${1:?Provide a writable scratch directory}"
shift
package_dir="$(cd "$(dirname "$0")" && pwd)"
local_mode=false
for argument in "$@"; do
    if [[ "$argument" == "--anonymous" || "$argument" == "--local" ]]; then local_mode=true; fi
done
if [[ "$local_mode" != true ]]; then
    printf 'Signed IOSurface measurements use tools/tests/image-service-lab/run.sh SCRATCH FIXTURES --samples 50 --assert-budgets with IMAGE_LAB_SIGN_IDENTITY set.\n' >&2
    printf 'This synthetic bench requires --anonymous or --local and never signs an AppKit host as a service.\n' >&2
    exit 2
fi
mkdir -p "$scratch"
scratch="$(cd "$scratch" && pwd)"
export CLANG_MODULE_CACHE_PATH="$scratch/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch/clang"
swift build --package-path "$package_dir" --scratch-path "$scratch/build" --disable-sandbox -c release -debug-info-format none --product ImageDecodeBenchmark
bin_dir="$(swift build --package-path "$package_dir" --scratch-path "$scratch/build" --disable-sandbox -c release --show-bin-path)"
"$bin_dir/ImageDecodeBenchmark" "$@"
