#!/bin/bash
set -euo pipefail

minimum_gb="${TELEGRAM_MIN_FREE_GB:-40}"
symbols_root="${TELEGRAM_SYMBOLS_ROOT:-${TELEGRAM_BUILD_ROOT:-$HOME}/telegram-symbols}"
cache_root="${TELEGRAM_CACHE_ROOT:-$HOME/Library/Caches/TelegramCI}"
best_effort="${1:-}"

free_gb() {
    df -g "$HOME" | awk 'NR == 2 { print $4 }'
}

is_configured_cache_path() {
    local candidate="$1" configured
    for configured in "${TELEGRAM_DERIVED_DATA_PATH:-}" "${TELEGRAM_FRAMEWORK_DERIVED_DATA_PATH:-}" \
        "${TELEGRAM_SWIFTPM_CACHE_PATH:-}" "${TELEGRAM_CARGO_CACHE_PATH:-}" "${TELEGRAM_CAS_PATH:-}"; do
        [ -n "$configured" ] || continue
        if [ -d "$configured" ]; then
            configured=$(cd "$configured" && pwd -P)
        fi
        configured="${configured%/}"
        case "$configured/" in
            "$candidate/"*) return 0 ;;
        esac
        case "$candidate/" in
            "$configured/"*) return 0 ;;
        esac
    done
    return 1
}

prune_ci_caches() {
    local namespace_dir priority candidate kind device entry
    [ -d "$cache_root" ] || return 0
    cache_root=$(cd "$cache_root" && pwd -P)
    device=$(stat -f %d "$HOME")
    for namespace_dir in "$cache_root"/*; do
        case "${namespace_dir##*/}" in
            Alpha|App[Ss]tore|Beta|Beta-HARNESS|Loom|Release|Stable) ;;
            *) continue ;;
        esac
        [ -d "$namespace_dir" ] && [ ! -L "$namespace_dir" ] || continue
        priority=0
        if [ "$namespace_dir" -ef "$cache_root/${TELEGRAM_CACHE_NAMESPACE:-Release}" ]; then
            priority=1
        fi
        for kind in DerivedData FrameworkDerivedData SourcePackages Cargo CompilationCache; do
            candidate="$namespace_dir/$kind"
            [ -d "$candidate" ] && [ ! -L "$candidate" ] || continue
            [ "$(stat -f %d "$candidate")" = "$device" ] || continue
            is_configured_cache_path "$candidate" && continue
            printf '%s %s %s\n' "$priority" "$(stat -f %m "$candidate")" "$candidate"
        done
    done | sort -k1,1n -k2,2n | while IFS= read -r entry; do
        [ "$(free_gb)" -lt "$minimum_gb" ] || break
        candidate="${entry#* }"
        candidate="${candidate#* }"
        echo "disk: removing rebuildable CI cache $candidate"
        rm -rf "$candidate" || echo "warning: could not remove CI cache $candidate" >&2
    done
}

drop_finished_build_outputs() {
    local build_root dir entry
    build_root="${TELEGRAM_BUILD_ROOT:-$HOME}"
    for dir in "$build_root"/build-Alpha "$build_root"/build-AppStore "$build_root"/build-Beta "$build_root"/build-Release "$build_root"/build-Stable; do
        [ -d "$dir" ] && [ ! -L "$dir" ] || continue
        for entry in "$dir"/* "$dir"/.[!.]*; do
            [ -e "$entry" ] || continue
            [ "${entry##*/}" = telegrammacos ] && continue
            echo "disk: removing finished build output $entry"
            rm -rf "$entry"
        done
    done
}

drop_uploaded_symbols() {
    [ -d "$symbols_root" ] || return 0
    find "$symbols_root" -mindepth 4 -maxdepth 4 -type d -mtime +1 | while read -r bundle; do
        if [ -e "$bundle/.telegram-uploaded" ]; then
            echo "disk: removing uploaded symbols older than a day: $bundle"
            rm -rf "$bundle"
        fi
    done
}

free=$(free_gb)
echo "disk: $free GB free before cleanup"
if [ "$best_effort" = --best-effort ] && [ "${CI:-}" = true ]; then
    drop_finished_build_outputs
    drop_uploaded_symbols
    free=$(free_gb)
    echo "disk: $free GB free after dropping finished build outputs"
fi
if [ "$best_effort" = --best-effort ] && [ "$free" -ge "$minimum_gb" ]; then
    exit 0
fi
if [ "${CI:-}" = true ]; then
    for derived in "$HOME"/Library/Developer/Xcode/DerivedData/Telegram-Mac-*; do
        [ -d "$derived" ] && [ ! -L "$derived" ] || continue
        is_configured_cache_path "$(cd "$derived" && pwd -P)" && continue
        echo "disk: removing the old default DerivedData $derived ($(du -sg "$derived" | cut -f1) GB)"
        rm -rf "$derived"
    done
fi
if [ -d "$symbols_root" ]; then
    find "$symbols_root" -mindepth 4 -maxdepth 4 -type d -mtime +7 | while read -r bundle; do
        if [ -e "$bundle/.telegram-uploaded" ]; then
            echo "disk: removing uploaded symbols older than a week: $bundle"
            rm -rf "$bundle"
        fi
    done
fi
if [ -d "$symbols_root" ] && [ "$(free_gb)" -lt "$minimum_gb" ]; then
    keep="${TELEGRAM_KEEP_SYMBOL_BUNDLES:-3}"
    candidates=$(mktemp)
    find "$symbols_root" -mindepth 4 -maxdepth 4 -type d | while IFS= read -r bundle; do
        if [ -e "$bundle/.telegram-uploaded" ]; then
            echo "$(stat -f %m "$bundle") $bundle"
        fi
    done | sort -rn | sed -n "$((keep + 1)),\$p" | sed 's/^[0-9]* //' > "$candidates"
    while IFS= read -r bundle; do
        [ "$(free_gb)" -lt "$minimum_gb" ] || break
        echo "disk: removing uploaded symbols to make room: $bundle"
        rm -rf "$bundle"
    done < "$candidates"
    rm -f "$candidates"
fi
if [ "${CI:-}" = true ] && [ "$(free_gb)" -lt "$minimum_gb" ]; then
    prune_ci_caches
fi
free=$(free_gb)
echo "disk: $free GB free"
if [ "$free" -lt "$minimum_gb" ]; then
    if [ "$best_effort" = --best-effort ]; then
        echo "warning: only $free GB free after CI cleanup; target is $minimum_gb GB" >&2
        exit 0
    fi
    echo "error: only $free GB free on the build machine, at least $minimum_gb GB is needed; largest folders:" >&2
    du -sg "$cache_root"/* "$HOME"/Library/Developer/Xcode/DerivedData "$symbols_root" "${TELEGRAM_BUILD_ROOT:-$HOME}"/build-* 2>/dev/null | sort -rn | head -10 >&2 || true
    exit 1
fi
