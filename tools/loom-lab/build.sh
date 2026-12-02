#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
sh "$root/tools/loom/require-engine.sh" "$root"
exec nice -n "${LAB_NICE:-10}" swift build -c "${LAB_CONFIG:-release}" -j "${LAB_JOBS:-4}" -Xswiftc -num-threads -Xswiftc 4 -Xswiftc -enable-testing -Xswiftc -DLOOM_DIAGNOSTICS --package-path "$here" --product LoomLab "$@"
