#!/bin/bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
usage="usage: loom-publish.sh <beta|stable|appstore|alpha> [<app build>]
       loom-publish.sh --baseline <app snapshot json from loom-publish.py collect>"

[ $# -ge 1 ] || { echo "$usage" >&2; exit 2; }

if [ "${LOOM_PUBLISH_DRY_RUN:-0}" != 1 ] && [ -z "${bot_token:-}" ]; then
    for variables in "${TELEGRAM_DEPLOY_DIR:-$root/../deploy}/variables.sh" "$HOME/.credentials/variables.sh"; do
        if [ -f "$variables" ]; then
            set +u
            source "$variables"
            set -u
            break
        fi
    done
fi
export bot_id="${bot_id:-}" bot_token="${bot_token:-}"
export loom_files_updates_id="${loom_files_updates_id:-}" loom_files_updates_nam="${loom_files_updates_nam:-}"

out="${LOOM_PUBLISH_OUT:-$root/.ci-build-logs/${CI_JOB_ID:-manual}/loom}"
mkdir -p "$out"

if [ "$1" = "--baseline" ]; then
    [ $# -eq 2 ] || { echo "$usage" >&2; exit 2; }
    exec python3 -I "$here/loom-publish.py" --repository "$root" --out "$out" baseline --snapshot "$2"
fi

flavour="$1"
build="${2:-}"
sh "$root/tools/loom/require-engine.sh" "$root" --init || exit 1
set -- --repository "$root" check-update-abi --flavour "$flavour"
if [ -n "$build" ]; then
    set -- "$@" --build "$build"
fi
python3 -I "$here/loom-publish.py" "$@"
work="$(mktemp -d "${TMPDIR:-/tmp}/loom-publish.XXXXXX")"
trap 'rm -rf "$work"' EXIT

if [ -z "${LOOM_SCREENS:-}" ]; then
    scratch="${LOOM_SCREENS_BUILD:-${TELEGRAM_BUILD_ROOT:-$HOME}/loom-screens-build}"
    (cd "$root/packages/LoomTelegram" && swift build -q -c release --product loom-screens --scratch-path "$scratch") || exit 1
    LOOM_SCREENS="$(cd "$root/packages/LoomTelegram" && swift build -c release --scratch-path "$scratch" --show-bin-path)/loom-screens" || exit 1
fi
export LOOM_SCREENS
if ! bash "$root/tools/loom/compile-screens.sh" "$work/screens" > "$work/compile.log" 2>&1; then
    tail -40 "$work/compile.log"
    echo "loom-publish: the Loom screens at $(git -C "$root" rev-parse --short HEAD) don't compile" >&2
    exit 1
fi

set -- --repository "$root" --out "$out" update --flavour "$flavour" --compiled "$work/screens"
if [ -n "$build" ]; then
    set -- "$@" --build "$build"
fi
mkdir -p "$work/skins"
if python3 -I "$root/skins/pack.py" --official --output "$work/skins" > "$work/skins.log" 2>&1 \
    && python3 -I "$here/loom-publish.py" --repository "$root" sign-skins "$work/skins" >> "$work/skins.log" 2>&1; then
    set -- "$@" --skins "$work/skins"
else
    tail -20 "$work/skins.log"
    echo "loom-publish: warning: the official skins did not pack or sign, so this update carries none" >&2
fi
python3 -I "$here/loom-publish.py" "$@"
