#!/bin/sh
set -e

BUILD_DIR="$1"
SOURCE_DIR="$2"
APP="$BUILD_DIR/Telegram.app"
SIZE_RECORD="$BUILD_DIR.app-size"
MAX_GROWTH_PERCENT=30

fail() {
    echo "error: $1" >&2
    exit 1
}

[ -d "$APP" ] || fail "$APP was not built"

python3 "$SOURCE_DIR/buildbox/verify-no-labs.py" "$APP"
python3 -I "$SOURCE_DIR/buildbox/verify-x86_64-loading.py" "$APP"
python3 -I "$SOURCE_DIR/buildbox/loom-strip-sources.py" --check "$APP"

set -- "$APP/Contents/Info.plist" "$APP/Contents/Extensions/FocusIntents.appex/Contents/Info.plist"
share="$APP/Contents/PlugIns/TelegramShare.appex"
if [ -d "$share" ]; then
    set -- "$@" "$share/Contents/Info.plist"
fi
python3 "$SOURCE_DIR/tools/bundle_version.py" verify "$SOURCE_DIR/Telegram-Mac/common.xcconfig" "$@"
built_version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")

root_items=$(ls -A "$APP")
[ "$root_items" = "Contents" ] || fail "unexpected items at the root of Telegram.app: $(echo $root_items)"

nested_apps=$(find "$APP" -mindepth 1 -name "Telegram.app")
[ -z "$nested_apps" ] || fail "Telegram.app contains another copy of itself: $nested_apps"

main_binaries=$(find "$APP" -type f -path "*/MacOS/Telegram" | wc -l | tr -d ' ')
[ "$main_binaries" = "1" ] || fail "Telegram.app contains $main_binaries main executables instead of 1"

size=$(du -sk "$APP" | cut -f1)
if [ -f "$SIZE_RECORD" ]; then
    previous=$(cat "$SIZE_RECORD")
    limit=$((previous * (100 + MAX_GROWTH_PERCENT) / 100))
    if [ "$size" -gt "$limit" ] && [ "$ALLOW_SIZE_JUMP" != "1" ]; then
        fail "Telegram.app is $((size / 1024)) MB, more than $MAX_GROWTH_PERCENT% above the last deployed build ($((previous / 1024)) MB). Set the CI variable ALLOW_SIZE_JUMP=1 to deploy it anyway."
    fi
fi
echo "$size" > "$SIZE_RECORD.pending"

echo "Telegram.app $built_version verified: $((size / 1024)) MB"
