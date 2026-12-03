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
if [ -n "$keychain" ]; then
    codesign --force --timestamp --keychain "$keychain" --sign "$identity" "$dmg"
else
    codesign --force --timestamp --sign "$identity" "$dmg"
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
scp "$dmg" "$ssh_address/$folder/$name.partial"
ssh "$ssh_host" "cd ~/$folder && mv -f '$name.partial' '$name' && ln -sfn '$name' Dictator.dmg && for old in \$(ls -t Dictator-*.dmg | tail -n +4); do rm -f \"\$old\"; done"
echo "Dictator $version DMG is uploaded as $folder/$name and $folder/Dictator.dmg points to it"
