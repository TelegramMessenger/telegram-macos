#!/bin/sh
set -eu

root="${1:?repository root required}"
path=packages/Loom
engine="$root/$path"

if [ -L "$engine" ]; then
    printf '%s\n' "$engine must be a real checkout. Unlink it and run git submodule update --init -- $path." >&2
    exit 1
fi
if [ "${2:-}" = --init ]; then
    pin="$(git -C "$root" ls-files --stage -- "$path" | awk '$1 == "160000" && $3 == "0" { print $2 }')"
    if [ -n "$pin" ] && { [ ! -e "$engine/.git" ] || [ "$(git -C "$engine" rev-parse HEAD)" != "$pin" ]; }; then
        git -C "$root" submodule update --init --checkout -- "$path"
    fi
fi
if [ ! -f "$engine/Package.swift" ]; then
    printf '%s\n' "Loom is missing. From $root, run git submodule update --init -- $path." >&2
    exit 1
fi
