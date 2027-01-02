import argparse
import errno
import filecmp
import glob
import importlib.util
import json
import mmap
import os
import platform
import plistlib
import re
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.parse
import zlib
from collections import Counter
from pathlib import Path

SYSTEM = platform.system()
LIBRARY = {"Windows": "{}.dll", "Darwin": "lib{}.dylib"}.get(SYSTEM, "lib{}.so").format
PROGRAM = {"Windows": "{}.exe"}.get(SYSTEM, "{}").format
LINK = {"Darwin": "-install_name,@rpath/", "Linux": "-soname,"}.get(SYSTEM)
STRIP = {"Windows": ["llvm-strip", "--strip-debug"], "Darwin": ["strip", "-x"]}.get(SYSTEM, ["strip"])
TOOLS = {
    "swift": "install Swift 6.2 or newer from swift.org and open a new terminal",
    "cargo": "install Rust from rustup.rs and open a new terminal",
    STRIP[0]: "it comes with Swift: add the toolchain's usr/bin folder to PATH" if SYSTEM == "Windows" else "install the C toolchain",
}
if SYSTEM == "Linux":
    TOOLS["objcopy"] = "install the C toolchain"
    TOOLS["ldd"] = "install your distribution's glibc utilities"
NASM = {"Windows": "install it from nasm.us and add its folder to PATH", "Darwin": "run brew install nasm"}.get(SYSTEM, "install the nasm package")
MACHINES = {0x8664: "x64", 0xAA64: "arm64", 0x14C: "x86"}
ARCHITECTURES = {"x86_64": "x64", "amd64": "x64", "aarch64": "arm64", "arm64": "arm64"}
VISUAL_CPP = re.compile(r"(?:vcruntime|msvcp|concrt|vccorlib)\d+\w*\.dll")
WINDOWS_SET = re.compile(r"(?:api|ext)-ms-.*\.dll")
DOCUMENTS, COMMON_LICENCES = Path("/usr/share/doc"), Path("/usr/share/common-licenses")
CRATE_LICENCE = re.compile(r"(?:un)?licen[cs]e|copying|notice", re.I)
SYSTEM_LIBRARIES = ("ld-linux", "libc.", "libm.", "libdl.", "libpthread.", "librt.", "libresolv.", "libgcc_s.", "libstdc++.", "libasound.")
INFORMATION = ("Telegram-Mac/Info.plist", "Telegram-Mac/{}.xcconfig", "Telegram.xcodeproj/project.pbxproj")
PT_LOAD, PT_DYNAMIC, DT_STRTAB, DT_RPATH, DT_RUNPATH = 1, 2, 5, 15, 29
DT_VERNEED, DT_VERNEEDNUM, VER_FLG_WEAK = 0x6FFFFFFE, 0x6FFFFFFF, 2
BESIDE, AMONG = "$ORIGIN:$ORIGIN/lib", "$ORIGIN"
ICONS = "Telegram-Mac/Assets.xcassets/AppIcon.appiconset/Logo_{}.png"
RESOURCE = """1 ICON "Telegram.ico"
1 VERSIONINFO
FILEVERSION {numbers}
PRODUCTVERSION {numbers}
FILEOS 0x40004
FILETYPE 1
BEGIN
    BLOCK "StringFileInfo"
    BEGIN
        BLOCK "040904b0"
        BEGIN
            VALUE "CompanyName", "Telegram"
            VALUE "FileDescription", "Telegram"
            VALUE "FileVersion", "{version} ({build})"
            VALUE "OriginalFilename", "Telegram.exe"
            VALUE "ProductName", "Telegram"
            VALUE "ProductVersion", "{version}"
        END
    END
    BLOCK "VarFileInfo"
    BEGIN
        VALUE "Translation", 0x409, 1200
    END
END
"""
LAUNCHER = """#!/bin/sh
launcher=$(readlink -f "$0") || exit 1
here=${launcher%/*}
[ -x "$here/add-to-menu" ] && "$here/add-to-menu" --moved >/dev/null 2>&1
missing_sound() {
    loader=@LOADER@
    consumer="$here"/@CONSUMER@
    if [ -x "$loader" ]; then
        "$loader" --verify "$consumer" >/dev/null 2>&1
        case $? in 0|2) ;; *) return 1 ;; esac
        LC_ALL=C LD_TRACE_LOADED_OBJECTS=1 "$loader" "$consumer" 2>/dev/null | {
            while read -r line; do
                [ "$line" = 'libasound.so.2 => not found' ] && return 0
            done
            return 1
        }
        return $?
    fi
    for folder in /lib /usr/lib /lib64 /usr/lib64 @MULTIARCH@; do
        [ -e "$folder/libasound.so.2" ] && return 1
    done
    return 0
}
if [ -f "$here/lib/sound/libasound.so.2" ] && missing_sound; then
    if [ -z "${ALSA_CONFIG_PATH:-}" ] && [ -z "${ALSA_CONFIG_DIR:-}" ] &&
       [ ! -r /usr/share/alsa/alsa.conf ] && [ -r "$here/lib/sound/alsa/alsa.conf" ]; then
        export ALSA_CONFIG_DIR="$here/lib/sound/alsa"
    fi
    export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}"'$ORIGIN/lib/sound'
fi
exec "$here"/@PROGRAM@ "$@"
"""
MENU = r"""#!/bin/sh
set -e
[ ! -L "$0" ] || { echo 'add-to-menu must be a regular file' >&2; exit 1; }
script=$(readlink -f "$0")
here=${script%/*}
if [ "$(printf '%s' "$here" | LC_ALL=C tr -cd '\001-\010\012-\037\177' | wc -c)" -ne 0 ]; then
    [ "${1-}" != --remove ] || exit 0
    echo 'The folder name contains an unsupported control character' >&2; exit 1
fi
icon=$(printf '%s' "$here" | sed 's/\\/\\\\/g; s/\t/\\t/g')
argument=$(printf '%s' "$here" | sed 's/\\/\\\\\\\\/g; s/["`$]/\\\\&/g; s/%/%%/g; s/\t/\\t/g')
prefix=
case $here in *%* | *=*) prefix='/bin/sh ' ;; esac
data=${XDG_DATA_HOME:-}
case $data in /*) ;; *) data=$HOME/.local/share ;; esac
applications=$data/applications
entry=$applications/@ENTRY@
config=${XDG_CONFIG_HOME:-}
case $config in /*) ;; *) config=$HOME/.config ;; esac
autostart=$config/autostart/@AUTOSTART@.desktop
runnable() { [ -f "$1" ] && [ -x "$1" ]; }
started_by() { desktop_try_exec "$applications/$1"; }
desktop_try_exec() {
    LC_ALL=C awk '
        { sub(/\r$/, "") }
        /^\[/ { desktop = ($0 == "[Desktop Entry]"); groups += desktop }
        desktop && sub(/^TryExec[[:blank:]]*=[[:blank:]]*/, "") { value = $0; keys++ }
        END { if (groups == 1 && keys == 1) print value }
    ' "$1" 2>/dev/null
}
desktop_managed() {
    LC_ALL=C awk '
        { sub(/\r$/, "") }
        /^\[/ { desktop = ($0 == "[Desktop Entry]") }
        desktop && $0 == "X-Telegram-Managed=true" { found++ }
        END { exit !(found == 1) }
    ' "$1" 2>/dev/null
}
desktop_name() {
    LC_ALL=C awk '
        { sub(/\r$/, "") }
        /^\[/ { desktop = ($0 == "[Desktop Entry]") }
        desktop && sub(/^Name[[:blank:]]*=[[:blank:]]*/, "") { print; exit }
    ' "$1" 2>/dev/null
}
forget() {
    [ "$(started_by "$1")" = "$icon/Telegram" ] || return 0
    [ -e "$applications/$1" ] && [ ! -w "$applications" ] && return 1
    # Ярлык нужен, чтобы определить владельца при повторной попытке.
    for list in "$config/mimeapps.list" "$applications/mimeapps.list"; do
        forget_links "$1" "$list" || return $?
    done
    printf '%s\n' "${XDG_CURRENT_DESKTOP:-}" | LC_ALL=C tr '[:upper:]:' '[:lower:]\n' |
    while IFS= read -r desktop; do
        case $desktop in ''|*[!a-z0-9_.-]*) continue ;; esac
        for list in "$config/$desktop-mimeapps.list" "$applications/$desktop-mimeapps.list"; do
            forget_links "$1" "$list" 'Default Applications' || return $?
        done
    done || return $?
    rm -f "$applications/$1"
}
forget_links() {
    links=$(readlink -f "$2" || :)
    [ -w "$links" ] || return 0
    id=$(printf '%s\n' "$1" | sed 's/\./[.]/g')
    sed -i -E '
        /^[[:blank:]]*\[/h
        /^[[:blank:]]*x-scheme-handler\/tg[[:blank:]]*=/!b
        x
        /^[[:blank:]]*\[('"${3:-Default Applications|Added Associations}"')\][[:space:]]*$/!{x;b;}
        x
        :remove
        s/([=;])[[:blank:]]*'"$id"'[[:blank:]]*(;|([[:space:]]*)$)/\1\3/
        t changed
        b
        :changed
        /=[[:space:]]*$/d
        b remove
    ' "$links"
}
move_autostart() {
    [ -f "$autostart" ] && [ ! -L "$autostart" ] && runnable "$here/Telegram.bin" && runnable "$here/Telegram" || return 0
    case $listed in /*/Telegram) ;; *) return 0 ;; esac
    [ -z "$(printf '%s' "$listed$here" | LC_ALL=C tr -cd '\001-\037\177')" ] || return 0
    old_argument=$(printf '%s' "$listed" | sed 's/\\/\\\\\\\\/g; s/["`$]/\\\\&/g; s/%/%%/g; s/\t/\\t/g')
    old_prefix=
    new_prefix=
    case $listed in *%*) old_prefix='env ' ;; esac
    case $here in *%*) new_prefix='env ' ;; esac
    old_exec=$(printf 'Exec=%s"%s"' "$old_prefix" "$old_argument")
    new_exec=$(printf 'Exec=%s"%s/Telegram"' "$new_prefix" "$argument")
    autostart_text=$(
        section=
        desktop_seen=
        found_exec=
        found_try=
        found_name=
        found_type=
        while IFS= read -r line || [ -n "$line" ]; do
            key=${line%"$cr"}
            ending=${line#"$key"}
            case $key in
                '[Desktop Entry]') [ -z "$desktop_seen" ] || exit 1; desktop_seen=yes; section=$key ;;
                '['*) section=$key ;;
            esac
            if [ "$section" = '[Desktop Entry]' ]; then
                normalized=$key
                case $key in
                    Exec*|TryExec*|Hidden*|X-GNOME-Autostart-enabled*|Name*|Type*)
                        normalized=$(printf '%s\n' "$key" | LC_ALL=C sed 's/[[:blank:]]*=[[:blank:]]*/=/; s/[[:blank:]]*$//') ;;
                esac
                case $normalized in
                    Hidden=true|X-GNOME-Autostart-enabled=false) exit 1 ;;
                    Name=Telegram) found_name=yes ;;
                    Type=Application) found_type=yes ;;
                    Name=*|Type=*) [ "$previous" != "$autostart" ] || exit 1 ;;
                    Exec=*)
                        [ -z "$found_exec" ] && [ "$normalized" = "$old_exec" ] || exit 1
                        found_exec=yes
                        key=$new_exec ;;
                    TryExec=*)
                        [ -z "$found_try" ] && [ "$normalized" = "TryExec=$old_try" ] || exit 1
                        found_try=yes
                        key=TryExec=$icon/Telegram ;;
                esac
            fi
            printf '%s%s\n' "$key" "$ending"
        done < "$autostart"
        if [ "$previous" = "$autostart" ]; then
            [ "$found_name:$found_type" = yes:yes ] || exit 1
        fi
        [ "$found_exec:$found_try" = yes:yes ]
    ) || return 0
    temporary=$(mktemp "$autostart.XXXXXX")
    if ! printf '%s\n' "$autostart_text" > "$temporary" || ! mv -f "$temporary" "$autostart"; then
        rm -f "$temporary"
        return 1
    fi
}
case ${1-} in
    --remove)
        forget @ENTRY@
        for id in @OWN@; do forget "$id"; done
        autostart_try=$(desktop_try_exec "$autostart") || exit 0
        [ "$autostart_try" != "$icon/Telegram" ] || rm -f "$autostart"
        exit 0 ;;
    --moved)
        previous=$entry
        if [ ! -e "$entry" ] && [ ! -L "$entry" ]; then
            [ -f "$autostart" ] && [ ! -L "$autostart" ] || exit 0
            previous=$autostart
        fi
        old_try=$(desktop_try_exec "$previous") || exit 0
        listed=$(printf '%b' "$old_try")
        [ -n "$listed" ] || exit 0
        if [ "$previous" = "$autostart" ]; then
            case $here in *=*) exit 0 ;; esac
            old_folder=${listed%/*}
            [ ! -e "$old_folder" ] && [ ! -L "$old_folder" ] || exit 0
            cr=$(printf '\r')
            move_autostart
            exit 0
        fi
        if runnable "$listed"; then
            # Узнаём только такую же оболочку пакета и сохраняем чужие программы.
            runnable "$here/Telegram.bin" && cmp -s -- "$listed" "$here/Telegram" || exit 0
            if runnable "${listed%/*}/Telegram.bin"; then exit 0; fi
        fi
        [ -r "$here/@ENTRY@" ] || exit 1
        cr=$(printf '\r')
        updated=$(
            section=
            found_managed=
            while IFS= read -r line || [ -n "$line" ]; do
                key=${line%"$cr"}
                ending=${line#"$key"}
                case $key in
                    '['*)
                        if [ "$key" != '[Desktop Entry]' ] && [ "$section" = '[Desktop Entry]' ] && [ -z "$found_managed" ]; then
                            printf '%s\n' 'X-Telegram-Managed=true'
                            found_managed=yes
                        fi
                        section=$key ;;
                esac
                if [ "$section" = '[Desktop Entry]' ]; then
                    [ "$key" = 'X-Telegram-Managed=true' ] && found_managed=yes
                    case $key in
                        Exec*=*|TryExec*=*|Icon*=*) name=$(printf '%s\n' "$key" | LC_ALL=C sed 's/[[:blank:]]*=.*//') ;;
                        *) name= ;;
                    esac
                    case $name in
                        Exec) key=$(printf 'Exec=%s"%s/Telegram" %%u' "$prefix" "$argument") ;;
                        TryExec) key=TryExec=$icon/Telegram ;;
                        Icon) key=Icon=$icon/@ICON@ ;;
                    esac
                fi
                printf '%s%s\n' "$key" "$ending"
            done < "$entry"
            if [ "$section" = '[Desktop Entry]' ] && [ -z "$found_managed" ]; then
                printf '%s\n' 'X-Telegram-Managed=true'
            fi
        )
        if ! : >> "$entry"; then exit 1; fi
        move_autostart
        printf '%s\n' "$updated" > "$entry"
        echo "Added $entry"
        exit 0 ;;
esac
if [ -e "$entry" ] || [ -L "$entry" ]; then
    existing_try=$(desktop_try_exec "$entry")
    if [ "$existing_try" != "$icon/Telegram" ] && ! desktop_managed "$entry"; then
        existing_name=$(desktop_name "$entry")
        case "$existing_name:$existing_try" in
            Telegram:/*/Telegram)
                if [ -e "$existing_try" ]; then
                    echo "Kept the existing Telegram desktop entry at $entry" >&2
                    exit 0
                fi
                old_folder=${existing_try%/*}
                if [ -e "$old_folder" ] || [ -L "$old_folder" ]; then
                    if [ ! -f "$old_folder/add-to-menu" ] || [ ! -f "$old_folder/uninstall" ]; then
                        echo "Kept the existing Telegram desktop entry at $entry" >&2
                        exit 0
                    fi
                fi
                ;;
            *)
                echo "Kept the existing desktop entry at $entry" >&2
                exit 0
                ;;
        esac
    fi
fi
template=$(grep -v -e '^Exec=' -e '^TryExec=' -e '^Icon=' "$here/@ENTRY@")
mkdir -p "$applications"
printf '%s\nX-Telegram-Managed=true\nExec=%s"%s/Telegram" %%u\nTryExec=%s/Telegram\nIcon=%s/@ICON@\n' "$template" "$prefix" "$argument" "$icon" "$icon" > "$entry"
echo "Added $entry"
"""
OWN_ENTRIES = ("org.telegram.LinkHandler.tg.desktop", "org.telegram.ShareFiles.desktop")
AUTOSTART_ENTRY = "org.telegram.Autostart"
FILES = "package-files"
UNINSTALL = r"""#!/bin/sh
[ ! -L "$0" ] || { echo 'uninstall must be a regular file' >&2; exit 1; }
script=$(readlink -f "$0") || exit 1
here=${script%/*}
case $#${1-} in
    0 | 1--remove-data) ;;
    *) echo 'Usage: uninstall [--remove-data]' >&2; exit 2 ;;
esac
[ -r "$here/@FILES@" ] || { echo "$here/@FILES@ is missing, so the files of Telegram are not known" >&2; exit 1; }
for helper in add-to-menu uninstall @FILES@; do
    [ -f "$here/$helper" ] && [ ! -L "$here/$helper" ] || { echo "$here/$helper is not a regular uninstall file" >&2; exit 1; }
done
cr=$(printf '\r')
manifest=$(LC_ALL=C sed "s/$cr$//" "$here/@FILES@") || exit 1
while IFS= read -r listed; do
    case $listed in
        ''|add-to-menu|uninstall|@FILES@) continue ;;
    esac
    remaining=${listed%/}
    case /$remaining/ in
        *//*|*/./*|*/../*) echo "$here/$listed is not a relative package path" >&2; exit 1 ;;
    esac
    parent=$here
    while [ "$remaining" != "${remaining#*/}" ]; do
        parent=$parent/${remaining%%/*}
        [ ! -L "$parent" ] || { echo "$parent is a symbolic-link directory" >&2; exit 1; }
        remaining=${remaining#*/}
    done
    target=$parent/$remaining
    [ ! -L "$target" ] || { echo "$target is a symbolic link" >&2; exit 1; }
    case $listed in
        */) [ ! -e "$target" ] || [ -d "$target" ] || { echo "$target is not a package directory" >&2; exit 1; } ;;
        *) [ ! -e "$target" ] || [ -f "$target" ] || { echo "$target is not a regular package file" >&2; exit 1; } ;;
    esac
done <<EOF
$manifest
EOF
for program in /proc/[0-9]*/exe; do
    case $(readlink "$program" 2>/dev/null) in
        "$here"/*) echo 'Telegram is running, quit it and try again' >&2; exit 1 ;;
    esac
done
if [ $# -eq 1 ]; then "$here/Telegram" --remove-data || exit 1; fi
"$here/add-to-menu" --remove || exit 1
cd "$here" || exit 1
folders=$(printf '%s\n' "$manifest" | grep '/$')
printf '%s\n' "$manifest" | grep -v -e '/$' -e '^add-to-menu$' -e '^uninstall$' -e '^@FILES@$' | tr '\n' '\0' | xargs -0 rm -f -- || {
    echo 'Some Telegram files could not be removed; fix permissions and run uninstall again' >&2
    exit 1
}
for helper in add-to-menu uninstall @FILES@; do
    rm -f -- "$helper" || exit 1
done
printf '%s\n' "$folders" | tr '\n' '\0' | xargs -0 rmdir -- 2>/dev/null
cd / && rmdir "$here" 2>/dev/null
if [ -e "$here" ]; then echo "Removed Telegram. $here holds other files and stays"; else echo 'Removed Telegram'; fi
"""


