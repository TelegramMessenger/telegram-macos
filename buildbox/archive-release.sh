#!/bin/bash
set -euo pipefail
log="$1"
channel_condition="$2"
archive="$3"
list_dir="$4"
shift 4

derived_data_paths=()
if [ -z "${TELEGRAM_DERIVED_DATA_PATH:-}" ]; then
    derived_data_paths=("$HOME"/Library/Developer/Xcode/DerivedData/Telegram-Mac-*)
fi

. "$(dirname "$0")/cache-paths.sh"
telegram_configure_caches "$PWD" "$(dirname "$archive")"
derived_data_paths+=("$TELEGRAM_DERIVED_DATA_PATH")
case "${TELEGRAM_COMPILATION_CACHE:-NO}" in
    YES)
        set -- "$@" "COMPILATION_CACHE_ENABLE_CACHING=YES" "SWIFT_ENABLE_EXPLICIT_MODULES=YES" \
            "COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES" \
            "COMPILATION_CACHE_CAS_PATH=$TELEGRAM_CAS_PATH"
        ;;
    NO|"") set -- "$@" "COMPILATION_CACHE_ENABLE_CACHING=NO" ;;
    *) echo "TELEGRAM_COMPILATION_CACHE must be YES or NO" >&2; exit 1 ;;
esac
printf 'build-cache: DerivedData=%s SwiftPM=%s CAS=%s compilation=%s\n' \
    "$TELEGRAM_DERIVED_DATA_PATH" "$TELEGRAM_SWIFTPM_CACHE_PATH" \
    "$TELEGRAM_CAS_PATH" "${TELEGRAM_COMPILATION_CACHE:-NO}"

intermediates="$TELEGRAM_DERIVED_DATA_PATH/Build/Intermediates.noindex/ArchiveIntermediates/Release"
install_root="$intermediates/InstallationBuildProductsLocation"
build_products="$intermediates/BuildProductsPath/Release"
untracked_inputs_stamp="$intermediates/.untracked-inputs.sha256"
untracked_inputs_hash=$(cat packages/Loom/Package.swift buildbox/prelink-ld.sh | shasum -a 256 | cut -d ' ' -f 1)
if [ ! -f "$untracked_inputs_stamp" ] || [ "$(cat "$untracked_inputs_stamp")" != "$untracked_inputs_hash" ]; then
    echo "build-cache: refreshing Release archive outputs for the Loom package manifest or the prelink wrapper"
    rm -rf "$intermediates"
    mkdir -p "$intermediates"
    printf '%s\n' "$untracked_inputs_hash" > "$untracked_inputs_stamp"
fi

