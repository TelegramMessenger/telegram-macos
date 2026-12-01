#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c debug --product MediaDecodeFuzz -Xswiftc -sanitize=address "$@"
