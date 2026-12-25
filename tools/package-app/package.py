import argparse
import glob
import importlib.util
import json
import os
import platform
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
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
NASM = {"Windows": "install it from nasm.us and add its folder to PATH", "Darwin": "run brew install nasm"}.get(SYSTEM, "install the nasm package")
MACHINES = {0x8664: "x64", 0xAA64: "arm64", 0x14C: "x86"}
ARCHITECTURES = {"x86_64": "x64", "amd64": "x64", "aarch64": "arm64", "arm64": "arm64"}
VISUAL_CPP = re.compile(r"(?:vcruntime|msvcp|concrt|vccorlib)\d+\w*\.dll")
WINDOWS_SET = re.compile(r"(?:api|ext)-ms-.*\.dll")
SYSTEM_LIBRARIES = ("ld-linux", "libc.", "libm.", "libdl.", "libpthread.", "librt.", "libresolv.", "libgcc_s.", "libstdc++.", "libasound.")
INFORMATION = ("Telegram-Mac/Info.plist", "Telegram-Mac/{}.xcconfig", "Telegram.xcodeproj/project.pbxproj")
PT_LOAD, PT_DYNAMIC, DT_STRTAB, DT_RPATH, DT_RUNPATH = 1, 2, 5, 15, 29
DT_VERNEED, DT_VERNEEDNUM, VER_FLG_WEAK = 0x6FFFFFFE, 0x6FFFFFFF, 2
BESIDE, AMONG = "$ORIGIN:$ORIGIN/lib", "$ORIGIN"
LAUNCHER = """#!/bin/sh
here=$(dirname "$(readlink -f "$0")")
for folder in /lib /usr/lib /lib64 /usr/lib64 /lib/*-linux-gnu /usr/lib/*-linux-gnu; do
    [ -e "$folder/libasound.so.2" ] && exec "$here/@PROGRAM@" "$@"
done
LD_LIBRARY_PATH="$here/lib/sound" exec "$here/@PROGRAM@" "$@"
"""
MENU = """#!/bin/sh
set -e
here=$(dirname "$(readlink -f "$0")")
case $here in
    *'"'* | *'`'* | *'$'* | *'\\'* | *%*) echo 'Move the folder to a path without ", `, $, % and backslashes' >&2; exit 1 ;;
esac
applications=${XDG_DATA_HOME:-$HOME/.local/share}/applications
mkdir -p "$applications"
{
    grep -v -e '^Exec=' -e '^Icon=' "$here/@ENTRY@"
    printf 'Exec="%s/Telegram" %%u\\nIcon=%s/@ICON@\\n' "$here" "$here"
} > "$applications/@ENTRY@"
echo "Added $applications/@ENTRY@"
"""


def run(*command, cwd=None, **options):
    return subprocess.run([str(part) for part in command], cwd=cwd, check=True, **options)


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
                yield data[strings + name:data.index(0, strings + name)].decode()
            place += step
        record += following


def check_versions(output, oldest):
    refused = []
    for path in sorted(output.rglob("*")):
        if not path.is_file():
            continue
        with path.open("rb") as file:
            if file.read(4) != b"\x7fELF":
                continue
        newest = {}
        for name in needed_versions(path.read_bytes()):
            family, _, number = name.partition("_")
            if name == "GLIBC_ABI_DT_RELR":
                number = "2.36"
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
    data = path.read_bytes()
    return [folder for _, start in search_paths(data) for folder in data[start:data.index(0, start)].decode().split(":") if folder]


def set_library_folders(path, folders):
    data = bytearray(path.read_bytes())
    for at, start in search_paths(data):
        if len(folders) > data.index(0, start) - start:
            sys.exit(f"{path.name} has no room for the library path {folders}")
        data[start:start + len(folders) + 1] = folders.encode() + b"\0"
        struct.pack_into("<q", data, at, DT_RPATH)
    path.write_bytes(data)


def relocate(output, programs):
    for program in programs:
        set_library_folders(output / program, BESIDE)
    for library in sorted((output / "lib").rglob("*")):
        if library.is_file() and any(not folder.startswith(AMONG) for folder in library_folders(library)):
            set_library_folders(library, AMONG)


