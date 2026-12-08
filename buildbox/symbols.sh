#!/bin/bash
set -euo pipefail

selection="${1:?Pass beta, stable, or a preserved symbols bundle path}"
symbols_root="${TELEGRAM_SYMBOLS_ROOT:-${TELEGRAM_BUILD_ROOT:-$HOME}/telegram-symbols}"
skipped="$symbols_root/${CI_PROJECT_ID:-none}/${CI_PIPELINE_ID:-none}/$selection.skipped"
if [ ! -d "$selection" ] && [ -f "$skipped" ]; then
    echo "Telegram $selection wasn't built in this pipeline (unchanged or skipped with SKIP_APPS): no symbols to upload"
    exit 0
fi

lock="$HOME/telegram-build.lock"
if [ -z "${TELEGRAM_BUILD_LOCK_HELD:-}" ]; then
    export TELEGRAM_BUILD_LOCK_HELD=1
    exec lockf -k -t 10800 "$lock" bash "$0" "$@"
fi

deploy_dir="${TELEGRAM_DEPLOY_DIR:-$PWD/../deploy}"
if [ -d "$selection" ]; then
    bash "$deploy_dir/deploy-symbols.sh" "$selection"
    exit
fi
case "$selection" in
    beta|stable) ;;
    *) echo "Unknown symbols channel: $selection" >&2; exit 2 ;;
esac
parent="$symbols_root/${CI_PROJECT_ID:?}/${CI_PIPELINE_ID:?}/$selection"
shopt -s nullglob
bundles=("$parent"/*)
if [ "${#bundles[@]}" -eq 0 ]; then
    echo "No preserved symbols for this pipeline on this runner: $parent" >&2
    exit 1
fi
failed=0
for bundle in "${bundles[@]}"; do
    bash "$deploy_dir/deploy-symbols.sh" "$bundle" || failed=1
done
exit "$failed"
