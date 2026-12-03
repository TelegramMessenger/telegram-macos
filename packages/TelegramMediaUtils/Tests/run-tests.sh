#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/../../.." && pwd)"
exec /bin/bash "$repo_root/scripts/xcodebuild-package-tests.sh" TelegramMediaUtilsTests "$@"
