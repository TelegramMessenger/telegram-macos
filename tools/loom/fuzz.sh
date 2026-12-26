#!/bin/bash
set -euo pipefail
unset CDPATH
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SECONDS_PER_TARGET="${1:-600}"
OUT="${2:-${TMPDIR:-/tmp}/loom-fuzz}"
SEED="${3:-$(date +%s)}"
if [[ -z "${LOOMC:-}" ]]; then
  sh "$ROOT/tools/loom/require-engine.sh" "$ROOT"
  swift build --package-path "$ROOT/packages/LoomTelegramCLI" -c release --product loomc-telegram >/dev/null
  LOOMC="$(swift build --package-path "$ROOT/packages/LoomTelegramCLI" -c release --show-bin-path)/loomc-telegram"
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
