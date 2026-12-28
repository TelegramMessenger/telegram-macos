#!/bin/bash
set -euo pipefail

SOURCE_APP="$1"
ARCH="$2"
DEST_APP="$3"
MODE="${4:-unsigned}"

usage="usage: thin-app.sh <universal app> arm64|x86_64 <output app> [signed]"
case "$ARCH" in
    arm64|x86_64) ;;
    *) echo "$usage" >&2; exit 1 ;;
esac
case "$MODE" in
    unsigned|signed) ;;
    *) echo "$usage" >&2; exit 1 ;;
esac
if [ ! -d "$SOURCE_APP" ] || [ -z "$DEST_APP" ]; then
    echo "$usage" >&2
    exit 1
fi

verify_loading() {
    if [ "$ARCH" = "x86_64" ]; then
        python3 -I "$(dirname "$0")/verify-x86_64-loading.py" "$1"
    fi
}

if [ "${TELEGRAM_VERIFIED_SOURCE_APP:-}" != "$SOURCE_APP" ]; then
    verify_loading "$SOURCE_APP"
fi
rm -rf "${DEST_APP:?}"
# macOS 27 clones by default, and a clone ignores --arch without an error.
ditto --noclone --arch "$ARCH" "$SOURCE_APP" "$DEST_APP"

legacy_font="Contents/PlugIns/TelegramShare.appex/Contents/Resources/fonts/SFCompactRounded-Semibold.otf"
if [ "$ARCH" = arm64 ] && [ "$MODE" = unsigned ]; then
    rm -f "$DEST_APP/$legacy_font"
    rmdir "$DEST_APP/$(dirname "$legacy_font")" 2>/dev/null || true
fi

source_files=$(mktemp)
kept_files=$(mktemp)
(cd "$SOURCE_APP" && find . -type f | sed 's#^\./##') > "$source_files"
unexpected=""
dropped=0
while IFS= read -r file; do
    [ -e "$DEST_APP/$file" ] && continue
    case "$file" in
        Contents/Frameworks/libswift*.dylib|Contents/Helpers/*.app/Contents/Frameworks/libswift*.dylib)
            archs=$(lipo -archs "$SOURCE_APP/$file")
            case " $archs " in
                *" $ARCH "*) unexpected="$unexpected $file" ;;
                *)
                    dropped=$((dropped + 1))
                    if [ "$MODE" = signed ]; then
                        ditto "$SOURCE_APP/$file" "$DEST_APP/$file"
                        printf '%s\n' "$DEST_APP/$file" >> "$kept_files"
                    fi
                    ;;
            esac
            ;;
        "$legacy_font")
            [ "$ARCH" = arm64 ] && [ "$MODE" = unsigned ] || unexpected="$unexpected $file"
            ;;
        *) unexpected="$unexpected $file" ;;
    esac
done < "$source_files"
rm -f "$source_files"
if [ -n "$unexpected" ]; then
    rm -f "$kept_files"
    echo "thin-app: the $ARCH app lost files that only the x86_64 Swift runtime may lose:$unexpected" >&2
    exit 1
fi

mismatched=$(find "$DEST_APP" -type f -print0 | KEPT_FILES="$kept_files" xargs -0 -n 1 sh -c '
    archs=$(lipo -archs "$1" 2>/dev/null) || exit 0
    [ "$archs" = "'"$ARCH"'" ] || grep -qxF "$1" "$KEPT_FILES" || echo "$1 ($archs)"
' sh)
rm -f "$kept_files"
if [ -n "$mismatched" ]; then
    echo "thin-app: these files are not $ARCH only:" >&2
    echo "$mismatched" >&2
    exit 1
fi

executable=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$DEST_APP/Contents/Info.plist")
if [ "$(lipo -archs "$DEST_APP/Contents/MacOS/$executable")" != "$ARCH" ]; then
    echo "thin-app: $DEST_APP/Contents/MacOS/$executable is not $ARCH" >&2
    exit 1
fi
verify_loading "$DEST_APP"
if [ "$MODE" = signed ]; then
    if ! codesign --verify --deep --strict "$DEST_APP"; then
        echo "thin-app: the $ARCH app thinned from the signed $SOURCE_APP does not keep its signature" >&2
        exit 1
    fi
    echo "thin-app: $ARCH $(du -sk "$DEST_APP" | cut -f1) KB from the signed $(du -sk "$SOURCE_APP" | cut -f1) KB, keeping its signature and $dropped x86_64-only Swift runtime libraries it seals"
    exit 0
fi
echo "thin-app: $ARCH $(du -sk "$DEST_APP" | cut -f1) KB from $(du -sk "$SOURCE_APP" | cut -f1) KB, $dropped x86_64-only Swift runtime libraries left out"
