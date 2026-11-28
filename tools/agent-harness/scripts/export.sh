#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEST="${1:?usage: scripts/export.sh <destination>}"
mkdir -p "$DEST"
git ls-files -co --exclude-standard . | grep -v '^Resources/' | rsync -a --files-from=- . "$DEST/"
mkdir -p "$DEST/Resources"
cp ../../packages/LocalAgent/Sources/LocalAgent/Resources/telegram-tools.json "$DEST/Resources/telegram-tools.json"
[ -f bin/widget-docs.tar.gz ] || { echo "run ./build.sh first" >&2; exit 1; }
cp bin/widget-docs.tar.gz "$DEST/Resources/widget-docs.tar.gz"
mkdir -p "$DEST/Resources/agent-desktop"
cp bin/agent-desktop bin/agent-desktop-macos-helper "$DEST/Resources/agent-desktop/"
cp bin/agent-desktop-LICENSE "$DEST/Resources/agent-desktop/LICENSE"
echo "exported to $DEST"
