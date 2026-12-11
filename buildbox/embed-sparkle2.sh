#!/bin/bash
set -euo pipefail
destination="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/Sparkle.framework"
case " ${SWIFT_ACTIVE_COMPILATION_CONDITIONS:-} " in
    *' APP_STORE '*) rm -rf "$destination"; exit 0 ;;
esac
source="$BUILT_PRODUCTS_DIR/Sparkle.framework"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$source/Resources/Info.plist")
if [ "$version" != 2.10.1 ] || [ ! -x "$source/Versions/B/Autoupdate" ] || [ ! -x "$source/Versions/B/Updater.app/Contents/MacOS/Updater" ]; then
    echo 'error: Expected the Telegram Sparkle 2.10.1 framework with Autoupdate and Updater.app' >&2
    exit 1
fi
if [ -d "$source/Versions/A" ] || [ -d "$source/Versions/B/XPCServices" ]; then
    echo 'error: Sparkle must use Versions/B without legacy files or XPC services' >&2
    exit 1
fi
rm -rf "$destination"
mkdir -p "$(dirname "$destination")"
/usr/bin/ditto "$source" "$destination"
rm -rf "$destination/Headers" "$destination/PrivateHeaders" "$destination/Modules" "$destination/Versions/B/Headers" "$destination/Versions/B/PrivateHeaders" "$destination/Versions/B/Modules"
if [ "${CODE_SIGNING_ALLOWED:-YES}" != NO ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
    /usr/bin/codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --preserve-metadata=identifier,entitlements,flags "$destination"
fi