def run(*command, cwd=None, **options):
    return subprocess.run([str(part) for part in command], cwd=cwd, check=True, **options)


def run_ldd(program: Path, environment: dict[str, str], *arguments: str) -> subprocess.CompletedProcess[str]:
    try:
        return run("ldd", *arguments, program, capture_output=True, text=True, env=environment)
    except subprocess.CalledProcessError as error:
        reason = error.stderr.strip() or error.stdout.strip() or f"exit status {error.returncode}"
        sys.exit(f"cannot inspect libraries of {program}: ldd: {reason}")


def packed(program):
    return f"{program}.bin" if SYSTEM == "Linux" and program == "Telegram" else program


def keep_symbols(program, packed_program, symbols):
    if SYSTEM not in ("Linux", "Windows"):
        return
    symbols.mkdir(exist_ok=True)
    if SYSTEM == "Linux":
        run("objcopy", "--only-keep-debug", "--compress-debug-sections=zlib", program, symbols / f"{program.name}.debug")
    elif SYSTEM == "Windows":
        shutil.copy2(packed_program, symbols / packed_program.name)
        if program.with_suffix(".pdb").is_file():
            shutil.copy2(program.with_suffix(".pdb"), symbols / program.with_suffix(".pdb").name)


def dynamic_section(data):
    if data[:6] != b"\x7fELF\x02\x01":
        return [], None
    table, = struct.unpack_from("<Q", data, 32)
    size, count = struct.unpack_from("<HH", data, 54)
    segments = [struct.unpack_from("<I4xQQ8xQ", data, table + size * index) for index in range(count)]
    start, length = next(((place, length) for kind, place, _, length in segments if kind == PT_DYNAMIC), (0, 0))
    entries = []
    for at in range(start, start + length, 16):
        tag, value = struct.unpack_from("<qQ", data, at)
        if not tag:
            break
        entries.append((at, tag, value))

    def offset(address):
        return next(place + address - loaded for kind, place, loaded, length in segments if kind == PT_LOAD and loaded <= address < loaded + length)

    return entries, offset


