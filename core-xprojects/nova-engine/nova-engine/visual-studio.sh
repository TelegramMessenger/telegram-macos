find_visual_studio() {
    local locator="$(cygpath -F 42)/Microsoft Visual Studio/Installer/vswhere.exe" root="" version
    if [ -f "$locator" ]; then
        root="$("$locator" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | tr -d '\r')"
    fi
    if [ -z "$root" ]; then
        echo "Visual Studio was not found: install its Build Tools with the workload \"Desktop development with C++\"" >&2
        return 1
    fi
    VISUAL_STUDIO="$(cygpath -u "$root")"
    version="$(tr -d '\r\n' < "$VISUAL_STUDIO/VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt")"
    VISUAL_CPP="$VISUAL_STUDIO/VC/Tools/MSVC/$version/bin/Hostx64/x64"
}
