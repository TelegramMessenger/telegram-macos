#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
BUILD_PATH="$(swift build -c release --show-bin-path)"
APP="bin/Teleharness Mascot Lab.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD_PATH/MascotLab" "$APP/Contents/MacOS/MascotLab"
rm -rf "$APP/Contents/Resources/MascotLab_MascotLab.bundle"
cp -R "$BUILD_PATH/MascotLab_MascotLab.bundle" "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MascotLab</string>
<key>CFBundleIdentifier</key><string>org.telegram.teleharness.mascot-lab</string>
<key>CFBundleName</key><string>Teleharness Mascot Lab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
printf 'Built %s/%s\n' "$PWD" "$APP"
