#!/bin/sh
set -eu

scripts_dir=$(CDPATH= cd "$(dirname "$0")" && pwd)
ios="$scripts_dir/../submodules/telegram-ios"
patch="$scripts_dir/telegram-ios-macos.patch"
engine="$ios/third-party/mtproto-engine"
engine_revision=f2807beb89bc0d33dd4613a1d6297fa1096f7362

if [ ! -f "$ios/submodules/TelegramCore/Package.swift" ] || [ ! -e "$engine/.git" ]; then
    printf '%s\n' 'Initialize Telegram-iOS with git submodule update --init --recursive before preparing the macOS build.' >&2
    exit 1
fi

case "$#:${1-}" in
    0:) ;;
    1:--reverse)
        if ! git -C "$ios" apply --check "$patch" 2>/dev/null; then
            git -C "$ios" apply --reverse --whitespace=nowarn "$patch"
        fi
        exit 0
        ;;
    *)
        printf 'Usage: %s [--reverse]\n' "$0" >&2
        exit 2
        ;;
esac

if ! git -C "$ios" apply --reverse --check "$patch" 2>/dev/null; then
    git -C "$ios" apply --whitespace=nowarn "$patch"
fi

if [ "$(git -C "$engine" rev-parse HEAD)" != "$engine_revision" ]; then
    if ! git -C "$engine" cat-file -e "$engine_revision^{commit}" 2>/dev/null; then
        git -C "$engine" fetch --no-tags --depth=1 https://github.com/TelegramMessenger/mtproto-engine "$engine_revision"
    fi
    git -C "$engine" switch --quiet --detach "$engine_revision"
fi
