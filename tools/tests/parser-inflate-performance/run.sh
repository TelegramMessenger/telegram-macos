#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
scratch=${INFLATE_PERF_SCRATCH:-$(mktemp -d /tmp/parser-inflate-performance.XXXXXX)}
mkdir -p "$scratch/clang"
clang -O2 -fobjc-arc -c "$root/packages/GZIP/Sources/GZIP/GZip.m" -o "$scratch/GZip.o"
swiftc -O -module-cache-path "$scratch/clang" -import-objc-header "$root/packages/GZIP/Sources/GZIP/GZip.h" "$root/tools/tests/parser-inflate-performance/main.swift" "$root/tools/agent-harness/Sources/HarnessCore/DuckRender/DuckRig.swift" "$root/packages/LottiePlayer/Sources/LottiePlayer/LottieFrameCodec.swift" "$scratch/GZip.o" -lz -o "$scratch/inflate-performance"
"$scratch/inflate-performance" "$root"
