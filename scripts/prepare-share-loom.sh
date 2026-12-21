#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
compiler="$(tools/loom/loom --print-bin-path)"
for source in TelegramShare/Loom/share.extension.*.loom; do
    "$compiler" "$source" --host-prelude -o "${source}b"
done