def check_package(output, programs):
    for path in sorted(output.rglob("*")):
        name = path.relative_to(output).as_posix()
        if path.is_symlink():
            sys.exit(f"{name} is a link, and a package with one can't be moved")
        for folder in library_folders(path) if path.is_file() else ():
            if not folder.startswith(AMONG):
                sys.exit(f"{name} looks for libraries in {folder}, which is outside the package")
    environment = {name: value for name, value in os.environ.items() if name != "LD_LIBRARY_PATH"}
    for program in programs:
        for line in run("ldd", output / program, capture_output=True, text=True, env=environment).stdout.splitlines():
            name, _, found = line.strip().partition(" => ")
            found = re.sub(r"\s+\(0x[0-9a-fA-F]+\)$", "", found)
            if found == "not found" or found.startswith("/") and not found.startswith(f"{output}/") and not name.startswith(SYSTEM_LIBRARIES):
                sys.exit(f"{program} would load {name} from {found}, which is outside the package")


def copy_links(products, build, output):
    for link in sorted(products.iterdir()):
        if not link.is_symlink() or link.resolve().is_relative_to(build.resolve()):
            continue
        if link.is_dir():
            shutil.copytree(link, output / link.name, ignore=shutil.ignore_patterns("*.xib"), dirs_exist_ok=True)
        else:
            shutil.copy2(link, output / link.name)


def named_files(tree, pattern):
    found = sorted(glob.glob(os.path.join(glob.escape(str(tree)), pattern)))
    if not found:
        sys.exit(f"{pattern} in package.json names no file")
    return [Path(path) for path in found]


def copy_data(tree, pattern, output):
    for source in named_files(tree, pattern):
        folder = output / source.parent.name if source.parent.suffix == ".lproj" else output
        folder.mkdir(exist_ok=True)
        if source.is_dir():
            shutil.copytree(source, folder / source.name)
        else:
            shutil.copy2(source, folder / source.name)


def add_menu_entry(tree, desktop, output):
    entry, icon = Path(desktop["entry"]).name, Path(desktop["entry"]).with_suffix(Path(desktop["icon"]).suffix).name
    shutil.copy2(tree / desktop["entry"], output / entry)
    shutil.copy2(tree / desktop["icon"], output / icon)
    script = output / "add-to-menu"
    script.write_text(MENU.replace("@ENTRY@", entry).replace("@ICON@", icon))
    script.chmod(0o755)


def load(script):
    specification = importlib.util.spec_from_file_location(script.stem, script)
    module = importlib.util.module_from_spec(specification)
    specification.loader.exec_module(module)
    return module


def collect_libraries(output, programs, own):
    libraries = output / "lib"
    (libraries / "sound").mkdir(parents=True)
    found = {}
    for program in (*programs, *own):
        for line in run("ldd", output / program, capture_output=True, text=True).stdout.splitlines():
            name, _, path = line.strip().partition(" => ")
            if path == "not found":
                sys.exit(f"{program} needs {name}")
            if path.startswith("/"):
                found[name] = re.sub(r"\s+\(0x[0-9a-fA-F]+\)$", "", path)
    for name, path in found.items():
        if name.startswith("libasound."):
            shutil.copy2(path, libraries / "sound" / name)
        elif name not in own and not name.startswith(SYSTEM_LIBRARIES):
            shutil.copy2(path, libraries / name)
    launcher = output / "Telegram"
    launcher.write_text(LAUNCHER.replace("@PROGRAM@", programs[0]))
    launcher.chmod(0o755)


def executable(path):
    data = path.read_bytes()
    header = struct.unpack_from("<I", data, 0x3C)[0] if data[:2] == b"MZ" and len(data) > 0x40 else len(data)
    if data[header:header + 4] != b"PE\0\0":
        raise ValueError(f"{path} is not a Windows program or library")
    machine, count, _, _, _, size = struct.unpack_from("<HHIIIH", data, header + 4)
    optional = header + 24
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
            imports.add(data[start:data.index(b"\0", start)].decode("ascii").lower())
            table += stride
    return MACHINES.get(machine, hex(machine)), imports


def matching(folders, name, architecture):
    for folder in folders:
        path = Path(folder, name)
        if path.is_file() and executable(path)[0] == architecture:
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


def app_information(tree, build="Release"):
    root = next((folder for folder in (tree, *tree.parents) if (folder / INFORMATION[0]).is_file()), None)
    if root is None:
        sys.exit(f"the app's version is read from {INFORMATION[0]}, which is in no folder at or above {tree}")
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
    number = plistlib.loads(plist.read_bytes()).get("CFBundleVersion")
    return {
        "CFBundleShortVersionString": only(versions, "MARKETING_VERSION for the Telegram target", project),
        "CFBundleVersion": only([] if number is None else [str(number)], "CFBundleVersion", plist),
        "SOURCE": only(re.findall(r"^SOURCE[ \t]*=[ \t]*([^\s/]*)", configuration.read_text("utf-8"), re.M), "SOURCE", configuration),
    }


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


