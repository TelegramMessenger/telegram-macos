#!/bin/bash
set -euo pipefail

DEPLOY_DIR="${TELEGRAM_DEPLOY_DIR:-$PWD/../deploy}"
export PATH="$PATH:$DEPLOY_DIR"
if [ -n "${TELEGRAM_FEED_CHANNEL:-}" ] || [ "${TELEGRAM_DRY_RUN:-0}" = 1 ]; then
    export PATH="$DEPLOY_DIR:$PATH"
fi
export PATH="$PATH:$HOME/.fastlane/bin"
export PATH="$PATH:/opt/homebrew/bin"



tag="$1"
BUILD_OUTPUT="${TELEGRAM_BUILD_ROOT:-$HOME}/build-$tag"
case "${TELEGRAM_DRY_RUN:-0}" in
    0) ;;
    1)
        if [ "$tag" != Beta ] || [ -n "${TELEGRAM_FEED_CHANNEL:-}" ]; then
            echo "TELEGRAM_DRY_RUN=1 deploys only Beta builds, and only to its own channel, not TELEGRAM_FEED_CHANNEL" >&2
            exit 1
        fi
        dry_run_channel="${TELEGRAM_DRY_RUN_CHANNEL:-beta-dry}"
        echo "TELEGRAM_DRY_RUN=1: building Beta as usual, then deploying it to the $dry_run_channel channel only: no beta feed, no Telegram channel posts, no symbols, no Loom baseline and no ship-gate record"
        ;;
    *) echo "TELEGRAM_DRY_RUN must be 0 or 1" >&2; exit 1 ;;
esac
export TELEGRAM_CACHE_NAMESPACE="${TELEGRAM_CACHE_NAMESPACE:-${tag}${TELEGRAM_EXTRA_CONDITION:+-$TELEGRAM_EXTRA_CONDITION}}"

if [ -z "${SHIP_GATE:-}" ]; then
    case " $(printf '%s' "${SKIP_APPS:-}" | tr ',[:upper:]' ' [:lower:]') " in
        *" telegram "*|*" all "*)
            echo "SKIP_APPS=$SKIP_APPS: Telegram $tag is not built in this pipeline"
            bash ./buildbox/preserve-symbols.sh skipped "$BUILD_OUTPUT" "$PWD" "$tag"
            exit 0 ;;
    esac
fi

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
if [ "${TELEGRAM_NO_PUBLISH:-0}" = 1 ]; then
    echo "TELEGRAM_NO_PUBLISH=1: Telegram.app $tag is built and verified at $BUILD_OUTPUT; not collecting symbols, deploying or recording a publish"
    rm -f "$BUILD_OUTPUT.app-size.pending"
    exit 0
fi
if [ "${TELEGRAM_DRY_RUN:-0}" = 1 ]; then
    bash ./buildbox/preserve-symbols.sh skipped "$BUILD_OUTPUT" "$PWD" "$tag"
    rm -f "$BUILD_OUTPUT.app-size.pending"
    TELEGRAM_FEED_CHANNEL="$dry_run_channel" ALLOW_ARCHIVE_REPLACE=1 sh ./scripts/time-step.sh deploy bash "deploy-$tag.sh" "$BUILD_OUTPUT" "$PWD" Telegram.app "$HOME/.credentials/dsa-$tag"
    echo "TELEGRAM_DRY_RUN=1: Telegram $tag is deployed to $dry_run_channel only"
    exit 0
fi
if [ "${TELEGRAM_DEFER_SYMBOLS:-0}" = 1 ] && [ -z "${TELEGRAM_FEED_CHANNEL:-}" ]; then
    bash ./buildbox/preserve-symbols.sh prepare "$BUILD_OUTPUT" "$PWD" "$tag"
    sh ./scripts/time-step.sh preserve-symbols bash ./buildbox/preserve-symbols.sh collect "$BUILD_OUTPUT" "$PWD" "$tag"
fi
loom_snapshot=""
if [ -z "${TELEGRAM_FEED_CHANNEL:-}" ]; then
    loom_snapshot="$CI_BUILD_LOG_DIR/loom/app-snapshot.json"
    python3 -I ./buildbox/loom-publish.py --out "$CI_BUILD_LOG_DIR/loom" collect --tag "$tag" --app "$BUILD_OUTPUT/Telegram.app" \
        || { echo "warning: the Loom screens of Telegram.app $tag were not noted, so this build takes no Loom updates"; loom_snapshot=""; }
fi
sh ./scripts/time-step.sh deploy bash "deploy-$tag.sh" "$BUILD_OUTPUT" "$PWD" Telegram.app "$HOME/.credentials/dsa-$tag"
built_number=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$BUILD_OUTPUT/Telegram.app/Contents/Info.plist")
if [ -n "${SHIP_GATE:-}" ]; then
    python3 -I ./buildbox/ship-gate.py record "$SHIP_GATE" --build "$built_number" \
        || echo "warning: $SHIP_GATE is published but its commit was not recorded, so the next push builds it again"
fi
if [ -n "$loom_snapshot" ]; then
    if LOOM_PUBLISH_OUT="$CI_BUILD_LOG_DIR/loom" sh ./scripts/time-step.sh loom-baseline bash ./buildbox/loom-publish.sh --baseline "$loom_snapshot"; then
        if [ "${LOOM_PUBLISH_DRY_RUN:-0}" != 1 ]; then
            python3 -I ./buildbox/ship-gate.py record loom --build "$built_number" \
                || echo "warning: the Loom screens of $built_number are published but not recorded, so the next Loom-only push is not published as an update"
        fi
    else
        echo "warning: Telegram $tag $built_number is published but its Loom screens are not, so it takes no Loom updates; rerun: bash buildbox/loom-publish.sh --baseline $loom_snapshot"
    fi
fi
mv "$BUILD_OUTPUT.app-size.pending" "$BUILD_OUTPUT.app-size"
