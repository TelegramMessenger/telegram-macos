#!/bin/bash
set -euo pipefail

minimum_gb="${TELEGRAM_MIN_FREE_GB:-40}"
symbols_root="${TELEGRAM_SYMBOLS_ROOT:-${TELEGRAM_BUILD_ROOT:-$HOME}/telegram-symbols}"

free_gb() {
    df -g "$HOME" | awk 'NR == 2 { print $4 }'
}

echo "disk: $(free_gb) GB free before cleanup"
if [ "${CI:-}" = true ]; then
    for derived in "$HOME"/Library/Developer/Xcode/DerivedData/Telegram-Mac-*; do
        [ -d "$derived" ] || continue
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
free=$(free_gb)
echo "disk: $free GB free"
if [ "$free" -lt "$minimum_gb" ]; then
    echo "error: only $free GB free on the build machine, at least $minimum_gb GB is needed; largest folders:" >&2
    du -sg "$HOME"/Library/Caches/TelegramCI/* "$HOME"/Library/Developer/Xcode/DerivedData "$symbols_root" "$HOME"/build-* 2>/dev/null | sort -rn | head -10 >&2 || true
    exit 1
fi