def search_paths(data):
    entries, offset = dynamic_section(data)
    listed = [(at, value) for at, tag, value in entries if tag in (DT_RPATH, DT_RUNPATH)]
    if not listed:
        return []
    strings = offset(next(value for _, tag, value in entries if tag == DT_STRTAB))
    return [(at, strings + value) for at, value in listed]


def terminated(data, start):
    end = data.find(b"\0", start)
    if end == -1:
        raise ValueError("unterminated string")
    return data[start:end]


def needed_versions(data):
    entries, offset = dynamic_section(data)
    values = {tag: value for _, tag, value in entries}
    if DT_VERNEED not in values:
        return
    strings, record = offset(values[DT_STRTAB]), offset(values[DT_VERNEED])
    for _ in range(values[DT_VERNEEDNUM]):
        _, count, _, first, following = struct.unpack_from("<HHIII", data, record)
        place = record + first
        for _ in range(count):
            _, flags, _, name, step = struct.unpack_from("<IHHII", data, place)
            if not flags & VER_FLG_WEAK:
                yield terminated(data, strings + name).decode()
            place += step
        record += following


def check_versions(output, oldest):
    refused = []
    for path in sorted(output.rglob("*"), key=lambda path: path.relative_to(output).parts):
        if not path.is_file():
            continue
        with path.open("rb") as file:
            if file.read(4) != b"\x7fELF":
                continue
            with mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
                versions = list(needed_versions(data))
        newest = {}
        for name in versions:
            family, _, number = name.partition("_")
            if name == "GLIBC_ABI_DT_RELR":
                number = "2.36"
            elif name in ("GLIBC_ABI_DT_X86_64_PLT", "GLIBC_ABI_GNU2_TLS"):
                # Первый базовый релиз с маркером; в старых ветках он зависит от бэкпортов.
                number = "2.43"
            if family in oldest and re.fullmatch(r"[\d.]+", number):
                newest[family] = max(newest.get(family, (numbers(number), name)), (numbers(number), name))
        for family, (number, name) in sorted(newest.items()):
            if number > numbers(oldest[family]):
                refused.append(f"{path.relative_to(output).as_posix()} asks for {name}, and the package promises to start with {family}_{oldest[family]}")
    if refused:
        sys.exit("\n".join(refused))


def library_folders(path):
    with path.open("rb") as file:
        if file.read(4) != b"\x7fELF":
            return []
        with mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
            return [folder for _, start in search_paths(data) for folder in terminated(data, start).decode().split(":") if folder]


def set_library_folders(path, folders):
    replacement = folders.encode() + b"\0"
    with path.open("r+b") as file:
        if file.read(4) != b"\x7fELF":
            return
        with mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
            paths = search_paths(data)
            for _, start in paths:
                if len(replacement) - 1 > len(terminated(data, start)):
                    sys.exit(f"{path.name} has no room for the library path {folders}")
        for at, start in paths:
            file.seek(start)
            file.write(replacement)
            file.seek(at)
            file.write(struct.pack("<q", DT_RPATH))


def relocate(output, programs):
    for program in programs:
        set_library_folders(output / program, BESIDE)
    for library in sorted((output / "lib").rglob("*")):
        if library.is_file() and any(not folder.startswith(AMONG) for folder in library_folders(library)):
            set_library_folders(library, AMONG)


def internal_library_folder(output, path, folder):
    if folder != AMONG and not folder.startswith(AMONG + "/"):
        return False
    depth = len(path.parent.relative_to(output).parts)
    for part in folder[len(AMONG):].split("/"):
        if part == "..":
            if depth == 0:
                return False
            depth -= 1
        elif part not in ("", "."):
            depth += 1
    return True


def system_library(name: str) -> bool:
    if name.startswith("/"):
        return re.fullmatch(r"ld-linux(?:-[\w-]+)?\.so\.\d+", Path(name).name) is not None
    return name.startswith(SYSTEM_LIBRARIES)


def linux_package_environment():
    return {name: value for name, value in os.environ.items() if name not in ("LD_LIBRARY_PATH", "LD_PRELOAD")}


def check_package(output, programs):
    for path in sorted(output.rglob("*")):
        name = path.relative_to(output).as_posix()
        if path.is_symlink():
            sys.exit(f"{name} is a link, and a package with one can't be moved")
        for folder in library_folders(path) if path.is_file() else ():
            if not internal_library_folder(output, path, folder):
                sys.exit(f"{name} looks for libraries in {folder}, which is outside the package")
    environment = linux_package_environment()
    environment["LC_ALL"] = "C"
    for program in programs:
        checked = run_ldd(output / program, environment, "-r")
        lines = checked.stdout.splitlines()
        resolved = []
        for line in lines:
            name, arrow, found = re.sub(r"\s+\(0x[0-9a-fA-F]+\)$", "", line.strip()).partition(" => ")
            if not arrow:
                found = name
            if found == "not found":
                sys.exit(f"{program} needs {name}, which was not found")
            if found.startswith("/"):
                resolved.append((name, found))
        for line in (*lines, *checked.stderr.splitlines()):
            if re.fullmatch(r"(?:undefined symbol: .+\s+\(.+\)|.+: version [`'][^']+' not found \(required by .+\))", line.strip()):
                sys.exit(f"{program} has unresolved library symbols: {line.strip()}")
        for name, found in resolved:
            if not Path(found).resolve().is_relative_to(output) and not system_library(name):
                sys.exit(f"{program} would load {name} from {found}, which is outside the package")


def copy_file(source, output):
    if source.is_dir():
        shutil.copytree(source, output / source.name, ignore=shutil.ignore_patterns("*.xib"), dirs_exist_ok=True)
    else:
        shutil.copy2(source, output / source.name)


def copy_links(products, build, output, resources=()):
    declared = {file.name: file for file in resources}
    for path in sorted(products.iterdir()):
        source = path if path.is_symlink() else declared.get(path.name)
        if source is None or source.resolve().is_relative_to(build.resolve()):
            continue
        copy_file(source, output)


def named_files(tree, pattern):
    found = sorted(glob.glob(os.path.join(glob.escape(str(tree)), pattern)))
    if not found:
        sys.exit(f"{pattern} in package.json names no file")
    return [Path(path) for path in found]


