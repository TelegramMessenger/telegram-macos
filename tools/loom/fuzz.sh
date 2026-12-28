#!/bin/bash
set -euo pipefail
unset CDPATH
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SECONDS_PER_TARGET="${1:-600}"
OUT="${2:-${TMPDIR:-/tmp}/loom-fuzz}"
SEED="${3:-$(date +%s)}"
if [[ -z "${LOOMC:-}" ]]; then
  LOOMC="$ROOT/tools/loom/loom"
  "$LOOMC" fuzz-input json 7 0 1 >/dev/null
fi
cd "$ROOT"
mkdir -p "$OUT"
targets=(compiler runtime json regex date)
pids=()
for target in "${targets[@]}"; do
  "$LOOMC" fuzz --seconds "$SECONDS_PER_TARGET" --seed "$SEED" --targets "$target" --out "$OUT/$target" --repo "$ROOT" > "$OUT/$target.log" 2>&1 &
  pids+=("$!")
done
status=0
for pid in "${pids[@]}"; do
  wait "$pid" || status=1
done
for target in "${targets[@]}"; do cat "$OUT/$target.log"; done
exit "$status"
