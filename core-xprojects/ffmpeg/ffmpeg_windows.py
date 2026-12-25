import argparse
import os
import re
import shlex
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

PROJECTS = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PROJECTS / "calls"))
from calls import DOWNLOADS, PINS, TREES, pinned, unpack

TOOLS = ("clang", "clang-cl", "lld-link", "llvm-ar", "llvm-nm", "make", "meson", "nasm", "ninja", "sh")
COMPONENTS = ("decoder", "demuxer", "parser", "bsf", "protocol")
WITHOUT_APPLE = {"alac_at": "alac", "gsm_ms_at": "gsm_ms"}
C_FLAGS = "-fms-runtime-lib=dll -DNDEBUG -D_CRT_SECURE_NO_WARNINGS"
MESON = "meson setup build --buildtype=release --default-library=static -Db_vscrt=md -Dwarning_level=0"
RECIPES = {
    "vpx": [
        "sh {output}/build/vpx/configure --target=x86_64-win64-gcc --disable-examples --disable-unit-tests --disable-tools --disable-docs --disable-vp8 --disable-vp9-encoder --enable-vp9-highbitdepth '--extra-cflags={c}'",
        "make -j{jobs} SHELL=sh libvpx.a",
        "nasm -f win64 -I./ -I../ ../vpx_ports/float_control_word.asm -o float_control_word.o",
        "llvm-ar rcs libvpx.a float_control_word.o",
    ],
    "dav1d": [MESON + " -Denable_tools=false -Denable_tests=false", "ninja -C build -j{jobs}"],
    "opus": [MESON + " -Dtests=disabled -Ddocs=disabled -Dextra-programs=disabled", "ninja -C build -j{jobs}"],
    "ffmpeg": [
        "sh ./configure --cc=clang --ar=llvm-ar --nm=llvm-nm --ranlib=true --pkg-config={output}/pkg-config --target-os=win32 --arch=x86_64 '--extra-cflags={c}' '--extra-ldflags=-fms-runtime-lib=dll -Wl,-nodefaultlib:libcmt'"
        " --disable-all --disable-everything --disable-autodetect --disable-doc --disable-debug --enable-avcodec --enable-avformat --enable-swresample --enable-libopus --enable-libvpx --enable-libdav1d {components}",
        "make -j{jobs} SHELL=sh",
    ],
}
LIBRARIES = {
    "vpx": {"out/libvpx.a": "vpx.lib"},
    "dav1d": {"build/src/libdav1d.a": "dav1d.lib"},
    "opus": {"build/src/libopus.a": "opus.lib"},
    "ffmpeg": {f"lib{name}/{name}.lib": f"{name}.lib" for name in ("avformat", "avcodec", "swresample", "avutil")},
}
HEADERS = {
    "vpx": {"vpx": "vpx"},
    "dav1d": {"include/dav1d": "dav1d", "build/include/dav1d": "dav1d"},
    "opus": {"include": "opus"},
    "ffmpeg": {name: name for name in ("libavformat", "libavcodec", "libswresample", "libavutil")},
}
PKG_CONFIG = """#!/bin/sh
case "$*" in
    *--version*) echo 0.29.2 ;;
    *--exists*) ;;
    *--cflags*) echo "-I{output}/include -I{output}/include/opus" ;;
    *--libs*opus*) echo "-L{output}/lib -lopus" ;;
    *--libs*vpx*) echo "-L{output}/lib -lvpx" ;;
    *--libs*dav1d*) echo "-L{output}/lib -ldav1d" ;;
    *) exit 1 ;;
esac
"""


def components(script):
    found = {kind: re.search(rf"--enable-{kind}=(\S+)", script)[1].split(",") for kind in COMPONENTS}
    return " ".join(f"--enable-{kind}={','.join(WITHOUT_APPLE.get(name, name) for name in names)}" for kind, names in found.items())


def visual_studio():
    finder = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"), "Microsoft Visual Studio/Installer/vswhere.exe")
    found = subprocess.run([finder, "-products", "*", "-latest", "-utf8", "-property", "installationPath"], capture_output=True, encoding="utf-8").stdout.strip() if finder.is_file() else ""
    script = Path(found, "VC/Auxiliary/Build/vcvars64.bat")
    if not found or not script.is_file():
        sys.exit("install the Visual Studio Build Tools with the C++ build tools")
    lines = subprocess.run(f'cmd /d /u /c ""{script}" >nul && set"', capture_output=True, check=True).stdout.decode("utf-16-le").splitlines()
    return {name.upper(): value for name, separator, value in (line.partition("=") for line in lines) if separator and name}