def licence_text(tree, source):
    pattern, _, marker = source.partition("#")
    path = named_files(tree, pattern)[0]
    try:
        data = path.read_bytes()
    except OSError as error:
        sys.exit(f"cannot read licence {path}: {error.strerror}")
    if not marker:
        return data
    place = data.find(marker.encode())
    start = data.find(b"/*", place)
    end = data.find(b"*/", start)
    if min(place, start, end) < 0:
        sys.exit(f"{pattern} has no comment after {marker}")
    return data[start:end + 2] + b"\n"


def write_binary_strings(source, target):
    tools = str(Path(__file__).resolve().parents[1])
    if tools not in sys.path:
        sys.path.append(tools)
    from l10n_catalog import CatalogError, read_catalog
    try:
        entries = read_catalog(source, bare_keys=True)
    except CatalogError as error:
        sys.exit(str(error))
    target.unlink(missing_ok=True)
    target.write_bytes(plistlib.dumps({key: entry.value for key, entry in entries.items()}, fmt=plistlib.FMT_BINARY))


def data_files(tree, pattern):
    sources = named_files(tree, pattern)
    for source in sources:
        if not source.exists():
            sys.exit(f"{pattern} in package.json points to a missing resource: {source}")
        if source.parent.suffix == ".lproj" and source.name == "Localizable.strings" and not source.is_file():
            sys.exit(f"{pattern} in package.json needs a regular localization file: {source}")
    return sources


def copy_data(tree, pattern, output):
    for source in data_files(tree, pattern):
        folder = output / source.parent.name if source.parent.suffix == ".lproj" else output
        if folder != output and folder.is_symlink():
            folder.unlink()
        folder.mkdir(exist_ok=True)
        if source.parent.name == "en.lproj" and source.name == "Localizable.strings":
            write_binary_strings(source, folder / source.name)
        elif source.is_dir():
            shutil.copytree(source, folder / source.name)
        else:
            shutil.copy2(source, folder / source.name)


def add_menu_entry(tree, desktop, output):
    entry, icon = Path(desktop["entry"]).name, Path(desktop["entry"]).with_suffix(Path(desktop["icon"]).suffix).name
    shutil.copy2(tree / desktop["entry"], output / entry)
    shutil.copy2(tree / desktop["icon"], output / icon)
    for name, text in (("add-to-menu", MENU.replace("@ENTRY@", entry).replace("@OWN@", " ".join(OWN_ENTRIES)).replace("@AUTOSTART@", AUTOSTART_ENTRY).replace("@ICON@", icon)), ("uninstall", UNINSTALL.replace("@FILES@", FILES))):
        script = output / name
        script.write_text(text)
        script.chmod(0o755)


def list_files(output):
    manifest = output / FILES
    names = [path.relative_to(output).as_posix() + ("/" if path.is_dir() else "")
             for path in sorted(output.rglob("*"), reverse=True) if path != manifest]
    if any("\n" in name or name.endswith("\r") for name in names):
        sys.exit("a package file name contains a line break, which uninstall cannot represent")
    fd, temporary = tempfile.mkstemp(prefix=f".{FILES}.", dir=output)
    temporary = Path(temporary)
    try:
        with os.fdopen(fd, "w") as file:
            file.write("\n".join([*names, FILES, ""]))
        temporary.chmod(0o644)
        temporary.replace(manifest)
    finally:
        temporary.unlink(missing_ok=True)


def load(script):
    if str(script.parent) not in sys.path:
        sys.path.append(str(script.parent))
    specification = importlib.util.spec_from_file_location(script.stem, script)
    module = importlib.util.module_from_spec(specification)
    specification.loader.exec_module(module)
    return module


def system_licences(paths):
    licences, candidates = {}, {}
    for path in paths:
        real = Path(path).resolve()
        if "/lib/swift/linux/" in real.as_posix():
            licences[path] = "Swift.txt", real.parents[3] / "share/swift/LICENSE.txt"
        else:
            candidates[path] = str(real), str(path), str(real).removeprefix("/usr")
    if not candidates or not shutil.which("dpkg"):
        return licences
    names = dict.fromkeys(name for group in candidates.values() for name in group)
    found = subprocess.run(["dpkg", "-S", *names], capture_output=True, text=True)
    if found.returncode not in (0, 1):
        return licences
    owners = {}
    for line in found.stdout.splitlines():
        package, _, name = line.partition(": ")
        owners.setdefault(name, package.partition(":")[0])
    for path, group in candidates.items():
        for name in group:
            if name in owners:
                owner = owners[name]
                licences[path] = f"{owner}.txt", DOCUMENTS / owner / "copyright"
                break
    return licences


def pacman_spdx_files(identifier: str, common: Path) -> list[Path]:
    aliases = {"GPL2": "GPL-2.0-or-later", "LGPL3": "LGPL-3.0-or-later"}
    files = []
    depth = 0
    needs_term = True
    for token in re.split(r"([()]| (?:AND|OR) )", identifier):
        term = token.strip()
        if not term:
            continue
        if term == "(" and needs_term:
            depth += 1
            continue
        if term == ")" and not needs_term and depth:
            depth -= 1
            continue
        if term in ("AND", "OR") and not needs_term:
            needs_term = True
            continue
        if not needs_term or term in ("AND", "OR"):
            return []
        match = re.fullmatch(r"([a-zA-Z0-9][a-zA-Z0-9.+-]*)(?: WITH ([a-zA-Z0-9][a-zA-Z0-9.+-]*))?", term)
        if not match:
            return []
        licence, exception = match.groups()
        files.append(common / f"{aliases.get(licence, licence)}.txt")
        if exception:
            files.append(common / "exceptions" / f"{exception}.txt")
        needs_term = False
    return files if not depth and not needs_term and all(file.is_file() for file in files) else []


def pacman_query(*arguments):
    return subprocess.run(["pacman", "--color", "never", *arguments], capture_output=True, text=True,
                          env=os.environ | {"LC_ALL": "C", "COLUMNS": "0"})


def pacman_owners(paths):
    resolved = {path: str(Path(path).resolve()) for path in paths}
    if not resolved or not shutil.which("pacman"):
        return {}
    result = pacman_query("-Qo", "--", *dict.fromkeys(resolved.values()))
    if result.returncode not in (0, 1):
        return {}
    owners = {}
    for line in result.stdout.splitlines():
        path, marker, package = line.rpartition(" is owned by ")
        if marker:
            owners[path] = package.partition(" ")[0]
    return {path: owners[real] for path, real in resolved.items() if real in owners}


def copy_pacman_licences(owner: str, folder: Path, copied: set[str]) -> bool:
    def query(*arguments: str) -> str | None:
        done = pacman_query(*arguments)
        return done.stdout if done.returncode == 0 else None

    if not re.fullmatch(r"[a-zA-Z0-9@._+-]+", owner) or owner in (".", ".."):
        return False
    if owner in copied:
        return True
    package_licenses = Path("/usr/share/licenses") / owner
    package_files = query("-Qlq", "--", owner)
    if package_files is None:
        return False
    listed = [Path(name) for name in package_files.splitlines()
              if name.startswith(f"{package_licenses}/") and not name.endswith("/")]
    if not all(file.is_file() for file in listed):
        return False
    declared = re.search(r"^Licenses[ \t]*:[ \t]*(.+)$", query("-Qi", "--", owner) or "", re.M)
    identifiers = re.split(r"[ \t]{2,}", declared[1].strip()) if declared else []
    common = Path("/usr/share/licenses/spdx")
    groups = [pacman_spdx_files(name, common) for name in identifiers]
    if not listed and (not groups or not all(groups)):
        return False
    shared = dict.fromkeys(file for group in groups for file in group)
    destination = folder / "arch" / owner
    for source in [*listed, *shared]:
        base = package_licenses if source.is_relative_to(package_licenses) else common.parent
        target = destination / source.relative_to(base)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
    copied.add(owner)
    return True


def library_licences(output, found, own):
    folder = output / "licenses"
    folder.mkdir(exist_ok=True)
    missing = []
    copied = set()
    licences = system_licences(path for name, path in found.items() if name not in own)
    owners = pacman_owners(path for name, path in found.items() if name not in own and path not in licences)
    for name, path in found.items():
        if name in own:
            absent = [file for file in own[name] if not (output / file).is_file()]
            if absent or not own[name]:
                missing.append(f"{name} has no licence: {', '.join(absent) or 'package.json names no file for it'}")
            continue
        target, source = licences.get(path, (None, None))
        if not source or not source.is_file():
            if path not in owners or not copy_pacman_licences(owners[path], folder, copied):
                missing.append(f"no licence for {name} from {path}: name its files under libraries in package.json")
            continue
        shutil.copy2(source, folder / target)
        for common in set(re.findall(rb"/usr/share/common-licenses/([\w.+-]*[\w+])", source.read_bytes())):
            if (COMMON_LICENCES / common.decode()).is_file():
                (folder / "common-licenses").mkdir(exist_ok=True)
                shutil.copy2(COMMON_LICENCES / common.decode(), folder / "common-licenses" / common.decode())
    if missing:
        sys.exit("\n".join(missing))


