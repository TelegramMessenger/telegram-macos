#!/bin/bash
set -euo pipefail
app="$1"
library="Contents/Frameworks/libloom_bridge.dylib"

fail() {
    echo "Rust library check: $*" >&2
    exit 1
}

[ -f "$app/$library" ] || fail "missing $app/$library"
copies=$(cd "$app" && find Contents -type f \( -perm -u+x -o -name '*.dylib' \) -print0 | { xargs -0 -n 40 -P 8 nm -gU -A 2> /dev/null || true; } | awk '$NF == "_loom_bridge_free" { sub(/( \(for architecture [^)]*\))?:.*/, ""); print }' | sort -u)
[ "$copies" = "$library" ] || fail "the program must load one Rust library, $library, and the bridge is also part of: $(echo "$copies" | grep -vxF "$library" | tr '\n' ' ')"
architectures=$(lipo -archs "$app/$library" | tr ' ' '\n' | sort)
wanted=$(lipo -archs "$app/Contents/MacOS/Telegram" | tr ' ' '\n' | sort)
[ -z "$(comm -13 <(echo "$architectures") <(echo "$wanted"))" ] || fail "$library has" $architectures "and the app" $wanted
echo "Rust library: one copy," $architectures
