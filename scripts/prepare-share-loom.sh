#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
compiler="$(tools/loom/loom --print-bin-path)"
for source in TelegramShare/Loom/share.extension.*.loom; do
    [[ $source == *.test.loom ]] && continue
    "$compiler" "$source" --host-prelude -o "${source}b"
done
