#!/bin/sh
set -eu

scripts_dir="$(CDPATH= cd "$(dirname "$0")" && pwd)"
ios="$scripts_dir/../submodules/telegram-ios"

if [ ! -f "$ios/submodules/Postbox/Sources/Postbox.swift" ] ||
    ! prefix=$(git -C "$ios" rev-parse --show-prefix 2>/dev/null) || [ -n "$prefix" ]; then
    printf 'Initialize the telegram-ios submodule before preparing the macOS build.\n' >&2
    exit 1
fi

case "$#:${1:-}" in
    0:) reverse=false ;;
    1:--reverse) reverse=true ;;
    *)
        printf 'Usage: %s [--reverse]\n' "$0" >&2
        exit 2
        ;;
esac

set --
for name in focus managed-file shutdown; do
    if [ "$name" = managed-file ] && ! git -C "$ios" grep --cached -q -F \
        '"../../submodules/telegram-ios/submodules/SSignalKit"' -- submodules/ManagedFile/Package.swift; then
        continue
    fi
    patch="$scripts_dir/telegram-ios-$name.patch"
    if "$reverse"; then
        git -C "$ios" apply --cached --reverse --check "$patch" 2>/dev/null && continue
        git -C "$ios" apply --check "$patch" 2>/dev/null && continue
    else
        git -C "$ios" apply --reverse --check "$patch" 2>/dev/null && continue
    fi
    set -- "$@" "$patch"
done
if [ "$#" -gt 0 ]; then
    if "$reverse"; then
        set -- --reverse "$@"
    fi
    git -C "$ios" apply --check "$@"
    git -C "$ios" apply --whitespace=nowarn "$@"
fi
