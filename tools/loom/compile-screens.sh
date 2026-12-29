#!/bin/bash
# Compiles every packages/*/Sources/*/Loom folder with loom-screens, the tool behind the LoomScreensPlugin build step, into a scratch folder (default $TMPDIR/loom-screens); the bytecode is a build product and never lands in the tree.
set -euo pipefail
unset CDPATH
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:-${TMPDIR:-/tmp}/loom-screens}"
sh "$ROOT/tools/loom/require-engine.sh" "$ROOT"
cd "$ROOT/packages/LoomTelegram"
if [[ -z "${LOOM_SCREENS:-}" ]]; then
  nice -n 10 swift build -j 4 -q -c release --product loom-screens -Xswiftc -num-threads -Xswiftc 4
  LOOM_SCREENS="$(swift build -c release --show-bin-path)/loom-screens"
fi
cd "$ROOT"
status=0
folders_per_batch=4
set --
for dir in "$ROOT"/packages/*/Sources/Loom "$ROOT"/packages/*/Sources/*/Loom; do
  [[ -d "$dir" ]] || continue
  rel="${dir#"$ROOT"/packages/}"
  set -- "$@" "$dir" "$OUT/$rel" "$OUT/.cache/${rel//\//_}"
  if (( $# == 3 * folders_per_batch )); then
    "$LOOM_SCREENS" --batch "$@" || status=1
    set --
  fi
done
if (( $# )); then "$LOOM_SCREENS" --batch "$@" || status=1; fi
exit "$status"
