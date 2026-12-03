#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/media-transport.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
clang -std=c11 -Wall -Wextra -Werror -fsanitize=address,undefined -I "$root/packages/MediaDecodeXPC/Sources/MediaDecodeTransport/include" "$root/tools/tests/media-transport.c" "$root/packages/MediaDecodeXPC/Sources/MediaDecodeTransport/MediaDecodeTransport.c" -o "$scratch/test"
"$scratch/test"
