#!/bin/bash
set -euo pipefail

export PATH="$PATH:$PWD/../deploy:$HOME/.credentials:$HOME/.fastlane/bin:/opt/homebrew/bin"

tag=Beta
export TELEGRAM_BUILD_ROOT="${TELEGRAM_HARNESS_BUILD_ROOT:-$HOME/harness-build}"
BUILD_OUTPUT="$TELEGRAM_BUILD_ROOT/build-$tag"
ARTIFACTS="$PWD/harness-artifacts"
KEEP="$TELEGRAM_BUILD_ROOT/out"
if [ "${HARNESS_FEED:-}" = stable ]; then
    KEEP="$KEEP/stable"
fi
IDENTITY="Developer ID Application: TELEGRAM MESSENGER LLP (6N38VWS5BX)"
HARNESS="$PWD/tools/agent-harness"
HARNESS_APP="$HARNESS/bin/Dictator.app"

if [ "${SHIP_GATE:-}" = dictator ] && [ -n "${HARNESS_DICTATOR_ONLY:-}" ] && [ -z "${HARNESS_PUBLISH_ONLY:-}" ] && [ -z "${TELEGRAM_BUILD_LOCK_HELD:-}" ]; then
    gate=0
    python3 -I ./buildbox/ship-gate.py decide dictator || gate=$?
    [ "$gate" = 10 ] && exit 0
    [ "$gate" = 0 ] || exit "$gate"
fi

lock="$HOME/telegram-build.lock"
if [ -z "${TELEGRAM_BUILD_LOCK_HELD:-}" ]; then
    if ! lockf -k -t 0 "$lock" true 2>/dev/null; then
        echo "Another Telegram build is running on this machine, waiting for it: $(cat "$lock.owner" 2>/dev/null)"
    fi
    export TELEGRAM_BUILD_LOCK_HELD=1
    exec lockf -k -t 10800 "$lock" bash "$0" "$@"
fi
echo "job ${CI_JOB_ID:-manual} harness${HARNESS_DICTATOR_ONLY:+ (Dictator only)} $(git rev-parse --short HEAD) since $(date -u '+%Y-%m-%d %H:%M:%S UTC')" > "$lock.owner"

export CI_BUILD_LOG_DIR="$PWD/.ci-build-logs/${CI_JOB_ID:-manual}"
mkdir -p "$CI_BUILD_LOG_DIR" "$TELEGRAM_BUILD_ROOT"
export BUILD_TIMING_LOG="$CI_BUILD_LOG_DIR/timings.tsv"
printf 'stage\tseconds\texit_code\n' > "$BUILD_TIMING_LOG"
rm -rf "$ARTIFACTS"
mkdir -p "$ARTIFACTS" "$KEEP"

load_update_channels() {
    source variables.sh
    if [ "${HARNESS_FEED:-}" = stable ]; then
        local name="${harness_stable_versions_channel_name:-}"
        if [ "${name#@}" != dictator_release ] || [[ ! "${harness_stable_versions_channel_id:-}" =~ ^-100[0-9]+$ ]] || [ "$harness_stable_versions_channel_id" = "${harness_versions_channel_id:-}" ]; then
            echo "Configure harness_stable_versions_channel_id and harness_stable_versions_channel_name for @dictator_release"
            return 1
        fi
        harness_versions_channel_id="$harness_stable_versions_channel_id"
        harness_versions_channel_name="$name"
    fi
}

publish_update() {
    if bash ./buildbox/harness-publish.sh "$@"; then
        return 0
    fi
    [ "${HARNESS_FEED:-}" != stable ] || return 1
    echo "warning: $6 $2 is notarized but was not published as an update"
}

publish_kept() {
    local zip="$1" title="$2" versions_id="$3" versions_name="$4"
    local entry dir app
    entry=$(unzip -Z1 "$zip" | grep -E '^([^/]+\.app/)?Contents/Info\.plist$' | head -1 || true)
    if [ -z "$entry" ]; then
        echo "warning: $zip has no app Info.plist, $title not published"
        [ "${HARNESS_FEED:-}" != stable ] || return 1
        return 0
    fi
    dir=$(mktemp -d)
    app="$dir/App.app"
    mkdir -p "$app/Contents"
    unzip -p "$zip" "$entry" > "$app/Contents/Info.plist"
    local build
    build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$app/Contents/Info.plist")
    echo "Publishing kept $title $build from $(basename "$zip")"
    local result=0
    publish_update "$zip" "$build" "$app" "$HOME/.credentials/dsa-$tag/dsa_priv.pem" "$versions_id" "$title" "$versions_name" || result=$?
    rm -rf "$dir"
    return "$result"
}

