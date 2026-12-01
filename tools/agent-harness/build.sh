#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | grep -v CSSMERR | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -n 1)}"
IDENTITY="${IDENTITY:--}"
CONFIG="${HARNESS_BUILD:-release}"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
mkdir -p bin
rm -rf bin/AgentHarness_HarnessCore.bundle
cp -R "$BIN_DIR/AgentHarness_HarnessCore.bundle" bin/AgentHarness_HarnessCore.bundle
cp "$BIN_DIR/agent-harness" bin/agent-harness.new
CATALOG="../../packages/LocalAgent/Sources/LocalAgent/Resources/telegram-tools.json"
[ -f "$CATALOG" ] || CATALOG="Resources/telegram-tools.json"
cp "$CATALOG" bin/telegram-tools.json
rm -rf bin/plugins
cp -R plugins bin/plugins
codesign --force --sign "$IDENTITY" --identifier org.telegram.agent-harness --options runtime --entitlements AgentHarness.entitlements bin/agent-harness.new
mv -f bin/agent-harness.new bin/agent-harness
SANDBOX="../../third-party/widget-sandbox"
DOCS="$(mktemp -d)"
trap 'rm -rf "$DOCS"' EXIT
if [ -d "$SANDBOX/docs" ]; then
  mkdir -p "$DOCS/widget-docs/examples"
  cp "$SANDBOX/docs/widget-runtime-profile.md" "$SANDBOX/docs/profile-v1.md" "$DOCS/widget-docs/"
  awk '/^## 2\. /{on=1} /^## 3\. /{on=0} on' "$SANDBOX/docs/sdk-v1.md" > "$DOCS/widget-docs/sdk-v1-api.md"
  for group in compat interactive defaults resize; do
    cp -R "$SANDBOX/corpus/$group" "$DOCS/widget-docs/examples/$group"
  done
  rm -f "$DOCS/widget-docs/examples/compat/three-js.html" "$DOCS/widget-docs/examples/compat/webgl.html"
  tar -czf bin/widget-docs.tar.gz -C "$DOCS" widget-docs
elif [ -f Resources/widget-docs.tar.gz ]; then
  cp Resources/widget-docs.tar.gz bin/widget-docs.tar.gz
fi
AGENT_DESKTOP="../../third-party/agent-desktop"
if [ -f "$AGENT_DESKTOP/Cargo.toml" ]; then
  export PATH="$HOME/.cargo/bin:$PATH"
  export CARGO_TARGET_DIR="$(pwd)/.build/agent-desktop"
  TOOLCHAIN="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$AGENT_DESKTOP/rust-toolchain.toml")"
  rustup toolchain install "$TOOLCHAIN" --profile minimal --no-self-update >/dev/null
  (cd "$AGENT_DESKTOP" && cargo "+$TOOLCHAIN" build --locked --release -p agent-desktop && cargo "+$TOOLCHAIN" build --locked --release -p agent-desktop-macos --bin agent-desktop-macos-helper)
  AGENT_DESKTOP_BIN="$CARGO_TARGET_DIR/release"
  AGENT_DESKTOP_LICENSE="$AGENT_DESKTOP/LICENSE"
elif [ -f Resources/agent-desktop/agent-desktop ]; then
  AGENT_DESKTOP_BIN="Resources/agent-desktop"
  AGENT_DESKTOP_LICENSE="Resources/agent-desktop/LICENSE"
else
  echo "agent-desktop is missing: run git submodule update --init third-party/agent-desktop" >&2
  exit 1
fi
for name in agent-desktop agent-desktop-macos-helper; do
  cp "$AGENT_DESKTOP_BIN/$name" "bin/$name.new"
  codesign --force --sign "$IDENTITY" --options runtime "bin/$name.new"
  mv -f "bin/$name.new" "bin/$name"
done
cp "$AGENT_DESKTOP_LICENSE" bin/agent-desktop-LICENSE
APP="bin/Dictator.app"
STAGED="bin/.Dictator.app"
rm -rf "$STAGED"
mkdir -p "$STAGED/Contents/MacOS" "$STAGED/Contents/Resources"
cp App/Info.plist "$STAGED/Contents/Info.plist"
COMMIT="$(git rev-parse --short=9 HEAD 2>/dev/null || true)"
if [ -n "$COMMIT" ] && [ -n "$(git status --porcelain --untracked-files=no -- . ../../packages 2>/dev/null)" ]; then
  COMMIT="$COMMIT+"
