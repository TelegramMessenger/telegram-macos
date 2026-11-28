#!/bin/bash
set -euo pipefail
if [ "$#" -ne 1 ]; then
    echo "usage: signed-run.sh <empty output directory>" >&2
    exit 2
fi
exec python3 "$(dirname "$0")/lab.py" signed-run "$1"
