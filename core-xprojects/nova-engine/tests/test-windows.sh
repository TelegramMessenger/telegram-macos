#!/bin/bash
set -euo pipefail
unset CDPATH

if [ $# -ne 2 ]; then
    echo "Usage: $0 SOURCE_DIR PACKAGE_DIR" >&2
    exit 1
fi
TESTS="$(cd "$(dirname "$0")" && pwd)" SOURCE_DIR="$(cd "$1" && pwd)" PACKAGE_DIR="$(cd "$2" && pwd)"
. "$TESTS/../nova-engine/visual-studio.sh"
TARGET="$(windows_machine)-pc-windows-msvc"
BUNDLE="$PACKAGE_DIR/NovaEngineFFI.artifactbundle"
LIBRARY="$BUNDLE/$TARGET"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

find_visual_studio "$TARGET"

(cd "$PACKAGE_DIR" && sha256sum --quiet -c manifest.sha256)
(cd "$SOURCE_DIR" && rustc --edition 2024 -O --target "$TARGET" "$TESTS/beside.rs" -o "$WORK/beside.lib")
cat > "$WORK/compile.bat" <<'BAT'
@call "%VCVARSALL%" %ARCHITECTURE% >nul 2>nul || (echo "%VCVARSALL%" %ARCHITECTURE% failed & exit /b 1)
@cl /nologo /std:c11 /W4 /WX /MD /I "%HEADERS%" "%TEST%" "%LIBRARY%" "%BESIDE%" kernel32.lib ntdll.lib userenv.lib ws2_32.lib dbghelp.lib /Fo:"%WORK%\c_api.obj" /Fe:"%WORK%\c_api.exe" /link /INCLUDE:beside_catches_its_panic
BAT
VCVARSALL="$(cygpath -w "$VISUAL_STUDIO/VC/Auxiliary/Build/vcvarsall.bat")" \
    ARCHITECTURE="$VISUAL_CPP_TARGET" \
    HEADERS="$(cygpath -w "$BUNDLE/include")" \
    TEST="$(cygpath -w "$SOURCE_DIR/nova_embed_ffi/tests/c_api.c")" \
    LIBRARY="$(cygpath -w "$LIBRARY/nova_embed_ffi.lib")" \
    BESIDE="$(cygpath -w "$WORK/beside.lib")" \
    WORK="$(cygpath -w "$WORK")" \
    cmd.exe //d //c "$(cygpath -w "$WORK/compile.bat")"
cp "$LIBRARY/nova_embed_ffi.dll" "$WORK/"
"$WORK/c_api.exe"
swiftc -module-cache-path "$WORK/modules" -I "$BUNDLE/include" "$TESTS/swift/Sources/SwiftTest/main.swift" \
    -L "$LIBRARY" -lnova_embed_ffi -o "$WORK/SwiftTest.exe"
"$WORK/SwiftTest.exe"