package_archive() {
    rm -rf "$archive"
    mkdir -p "$archive/dSYMs" "$archive/Signatures"
    ditto "$install_root" "$archive/Products"
    for item in "$build_products"/*.dSYM; do
        if [ -d "$item" ]; then
            ditto "$item" "$archive/dSYMs/${item##*/}"
        fi
    done
    for item in "$build_products"/*.signature; do
        if [ -f "$item" ]; then
            cp -p "$item" "$archive/Signatures/"
        fi
    done
    python3 -I - "$archive" <<'PY'
import datetime
import os
import plistlib
import subprocess
import sys

archive = sys.argv[1]
info = {"ArchiveVersion": 2, "CreationDate": datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
        "Name": "Release", "SchemeName": "Release"}
application = "Applications/Telegram.app"
contents = os.path.join(archive, "Products", application, "Contents")
with open(os.path.join(contents, "Info.plist"), "rb") as file:
    bundle = plistlib.load(file)
properties = {"ApplicationPath": application}
executable = os.path.join(contents, "MacOS", bundle.get("CFBundleExecutable", ""))
if bundle.get("CFBundleExecutable") and os.path.isfile(executable):
    lipo = subprocess.run(["lipo", "-archs", executable], capture_output=True, text=True)
    if lipo.returncode == 0:
        properties["Architectures"] = lipo.stdout.split()
for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"):
    if key in bundle:
        properties[key] = bundle[key]
info["ApplicationProperties"] = properties
with open(os.path.join(archive, "Info.plist"), "wb") as file:
    plistlib.dump(info, file)
PY
}

job_variables=()
for name in $(compgen -e); do
    case "$name" in
        CI_*|GITLAB_*|FF_*|RUNNER_*|BUILD_TIMING_LOG|BETA_NOTES_SINCE) job_variables+=(-u "$name") ;;
    esac
done

archive_release() {
    step="$1"
    shift
    rm -f "$install_root/Applications/Telegram.app/Contents/MacOS/Telegram" \
        "$intermediates/IntermediateBuildFilesPath/UninstalledProducts/macosx/TelegramShare.appex/Contents/MacOS/TelegramShare"
    echo "Archiving ($step), full log: ${log}.${step}"
    if ! sh scripts/time-step.sh "$step" env ${job_variables[@]+"${job_variables[@]}"} xcodebuild install -showBuildTimingSummary -workspace "Telegram-Mac.xcworkspace" \
    -skipPackagePluginValidation \
    -scheme Release \
    -configuration Release \
    -destination generic/platform=macOS \
    -xcconfig buildbox/swift-optimization.xcconfig \
    -derivedDataPath "$TELEGRAM_DERIVED_DATA_PATH" \
    -clonedSourcePackagesDirPath "$TELEGRAM_SWIFTPM_CACHE_PATH" \
    "DSTROOT=$install_root" \
    COMPILER_INDEX_STORE_ENABLE=NO \
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS=\$(inherited) ${channel_condition}" "$@" > "${log}.${step}" 2>&1; then
        grep -E -A3 '(^|: )(fatal )?error: |^ld: [^w]|^Undefined symbols' "${log}.${step}" | head -300 || true
        echo "..."
        tail -20 "${log}.${step}"
        exit 1
    fi
    package_archive
}

app="$archive/Products/Applications/Telegram.app"
rm -rf "$archive" "$list_dir"
for derived_data_path in "${derived_data_paths[@]}"; do
    for binary in "$derived_data_path"/Build/Intermediates.noindex/ArchiveIntermediates/Release/IntermediateBuildFilesPath/SharedCore.build/Release/*/Objects-normal/*/Binary/SharedCore; do
        if [ -f "$binary" ] && { ! [ -f "$binary.link-record" ] || [ "$binary" -nt "$binary.link-record" ]; }; then
            echo "Removing $binary: it has no link record for the SharedCore relink"
            rm -f "$binary"
        fi
    done
done
archive_release archive "$@"
expected_archs="${SHAREDCORE_ARCHS:-arm64 x86_64}"
sh scripts/time-step.sh sharedcore-exports bash buildbox/sharedcore-exports.sh "$app" "$list_dir" "$expected_archs"
relink_status=0
SHAREDCORE_RELINK_REMOVE_STALE=1 SHAREDCORE_ALLOW_UNRELINKED=1 sh scripts/time-step.sh sharedcore-relink python3 -I buildbox/sharedcore-relink.py "${log}.archive" "$app" "$archive/dSYMs" "$list_dir" || relink_status=$?
if [ "$relink_status" -eq 3 ]; then
    echo "SharedCore was not linked in this archive and has no link record: archiving once more so Xcode links it"
    rm -rf "$archive" "$list_dir"
    archive_release archive-relink "$@"
    cp "${log}.archive-relink" "${log}.archive"
    sh scripts/time-step.sh sharedcore-exports bash buildbox/sharedcore-exports.sh "$app" "$list_dir" "$expected_archs"
    relink_status=0
    SHAREDCORE_ALLOW_UNRELINKED=1 sh scripts/time-step.sh sharedcore-relink python3 -I buildbox/sharedcore-relink.py "${log}.archive" "$app" "$archive/dSYMs" "$list_dir" || relink_status=$?
fi
if [ "$relink_status" -eq 4 ]; then
    echo "WARNING: SharedCore was not relinked with its export list; it exports every symbol in this build"
    export SHAREDCORE_UNRELINKED=1
elif [ "$relink_status" -ne 0 ]; then
    exit "$relink_status"
fi
sh scripts/time-step.sh sharedcore-check bash buildbox/sharedcore-check.sh "$app" "$list_dir" "$archive/dSYMs" "$expected_archs"
bash buildbox/rust-library-check.sh "$app"
cp "${log}.archive" "$log"