def collect_runtime(output, architecture, swift_folders, visual_folders, system):
    core = matching(swift_folders, "swiftCore.dll", architecture)
    if core is None:
        sys.exit(f"swiftCore.dll for {architecture} is in none of these folders: {', '.join(map(str, swift_folders)) or 'PATH is empty'}. Install the {architecture} Swift toolchain with its runtime and open a new terminal")
    for library in core.parent.glob("*.dll"):
        if executable(library)[0] == architecture:
            shutil.copy2(library, output)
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


def smoke(package, program, arguments):
    with tempfile.TemporaryDirectory(prefix="Telegram package ", ignore_cleanup_errors=True) as scratch:
        folder = Path(scratch)
        if package.is_dir():
            shutil.copytree(package, folder / package.name)
        else:
            shutil.unpack_archive(package, folder)
        program = next(folder.iterdir()) / program
        environment = dict(os.environ)
        if SYSTEM == "Windows":
            environment["PATH"] = os.pathsep.join(map(str, (system_folder(), system_folder().parent)))
        shot = folder / "shot.png"
        try:
            result = subprocess.run([*without_network(), str(program), "--root", str(folder / "data"), *arguments, "--shot", str(shot)], cwd=folder, env=environment, capture_output=True, timeout=300)
        except subprocess.TimeoutExpired:
            sys.exit(f"{program.name} from {package.name} did not finish its screenshot in five minutes")
        if result.returncode or not shot.exists():
            sys.exit(f"{program.name} from {package.name} ended with code {result.returncode} and {'a' if shot.exists() else 'no'} screenshot\n{(result.stdout + result.stderr).decode(errors='replace')}")
        width, height, pixels = picture(shot.read_bytes())
        if len(pixels) < 16 or pixels.most_common(1)[0][1] > 0.99 * width * height:
            sys.exit(f"the {width}x{height} screenshot of {package.name} is blank")
        print(f"{package.name} starts and draws {len(pixels)} colours in {width}x{height}")


class App:
    def __init__(self, tree):
        description = json.loads((tree / "package.json").read_text("utf-8"))
        self.tree = tree
        self.script = tree / description["script"] if "script" in description else None
        self.licenses = description["licenses"]
        self.smoke = description["smoke"]
        self.data = description.get("data", [])
        self.desktop = description.get("desktop")
        self.oldest = description.get("oldest")
        self.programs = [PROGRAM(name) for name in description["programs"]]
        self.prebuilt = []
        self.helpers = []
        if self.script:
            self.engine = tree / description["engine"]
            self.resources = self.window = None
            helpers = load(self.script).HELPERS
            self.programs += [PROGRAM(name) for names in helpers.values() for name in names]
            self.helpers = [tree.parent / package / ".build/release" for package in helpers]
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

    def libraries(self):
        return [] if self.script else [LIBRARY(self.window["library"]), *(path.name for path in self.prebuilt)]

    def build_with_script(self, configuration):
        engine = Path(os.environ.get("TELEGRAM_ENGINE") or self.tree / ".build/engine").resolve()
        run(sys.executable, "-B", self.engine, engine)
        run(sys.executable, "-B", self.script, "--configuration", configuration, "--engine", engine)
        return self.tree / ".build" / configuration, None

    def build(self, configuration="release"):
        if self.script:
            return self.build_with_script(configuration)
        folders = {**self.crates, self.window["variable"]: self.window["crate"]}
        targets = {name: Path(os.environ.get(name, self.tree / folder / "target/release")).resolve() for name, folder in folders.items()}
        for name, folder in self.crates.items():
            run("cargo", "build", "--release", "--locked", "--lib", "--target-dir", targets[name].parent, cwd=self.tree / folder)
        window, library = targets[self.window["variable"]], LIBRARY(self.window["library"])
        link = ["--", "-C", f"link-arg=-Wl,{LINK}{library}"] if LINK else []
        run("cargo", "rustc", "--release", "--locked", "--lib", "--crate-type", "cdylib", "--features", "capture", "--target-dir", window.parent, *link, cwd=self.tree / self.window["crate"])
        if SYSTEM == "Windows":
            shutil.copy2(window / f"{library}.lib", window / Path(library).with_suffix(".lib"))
        command = ["swift", "build", "-c", configuration, *(["--static-swift-stdlib"] if SYSTEM == "Linux" else [])]
        environment = os.environ | {name: path.as_posix() for name, path in targets.items()} | {"CLIENT_PACKAGE": "1"}
        for program in self.programs:
            run(*command, "--product", program.removesuffix(".exe"), cwd=self.tree, env=environment)
        products = Path(run(*command, "--show-bin-path", cwd=self.tree, env=environment, capture_output=True, encoding="utf-8").stdout.strip())
        return products, window / library

    def copy_helper_files(self, output):
        with tempfile.TemporaryDirectory() as staged:
            load(self.script).build_helpers(Path(staged), os.cpu_count() or 1)
            for path in Path(staged).iterdir():
                if path.name in self.programs:
                    continue
                if path.is_dir():
                    shutil.copytree(path, output / path.name, dirs_exist_ok=True)
                else:
                    shutil.copy2(path, output / path.name)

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
            shutil.copy2(named_files(self.tree, source)[0], output / name)
        for folder in (products, *self.helpers):
            for pattern in ("*.bundle", "*.resources"):
                for bundle in folder.glob(pattern):
                    if not (output / bundle.name).exists():
                        shutil.copytree(bundle, output / bundle.name)
        if self.script:
            self.copy_helper_files(output)
            copy_links(products, self.tree / ".build", output)
        for pattern in self.data:
            copy_data(self.tree, pattern, output)
        if self.desktop and SYSTEM == "Linux":
            add_menu_entry(self.tree, self.desktop, output)


