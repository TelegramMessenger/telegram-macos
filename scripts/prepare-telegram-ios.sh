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

engine="$ios/third-party/mtproto-engine"
engine_revision=f2807beb89bc0d33dd4613a1d6297fa1096f7362
if ! "$reverse" && [ ! -e "$engine/.git" ]; then
    printf 'Initialize Telegram-iOS recursively before preparing the macOS build.\n' >&2
    exit 1
fi

patch_names="macos focus managed-file"
if "$reverse"; then
    patch_names="managed-file focus macos"
fi
set --
for name in $patch_names; do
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
fi

if ! "$reverse" && [ "$(git -C "$engine" rev-parse HEAD)" != "$engine_revision" ]; then
    if [ -n "$(git -C "$engine" status --porcelain)" ]; then
        printf 'Preserve local MTProto engine changes before preparing the macOS build.\n' >&2
        exit 1
    fi
    if ! git -C "$engine" cat-file -e "$engine_revision^{commit}" 2>/dev/null; then
        git -C "$engine" fetch --no-tags --depth=1 https://github.com/TelegramMessenger/mtproto-engine "$engine_revision"
    fi
    git -C "$engine" switch --quiet --detach "$engine_revision"
fi

if [ "$#" -gt 0 ]; then
    git -C "$ios" apply --whitespace=nowarn "$@"
fi