def rust_licences(output, folders):
    notices = output / "licenses/rust"
    notices.mkdir(parents=True, exist_ok=True)
    listed = {}
    for entry in folders:
        folder, manifest = entry if isinstance(entry, tuple) else (entry, None)
        host = re.search("^host: (.*)$", run("rustc", "-vV", cwd=folder, capture_output=True, encoding="utf-8").stdout, re.M).group(1)
        manifest_args = ("--manifest-path", manifest) if manifest is not None else ()
        metadata = json.loads(run("cargo", "metadata", "--locked", "--format-version", "1", "--filter-platform", host, *manifest_args, cwd=folder, capture_output=True, encoding="utf-8").stdout)
        nodes = {node["id"]: node for node in metadata["resolve"]["nodes"]}
        crates = {crate["id"]: crate for crate in metadata["packages"]}
        waiting = [metadata["resolve"]["root"]] if metadata["resolve"]["root"] else list(metadata["workspace_members"])
        linked = set()
        while waiting:
            one = waiting.pop()
            if one in linked:
                continue
            linked.add(one)
            waiting += [dependency["pkg"] for dependency in nodes[one]["deps"]
                        if any(kind["kind"] is None for kind in dependency["dep_kinds"]) and not any(target["kind"] == ["proc-macro"] for target in crates[dependency["pkg"]]["targets"])]
        for crate in (crates[one] for one in linked):
            name = f"{crate['name']}-{crate['version']}"
            root = Path(crate["manifest_path"]).parent
            files = [file for file in root.iterdir() if file.is_file() and (CRATE_LICENCE.match(file.name) or file.name == crate["license_file"])]
            for file in files:
                (notices / name).mkdir(exist_ok=True)
                shutil.copy2(file, notices / name / file.name)
            listed[name] = f"{crate['license'] or 'no licence field'}{'' if files else ', the crate holds no licence file'}"
    (notices / "CRATES.txt").write_text("".join(f"{name}: {about}\n" for name, about in sorted(listed.items())))


def collect_libraries(output, programs, own):
    libraries = output / "lib"
    (libraries / "sound").mkdir(parents=True)
    found, used_by = {}, {}
    multiarch = loader = sound_consumer = ""
    loader_architectures = {"ld-linux-x86-64.so.2": "x86_64-linux-gnu", "ld-linux-aarch64.so.1": "aarch64-linux-gnu"}
    environment = {name: value for name, value in os.environ.items() if name != "LD_PRELOAD"}
    for program in (*programs, *own):
        interpreter = ""
        for line in run_ldd(output / program, environment).stdout.splitlines():
            name, _, path = line.strip().partition(" => ")
            if name.startswith("/"):
                candidate = name.partition(" (")[0]
                directory, _, filename = candidate.rpartition("/")
                architecture = loader_architectures.get(filename)
                if architecture:
                    if directory in ("/lib", "/lib64", "/usr/lib", "/usr/lib64", f"/lib/{architecture}", f"/usr/lib/{architecture}"):
                        interpreter = candidate
                    if program == programs[0]:
                        multiarch = architecture
            if path == "not found":
                sys.exit(f"{program} needs {name}")
            if path.startswith("/") and not name.startswith("/"):
                found[name] = re.sub(r"\s+\(0x[0-9a-fA-F]+\)$", "", path)
                path = found[name]
                if name == "libasound.so.2" and not sound_consumer:
                    sound_consumer = program
                if name in used_by and (name.startswith("libasound.") or not system_library(name)):
                    previous, consumer = used_by[name]
                    if previous != path and not os.path.samefile(previous, path) and not filecmp.cmp(previous, path, shallow=False):
                        sys.exit(f"{consumer} needs {name} from {previous}, but {program} needs it from {path}; the package can hold only one copy")
                used_by[name] = path, program
        if program == sound_consumer:
            loader = interpreter
    shipped = {}
    for name, path in found.items():
        if name.startswith("libasound."):
            shutil.copy2(path, libraries / "sound" / name)
        elif system_library(name):
            continue
        elif name not in own:
            shutil.copy2(path, libraries / name)
        shipped[name] = path
    launcher = output / "Telegram"
    folders = f"/lib/{multiarch} /usr/lib/{multiarch}" if multiarch else ""
    launcher.write_text(LAUNCHER.replace("@LOADER@", shlex.quote(loader)).replace("@CONSUMER@", shlex.quote(sound_consumer))
                        .replace("@PROGRAM@", shlex.quote(programs[0])).replace("@MULTIARCH@", folders))
    launcher.chmod(0o755)
    return shipped


def collect_alsa_data(output):
    source = Path("/usr/share/alsa")
    target = output / "lib/sound/alsa"
    files = [source / "alsa.conf"]
    for directory in ("cards", "pcm"):
        entries = sorted((source / directory).glob("*.conf"))
        if not entries:
            sys.exit(f"bundled ALSA needs its configuration files in {source / directory}")
        files.extend(entries)
    shipped = {}
    for file in files:
        if not file.is_file() or not file.resolve().is_relative_to(source.resolve()):
            sys.exit(f"bundled ALSA needs a configuration file in {source}: {file}")
        relative = file.relative_to(source)
        destination = target / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(file, destination)
        shipped[f"alsa/{relative.as_posix()}"] = str(file)
    return shipped


def windows_header(file):
    start = file.read(64)
    if len(start) == 64 and start[:2] == b"MZ":
        offset = struct.unpack_from("<I", start, 0x3C)[0]
        file.seek(offset)
        header = file.read(24)
        if len(header) == 24 and header[:4] == b"PE\0\0":
            machine, count, _, _, _, size = struct.unpack_from("<HHIIIH", header, 4)
            return MACHINES.get(machine, hex(machine)), count, size, offset + 24
    raise ValueError(f"{file.name} is not a Windows program or library")


def architecture_of(path):
    with path.open("rb") as file:
        return windows_header(file)[0]


def executable(path):
    with path.open("rb") as file:
        architecture, count, size, optional = windows_header(file)
        with mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
            return architecture, windows_imports(data, count, size, optional)


def windows_imports(data, count, size, optional):
    directories = optional + (112 if struct.unpack_from("<H", data, optional)[0] == 0x20B else 96)
    entries = struct.unpack_from("<I", data, directories - 4)[0]
    sections = [struct.unpack_from("<IIII", data, optional + size + 40 * index + 8) for index in range(count)]

    def offset(address):
        return next(raw + address - start for length, start, stored, raw in sections if start <= address < start + max(length, stored))

    imports = set()
    for index, stride, field in ((1, 20, 12), (13, 32, 4)):
        table = struct.unpack_from("<I", data, directories + 8 * index)[0] if index < entries else 0
        while table and (name := struct.unpack_from("<I", data, offset(table) + field)[0]):
            start = offset(name)
            imports.add(terminated(data, start).decode("ascii").lower())
            table += stride
    return imports


def matching(folders, name, architecture):
    for folder in folders:
        path = Path(folder, name)
        if path.is_file() and architecture_of(path) == architecture:
            return path
    return None


def swift_target():
    information = json.loads(run("swiftc", "-print-target-info", capture_output=True, encoding="utf-8").stdout)
    name = information["target"]["triple"].split("-")[0]
    return ARCHITECTURES.get(name, name), information["paths"]["runtimeLibraryPaths"]


def check_paths(*paths):
    for path in paths:
        if SYSTEM == "Windows" and not str(path).isascii():
            sys.exit(f"Swift for Windows can't use {path}: choose a path without accents and non-Latin letters")


def only(values, name, source):
    found = sorted(set(values))
    if len(found) != 1 or not found[0] or "$" in found[0]:
        sys.exit(f"{source} must give one {name}, and it gives {', '.join(repr(value) if value else 'no value' for value in found) or 'no value'}")
    return found[0]


def app_folder(tree):
    root = next((folder for folder in (tree, *tree.parents) if (folder / INFORMATION[0]).is_file()), None)
    return root or sys.exit(f"the app's version is read from {INFORMATION[0]}, which is in no folder at or above {tree}")


def app_information(tree, build="Release", feed=None):
    root = app_folder(tree)
    plist, configuration, project = (root / name.format(build) for name in INFORMATION)
    for path in (configuration, project):
        if not path.is_file():
            sys.exit(f"the app's version is read from {path}, which is missing")
    text = project.read_text("utf-8")
    listed = re.search(r'/\* Build configuration list for PBXNativeTarget "Telegram" \*/ = \{.*?buildConfigurations = \((.*?)\);', text, re.S)
    versions = []
    for one in re.findall(r"(\w+) /\*", listed.group(1) if listed else ""):
        block = re.search(rf"^\t\t{one} /\*.*?^\t\t\}};", text, re.M | re.S)
        found = re.search(r'\bMARKETING_VERSION = "?([^";\n]*)"?;', block.group() if block else "")
        versions.append(found.group(1) if found else "")
    values = plistlib.loads(plist.read_bytes())
    number = values.get("CFBundleVersion")
    updates = {"SUFeedURL": feed, "SUPublicEDKey": only([values.get("SUPublicEDKey", "")], "SUPublicEDKey", plist)} if feed else {}
    return {
        "CFBundleShortVersionString": only(versions, "MARKETING_VERSION for the Telegram target", project),
        "CFBundleVersion": only([] if number is None else [str(number)], "CFBundleVersion", plist),
        "SOURCE": only(re.findall(r"^SOURCE[ \t]*=[ \t]*([^\s/]*)", configuration.read_text("utf-8"), re.M), "SOURCE", configuration),
        **updates,
    }


