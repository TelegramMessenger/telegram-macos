#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECTS=(
    Telegram.xcodeproj/project.pbxproj
    submodules/Sparkle/Configurations/ConfigCommon.xcconfig
    core-xprojects/OpenH264/OpenH264.xcodeproj/project.pbxproj
    core-xprojects/openssl/OpenSSLEncryption.xcodeproj/project.pbxproj
    core-xprojects/libopus/libopus.xcodeproj/project.pbxproj
    core-xprojects/libvpx/libvpx.xcodeproj/project.pbxproj
    core-xprojects/Mozjpeg/Mozjpeg.xcodeproj/project.pbxproj
    core-xprojects/libwebp/libwebp.xcodeproj/project.pbxproj
    core-xprojects/dav1d/dav1d.xcodeproj/project.pbxproj
    core-xprojects/ffmpeg/ffmpeg.xcodeproj/project.pbxproj
    core-xprojects/webrtc/webrtc.xcodeproj/project.pbxproj
    core-xprojects/tde2e/tde2e.xcodeproj/project.pbxproj
    core-xprojects/wallet-engine/WalletEngine.xcodeproj/project.pbxproj
    core-xprojects/mtproto-engine/MTProtoEngine.xcodeproj/project.pbxproj
    core-xprojects/nova-engine/NovaEngine.xcodeproj/project.pbxproj
    core-xprojects/speech-native/SpeechNative.xcodeproj/project.pbxproj
)
TELEGRAM_CORE_MANIFEST=submodules/telegram-ios/submodules/TelegramCore/Package.swift
SHADER_MANIFESTS=(
    packages/CallVideoLayer/Package.swift
    submodules/telegram-ios/submodules/MetalEngine/Package.swift
)
SHADER_RESOURCES='(,\s*resources:\s*\[\s*\.copy\("[^"]+\.metal"\)(?:\s*,\s*\.copy\("[^"]+\.metal"\))*\s*\])'
BUILD_CONFIGURATION='^\t\t([0-9A-Fa-f]{24}) (?:/\*[^\n]*?\*/ )?= \{\n\t\t\t"?isa"? = "?XCBuildConfiguration"?;\n.*?^\t\t\};\n'
failed=0

usage() {
    cat >&2 <<EOF
usage: scripts/xcode27.sh apply|revert

  apply    make the local changes from XCODE27.md so the project builds with Xcode 27
  revert   undo only those changes, keeping any other edits in the same files
EOF
    exit 2
}

fail() {
    echo "$1" >&2
    failed=1
}

head_version() {
    git -C "$(dirname "$1")" show "HEAD:./$(basename "$1")"
}

update() {
    local action="$1" path="$2" file="$ROOT/$2" changed=
    if [[ -L "$file" ]]; then
        fail "linked: $path"
        return
    fi
    if [[ ! -f "$file" ]]; then
        fail "missing: $path"
        return
    fi
    "$action" "$path" "$file"
    if [[ -n "$changed" ]]; then
        echo "changed:   $path"
    else
        echo "unchanged: $path"
    fi
}

rewrite() {
    changed="$(perl -e '
        use strict;
        my ($file) = @ARGV;
        local $/;
        open my $in, "<", $file or die "$file: $!\n";
        my $mode = (stat $in)[2] or die "$file: $!\n";
        my $text = <$in> // die "$file: $!\n";
        close $in or die "$file: $!\n";
        my $before = $text;
    ' -e "$2" -e '
        exit 0 if $text eq $before;
        require File::Temp;
        my ($out, $tmp) = File::Temp::tempfile("$file.XXXXXX", UNLINK => 1);
        print $out $text or die "$tmp: $!\n";
        close $out or die "$tmp: $!\n";
        chmod($mode & 0777, $tmp) or die "$tmp: $!\n";
        rename $tmp, $file or die "$file: $!\n";
        print "changed";
    ' "$1")"
}

raise_deployment_target() {
    rewrite "$2" '$text =~ s/("?MACOSX_DEPLOYMENT_TARGET"? = )"?(?:10|11)(?:\.\d+)*"?(;|$)/${1}12.0$2/gm;'
    if grep -qE 'MACOSX_DEPLOYMENT_TARGET"? = "?1[01]\.' "$2"; then
        fail "unexpected layout, set 12.0 by hand: $1"
    fi
}

