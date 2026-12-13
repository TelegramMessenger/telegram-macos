#!/bin/sh
set -eu

if [ "$#" -gt 1 ]; then
    echo "usage: $0 [app-plist-file]" >&2
    exit 1
fi
tools_dir=$(CDPATH= cd "$(dirname "$0")" && pwd)
exec python3 "$tools_dir/bundle_version.py" bump "${1:-$tools_dir/../Telegram-Mac/common.xcconfig}"