def icon(pictures):
    entries, data = b"", b""
    for picture in pictures:
        width, height = struct.unpack_from(">II", picture, 16)
        entries += struct.pack("<BBBBHHII", width % 256, height % 256, 0, 0, 1, 32, len(picture), 6 + 16 * len(pictures) + len(data))
        data += picture
    return struct.pack("<HHH", 0, 1, len(pictures)) + entries + data


def windows_icon(tree, folder):
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / "Telegram.ico"
    path.write_bytes(icon([(app_folder(tree) / ICONS.format(size)).read_bytes() for size in (16, 32, 64, 128, 256)]))
    return path


def windows_resource(tree, folder, information):
    windows_icon(tree, folder)
    version = information["CFBundleShortVersionString"]
    script = RESOURCE.format(numbers=",".join(map(str, (numbers(version) + [0, 0, 0])[:3] + [0])), version=version, build=information["CFBundleVersion"])
    (folder / "Telegram.rc").write_text(script, "ascii")
    run("llvm-rc", "/fo", "Telegram.res", "Telegram.rc", cwd=folder)
    return folder / "Telegram.res"


def setup_compiler():
    folders = [Path(os.environ[name]) / "Inno Setup 6" for name in ("ProgramFiles(x86)", "ProgramFiles") if name in os.environ]
    folders.append(Path(os.environ.get("LOCALAPPDATA", "")) / "Programs/Inno Setup 6")
    found = shutil.which("ISCC") or next((str(folder / "ISCC.exe") for folder in folders if (folder / "ISCC.exe").is_file()), None)
    return found or sys.exit("ISCC is missing: install Inno Setup 6 from jrsoftware.org or leave --setup out")


def windows_setup(tree, script, package, architecture, version):
    with tempfile.TemporaryDirectory() as scratch:
        values = {
            "Version": version,
            "Architecture": {"x64": "x64compatible"}.get(architecture, architecture),
            "Folder": package.parent,
            "Name": f"{package.name}-setup",
            "Package": package,
            "Icon": windows_icon(tree, Path(scratch)),
        }
        run(setup_compiler(), "/Qp", *(f"/D{name}={value}" for name, value in values.items()), script)
    return package.parent / f"{package.name}-setup.exe"


def numbers(version):
    return [int(part) for part in re.findall(r"\d+", version)[:3]]


def check_rust(architecture, folder, manifest):
    information = run("rustc", "-vV", cwd=folder, capture_output=True, encoding="utf-8").stdout
    host, release = (re.search(rf"^{name}: (.*)$", information, re.M).group(1) for name in ("host", "release"))
    wanted = f"{'aarch64' if architecture == 'arm64' else 'x86_64'}-pc-windows-msvc"
    if host != wanted:
        sys.exit(f"Swift builds for {architecture} and Rust in {folder.name} for {host}: run rustup set default-host {wanted} and rustup default stable")
    needed = re.search(r'^rust-version = "(.+)"', manifest.read_text("utf-8"), re.M).group(1)
    if numbers(release) < numbers(needed):
        sys.exit(f"Rust in {folder.name} is {release} and the engine needs {needed}: run rustup update stable and rustup default stable")


def check_assembler(folder):
    information = run("rustc", "-vV", cwd=folder, capture_output=True, encoding="utf-8").stdout
    if re.search("^host: x86_64-", information, re.M) and shutil.which("nasm") is None:
        sys.exit(f"nasm is not on PATH: {NASM}. The H.264 decoder needs it on x86-64")


def visual_cpp_folders(architecture):
    roots = [Path(os.environ["VCToolsRedistDir"])] if os.environ.get("VCToolsRedistDir") else []
    finder = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"), "Microsoft Visual Studio/Installer/vswhere.exe")
    if finder.exists():
        found = run(finder, "-products", "*", "-prerelease", "-sort", "-utf8", "-property", "installationPath", capture_output=True, encoding="utf-8").stdout
        for installation in found.splitlines():
            versions = Path(installation, "VC/Redist/MSVC").glob("[0-9]*.*")
            roots += sorted(versions, key=lambda path: numbers(path.name), reverse=True)
    return [folder for root in roots for folder in sorted((root / architecture).glob("Microsoft.VC*.CRT"))] + [system_folder()]


def system_folder():
    return Path(os.environ["SYSTEMROOT"], "System32")


def copy_swift_libraries(output, architecture, swift_folders, *, copy=shutil.copy2):
    core = matching(swift_folders, "swiftCore.dll", architecture)
    if core is None:
        sys.exit(f"swiftCore.dll for {architecture} is in none of these folders: {', '.join(map(str, swift_folders)) or 'PATH is empty'}. Install the {architecture} Swift toolchain with its runtime and open a new terminal")
    for library in core.parent.glob("*.dll"):
        if architecture_of(library) == architecture:
            copy(library, output / library.name)
    return core


def collect_runtime(output, architecture, swift_folders, visual_folders, system):
    core = copy_swift_libraries(output, architecture, swift_folders)
    waiting = [path for path in sorted(output.iterdir()) if path.suffix.lower() in (".exe", ".dll")]
    present = {path.name.lower() for path in waiting}
    while waiting:
        program = waiting.pop()
        built, imports = executable(program)
        if built != architecture:
            sys.exit(f"{program.name} is built for {built}, but this package is for {architecture}")
        for name in sorted(imports - present):
            if VISUAL_CPP.fullmatch(name):
                source = matching(visual_folders, name, architecture)
                if source is None:
                    sys.exit(f"{program.name} needs {name} for {architecture}. Install the C++ {architecture} build tools in the Visual Studio Installer, or the {architecture} Visual C++ Redistributable")
                shutil.copy2(source, output / name)
                waiting.append(output / name)
                present.add(name)
            elif not WINDOWS_SET.fullmatch(name) and not (system / name).exists():
                sys.exit(f"{program.name} needs {name}, which is neither part of Windows nor in {core.parent} for {architecture}")


def compressed_blocks(data):
    place = 8
    block_size = 16 * 1024
    while place < len(data):
        length, kind = struct.unpack_from(">I4s", data, place)
        start = place + 8
        place += length + 12
        if kind != b"IDAT":
            continue
        chunk = memoryview(data)[start:start + length]
        for offset in range(0, len(chunk), block_size):
            yield chunk[offset:offset + block_size]


def scanlines(data, stride, height):
    decoder = zlib.decompressobj()
    line = bytearray()
    for block in compressed_blocks(data):
        while block and not decoder.eof:
            line.extend(decoder.decompress(block, stride + 1 - len(line)))
            block = decoder.unconsumed_tail
            if len(line) == stride + 1:
                if height == 0:
                    raise ValueError("the screenshot has extra rows")
                yield line[0], line[1:]
                height -= 1
                line.clear()
    if height or line or not decoder.eof:
        raise ValueError("the screenshot has incomplete or extra pixel data")


