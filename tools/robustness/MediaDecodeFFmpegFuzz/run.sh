#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")"
TOTAL="${1:-2400}"
WORK="${FUZZ_WORK:-/private/tmp/claude-501/-Users-renoir-projects-Telegram-telegrammacos/ff02c90a-7a68-46ae-a102-16ee5142d074/scratchpad/fuzz/MediaDecodeFFmpeg}"
BIN="${FUZZ_BUILD:-$PWD/.build}/fuzz_ffmpeg"
SEEDS="${FUZZ_SEEDS:-/private/tmp/claude-501/-Users-renoir-projects-Telegram-telegrammacos/ff02c90a-7a68-46ae-a102-16ee5142d074/scratchpad/fuzz/MediaDecodeXPC/assets}"
mkdir -p "$WORK/seeds" "$WORK/findings"
if [ -z "$(ls -A "$WORK/seeds" 2>/dev/null)" ]; then
  for f in "$SEEDS"/*; do
    [ -f "$f" ] || continue
    for mode in 0 1 4 5; do (printf "\\x0$mode"; cat "$f") > "$WORK/seeds/$(basename "$f").$mode"; done
  done
fi
END=$(( $(date +%s) + TOTAL ))
while [ "$(date +%s)" -lt "$END" ]; do
  LEFT=$(( END - $(date +%s) ))
  ASAN_OPTIONS=detect_leaks=0:allocator_may_return_null=1 UBSAN_OPTIONS=print_stacktrace=1 nice -n 10 "$BIN" --seconds "$LEFT" --seed "$RANDOM$RANDOM" --out "$WORK/findings" --max-len 262144 "$WORK/seeds" 2> >(grep -a --line-buffered -E '^(fuzz|FUZZ-FINDING|==|SUMMARY|.*runtime error|.*AddressSanitizer)' >> "$WORK/log.txt")
  [ $? -eq 0 ] && break
done
