#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -O -whole-module-optimization \
    packages/InputView/Sources/InputView/ComposerMarkdownScanner.swift \
    packages/Loom/Sources/LoomBenchSupport/Counters.swift \
    tools/tests/composer-markdown-bench/main.swift -o "$scratch/bench"
"$scratch/bench"
