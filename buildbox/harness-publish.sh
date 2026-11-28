#!/bin/bash
set -euo pipefail

archive="$1"
build="$2"
app="$3"
key="$4"
versions_channel_id="$5"
title="$6"
versions_channel_name="${7:-}"
here="$(cd "$(dirname "$0")" && pwd)"

if [ -z "${bot_id:-}" ] || [ -z "${bot_token:-}" ] || [ -z "${harness_files_channel_id:-}" ] || [ -z "${harness_files_channel_name:-}" ] || [ -z "$versions_channel_id" ]; then
    echo "$title $build is not published as an update: deploy/variables.sh needs harness_files_channel_id, harness_files_channel_name and the versions channel id for $title"
    exit 0
fi
if [ ! -f "$key" ]; then
    echo "$title $build is not published as an update: no DSA key at $key"
    exit 0
fi

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
minimum=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$app/Contents/Info.plist" 2>/dev/null || echo "10.13")
signature=$(sign_update "$archive" "$key")
if [ -z "$signature" ]; then
    echo "$title $build is not published as an update: sign_update gave no signature"
    exit 1
fi
public_key="$here/../Resources/keys/dsa_pub.pem"
digest_dir=$(mktemp -d)
trap 'rm -rf "$digest_dir"' EXIT
openssl dgst -sha1 -binary < "$archive" > "$digest_dir/digest"
printf '%s' "$signature" | openssl enc -base64 -d -A > "$digest_dir/signature"
if ! openssl dgst -sha1 -verify "$public_key" -signature "$digest_dir/signature" "$digest_dir/digest" | grep -q "Verified OK"; then
    echo "$title $build is not published as an update: its signature doesn't match Resources/keys/dsa_pub.pem"
    exit 1
fi

ed_public="$here/../Resources/keys/ed25519_pub.txt"
ed_key="${TELEHARNESS_ED_KEY:-$(dirname "$key")/ed25519_priv.txt}"
ed_signature=""
if [ -f "$ed_public" ]; then
    if [ ! -f "$ed_key" ]; then
        echo "$title $build is not published as an update: Resources/keys/ed25519_pub.txt is in the tree, so installed builds ask for an Ed25519 signature, and there is no private key at $ed_key"
        exit 1
    fi
    ed_signature=$(swift "$here/ed25519-sign.swift" sign "$archive" "$ed_key")
    if ! swift "$here/ed25519-sign.swift" verify "$archive" "$ed_signature" "$ed_public" > /dev/null; then
        echo "$title $build is not published as an update: its Ed25519 signature doesn't match Resources/keys/ed25519_pub.txt"
        exit 1
    fi
fi

api="${TELEHARNESS_BOT_API:-http://localhost:8081}"
if ! curl -s -o /dev/null "$api"; then
    if [ "$(stat -f %z "$archive")" -gt 50000000 ]; then
        echo "$title $build is not published as an update: the local Bot API server isn't running and the archive is over 50 MB"
        exit 0
    fi
    api="https://api.telegram.org"
fi

bot_path="$bot_id:$bot_token"
case "$bot_id" in
    bot*) ;;
    *) bot_path="bot$bot_path" ;;
esac

bot_call() {
    local method="$1"
    shift
    local response
    response=$(curl -sS "$@" "$api/$bot_path/$method") || {
        echo "$title $build is not published as an update: $method could not reach $api" >&2
        return 1
    }
    printf '%s' "$response" | python3 -c '
import json, sys
try:
    reply = json.load(sys.stdin)
except Exception:
    print("not a Bot API reply", file=sys.stderr)
    sys.exit(1)
if not reply.get("ok"):
    print("error %s: %s" % (reply.get("error_code"), reply.get("description")), file=sys.stderr)
    sys.exit(1)
result = reply.get("result")
print(json.dumps(result) if isinstance(result, (dict, list)) else result)
' || {
        echo "$title $build is not published as an update: $method was refused (see the error above)" >&2
        return 1
    }
}

resolve_chat() {
    local id="$1"
    local name="${2#@}"
    if [ -n "$name" ]; then
        local chat
        if chat=$(bot_call getChat --data-urlencode "chat_id=@$name" 2>"$digest_dir/getchat.err"); then
            printf '%s' "$chat" | python3 -c 'import json, sys; print(json.load(sys.stdin)["id"])'
            return 0
        fi
        echo "warning: getChat @$name failed ($(head -1 "$digest_dir/getchat.err")), using $id" >&2
    fi
    printf '%s' "$id"
}

files_chat=$(resolve_chat "$harness_files_channel_id" "$harness_files_channel_name")
zip_message=$(bot_call sendDocument -F chat_id="$files_chat" -F document="@$archive")
zip_message_id=$(printf '%s' "$zip_message" | python3 -c 'import json, sys; print(json.load(sys.stdin)["message_id"])')
internal_url="https://t.me/${harness_files_channel_name#@}/$zip_message_id"

xml="$digest_dir/$(printf '%s' "$title" | tr -c 'A-Za-z0-9\n' '_')_updates.xml"
python3 "$here/teleharness-appcast.py" --title "$title" --build "$build" --version "$version" --signature "$signature" --ed-signature "$ed_signature" --archive "$archive" --internal-url "$internal_url" --minimum-system "$minimum" --notes "${TELEHARNESS_NOTES:-$here/../tools/agent-harness/release-notes.txt}" > "$xml"
versions_chat=$(resolve_chat "$versions_channel_id" "$versions_channel_name")
bot_call sendDocument -F chat_id="$versions_chat" -F document="@$xml" > /dev/null
echo "$title $version ($build) is published as an update: $internal_url"
if [ -n "${HARNESS_PUBLISHED_FILE:-}" ]; then
    printf '%s\n' "$internal_url" > "$HARNESS_PUBLISHED_FILE"
fi
