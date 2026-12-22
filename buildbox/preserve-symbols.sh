#!/bin/bash
set -euo pipefail

action="$1"
build="$2"
project="$3"
channel=$(printf '%s' "$4" | tr '[:upper:]' '[:lower:]')
inputs="$build/symbol-inputs"
symbols_root="${TELEGRAM_SYMBOLS_ROOT:-${TELEGRAM_BUILD_ROOT:-$HOME}/telegram-symbols}"

case "$action" in
    skipped)
        project_id="${CI_PROJECT_ID:-$(printf '%s' "$project" | shasum -a 256 | cut -c1-16)}"
        marker="$symbols_root/$project_id/${CI_PIPELINE_ID:-manual}/$channel.skipped"
        mkdir -p "$(dirname "$marker")"
        printf '%s\n' "${CI_JOB_ID:-manual}" > "$marker"
        printf 'symbols-skipped: %s\n' "$marker"
        ;;
    prepare)
        mkdir -p "$inputs"
        git -C "$project" rev-parse HEAD > "$inputs/commit.txt"
        printf '%s\n' "$channel" > "$inputs/channel.txt"
        plist="$build/Telegram.app/Contents/Resources/GoogleService-Info.plist"
        if [ "$channel" = beta ] || [ -f "$plist" ]; then
            cp "$plist" "$inputs/GoogleService-Info.plist"
        fi
        ;;
    collect)
        test -d "$build/telegrammacos.xcarchive/dSYMs/Telegram.app.dSYM"
        test -d "$build/telegrammacos.xcarchive/dSYMs/SharedCore.framework.dSYM"
        test -s "$inputs/commit.txt"
        project_id="${CI_PROJECT_ID:-$(printf '%s' "$project" | shasum -a 256 | cut -c1-16)}"
        pipeline_id="${CI_PIPELINE_ID:-manual}"
        parent="$symbols_root/$project_id/$pipeline_id/$channel"
        mkdir -p "$parent"
        staging=$(mktemp -d "$parent/.collect-${CI_JOB_ID:-manual}.XXXXXX")
        trap 'rm -rf "$staging"' EXIT
        bundle="$parent/${CI_JOB_ID:-manual}-${staging##*.}"
        mkdir -p "$staging/telegrammacos.xcarchive"
        cp -R "$inputs/." "$staging/"
        source_dsyms="$build/telegrammacos.xcarchive/dSYMs"
        target_dsyms="$staging/telegrammacos.xcarchive/dSYMs"
        if ! cp -cR "$source_dsyms" "$target_dsyms"; then
            rm -rf "$target_dsyms"
            cp -R "$source_dsyms" "$target_dsyms"
        fi
        size_kib=$(du -sk "$source_dsyms" | awk '{print $1}')
        printf '%s\n' "$size_kib" > "$staging/dsyms-size-kib.txt"
        mv "$staging" "$bundle"
        printf 'symbols-preserved: %s (%s KiB uncompressed; no GitLab symbols artifact)\n' "$bundle" "$size_kib"
        ;;
    *) exit 2 ;;
esac