restore_deployment_target() {
    local head
    head="$(head_version "$2")" || { fail "not in HEAD: $1"; return; }
    if [[ "$1" == *.xcconfig ]]; then
        TARGET="$(sed -n 's/^MACOSX_DEPLOYMENT_TARGET = //p' <<< "$head")" \
            rewrite "$2" '$text =~ s/^(MACOSX_DEPLOYMENT_TARGET = )12\.0$/$1$ENV{TARGET}/gm;'
        return
    fi
    BUILD_CONFIGURATION="$BUILD_CONFIGURATION" rewrite "$2" '
        my $head = <STDIN>;
        my %original;
        while ($head =~ /$ENV{BUILD_CONFIGURATION}/gms) {
            my ($id, $entry) = ($1, $&);
            $original{$id} = $1 if $entry =~ /MACOSX_DEPLOYMENT_TARGET"? = ([^;]+);/;
        }
        $text =~ s{$ENV{BUILD_CONFIGURATION}}{
            my ($id, $entry) = ($1, $&);
            my $value = $original{$id};
            $entry =~ s/(MACOSX_DEPLOYMENT_TARGET"? = )12\.0;/$1$value;/ if defined $value;
            $entry;
        }gmse;
    ' <<< "$head" || fail "restore by hand: $1"
}

relax_telegram_core_warnings() {
    rewrite "$2" '
        $text =~ s/\.unsafeFlags\(\["-warnings-as-errors"\]\)/.unsafeFlags(["-warnings-as-errors", "-Wwarning", "ImplicitStrongCapture"])/
            unless $text =~ /ImplicitStrongCapture/;
    '
    if ! grep -q ImplicitStrongCapture "$2"; then
        fail "unexpected layout, edit by hand: $1"
    fi
}

restore_telegram_core_warnings() {
    rewrite "$2" '
        $text =~ s/\.unsafeFlags\(\[\s*"-warnings-as-errors",\s*"-Wwarning",\s*"ImplicitStrongCapture"\s*\]\)/.unsafeFlags(["-warnings-as-errors"])/;
    '
    if grep -q ImplicitStrongCapture "$2"; then
        fail "unexpected layout, restore by hand: $1"
    fi
}

remove_shader_resources() {
    SHADER_RESOURCES="$SHADER_RESOURCES" rewrite "$2" '$text =~ s/$ENV{SHADER_RESOURCES}//g;'
    if grep -q '\.metal")' "$2"; then
        fail "unexpected layout, edit by hand: $1"
    fi
}

restore_shader_resources() {
    local head
    grep -q '\.metal")' "$2" && return
    head="$(head_version "$2")" || { fail "not in HEAD: $1"; return; }
    SHADER_RESOURCES="$SHADER_RESOURCES" rewrite "$2" '
        my $head = <STDIN>;
        my ($anchor, $resources) = $head =~ /([^\n]+)$ENV{SHADER_RESOURCES}/ or exit 0;
        $text =~ s/\Q$anchor\E/$anchor$resources/ or die "cannot find $anchor in $file\n";
    ' <<< "$head" || fail "restore by hand: $1"
}

apply() {
    local path
    for path in "${PROJECTS[@]}"; do
        update raise_deployment_target "$path"
    done
    update relax_telegram_core_warnings "$TELEGRAM_CORE_MANIFEST"
    for path in "${SHADER_MANIFESTS[@]}"; do
        update remove_shader_resources "$path"
    done
    if [[ "$(xcodebuild -showComponent MetalToolchain 2>/dev/null || true)" != *"Status: installed"* ]]; then
        echo "Metal toolchain is not installed, run: xcodebuild -downloadComponent MetalToolchain"
    fi
}

revert() {
    local path
    for path in "${PROJECTS[@]}"; do
        update restore_deployment_target "$path"
    done
    update restore_telegram_core_warnings "$TELEGRAM_CORE_MANIFEST"
    for path in "${SHADER_MANIFESTS[@]}"; do
        update restore_shader_resources "$path"
    done
}

case "${1:-}" in
    apply) apply ;;
    revert) revert ;;
    *) usage ;;
esac
exit "$failed"
