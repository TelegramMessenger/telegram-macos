#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")"
TOTAL="${1:-2400}"
NAME=ImageDecodeXPC
WORK="${FUZZ_WORK:-/private/tmp/claude-501/-Users-renoir-projects-Telegram-telegrammacos/ff02c90a-7a68-46ae-a102-16ee5142d074/scratchpad/fuzz/$NAME}"
BIN="$(swift build -c debug --product ImageDecodeFuzz -Xswiftc -sanitize=address --show-bin-path)/ImageDecodeFuzz"
mkdir -p "$WORK/seeds" "$WORK/findings"
if [ -z "$(ls -A "$WORK/seeds" 2>/dev/null)" ]; then "$BIN" --make-seeds "$WORK/seeds" "$WORK/assets"; fi
END=$(( $(date +%s) + TOTAL ))
while [ "$(date +%s)" -lt "$END" ]; do
  LEFT=$(( END - $(date +%s) ))
  ASAN_OPTIONS=detect_leaks=0:allocator_may_return_null=1:max_allocation_size_mb=2048 nice -n 10 "$BIN" --seconds "$LEFT" --seed "$RANDOM$RANDOM" --out "$WORK/findings" --max-len 262144 "$WORK/seeds" 2>> "$WORK/log.txt"
  [ $? -eq 0 ] && break
done
