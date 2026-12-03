#!/bin/bash
set -euo pipefail
if [[ $# -ne 1 ]]; then
    printf 'Usage: %s OUTPUT_DIRECTORY\n' "$0" >&2
    exit 2
fi
: "${IMAGE_LAB_SIGN_IDENTITY:?Set IMAGE_LAB_SIGN_IDENTITY to a local signing identity}"
cd "$(dirname "$0")/../../.."
bash tools/tests/image-service-lab/run.sh "$1" "/private/tmp/claude-501/-Users-renoir-projects-Telegram-telegrammacos/ff02c90a-7a68-46ae-a102-16ee5142d074/scratchpad/imgsvc-lab/fixtures" --samples 50 --assert-budgets --profile-main "$1"
