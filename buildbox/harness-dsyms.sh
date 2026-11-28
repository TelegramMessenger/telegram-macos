#!/bin/bash
set -eo pipefail

HARNESS_APP="$1"
TELEGRAM_BUILD="${2:-}"
PROJECT_PATH="${3:-$PWD}"
SOURCE=harness
DEPLOY_DIR="${deploy_dir:-$PROJECT_PATH/../deploy}"

if [ -z "$HARNESS_APP" ] || [ ! -d "$HARNESS_APP" ]; then
    echo "usage: harness-dsyms.sh <Dictator.app> [Telegram build path] [project path]"
    exit 1
fi

export PATH="$PATH:$HOME/.credentials:$DEPLOY_DIR"

if [ -n "$TELEGRAM_BUILD" ] && [ -z "$dry_run" ]; then
    sh "$DEPLOY_DIR/upload-dsym.sh" "$SOURCE" "$TELEGRAM_BUILD" "$PROJECT_PATH" || echo "warning: Telegram dSYM upload failed"
fi

PLIST="$HARNESS_APP/Contents/Info.plist"
NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleName" "$PLIST" 2>/dev/null || basename "$HARNESS_APP" .app)
EXECUTABLE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$PLIST")
SHORTVERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")
COMMIT=$(git -C "$PROJECT_PATH" rev-parse --short=10 HEAD 2>/dev/null || true)

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
DSYMS="$WORK/dSYMs"
mkdir -p "$DSYMS"
DSYM="$DSYMS/$EXECUTABLE.app.dSYM"
dsymutil "$HARNESS_APP/Contents/MacOS/$EXECUTABLE" -o "$DSYM"
DWARF="$DSYM/Contents/Resources/DWARF/$EXECUTABLE"
DEBUG_INFO=$(dwarfdump --show-section-sizes "$DWARF" | awk '$1 == "__debug_info" { print $2 }')
if [ "${DEBUG_INFO:-0}" -lt 4096 ]; then
    echo "$EXECUTABLE has no debug info: the build's object files are gone or it was built without -g"
    exit 1
fi

ZIP_PATH="$WORK/$NAME-$SHORTVERSION.$VERSION-$SOURCE.dSYMs.zip"
ditto -c -k --sequesterRsrc --keepParent "$DSYMS" "$ZIP_PATH"

CAPTION="#$SOURCE $NAME $SHORTVERSION ($VERSION)"
if [ -n "$COMMIT" ]; then
    CAPTION="$CAPTION
Commit: $COMMIT"
fi
CAPTION="$CAPTION
Built: $(date -u '+%Y-%m-%d %H:%M UTC')
$(dwarfdump --uuid "$DWARF" | awk -v name="$EXECUTABLE" '{ gsub(/[()]/, "", $3); print name " " $3 " " $2 }')"

UUIDS_FILE="$WORK/uuids.txt"
dwarfdump --uuid "$DWARF" | awk -v name="$EXECUTABLE" '{ gsub(/[()]/, "", $3); print name " " $3 " " $2 }' > "$UUIDS_FILE"

if [ -n "$dry_run" ]; then
    echo "file: $(basename "$ZIP_PATH")"
    echo "$CAPTION"
    echo "index:"
    cat "$UUIDS_FILE"
    unzip -Z1 "$ZIP_PATH"
    exit 0
fi

if [ -z "$skip_variables" ]; then
    . variables.sh
fi

dsym_channel_id="${dsym_channel_id:--1003936579369}"
botapi_url="${botapi_url:-http://localhost:8081}"

if ! curl -s -o /dev/null "$botapi_url" && [ -f "$DEPLOY_DIR/crash-service/ensure.sh" ]; then
    sh "$DEPLOY_DIR/crash-service/ensure.sh" || true
fi
if ! curl -s -o /dev/null "$botapi_url"; then
    echo "The Bot API server at $botapi_url is not running"
    exit 1
fi

uploaded=""
for attempt in 1 2 3; do
    result=$(curl -s --form-string chat_id="$dsym_channel_id" -F document="@$ZIP_PATH" --form-string caption="$CAPTION" "$botapi_url/$bot_id:$bot_token/sendDocument" || true)
    if echo "$result" | grep -Eq '"ok" *: *true'; then
        uploaded=1
        break
    fi
    echo "dSYM upload attempt $attempt failed: $(echo "$result" | grep -Eo '"description" *: *"[^"]*"' || echo "no response")"
    sleep 5
done

if [ -z "$uploaded" ]; then
    echo "dSYM upload to $dsym_channel_id failed"
    exit 1
fi

RESPONSE_FILE="$WORK/response.json"
printf '%s' "$result" > "$RESPONSE_FILE"
bot_id="$bot_id" bot_token="$bot_token" python3 "$DEPLOY_DIR/crash-service/dsymindex.py" --botapi "$botapi_url" --channel "$dsym_channel_id" --message "$RESPONSE_FILE" --uuids "$UUIDS_FILE" --source "$SOURCE" --version "$SHORTVERSION" --build "$VERSION" --commit "$COMMIT" || echo "warning: dSYM index update failed"
echo "dSYM for $NAME $SHORTVERSION ($VERSION) uploaded to $dsym_channel_id"