def main():
    parser = argparse.ArgumentParser(description="Build the app for Linux or Windows and pack it")
    parser.add_argument("output", type=Path, metavar="new folder")
    parser.add_argument("--tree", type=Path, default=Path.cwd(), help="the Swift package to build, with a package.json that names its parts (the current folder)")
    parser.add_argument("--configuration", choices=("debug", "release"), default="release", help="how the programs are built (release)")
    parser.add_argument("--smoke", action="store_true", help="unpack the package elsewhere, start it with an empty data folder and check its screenshot; it never signs in, and on Linux it has no network where unshare allows that")
    parser.add_argument("--oldest-system", action="store_true", help="Linux: stop when a file of the package needs a newer glibc or libstdc++ than \"oldest\" in package.json names")
    options = parser.parse_args()
    for tool, hint in TOOLS.items():
        if shutil.which(tool) is None:
            sys.exit(f"{tool} is not on PATH: {hint}")
    app = App(options.tree.resolve())
    if app.script and SYSTEM != "Linux":
        sys.exit(f"{app.script.name} builds no package for {SYSTEM} yet: only Linux is packed this way")
    if options.oldest_system and (SYSTEM != "Linux" or not app.oldest):
        sys.exit('--oldest-system is for Linux and an app whose package.json names "oldest"')
    if not app.script:
        check_assembler(app.assembled)
    check_paths(app.tree, tempfile.gettempdir())
    information = app_information(app.tree, options.configuration.capitalize())
    if SYSTEM == "Windows":
        architecture, swift_folders = swift_target()
        for folder in (*app.crates.values(), app.window["crate"]):
            check_rust(architecture, app.tree / folder, app.rust)
    os.environ.pop("CARGO_BUILD_TARGET", None)
    output = options.output.resolve()
    if output.with_name(f"{output.name}-symbols").exists():
        sys.exit(f"{output.name}-symbols is already beside the new folder: move it away, it belongs to an older package")
    output.mkdir(parents=True)
    app.collect(output, *app.build(options.configuration))
    (output / "Info.plist").write_bytes(plistlib.dumps(information))
    if SYSTEM == "Windows":
        paths = [folder for folder in os.environ["PATH"].split(os.pathsep) if folder]
        collect_runtime(output, architecture, [*swift_folders, *paths], visual_cpp_folders(architecture), system_folder())
    if SYSTEM == "Linux":
        programs = [packed(program) for program in app.programs]
        collect_libraries(output, programs, app.libraries())
        relocate(output, programs)
        check_package(output, programs)
        if options.oldest_system:
            check_versions(output, app.oldest)
    if app.resources:
        run(output / launched(app.programs), "--compile", output / app.resources)
    kind = {"Windows": "zip", "Linux": "gztar"}.get(SYSTEM)
    package = Path(shutil.make_archive(str(output), kind, output.parent, output.name)) if kind else output
    print(package)
    if (symbols := output.with_name(f"{output.name}-symbols")).is_dir():
        print(f"keep {symbols}: crash reports of this package can only be read with it")
    if options.smoke:
        smoke(package, launched(app.programs), app.smoke)


if __name__ == "__main__":
    main()
