#!/bin/bash
set -euo pipefail


BUILD_CONFIGURATION="$1"

PWDPATH=$PWD

CPPATH="${TELEGRAM_BUILD_ROOT:-$HOME}/build-${BUILD_CONFIGURATION}"
PROJECT="${CPPATH}/telegrammacos"

export TELEGRAM_CACHE_NAMESPACE="${TELEGRAM_CACHE_NAMESPACE:-${BUILD_CONFIGURATION}${TELEGRAM_EXTRA_CONDITION:+-$TELEGRAM_EXTRA_CONDITION}}"
source "$PWDPATH/buildbox/cache-paths.sh"
telegram_configure_caches "$PWDPATH" "$CPPATH"

sh "$PWDPATH/scripts/time-step.sh" source-sync \
    sh "$PWDPATH/buildbox/sync-source.sh" "$PWDPATH" "$PROJECT"

cd "$PROJECT"
cd ..
find "$CPPATH" -mindepth 1 -maxdepth 1 ! -name telegrammacos -exec rm -rf {} +

cd telegrammacos

python3 "$PWDPATH/buildbox/configure-update-feed.py" Telegram-Mac/Info.plist
python3 -I skins/pack.py --official
if [ -z "${TELEGRAM_EXTRA_CONDITION:-}" ] && [ -z "${TELEGRAM_FEED_CHANNEL:-}" ]; then
    python3 -I "$PWDPATH/buildbox/loom-publish.py" --repository "$PWDPATH" stamp --flavour "$BUILD_CONFIGURATION" Telegram-Mac/Info.plist
    python3 -I "$PWDPATH/buildbox/loom-publish.py" --repository "$PWDPATH" sign-skins skins/OfficialSkins
fi

BUILD_LOG_DIR="${CI_BUILD_LOG_DIR:-$CPPATH}"
mkdir -p "$BUILD_LOG_DIR"
FRAMEWORK_LOG="$BUILD_LOG_DIR/frameworks.log"
if ! sh scripts/time-step.sh frameworks sh "scripts/configure_frameworks.sh" > "$FRAMEWORK_LOG" 2>&1; then
    tail -80 "$FRAMEWORK_LOG"
    exit 1
fi
grep -E '^(framework-stamp:|build-timing:)' "$FRAMEWORK_LOG" || true
if ! cmp -s "configurations/${BUILD_CONFIGURATION}.xcconfig" "Telegram-Mac/Release.xcconfig"; then
    cp "configurations/${BUILD_CONFIGURATION}.xcconfig" "Telegram-Mac/Release.xcconfig"
fi

case "${BUILD_CONFIGURATION}" in
    Alpha) CHANNEL_CONDITION="ALPHA" ;;
    Beta) CHANNEL_CONDITION="BETA" ;;
    Stable) CHANNEL_CONDITION="STABLE" ;;
    AppStore|Appstore) CHANNEL_CONDITION="APP_STORE" ;;
    *) echo "Unknown build configuration: ${BUILD_CONFIGURATION}" >&2; exit 1 ;;
esac
case "${TELEGRAM_EXTRA_CONDITION:-}" in
    HARNESS) CHANNEL_CONDITION="${CHANNEL_CONDITION} HARNESS" ;;
    "") ;;
    *) echo "TELEGRAM_EXTRA_CONDITION must be HARNESS or empty" >&2; exit 1 ;;
esac

set --
if [ "${TELEGRAM_EXTRA_CONDITION:-}" = "HARNESS" ]; then
    set -- "$@" "TELEGRAM_APP_ICON=AppIconAlpha"
fi

SOURCE_ROOT_LOGICAL=$(pwd)
SOURCE_ROOT_PHYSICAL=$(pwd -P)
PATH_PREFIX_MAP="-fmacro-prefix-map=$SOURCE_ROOT_LOGICAL=telegrammacos"
if [ "$SOURCE_ROOT_PHYSICAL" != "$SOURCE_ROOT_LOGICAL" ]; then
    PATH_PREFIX_MAP="$PATH_PREFIX_MAP -fmacro-prefix-map=$SOURCE_ROOT_PHYSICAL=telegrammacos"
fi
PATH_PREFIX_MAP="$PATH_PREFIX_MAP -fmacro-prefix-map=$HOME=~"
set -- "$@" "SWIFT_UPCOMING_FEATURE_CONCISE_MAGIC_FILE=YES" "OTHER_CFLAGS=\$(inherited) $PATH_PREFIX_MAP"

XCODEBUILD_LOG="$BUILD_LOG_DIR/xcodebuild.log"
bash buildbox/archive-release.sh "$XCODEBUILD_LOG" "$CHANNEL_CONDITION" ../telegrammacos.xcarchive "$BUILD_LOG_DIR/sharedcore-exports" "$@"
dependencies=$(otool -arch all -L ../telegrammacos.xcarchive/Products/Applications/Telegram.app/Contents/MacOS/Telegram)
if grep -q '/libapr' <<< "$dependencies"; then
    echo "error: Telegram links libapr" >&2
    exit 1
fi
echo "Archive succeeded"
sed -n '/^Build Timing Summary/,$p' "$XCODEBUILD_LOG" | tail -60


cd ..

archive="./telegrammacos.xcarchive"
appname="Telegram.app"

rm -rf "$appname" "$appname.dSYM" SharedCore.framework.dSYM "$appname.DSYM.zip" dsym-bundle
cp -R "${archive}/Products/Applications/Telegram.app" "$appname"
python3 -I "$PWDPATH/buildbox/loom-strip-sources.py" "$appname"
if [ "${TELEGRAM_DEFER_SYMBOLS:-0}" = 1 ]; then
    exit 0
fi
cp -R "${archive}/dSYMs/Telegram.app.dSYM" "$appname.dSYM"
cp -R "${archive}/dSYMs/SharedCore.framework.dSYM" SharedCore.framework.dSYM

mkdir dsym-bundle
cp -R "$appname.dSYM" SharedCore.framework.dSYM dsym-bundle/
sh "$PWDPATH/scripts/time-step.sh" dsym-compression \
    ditto -c -k --sequesterRsrc dsym-bundle "$appname.DSYM.zip"
rm -rf dsym-bundle
