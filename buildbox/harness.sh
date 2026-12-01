#!/bin/bash
set -euo pipefail

export PATH="$PATH:$PWD/../deploy:$HOME/.credentials:$HOME/.fastlane/bin:/opt/homebrew/bin"

tag=Beta
export TELEGRAM_BUILD_ROOT="${TELEGRAM_HARNESS_BUILD_ROOT:-$HOME/harness-build}"
BUILD_OUTPUT="$TELEGRAM_BUILD_ROOT/build-$tag"
ARTIFACTS="$PWD/harness-artifacts"
KEEP="$TELEGRAM_BUILD_ROOT/out"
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

publish_kept() {
    local zip="$1" title="$2" versions_id="$3" versions_name="$4"
    local entry dir app
    entry=$(unzip -Z1 "$zip" | grep -E '^([^/]+\.app/)?Contents/Info\.plist$' | head -1 || true)
    if [ -z "$entry" ]; then
        echo "warning: $zip has no app Info.plist, $title not published"
        return 0
    fi
    dir=$(mktemp -d)
    app="$dir/App.app"
    mkdir -p "$app/Contents"
    unzip -p "$zip" "$entry" > "$app/Contents/Info.plist"
    local build
    build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$app/Contents/Info.plist")
    echo "Publishing kept $title $build from $(basename "$zip")"
    bash ./buildbox/harness-publish.sh "$zip" "$build" "$app" "$HOME/.credentials/dsa-$tag/dsa_priv.pem" "$versions_id" "$title" "$versions_name" \
        || echo "warning: $title $build is kept and notarized but was not published as an update"
    rm -rf "$dir"
}

if [ -n "${HARNESS_PUBLISH_ONLY:-}" ]; then
    run="$HARNESS_PUBLISH_ONLY"
    if [ "$run" = "latest" ] || [ "$run" = "1" ]; then
        newest=$(ls -t "$KEEP"/Teleharness-*.app.zip 2>/dev/null | head -1 || true)
        run=$(basename "${newest:-Teleharness-none.app.zip}" .app.zip)
        run="${run#Teleharness-}"
    fi
    telegram_zip=$(ls -t "$KEEP"/Telegram-*."$run"-harness.app.zip 2>/dev/null | head -1 || true)
    harness_zip="$KEEP/Teleharness-$run.app.zip"
    echo "Publish only: harness run $run, no build"
    set +u
    source variables.sh
    export bot_id bot_token harness_files_channel_id harness_files_channel_name
    if [ -n "$telegram_zip" ]; then
        publish_kept "$telegram_zip" "Telegram harness" "$harness_telegram_versions_channel_id" "${harness_telegram_versions_channel_name:-lkqweflkqwe}"
    else
        echo "warning: no kept Telegram harness zip for run $run in $KEEP"
    fi
    if [ -f "$harness_zip" ]; then
        publish_kept "$harness_zip" "Teleharness" "$harness_versions_channel_id" "${harness_versions_channel_name:-qwekfojklhr}"
    else
        echo "warning: no kept $harness_zip"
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
    source variables.sh
    source keychain.sh "$PWD"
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

HARNESS_ZIP="$ARTIFACTS/Teleharness-$HARNESS_VERSION.app.zip"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $HARNESS_VERSION" "$HARNESS_APP/Contents/Info.plist"
for nested in agent-desktop agent-desktop-macos-helper; do
    codesign --verbose --force --timestamp --options runtime --keychain "$KEYCHAIN_NAME" --sign "$IDENTITY" "$HARNESS_APP/Contents/MacOS/$nested"
done
codesign --verbose --force --timestamp --options runtime --keychain "$KEYCHAIN_NAME" --sign "$IDENTITY" --identifier org.telegram.agent-harness.setup "$HARNESS_APP/Contents/Helpers/dictator"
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
HARNESS_PUBLISHED_FILE="$published" bash ./buildbox/harness-publish.sh "$HARNESS_ZIP" "$HARNESS_VERSION" "$HARNESS_APP" "$HOME/.credentials/dsa-$tag/dsa_priv.pem" "$harness_versions_channel_id" "Teleharness" "${harness_versions_channel_name:-qwekfojklhr}" \
    || echo "warning: Teleharness $HARNESS_VERSION is built and notarized but was not published as an update"
ssh_address="${ssh_address:-}" ssh_host="${ssh_host:-}" beta_env="${beta_env:-}" sh ./scripts/time-step.sh harness-dmg bash ./buildbox/harness-dmg.sh "$HARNESS_APP" "$HARNESS_VERSION" "$ARTIFACTS" "$IDENTITY" "${KEYCHAIN_NAME:-}" \
    || echo "warning: Dictator $HARNESS_VERSION is published as an update but its DMG was not made or uploaded"
set -u
if [ "${SHIP_GATE:-}" = dictator ] && [ -n "${HARNESS_DICTATOR_ONLY:-}" ] && [ -s "$published" ]; then
    python3 -I ./buildbox/ship-gate.py record dictator --build "$HARNESS_VERSION" \
        || echo "warning: Dictator is published but its commit was not recorded, so the next push builds it again"
fi
sh ./scripts/time-step.sh harness-dsyms bash ./buildbox/harness-dsyms.sh "$HARNESS_APP" "$TELEGRAM_DSYMS" "$PWD" || echo "warning: dSYM upload failed"
