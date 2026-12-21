#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/media-transport.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
transport="$root/packages/MediaDecodeXPC/Sources/MediaDecodeTransport"
memory="$root/packages/BoundedInflate/Sources/BoundedMemoryNative"
flags=(-Wall -Wextra -Werror -fsanitize=address,undefined -I "$transport/include" -I "$memory/include")
clang -std=c11 "${flags[@]}" -c "$root/tools/tests/media-transport.c" -o "$scratch/test.o"
clang -std=c11 "${flags[@]}" -c "$transport/MediaDecodeTransport.c" -o "$scratch/transport.o"
clang -fobjc-arc "${flags[@]}" -c "$transport/MediaDecodeData.m" -o "$scratch/data.o"
clang -fobjc-arc "${flags[@]}" -c "$memory/BoundedMemoryNative.m" -o "$scratch/memory.o"
clang -fsanitize=address,undefined "$scratch/test.o" "$scratch/transport.o" "$scratch/data.o" "$scratch/memory.o" -framework IOSurface -framework CoreFoundation -framework Foundation -framework CoreVideo -framework CoreGraphics -framework Accelerate -o "$scratch/test"
"$scratch/test"
