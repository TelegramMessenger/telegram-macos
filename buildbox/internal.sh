#!/bin/bash
set -euo pipefail

DEPLOY_DIR="${TELEGRAM_DEPLOY_DIR:-$PWD/../deploy}"
export PATH="$PATH:$DEPLOY_DIR"
if [ -n "${TELEGRAM_FEED_CHANNEL:-}" ]; then
    export PATH="$DEPLOY_DIR:$PATH"
fi
export PATH="$PATH:$HOME/.fastlane/bin"
export PATH="$PATH:/opt/homebrew/bin"



tag="$1"
BUILD_OUTPUT="${TELEGRAM_BUILD_ROOT:-$HOME}/build-$tag"
export TELEGRAM_CACHE_NAMESPACE="${TELEGRAM_CACHE_NAMESPACE:-${tag}${TELEGRAM_EXTRA_CONDITION:+-$TELEGRAM_EXTRA_CONDITION}}"

if [ -n "${SHIP_GATE:-}" ] && [ -z "${TELEGRAM_BUILD_LOCK_HELD:-}" ]; then
    gate=0
    python3 -I ./buildbox/ship-gate.py decide "$SHIP_GATE" || gate=$?
    if [ "$gate" = 10 ]; then
        bash ./buildbox/preserve-symbols.sh skipped "$BUILD_OUTPUT" "$PWD" "$tag"
        exit 0
    fi
    [ "$gate" = 0 ] || exit "$gate"
    BETA_NOTES_SINCE=$(python3 -I ./buildbox/ship-gate.py base "$SHIP_GATE")
    export BETA_NOTES_SINCE
fi

python3 ./buildbox/check-update-signing.py "$tag" Telegram-Mac/Info.plist "$DEPLOY_DIR"

lock="$HOME/telegram-build.lock"
if [ -z "${TELEGRAM_BUILD_LOCK_HELD:-}" ]; then
    if ! lockf -k -t 0 "$lock" true 2>/dev/null; then
        echo "Another Telegram build is running on this machine, waiting for it: $(cat "$lock.owner" 2>/dev/null)"
    fi
    export TELEGRAM_BUILD_LOCK_HELD=1
    exec lockf -k -t 10800 "$lock" bash "$0" "$@"
fi
echo "job ${CI_JOB_ID:-manual} $tag $(git rev-parse --short HEAD) since $(date -u '+%Y-%m-%d %H:%M:%S UTC')" > "$lock.owner"

export CI_BUILD_LOG_DIR="$PWD/.ci-build-logs/${CI_JOB_ID:-manual}"
mkdir -p "$CI_BUILD_LOG_DIR"
export BUILD_TIMING_LOG="$CI_BUILD_LOG_DIR/timings.tsv"
printf 'stage\tseconds\texit_code\n' > "$BUILD_TIMING_LOG"

sh ./buildbox/stop-leftover-builds.sh
sh ./scripts/time-step.sh free-disk bash ./buildbox/free-disk.sh
if [ "${CI:-}" = true ]; then
    trap 'sh ./scripts/time-step.sh free-disk-after bash ./buildbox/free-disk.sh --best-effort || true' EXIT
fi

case "$tag" in
    Beta|Stable) export TELEGRAM_DEFER_SYMBOLS=1 ;;
esac
sh ./scripts/time-step.sh build bash ./buildbox/build-mac.sh "$tag"
sh ./scripts/time-step.sh verify sh ./buildbox/verify-build.sh "$BUILD_OUTPUT" "$PWD"
python3 ./buildbox/check-update-signing.py "$tag" "$BUILD_OUTPUT/Telegram.app/Contents/Info.plist" "$DEPLOY_DIR"
export TELEGRAM_VERIFIED_SOURCE_APP="$BUILD_OUTPUT/Telegram.app"
if [ "${TELEGRAM_DEFER_SYMBOLS:-0}" = 1 ] && [ -z "${TELEGRAM_FEED_CHANNEL:-}" ]; then
    bash ./buildbox/preserve-symbols.sh prepare "$BUILD_OUTPUT" "$PWD" "$tag"
    sh ./scripts/time-step.sh preserve-symbols bash ./buildbox/preserve-symbols.sh collect "$BUILD_OUTPUT" "$PWD" "$tag"
fi
sh ./scripts/time-step.sh deploy bash "deploy-$tag.sh" "$BUILD_OUTPUT" "$PWD" Telegram.app "$HOME/.credentials/dsa-$tag"
if [ -n "${SHIP_GATE:-}" ]; then
    python3 -I ./buildbox/ship-gate.py record "$SHIP_GATE" --build "$(python3 tools/bundle_version.py get Telegram-Mac/common.xcconfig CURRENT_PROJECT_VERSION)" \
        || echo "warning: $SHIP_GATE is published but its commit was not recorded, so the next push builds it again"
fi
mv "$BUILD_OUTPUT.app-size.pending" "$BUILD_OUTPUT.app-size"