def picture(data):
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("the screenshot is not a PNG file")
    header_size = struct.unpack_from(">I", data, 8)[0]
    width, height, depth, colour, _, _, interlaced = struct.unpack(">IIBBBBB", memoryview(data)[16:16 + header_size])
    size = {2: 3, 6: 4}.get(colour)
    if not width or not height or depth != 8 or size is None or interlaced:
        raise ValueError("the screenshot is not a plain RGB or RGBA picture")
    stride = width * size
    above = bytes(stride)
    pixels = Counter()
    for method, line in scanlines(data, stride, height):
        if method == 1:
            for index in range(size, stride):
                line[index] = (line[index] + line[index - size]) & 255
        elif method == 2:
            for index in range(stride):
                line[index] = (line[index] + above[index]) & 255
        elif method == 3:
            for index in range(stride):
                left = line[index - size] if index >= size else 0
                line[index] = (line[index] + (left + above[index]) // 2) & 255
        elif method == 4:
            for index in range(size):
                line[index] = (line[index] + above[index]) & 255
            for index in range(size, stride):
                left, up, corner = line[index - size], above[index], above[index - size]
                to_left, to_up = abs(up - corner), abs(left - corner)
                to_corner = abs(left + up - 2 * corner)
                if to_left <= to_up and to_left <= to_corner:
                    near = left
                elif to_up <= to_corner:
                    near = up
                else:
                    near = corner
                line[index] = (line[index] + near) & 255
        elif method:
            raise ValueError(f"unknown PNG filter {method}")
        above = bytes(line)
        pixels.update(above[index:index + size] if size == 3 or above[index + 3] else b"\0\0\0\0"
                      for index in range(0, stride, size))
    return width, height, pixels


def launched(programs):
    return "Telegram" if SYSTEM == "Linux" else programs[0]


def without_network():
    command = ["unshare", "-rn"]
    if SYSTEM == "Linux" and shutil.which(command[0]) and subprocess.run([*command, "true"], capture_output=True).returncode == 0:
        return command
    return []


def said(run):
    return ((run.stdout or b"") + (run.stderr or b"")).decode(errors="replace")


def smoke(package, program, arguments):
    with tempfile.TemporaryDirectory(prefix="Telegram package ", ignore_cleanup_errors=True) as scratch:
        folder = Path(scratch)
        unpacked = folder / "unpacked"
        unpacked.mkdir()
        if package.is_dir():
            shutil.copytree(package, unpacked / package.name)
        else:
            shutil.unpack_archive(package, unpacked)
        try:
            program = next(unpacked.iterdir()) / program
        except StopIteration:
            sys.exit(f"{package.name} has no package folder")
        environment = linux_package_environment() if SYSTEM == "Linux" else dict(os.environ)
        if SYSTEM == "Windows":
            environment["PATH"] = os.pathsep.join(map(str, (system_folder(), system_folder().parent)))
        elif SYSTEM == "Linux":
            for key, prefix in (("XDG_DATA_HOME", "xdg-data-"), ("XDG_CONFIG_HOME", "xdg-config-")):
                environment[key] = tempfile.mkdtemp(prefix=prefix, dir=folder)
        shot = folder / "shot.png"
        try:
            result = subprocess.run([*without_network(), str(program), "--root", str(folder / "data"), *arguments, "--shot", str(shot)], cwd=folder, env=environment, capture_output=True, timeout=300)
        except OSError as error:
            sys.exit(f"{program.name} from {package.name} could not start: {error}")
        except subprocess.TimeoutExpired as stopped:
            sys.exit(f"{program.name} from {package.name} did not finish its screenshot in five minutes\n{said(stopped)}")
        if result.returncode or not shot.exists():
            sys.exit(f"{program.name} from {package.name} ended with code {result.returncode} and {'a' if shot.exists() else 'no'} screenshot\n{said(result)}")
        width, height, pixels = picture(shot.read_bytes())
        if len(pixels) < 16 or pixels.most_common(1)[0][1] > 0.99 * width * height:
            sys.exit(f"the {width}x{height} screenshot of {package.name} is blank\n{said(result)}")
        print(f"{package.name} starts and draws {len(pixels)} colours in {width}x{height}")


class App:
    def __init__(self, tree, jobs=None, *, check_tools=False):
        manifest = tree / "package.json"
        try:
            description = json.loads(manifest.read_text("utf-8"))
        except FileNotFoundError:
            sys.exit(f"package manifest not found: {manifest}")
        except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
            sys.exit(f"cannot read package manifest {manifest}: {error}")
        if not isinstance(description, dict):
            sys.exit(f"cannot read package manifest {manifest}: expected a JSON object")
        required = {"licenses", "programs", "smoke"}
        required |= {"engine"} if "script" in description else {"assembled", "crates", "prebuilt", "resources", "rust", "window"}
        if missing := sorted(required - description.keys()):
            sys.exit(f"cannot read package manifest {manifest}: missing required fields {', '.join(missing)}")
        programs = description["programs"]
        if not isinstance(programs, list) or not programs or not all(isinstance(name, str) and name for name in programs):
            sys.exit(f"cannot read package manifest {manifest}: programs must be a non-empty list of non-empty strings")
        if check_tools:
            for tool, hint in TOOLS.items():
                if shutil.which(tool) is None:
                    sys.exit(f"{tool} is not on PATH: {hint}")
        self.tree = tree
        self.jobs = jobs
        self.script = tree / description["script"] if "script" in description else None
        self.licenses = description["licenses"]
        self.ffmpeg_licenses = description.get("ffmpegLicenses", {})
        self.library_licences = description.get("libraries")
        self.rust_crates = description.get("rustCrates", [])
        self.smoke = description["smoke"]
        self.source_data = description.get("sourceData", [])
        self.data = [*self.source_data, *description.get("data", [])]
        self.desktop = description.get("desktop")
        self.oldest = description.get("oldest")
        self.setup = description.get("setup")
        self.programs = [PROGRAM(name) for name in programs]
        self.prebuilt, self.files = [], []
        if self.script:
            self.engine = tree / description["engine"]
            self.resources = self.window = None
            helpers = load(self.script).HELPERS
            self.programs += [PROGRAM(name) for names in helpers.values() for name in names]
            return
        self.window = description["window"]
        self.crates = description["crates"]
        self.assembled = tree / description["assembled"]
        self.rust = tree / description["rust"]
        self.resources = description["resources"]
        for variable, parts in description["prebuilt"].items():
            if folder := os.environ.get(variable):
                linux = parts["linux"] if SYSTEM == "Linux" else {"libraries": [], "programs": []}
                self.prebuilt += [Path(folder) / LIBRARY(name) for name in (*parts["libraries"], *linux["libraries"])]
                self.programs += linux["programs"]

    def rust_folders(self):
        engine = Path(os.environ.get("TELEGRAM_ENGINE") or self.tree / ".build/engine") if self.script else None
        folders = []
        for crate in self.rust_crates:
            if isinstance(crate, dict):
                override = os.environ.get(crate["cwdEnv"]) if "cwdEnv" in crate else None
                directory = self.tree / (override or crate["cwd"])
                directory = (directory / crate.get("subdir", "")).resolve()
                folders.append((directory, (self.tree / crate["manifest"]).resolve()) if "manifest" in crate else directory)
            elif crate.startswith("engine:"):
                folders.append((engine / crate.removeprefix("engine:")).resolve())
            else:
                folders.append((self.tree / crate).resolve())
        return folders

    def libraries(self):
        return [] if self.script else [LIBRARY(self.window["library"]), *(path.name for path in self.prebuilt)]

    def build_with_script(self, configuration):
        engine = Path(os.environ.get("TELEGRAM_ENGINE") or self.tree / ".build/engine").resolve()
        jobs = ["--jobs", self.jobs] if self.jobs is not None else []
        run(sys.executable, "-B", self.engine, engine, *jobs)
        command = [sys.executable, "-B", self.script, "--configuration", configuration, "--engine", engine, *jobs]
        if SYSTEM == "Linux" and self.script.parts[-3:] == ("packages", "TelegramHost", "build.py"):
            environment = os.environ.copy()
            environment.pop("PYTHONIOENCODING", None)
            last = b""
            with subprocess.Popen(list(map(str, command)), stdout=subprocess.PIPE, env=environment) as process:
                for line in process.stdout:
                    sys.stdout.buffer.write(line)
                    sys.stdout.buffer.flush()
                    last = line
                if status := process.wait():
                    raise subprocess.CalledProcessError(status, command)
            program = Path(os.fsdecode(last.removesuffix(b"\n")))
            if not program.is_absolute() or program.name != "Telegram" or not program.is_file():
                sys.exit(f"{self.script} did not report the Telegram executable")
            return program.parent, None
        run(*command)
        if SYSTEM == "Windows":
            script = load(self.script)
            products = script.products(configuration, **script.variables(engine))
            self.files = script.package_files(products) if hasattr(script, "package_files") else script.files(engine)
            return products, None
        return self.tree / ".build" / configuration, None

    def build(self, configuration="release"):
        if self.script:
            return self.build_with_script(configuration)
        jobs = ["--jobs", self.jobs] if self.jobs is not None else []
        folders = {**self.crates, self.window["variable"]: self.window["crate"]}
        targets = {name: Path(os.environ.get(name, self.tree / folder / "target/release")).resolve() for name, folder in folders.items()}
        for name, folder in self.crates.items():
            run("cargo", "build", "--release", "--locked", "--lib", "--target-dir", targets[name].parent, *jobs, cwd=self.tree / folder)
        window, library = targets[self.window["variable"]], LIBRARY(self.window["library"])
        link = ["--", "-C", f"link-arg=-Wl,{LINK}{library}"] if LINK else []
        run("cargo", "rustc", "--release", "--locked", "--lib", "--crate-type", "cdylib", "--features", "capture", "--target-dir", window.parent, *jobs, *link, cwd=self.tree / self.window["crate"])
        if SYSTEM == "Windows":
            shutil.copy2(window / f"{library}.lib", window / Path(library).with_suffix(".lib"))
        command = ["swift", "build", "-c", configuration, *(["--static-swift-stdlib"] if SYSTEM == "Linux" else [])]
        environment = os.environ | {name: path.as_posix() for name, path in targets.items()} | {"CLIENT_PACKAGE": "1"}
        for program in self.programs:
            run(*command, "--product", program.removesuffix(".exe"), *jobs, cwd=self.tree, env=environment)
        products = Path(run(*command, "--show-bin-path", cwd=self.tree, env=environment, capture_output=True, encoding="utf-8").stdout.strip())
        return products, window / library

    def helper_files(self):
        script = load(self.script)
        if hasattr(script, "helper_files"):
            yield from script.helper_files()
            return
        with tempfile.TemporaryDirectory() as staged:
            jobs = self.jobs if self.jobs is not None else os.cpu_count() or 1
            script.build_helpers(Path(staged), jobs)
            yield from Path(staged).iterdir()

    def copy_helper_files(self, output):
        for path in self.helper_files():
            if path.name in self.programs or path.suffix.lower() == ".dll":
                continue
            if path.is_dir():
                shutil.copytree(path, output / path.name, dirs_exist_ok=True)
            else:
                shutil.copy2(path, output / path.name)

    def check_source_data(self):
        for pattern in self.source_data:
            data_files(self.tree, pattern)
        if SYSTEM == "Linux" and self.desktop:
            for kind in ("entry", "icon"):
                path = self.tree / self.desktop[kind]
                if not path.is_file():
                    sys.exit(f"desktop {kind} is not a file: {path}")

    def collect(self, output, products, window):
        symbols = output.with_name(f"{output.name}-symbols")
        for library in (window, *self.prebuilt) if window else ():
            shutil.copy2(library, output)
        for program in self.programs:
            shutil.copy2(products / program, output / packed(program))
            keep_symbols(products / program, output / packed(program), symbols)
            run(*STRIP, output / packed(program))
        if self.resources:
            shutil.copytree(self.tree / self.resources, output / self.resources)
        for name, source in self.licenses.items():
            (output / name).write_bytes(licence_text(self.tree, source))
        if self.ffmpeg_licenses:
            build = load(self.script)
            cache = build.FFMPEG / build.architecture()
            licences = load(build.CALLS).ffmpeg_licences(cache, self.ffmpeg_licenses.values())
            for name, codec in self.ffmpeg_licenses.items():
                (output / name).write_bytes(licences[codec])
        for pattern in ("*.bundle", "*.resources", "Assets.xcassets", "OfficialPages"):
            for bundle in products.glob(pattern):
                if not (output / bundle.name).exists():
                    shutil.copytree(bundle, output / bundle.name)
        if self.script:
            self.copy_helper_files(output)
            resources = getattr(load(self.script), "resources", None) if SYSTEM == "Linux" else None
            copy_links(products, self.tree / ".build", output, resources() if callable(resources) else ())
        for file in self.files:
            copy_file(file, output)
        for pattern in self.data:
            copy_data(self.tree, pattern, output)
        if self.desktop and SYSTEM == "Linux":
            add_menu_entry(self.tree, self.desktop, output)


def archive_package(folder, kind):
    try:
        return Path(shutil.make_archive(str(folder), kind, folder.parent, folder.name))
    except OSError as error:
        sys.exit(f"could not archive {folder.name}: {error}")


def rename_package_output(source, target):
    if sys.platform != "linux":
        source.rename(target)
        return
    import ctypes

    # Оба пути уже находятся на файловой системе каталога публикации.
    current_directory, no_replace = -100, 1  # AT_FDCWD, RENAME_NOREPLACE
    rename = getattr(ctypes.CDLL(None, use_errno=True), "renameat2", None)
    if rename is None:
        raise OSError(errno.ENOSYS, "renameat2 is unavailable", str(target))
    sys.audit("os.rename", os.fspath(source), os.fspath(target), -1, -1)
    if rename(current_directory, os.fsencode(source), current_directory, os.fsencode(target), no_replace):
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(target))


