#!/bin/bash
set -euo pipefail

app="$1"
version="$2"
out_dir="$3"
identity="$4"
keychain="${5:-}"

folder="${beta_env:-}"
folder_variable=beta_env
volume="Dictator Beta"
if [ "${HARNESS_FEED:-}" = stable ]; then
    folder="${stable_env:-}"
    folder_variable=stable_env
    volume=Dictator
fi
name="Dictator-$version.dmg"
dmg="$out_dir/$name"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

xcrun stapler validate "$app"
ditto "$app" "$stage/Dictator.app"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -volname "$volume" -srcfolder "$stage" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$dmg"
run_bounded() {
    local seconds="$1"
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout "$seconds" "$@"
        return
    fi
    set -m
    "$@" &
    local command_pid=$!
    set +m
    (
        sleep "$seconds"
        kill -TERM -- "-$command_pid" 2>/dev/null || kill -TERM "$command_pid" 2>/dev/null
    ) </dev/null >/dev/null 2>&1 &
    local watchdog=$!
    local status=0
    wait "$command_pid" || status=$?
    kill "$watchdog" 2>/dev/null || true
    wait "$watchdog" 2>/dev/null || true
    return "$status"
}
sign_seconds="${HARNESS_DMG_SIGN_TIMEOUT:-300}"
if [ -n "$keychain" ]; then
    sign_arguments=(--keychain "$keychain")
else
    sign_arguments=()
fi
if ! run_bounded "$sign_seconds" codesign --force --timestamp ${sign_arguments[@]+"${sign_arguments[@]}"} --sign "$identity" "$dmg"; then
    echo "error: signing $name failed or took over $sign_seconds s (a locked keychain waits for a password nobody types)" >&2
    exit 1
fi
codesign --verify --strict "$dmg"
hdiutil verify "$dmg"
python3 "${HARNESS_NOTARIZE:-$PWD/../deploy/notarize.py}" "$dmg"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl -a -t open --context context:primary-signature -v "$dmg"
echo "Dictator $version DMG: $dmg ($(stat -f %z "$dmg") bytes)"

if [ -z "${ssh_address:-}" ] || [ -z "${ssh_host:-}" ] || [ -z "$folder" ]; then
    echo "Dictator $version DMG is not uploaded: variables.sh needs ssh_address, ssh_host and $folder_variable"
    exit 0
fi
remote_options=(-o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
remote() {
    attempt=1
    while :; do
        status=0
        "$@" || status=$?
        if [ "$status" = 0 ] || { [ "$1" = ssh ] && [ "$status" != 255 ]; }; then
            return "$status"
        fi
        if [ "$attempt" -ge 3 ]; then
            echo "error: $1 to the update host failed $attempt times (last status $status), giving up; Dictator $version is not published" >&2
            return "$status"
        fi
        echo "warning: $1 to the update host failed with status $status (attempt $attempt of 3), retrying in $((attempt * ${HARNESS_REMOTE_RETRY_DELAY:-10}))s" >&2
        sleep "$((attempt * ${HARNESS_REMOTE_RETRY_DELAY:-10}))"
        attempt=$((attempt + 1))
    done
}
remote scp "${remote_options[@]}" "$dmg" "$ssh_address/$folder/$name.partial"
remote ssh -n "${remote_options[@]}" "$ssh_host" "cd ~/$folder && if [ -e '$name.partial' ]; then mv -f '$name.partial' '$name'; fi && [ -f '$name' ] && ln -sfn '$name' Dictator.dmg && for old in \$(ls -t Dictator-*.dmg | tail -n +4); do rm -f \"\$old\"; done"
echo "Dictator $version DMG is uploaded as $folder/$name and $folder/Dictator.dmg points to it"
