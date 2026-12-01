#!/bin/bash
set -euo pipefail
exec "$(dirname "$0")/../update-lab/signed-run.sh" "$@"