if [ -n "${HARNESS_PUBLISH_ONLY:-}" ]; then
    run="$HARNESS_PUBLISH_ONLY"
    if [ "$run" = "latest" ] || [ "$run" = "1" ]; then
        newest=$(ls -t "$KEEP"/Dictator-*.app.zip "$KEEP"/Teleharness-*.app.zip 2>/dev/null | head -1 || true)
        run=$(basename "${newest:-Dictator-none.app.zip}" .app.zip)
        run="${run#Dictator-}"
        run="${run#Teleharness-}"
    fi
    telegram_zip=$(ls -t "$KEEP"/Telegram-*."$run"-harness.app.zip 2>/dev/null | head -1 || true)
    harness_zip="$KEEP/Dictator-$run.app.zip"
    if [ ! -f "$harness_zip" ] && [ -f "$KEEP/Teleharness-$run.app.zip" ]; then
        harness_zip="$KEEP/Teleharness-$run.app.zip"
    fi
    echo "Publish only: harness run $run, no build"
    set +u
    load_update_channels
    export bot_id bot_token harness_files_channel_id harness_files_channel_name
    if [ -n "$telegram_zip" ]; then
        publish_kept "$telegram_zip" "Telegram harness" "$harness_telegram_versions_channel_id" "${harness_telegram_versions_channel_name:-lkqweflkqwe}"
    else
        echo "warning: no kept Telegram harness zip for run $run in $KEEP"
    fi
    if [ -f "$harness_zip" ]; then
        publish_kept "$harness_zip" "Dictator" "$harness_versions_channel_id" "${harness_versions_channel_name:-qwekfojklhr}"
    else
        echo "warning: no kept $harness_zip"
        [ "${HARNESS_FEED:-}" != stable ] || exit 1
    fi
    set -u
    exit 0
fi

sh ./buildbox/stop-leftover-builds.sh

HARNESS_VERSION="${CI_PIPELINE_IID:-$(date -u +%Y%m%d%H%M)}"

if [ -n "${HARNESS_DICTATOR_ONLY:-}" ]; then
    echo "Dictator only: Telegram is not built here, the Telegram build of this push comes from its own job"
    TELEGRAM_DSYMS=""
    sh ./scripts/time-step.sh harness-build env CODESIGN_IDENTITY=- "$HARNESS/build.sh"
    set +u
    source keychain.sh "$PWD"
    load_update_channels
    export app_store_id app_team_id app_store_password
    set -u
else
    TELEGRAM_DSYMS="$BUILD_OUTPUT"
    TELEGRAM_BASE_BUILD=$(python3 tools/bundle_version.py get Telegram-Mac/common.xcconfig CURRENT_PROJECT_VERSION)
    TELEGRAM_HARNESS_BUILD="${TELEGRAM_BASE_BUILD%%.*}.$HARNESS_VERSION"
    trap 'git checkout -q -- Telegram-Mac/Info.plist TelegramShare/Info.plist FocusIntents/Info.plist' EXIT
    for plist in Telegram-Mac/Info.plist TelegramShare/Info.plist FocusIntents/Info.plist; do
        /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $TELEGRAM_HARNESS_BUILD" "$plist"
    done
    echo "Telegram harness build $TELEGRAM_HARNESS_BUILD"

    sh ./scripts/time-step.sh build env TELEGRAM_EXTRA_CONDITION=HARNESS sh ./buildbox/build-mac.sh "$tag"
    sh ./scripts/time-step.sh harness-build env CODESIGN_IDENTITY=- "$HARNESS/build.sh"

    set +u
    source internal-sign-notarize.sh "$BUILD_OUTPUT" "$PWD" Telegram.app "$HOME/.credentials/dsa-$tag"
    set -u
    cp "$archive_path" "$ARTIFACTS/$base_app_name-harness.app.zip"
fi