fi
/usr/libexec/PlistBuddy -c "Add :DictatorCommit string ${COMMIT:-unknown}" -c "Add :DictatorBuilt string $(date -u +%Y-%m-%dT%H:%M:%SZ)" -c "Add :DictatorConfiguration string $CONFIG" "$STAGED/Contents/Info.plist"
xcrun actool "$PWD/App/Teleharness.icon" "$PWD/App/TGUIKit.xcassets" \
  --compile "$PWD/$STAGED/Contents/Resources" \
  --platform macosx \
  --target-device mac \
  --minimum-deployment-target 14.0 \
  --app-icon Teleharness \
  --output-partial-info-plist "$DOCS/AppIcon-Info.plist" \
  --standalone-icon-behavior all \
  --output-format human-readable-text \
  --warnings --errors
ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
if [ -x "$ICTOOL" ]; then
  for style in Light Dark; do
    MONO="$PWD/$STAGED/Contents/Resources/AppIconMono$style.png"
    "$ICTOOL" "$PWD/App/Teleharness.icon" --export-image --output-file "$MONO" --platform macOS --rendition "Clear$style" --width 256 --height 256 --scale 2 >/dev/null 2>&1 || rm -f "$MONO"
  done
fi
cp "$BIN_DIR/AgentHarnessApp" "$STAGED/Contents/MacOS/Dictator"
mkdir -p "$STAGED/Contents/Helpers"
cp "$BIN_DIR/dictator" "$STAGED/Contents/Helpers/dictator"
codesign --force --sign "$IDENTITY" --identifier org.telegram.agent-harness.setup --options runtime "$STAGED/Contents/Helpers/dictator"
for bundle in AgentHarness_AgentHarnessApp AgentHarness_HarnessCore; do
  cp -R "$BIN_DIR/$bundle.bundle" "$STAGED/Contents/Resources/$bundle.bundle"
done
for localization in Sources/AgentHarnessApp/Resources/*.lproj; do
  language="$(basename "$localization")"
  mkdir -p "$STAGED/Contents/Resources/$language"
  if [ -f "$localization/InfoPlist.strings" ]; then
    cp "$localization/InfoPlist.strings" "$STAGED/Contents/Resources/$language/InfoPlist.strings"
  fi
done
cp bin/telegram-tools.json "$STAGED/Contents/Resources/telegram-tools.json"
cp -R plugins "$STAGED/Contents/Resources/plugins"
if [ -f bin/widget-docs.tar.gz ]; then
  cp bin/widget-docs.tar.gz "$STAGED/Contents/Resources/widget-docs.tar.gz"
fi
cp bin/agent-desktop bin/agent-desktop-macos-helper "$STAGED/Contents/MacOS/"
mkdir -p "$STAGED/Contents/Resources/agent-desktop"
cp bin/agent-desktop-LICENSE "$STAGED/Contents/Resources/agent-desktop/LICENSE"
mkdir -p "$STAGED/Contents/Resources/hex"
cp App/Licenses/hex-LICENSE "$STAGED/Contents/Resources/hex/LICENSE"
mkdir -p "$STAGED/Contents/Resources/Duck"
cp App/Duck/duck.rig.xz "$STAGED/Contents/Resources/Duck/duck.rig.xz"
UPDATE_KEY="${TELEHARNESS_UPDATE_KEY:-../../Resources/keys/dsa_pub.pem}"
if [ -f "$UPDATE_KEY" ]; then
  cp "$UPDATE_KEY" "$STAGED/Contents/Resources/dsa_pub.pem"
fi
UPDATE_ED_KEY="${TELEHARNESS_UPDATE_ED_KEY:-../../Resources/keys/ed25519_pub.txt}"
if [ -f "$UPDATE_ED_KEY" ]; then
  cp "$UPDATE_ED_KEY" "$STAGED/Contents/Resources/ed25519_pub.txt"
fi
codesign --force --sign "$IDENTITY" --options runtime --entitlements App/AgentHarnessApp.entitlements "$STAGED"
rm -rf "$APP"
mv "$STAGED" "$APP"
echo "built $(pwd)/bin/agent-harness and $(pwd)/$APP (signed with ${IDENTITY})"
