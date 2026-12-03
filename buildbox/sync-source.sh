#!/bin/bash
set -euo pipefail

SOURCE_DIR="$1"
DEST_DIR="$2"

sh "$SOURCE_DIR/tools/loom/require-engine.sh" "$SOURCE_DIR" --init
mkdir -p "$DEST_DIR"
rsync -a --delete \
    --exclude='/core-xprojects/*/build/' \
    --exclude='/Telegram-Mac/Release.xcconfig' \
    --exclude='/packages/Loom/.git' \
    --exclude='/packages/Loom/.build/' \
    --exclude='/packages/WalletEngine/wallet_engineFFI.xcframework/' \
    --exclude='/submodules/telegram-ios/submodules/MTProtoRustEngine/MTProtoEngineFFI.xcframework/' \
    --exclude='/third-party/widget-sandbox/packages/nova-engine/NovaEngineFFI.xcframework/' \
    --exclude='/third-party/widget-sandbox/packages/nova-engine/manifest.sha256' \
    --exclude='/third-party/widget-sandbox/packages/nova-engine/BUILD_INFO' \
    --exclude='/third-party/twidget/litehtml/html5/LiteHTMLParser.xcframework/' \
    --exclude='/third-party/twidget/litehtml/html5/LiteHTMLParser.sha256' \
    --exclude='/third-party/twidget/litehtml/html5/target/' \
    --exclude='/submodules/**/SharedHeaders/' \
    --exclude='/.build/telegram-api-generation/' \
    --exclude='/submodules/telegram-ios/build-system/SwiftTL/.build/' \
    --exclude='/submodules/telegram-ios/submodules/TelegramApi/Sources/SwiftPMGenerated/' \
    --exclude='/submodules/telegram-ios/submodules/TelegramApi/ObjC/SwiftPMGenerated/' \
    --exclude='/submodules/telegram-ios/submodules/TelegramApi/Tests/SwiftPMGenerated/' \
    --exclude='/submodules/telegram-ios/submodules/TelegramCore/FlatSerialization/Sources/' \
    --exclude='/.ci-build-logs/' \
    --exclude='/.ci-symbols/' \
    "$SOURCE_DIR/" "$DEST_DIR/"
