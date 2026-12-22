#!/bin/bash
set -euo pipefail

tag="${1:?usage: loom-update.sh <Beta|Stable|Appstore|Alpha>}"
flavour=$(printf '%s' "$tag" | tr '[:upper:]' '[:lower:]')

if [ -n "${SHIP_GATE:-}" ] && [ -z "${TELEGRAM_BUILD_LOCK_HELD:-}" ]; then
    gate=0
    python3 -I ./buildbox/ship-gate.py decide loom || gate=$?
    [ "$gate" = 10 ] && exit 0
    [ "$gate" = 0 ] || exit "$gate"
fi

lock="$HOME/telegram-build.lock"
if [ -z "${TELEGRAM_BUILD_LOCK_HELD:-}" ]; then
    if ! lockf -k -t 0 "$lock" true 2>/dev/null; then
        echo "Another Telegram build is running on this machine, waiting for it: $(cat "$lock.owner" 2>/dev/null)"
    fi
    export TELEGRAM_BUILD_LOCK_HELD=1
    exec lockf -k -t 10800 "$lock" bash "$0" "$@"
fi
echo "job ${CI_JOB_ID:-manual} loom update $tag $(git rev-parse --short HEAD) since $(date -u '+%Y-%m-%d %H:%M:%S UTC')" > "$lock.owner"

export CI_BUILD_LOG_DIR="$PWD/.ci-build-logs/${CI_JOB_ID:-manual}"
mkdir -p "$CI_BUILD_LOG_DIR"
export LOOM_PUBLISH_OUT="$CI_BUILD_LOG_DIR/loom"
export TELEGRAM_BUILD_ROOT="${TELEGRAM_BUILD_ROOT:-$HOME/loom-ci}"

status=0
bash ./buildbox/loom-publish.sh "$flavour" "${LOOM_UPDATE_BUILD:-}" || status=$?
if [ "$status" != 0 ]; then
    exit "$status"
fi
if [ -n "${SHIP_GATE:-}" ] && [ "${LOOM_PUBLISH_DRY_RUN:-0}" != 1 ]; then
    python3 -I ./buildbox/ship-gate.py record loom \
        || echo "warning: the Loom update is published but its commit was not recorded, so the next push publishes it again"
fi
