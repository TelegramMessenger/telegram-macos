#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c debug --product ImageDecodeFuzz -Xswiftc -sanitize=address "$@"