HARNESS_ZIP="$ARTIFACTS/Dictator-$HARNESS_VERSION.app.zip"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $HARNESS_VERSION" "$HARNESS_APP/Contents/Info.plist"
for nested in agent-desktop agent-desktop-macos-helper; do
    codesign --verbose --force --timestamp --options runtime --keychain "$KEYCHAIN_NAME" --sign "$IDENTITY" "$HARNESS_APP/Contents/MacOS/$nested"
done
codesign --verbose --force --timestamp --options runtime --keychain "$KEYCHAIN_NAME" --sign "$IDENTITY" --identifier org.telegram.agent-harness.setup "$HARNESS_APP/Contents/Helpers/dictator"
codesign --verbose --force --timestamp --options runtime --keychain "$KEYCHAIN_NAME" --sign "$IDENTITY" --entitlements "Telegram-Mac/LoomCompileService/LoomCompileService.entitlements" "$HARNESS_APP/Contents/XPCServices/LoomCompileService.xpc"
codesign --verbose --force --timestamp --options runtime --keychain "$KEYCHAIN_NAME" --sign "$IDENTITY" --entitlements "$HARNESS/App/AgentHarnessApp.entitlements" "$HARNESS_APP"
codesign -vvv --strict "$HARNESS_APP"
ditto -c -k --sequesterRsrc --keepParent "$HARNESS_APP" "$HARNESS_ZIP"
python3 "$PWD/../deploy/notarize.py" "$HARNESS_ZIP"
xcrun stapler staple "$HARNESS_APP"
spctl -a -v "$HARNESS_APP"
rm "$HARNESS_ZIP"
ditto -c -k --sequesterRsrc --keepParent "$HARNESS_APP" "$HARNESS_ZIP"

cp "$ARTIFACTS"/*.zip "$KEEP/"
echo "Notarized builds:"
ls -la "$KEEP"

set +u
export bot_id bot_token harness_files_channel_id harness_files_channel_name
if [ -z "${HARNESS_DICTATOR_ONLY:-}" ]; then
    bash ./buildbox/harness-publish.sh "$archive_path" "$TELEGRAM_HARNESS_BUILD" "$BUILD_OUTPUT/Telegram.app" "$HOME/.credentials/dsa-$tag/dsa_priv.pem" "$harness_telegram_versions_channel_id" "Telegram harness" "${harness_telegram_versions_channel_name:-lkqweflkqwe}" \
        || echo "warning: Telegram harness $TELEGRAM_HARNESS_BUILD is built and notarized but was not published as an update"
fi
published="$CI_BUILD_LOG_DIR/dictator-published.txt"
rm -f "$published"
HARNESS_PUBLISHED_FILE="$published" publish_update "$HARNESS_ZIP" "$HARNESS_VERSION" "$HARNESS_APP" "$HOME/.credentials/dsa-$tag/dsa_priv.pem" "$harness_versions_channel_id" "Dictator" "${harness_versions_channel_name:-qwekfojklhr}"
[ -n "${HARNESS_SKIP_DMG:-}" ] && echo "Dictator $HARNESS_VERSION DMG is not uploaded: HARNESS_SKIP_DMG is set for this channel" || ssh_address="${ssh_address:-}" ssh_host="${ssh_host:-}" beta_env="${beta_env:-}" stable_env="${stable_env:-}" sh ./scripts/time-step.sh harness-dmg bash ./buildbox/harness-dmg.sh "$HARNESS_APP" "$HARNESS_VERSION" "$ARTIFACTS" "$IDENTITY" "${KEYCHAIN_NAME:-}" \
    || echo "warning: Dictator $HARNESS_VERSION is published as an update but its DMG was not made or uploaded"
set -u
if [ "${SHIP_GATE:-}" = dictator ] && [ -n "${HARNESS_DICTATOR_ONLY:-}" ] && [ -s "$published" ]; then
    python3 -I ./buildbox/ship-gate.py record dictator --build "$HARNESS_VERSION" \
        || echo "warning: Dictator is published but its commit was not recorded, so the next push builds it again"
fi
sh ./scripts/time-step.sh harness-dsyms bash ./buildbox/harness-dsyms.sh "$HARNESS_APP" "$TELEGRAM_DSYMS" "$PWD" || echo "warning: dSYM upload failed"
