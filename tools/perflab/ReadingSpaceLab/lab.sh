#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")"
WORK="${READING_SPACE_LAB_WORK:-${TMPDIR:-/tmp}/reading-space-lab}"
./run.sh --build-only >/dev/null 2>&1 || true
BIN="$(swift build -c release --package-path "$WORK" --show-bin-path)/ReadingSpaceLab"
lldb --batch -o "run $*" -o "thread backtrace" "$BIN" 2>&1 | grep -v -E '^\(lldb\)|^Current executable|^Process [0-9]+ (launched|exited)|^target create'