def clean_environment(output, studio):
    git = shutil.which("git", path=studio["PATH"])
    unix = next((folder / "usr/bin" for folder in Path(git).resolve().parents if (folder / "usr/bin/sh.exe").is_file()), None) if git else None
    if unix is None:
        sys.exit("install Git for Windows with its Unix tools")
    kept = ("APPDATA", "COMSPEC", "INCLUDE", "LIB", "LIBPATH", "LOCALAPPDATA", "PATHEXT", "PROCESSOR_ARCHITECTURE", "PROGRAMDATA", "SDKROOT", "SYSTEMDRIVE", "SYSTEMROOT", "USERPROFILE", "WINDIR")
    temporary = (output / "build/temporary").as_posix()
    return {name: studio[name] for name in kept if name in studio} | {
        "PATH": f"{studio['PATH']};{unix}", "TEMP": temporary, "TMP": temporary, "TMPDIR": temporary, "TZ": "UTC", "LC_ALL": "C.UTF-8", "SOURCE_DATE_EPOCH": "315532800",
    }


def copy(source, target):
    def copy_file(path, place):
        data = Path(path).read_bytes()
        Path(place).write_bytes(data if b"\0" in data else data.replace(b"\r\n", b"\n"))
    shutil.copytree(source, target, ignore=shutil.ignore_patterns(".git"), copy_function=copy_file)


def compilers(name):
    if name == "vpx":
        return {"CC": "clang", "CXX": "clang++", "LD": "clang", "AR": "llvm-ar", "NM": "llvm-nm", "AS": "nasm", "STRIP": "true"}
    return {} if name == "ffmpeg" else {"CC": "clang", "CXX": "clang++"}


def build(name, output, known, environment):
    folder = output / "build" / name
    version, checksum = pinned(name) if name in PINS else (None, None)
    if name in DOWNLOADS:
        unpack(DOWNLOADS[name] / f"{name}-{version}.tar.gz", checksum, folder)
    else:
        copy(Path(str(TREES[name]).format(version=version)), folder)
    inside = folder / "out" if name == "vpx" else folder
    inside.mkdir(exist_ok=True)
    with open(folder.with_suffix(".log"), "wb") as log:
        for line in RECIPES[name]:
            command = shlex.split(line.format(**known))
            program = shutil.which(command[0], path=environment["PATH"])
            if subprocess.run([program, *command[1:]], cwd=inside, env=environment | compilers(name), stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT).returncode:
                sys.exit(f"{name} failed, see {log.name}")
    for library, target in LIBRARIES[name].items():
        shutil.copy(folder / library, output / "lib" / target)
    for source, target in HEADERS[name].items():
        for header in (folder / source).glob("*.h"):
            (output / "include" / target).mkdir(parents=True, exist_ok=True)
            shutil.copy(header, output / "include" / target)


def main():
    parser = argparse.ArgumentParser(description="Build FFmpeg with dav1d, libvpx and Opus on Windows x64")
    parser.add_argument("output", type=Path)
    parser.add_argument("--jobs", type=int, default=os.cpu_count())
    options = parser.parse_args()
    if sys.platform != "win32":
        sys.exit("run this on Windows")
    output = options.output.resolve()
    if output.exists():
        sys.exit(f"{output} is there already: remove it or choose another folder")
    if " " in str(output):
        sys.exit("choose a folder without spaces, configure can't read them")
    environment = clean_environment(output, visual_studio())
    missing = [name for name in TOOLS if shutil.which(name, path=environment["PATH"]) is None]
    if missing:
        sys.exit(f"put {', '.join(missing)} on the PATH, see core-xprojects/ffmpeg/README.md")
    for name in ("build/temporary", "include", "lib"):
        (output / name).mkdir(parents=True)
    (output / "pkg-config").write_text(PKG_CONFIG.replace("{output}", output.as_posix()), newline="\n")
    known = {"jobs": options.jobs, "output": output.as_posix(), "c": C_FLAGS, "components": components(PINS["ffmpeg"].read_text())}
    started = time.monotonic()
    with ThreadPoolExecutor() as pool:
        for name in pool.map(lambda name: build(name, output, known, environment) or name, ("vpx", "dav1d", "opus")):
            print(f"{name} is ready after {time.monotonic() - started:.0f} s", flush=True)
    build("ffmpeg", output, known, environment)
    print(f"ffmpeg is ready after {time.monotonic() - started:.0f} s")


if __name__ == "__main__":
    main()