def publish(unfinished):
    moved = []
    try:
        for source in sorted(unfinished.iterdir(), key=Path.is_file):
            target = unfinished.parent / source.name
            if os.path.lexists(target):
                sys.exit(f"{target.name} appeared during the build: move it away or name a new folder")
            original = source.lstat()
            try:
                rename_package_output(source, target)
            except FileExistsError:
                sys.exit(f"{target.name} appeared during the build: move it away or name a new folder")
            moved.append((source, target, original))
    except BaseException:
        for source, target, original in reversed(moved):
            try:
                if os.path.samestat(original, target.lstat()):
                    rename_package_output(target, source)
            except OSError as error:
                print(f"could not put {target} back: {error}", file=sys.stderr)
        print(f"check the unfinished package in {unfinished}", file=sys.stderr)
        raise


def check_output_name_lengths(parent, names):
    if not hasattr(os, "pathconf"):
        return
    directory = next(path for path in (parent, *parent.parents) if path.is_dir())
    limit = os.pathconf(directory, "PC_NAME_MAX")
    if limit < 0:
        return
    for path in names:
        size = len(os.fsencode(path.name))
        if size > limit:
            sys.exit(f"{path.name} is too long for the output filesystem ({size} bytes, limit {limit}): choose a shorter output name")


def update_feed(value: str) -> str:
    try:
        address = urllib.parse.urlsplit(value)
        if value.startswith("https://") and address.hostname and not any(char.isspace() for char in address.hostname):
            # urlsplit проверяет номер порта только при чтении port.
            _ = address.port
            return value
        if value.startswith("file:") and address.path.startswith("/"):
            return value
    except ValueError:
        pass
    raise argparse.ArgumentTypeError("use an HTTPS URL with a host or an absolute file URL")


def main():
    parser = argparse.ArgumentParser(description="Build the app for Linux or Windows and pack it")
    parser.add_argument("output", type=Path, metavar="new folder")
    parser.add_argument("--tree", type=Path, default=Path.cwd(), help="the Swift package to build, with a package.json that names its parts (the current folder)")
    parser.add_argument("--configuration", choices=("debug", "release"), default="release", help="how the programs are built (release)")
    parser.add_argument("--jobs", type=int, metavar="N", help="parallel build jobs (a positive integer, defaults to each build step's own limit)")
    parser.add_argument("--feed", type=update_feed, metavar="address", help="the signed feed where the app looks for updates; without it the app never asks for one")
    parser.add_argument("--smoke", action="store_true", help="unpack the package elsewhere, start it with an empty data folder and check its screenshot; it never signs in, and on Linux it has no network where unshare allows that")
    parser.add_argument("--oldest-system", action="store_true", help="Linux: stop when a file of the package needs a newer glibc or libstdc++ than \"oldest\" in package.json names")
    parser.add_argument("--setup", action="store_true", help="on Windows, make a setup program beside the zip; it needs Inno Setup 6")
    options = parser.parse_args()
    if options.jobs is not None and options.jobs < 1:
        parser.error("--jobs must be a positive integer")
    app = App(options.tree.resolve(), jobs=options.jobs, check_tools=True)
    if app.script and SYSTEM == "Darwin":
        sys.exit(f"{app.script.name} builds packages for Linux and Windows only")
    if options.oldest_system and (SYSTEM != "Linux" or not app.oldest):
        sys.exit('--oldest-system is for Linux and an app whose package.json names "oldest"')
    if options.setup:
        if SYSTEM != "Windows" or not app.setup:
            sys.exit("--setup is for Windows and for an app whose package.json names a setup script")
        setup_compiler()
    if not app.script:
        check_assembler(app.assembled)
    check_paths(app.tree, tempfile.gettempdir())
    information = app_information(app.tree, options.configuration.capitalize(), options.feed)
    if SYSTEM == "Windows":
        architecture, swift_folders = swift_target()
        for folder in () if app.script else (*app.crates.values(), app.window["crate"]):
            check_rust(architecture, app.tree / folder, app.rust)
    os.environ.pop("CARGO_BUILD_TARGET", None)
    output = options.output.parent.resolve() / options.output.name
    if os.path.lexists(output):
        sys.exit(f"{output.name or output} is already there: move it away or name a new folder")
    kind, ending = {"Windows": ("zip", "zip"), "Linux": ("gztar", "tar.gz")}.get(SYSTEM, (None, None))
    symbols = output.with_name(f"{output.name}-symbols") if kind and app.programs else None
    setup = output.with_name(f"{output.name}-setup.exe") if options.setup else None
    related = [path for path in (Path(f"{output}.{ending}") if kind else None, setup) if path is not None]
    if symbols is not None and os.path.lexists(symbols):
        sys.exit(f"{symbols.name} is already beside the new folder: move it away, it belongs to an older package")
    for older in related:
        if os.path.lexists(older):
            sys.exit(f"{older.name} is already there: move it away, it belongs to an older package")
    check_output_name_lengths(output.parent, [path for path in (output, symbols, *related) if path is not None])
    try:
        output.parent.mkdir(parents=True, exist_ok=True)
    except OSError as error:
        sys.exit(f"cannot prepare output directory {output.parent}: {error.strerror}")
    if sys.platform == "linux":
        try:
            with tempfile.TemporaryDirectory(prefix="package-publish-", dir=output.parent) as scratch:
                source = Path(scratch) / "source"
                source.mkdir()
                rename_package_output(source, source.with_name("target"))
        except OSError as error:
            sys.exit(f"cannot publish safely in {output.parent}: atomic rename without replacement failed: {error}")
    app.check_source_data()
    unfinished = Path(tempfile.mkdtemp(prefix="unfinished-", dir=output.parent))
    try:
        folder = unfinished / output.name
        folder.mkdir()
        app.collect(folder, *app.build(options.configuration))
        (folder / "Info.plist").write_bytes(plistlib.dumps(information))
        if SYSTEM == "Windows":
            paths = [one for one in os.environ["PATH"].split(os.pathsep) if one]
            collect_runtime(folder, architecture, [*swift_folders, *paths], visual_cpp_folders(architecture), system_folder())
        if SYSTEM == "Linux":
            programs = [packed(program) for program in app.programs]
            found = collect_libraries(folder, programs, app.libraries())
            if "libasound.so.2" in found:
                found.update(collect_alsa_data(folder))
            if app.library_licences is not None:
                try:
                    library_licences(folder, found, app.library_licences)
                except SystemExit as missing:
                    if options.oldest_system:
                        raise
                    print(f"not ready to be given away: {missing}", file=sys.stderr)
                rust_licences(folder, app.rust_folders())
            relocate(folder, programs)
            check_package(folder, programs)
            if options.oldest_system:
                check_versions(folder, app.oldest)
        if app.resources:
            run(folder / launched(app.programs), "--compile", folder / app.resources)
        if app.desktop and SYSTEM == "Linux":
            list_files(folder)
        package = archive_package(folder, kind) if kind else folder
        if options.smoke:
            smoke(package, launched(app.programs), app.smoke)
        if options.setup:
            windows_setup(app.tree, app.tree / app.setup, folder, architecture, information["CFBundleShortVersionString"])
    except BaseException:
        shutil.rmtree(unfinished, ignore_errors=True)
        raise
    publish(unfinished)
    shutil.rmtree(unfinished, ignore_errors=True)
    print(output.parent / package.name)
    if symbols is not None and symbols.is_dir():
        print(f"keep {symbols}: crash reports of this package can only be read with it")
    if setup is not None:
        print(setup)


if __name__ == "__main__":
    main()
