windows_machine() {
    case "$(uname -s)" in
        *-ARM64) echo aarch64 ;;
        *) uname -m ;;
    esac
}

find_visual_studio() {
    local locator="$(cygpath -F 42)/Microsoft Visual Studio/Installer/vswhere.exe" root="" version host=x64 target component
    case "$1" in
        x86_64-pc-windows-msvc) target=x64 component=Microsoft.VisualStudio.Component.VC.Tools.x86.x64 ;;
        aarch64-pc-windows-msvc) target=arm64 component=Microsoft.VisualStudio.Component.VC.Tools.ARM64 ;;
        *)
            echo "Nova builds for Windows as x86_64-pc-windows-msvc or aarch64-pc-windows-msvc, not $1" >&2
            return 1
            ;;
    esac
    if [ "$(windows_machine)" = aarch64 ]; then
        host=arm64
    fi
    if [ -f "$locator" ]; then
        root="$("$locator" -latest -products '*' -requires "$component" -property installationPath | tr -d '\r')"
    fi
    if [ -z "$root" ]; then
        echo "Visual Studio has no C++ tools and libraries for $target: install its Build Tools with the workload \"Desktop development with C++\" and the component $component" >&2
        return 1
    fi
    VISUAL_STUDIO="$(cygpath -u "$root")"
    version="$(tr -d '\r\n' < "$VISUAL_STUDIO/VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt")"
    VISUAL_CPP="$VISUAL_STUDIO/VC/Tools/MSVC/$version/bin/Host$host/$target"
    VISUAL_CPP_TARGET="$target"
}
