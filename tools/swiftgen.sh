set -e
cd "$(dirname "$0")/.."
OUTPUT=./packages/Localization/Sources/Localization/Localizable.swift
STAGE=$(mktemp -t l10n-swiftgen)
trap 'rm -f "$STAGE"' EXIT
swiftgen strings -p ./tools/strings.stencil --output "$STAGE" ./Telegram-Mac/en.lproj/Localizable.strings
python3 -I ./tools/l10n-key-table.py "$STAGE" "$OUTPUT"
