#!/bin/bash
set -euo pipefail

telegram_configure_caches() {
    local cache_base repository_root repository_hash
    export TELEGRAM_CACHE_ROOT="${TELEGRAM_CACHE_ROOT:-$HOME/Library/Caches/TelegramCI}"
    export TELEGRAM_CACHE_NAMESPACE="${TELEGRAM_CACHE_NAMESPACE:-Release}"
    case "$TELEGRAM_CACHE_NAMESPACE" in
        ""|*[!a-zA-Z0-9._-]*|.|..)
            echo "TELEGRAM_CACHE_NAMESPACE must contain only letters, digits, dots, underscores and hyphens" >&2
            return 1
            ;;
    esac
    cache_base="$TELEGRAM_CACHE_ROOT/$TELEGRAM_CACHE_NAMESPACE"
    if [ "${CI:-}" != true ]; then
        repository_root=$(cd "${1:?repository root is required}" && pwd -P)
        repository_hash=$(printf '%s' "$repository_root" | shasum -a 256 | cut -c1-16)
        cache_base="$TELEGRAM_CACHE_ROOT/worktrees/$repository_hash/$TELEGRAM_CACHE_NAMESPACE"
    fi
    export TELEGRAM_DERIVED_DATA_PATH="${TELEGRAM_DERIVED_DATA_PATH:-$cache_base/DerivedData}"
    export TELEGRAM_FRAMEWORK_DERIVED_DATA_PATH="${TELEGRAM_FRAMEWORK_DERIVED_DATA_PATH:-$cache_base/FrameworkDerivedData}"
    export TELEGRAM_SWIFTPM_CACHE_PATH="${TELEGRAM_SWIFTPM_CACHE_PATH:-$cache_base/SourcePackages}"
    export TELEGRAM_CARGO_CACHE_PATH="${TELEGRAM_CARGO_CACHE_PATH:-$cache_base/Cargo}"
    export TELEGRAM_CAS_PATH="${TELEGRAM_CAS_PATH:-$cache_base/CompilationCache}"
    python3 -I - "$@" <<'PY'
import os
from pathlib import Path
import sys

for name in (
    "TELEGRAM_CACHE_ROOT",
    "TELEGRAM_DERIVED_DATA_PATH",
    "TELEGRAM_FRAMEWORK_DERIVED_DATA_PATH",
    "TELEGRAM_SWIFTPM_CACHE_PATH",
    "TELEGRAM_CARGO_CACHE_PATH",
    "TELEGRAM_CAS_PATH",
):
    value = Path(os.environ[name])
    if not value.is_absolute():
        sys.exit(f"{name} must be an absolute path: {value}")
    value = value.resolve()
    for cleaned in sys.argv[1:]:
        root = Path(cleaned).resolve()
        if value == root or root in value.parents:
            sys.exit(f"{name} must be outside source and build output directories: {root}")
PY
    mkdir -p "$TELEGRAM_DERIVED_DATA_PATH" "$TELEGRAM_FRAMEWORK_DERIVED_DATA_PATH" \
        "$TELEGRAM_SWIFTPM_CACHE_PATH" "$TELEGRAM_CARGO_CACHE_PATH" "$TELEGRAM_CAS_PATH"
}
