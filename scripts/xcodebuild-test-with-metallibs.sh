#!/bin/bash
set -euo pipefail
arguments=("$@")
plugin_flags=(-skipPackagePluginValidation)
resolution_flags=(-disableAutomaticPackageResolution)
derived_data=""
workspace=""
for index in "${!arguments[@]}"; do
    if [[ "${arguments[$index]}" = "-skipPackagePluginValidation" ]]; then
        plugin_flags=()
    fi
    if [[ "${arguments[$index]}" = "-disableAutomaticPackageResolution" ]]; then
        resolution_flags=()
    fi
    (( index + 1 < ${#arguments[@]} )) || continue
    case "${arguments[$index]}" in
        -derivedDataPath) derived_data="${arguments[$((index + 1))]}" ;;
        -workspace) workspace="${arguments[$((index + 1))]}" ;;
    esac
done
build_arguments=()
skip_value=false
for argument in "$@"; do
    if $skip_value; then
        skip_value=false
        continue
    fi
    if [[ "$argument" = "-resultBundlePath" ]]; then
        skip_value=true
        continue
    fi
    build_arguments+=("$argument")
done
xcodebuild build-for-testing ${plugin_flags[@]+"${plugin_flags[@]}"} ${resolution_flags[@]+"${resolution_flags[@]}"} ${build_arguments[@]+"${build_arguments[@]}"}
if [[ -z "$derived_data" && -n "$workspace" ]]; then
    [[ "$workspace" = /* ]] || workspace="$(pwd)/$workspace"
    root="$(defaults read com.apple.dt.Xcode IDECustomDerivedDataLocation 2>/dev/null || echo "$HOME/Library/Developer/Xcode/DerivedData")"
    for directory in "$root"/*; do
        if [[ "$(/usr/libexec/PlistBuddy -c 'Print :WorkspacePath' "$directory/info.plist" 2>/dev/null)" = "$workspace" ]]; then
            derived_data="$directory"
        fi
    done
fi
if [[ -z "$derived_data" ]]; then
    echo "xcodebuild-test-with-metallibs: no DerivedData found, Metal shaders stay uncompiled" >&2
else
    scratch="$(mktemp -d)"
    for resources in "$derived_data"/Build/Products/*/*.bundle/Contents/Resources "$derived_data"/Build/Products/*/*.xctest/Contents/Resources/*.bundle/Contents/Resources; do
        [[ -d "$resources" && ! -f "$resources/default.metallib" ]] || continue
        count=0
        for source in "$resources"/*.metal; do
            [[ -f "$source" && "$source" != *_header.metal ]] || continue
            xcrun -sdk macosx metal -std=metal3.2 -I "$resources" -c "$source" -o "$scratch/$count.air"
            count=$((count + 1))
        done
        (( count > 0 )) || continue
        xcrun -sdk macosx metallib "$scratch"/*.air -o "$resources/default.metallib"
        rm -f "$scratch"/*.air
    done
    rm -rf "$scratch"
fi
exec xcodebuild test-without-building ${plugin_flags[@]+"${plugin_flags[@]}"} ${resolution_flags[@]+"${resolution_flags[@]}"} "$@"
