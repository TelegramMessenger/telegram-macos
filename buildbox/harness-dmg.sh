#!/bin/bash
set -euo pipefail

app="$1"
version="$2"
out_dir="$3"
identity="$4"
keychain="${5:-}"

name="Dictator-$version.dmg"
dmg="$out_dir/$name"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

xcrun stapler validate "$app"
ditto "$app" "$stage/Dictator.app"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -volname "Dictator Beta" -srcfolder "$stage" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$dmg"
if [ -n "$keychain" ]; then
    codesign --force --timestamp --keychain "$keychain" --sign "$identity" "$dmg"
else
    codesign --force --timestamp --sign "$identity" "$dmg"
fi
codesign --verify --strict "$dmg"
hdiutil verify "$dmg"
echo "Dictator $version DMG: $dmg ($(stat -f %z "$dmg") bytes)"

if [ -z "${ssh_address:-}" ] || [ -z "${ssh_host:-}" ] || [ -z "${beta_env:-}" ]; then
    echo "Dictator $version DMG is not uploaded: variables.sh needs ssh_address, ssh_host and beta_env"
    exit 0
fi
scp "$dmg" "$ssh_address/$beta_env/$name.partial"
ssh "$ssh_host" "cd ~/$beta_env && mv -f '$name.partial' '$name' && ln -sfn '$name' Dictator.dmg && for old in \$(ls -t Dictator-*.dmg | tail -n +4); do rm -f \"\$old\"; done"
echo "Dictator $version DMG is uploaded as $beta_env/$name and $beta_env/Dictator.dmg points to it"
