import argparse
import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

PROJECTS = Path(__file__).resolve().parent.parent
sys.path[:0] = [str(PROJECTS), str(PROJECTS / "calls")]
import stamp
from calls import DOWNLOADS, HERE, PINS, TREES, digests, ffmpeg_licences_present, pinned, publish_ffmpeg_licences, unpack
from calls_windows import C_FLAGS, check_arm64_compilers, clean_environment, compilers, swift_first, visual_studio

TOOLS = ("clang", "clang-cl", "lld-link", "llvm-ar", "llvm-nm", "make", "meson", "nasm", "ninja", "sh")
COMPONENTS = ("decoder", "demuxer", "parser", "bsf", "protocol")
CARDS = ",".join(f"{codec}_{kind}" for codec in ("h264", "hevc", "av1") for kind in ("d3d11va", "d3d11va2"))
WITHOUT_APPLE = {"alac_at": "alac", "gsm_ms_at": "gsm_ms"}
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
    "openh264": [MESON + " -Dtests=disabled", "ninja -C build -j{jobs} libopenh264.a"],
    "ffmpeg": [
        "sh ./configure --cc=clang --ar=llvm-ar --nm=llvm-nm --ranlib=true --pkg-config={output}/pkg-config --target-os=win32 --arch=x86_64 '--extra-cflags={c}' '--extra-ldflags=-fms-runtime-lib=dll -Wl,-nodefaultlib:libcmt'"
        " --disable-all --disable-everything --disable-autodetect --disable-doc --disable-debug --enable-avcodec --enable-avformat --enable-swresample --enable-libopus --enable-libvpx --enable-libdav1d --enable-libopenh264 --enable-encoder=aac,libopenh264 --enable-bsf=hevc_mp4toannexb --enable-d3d11va --enable-hwaccel=" + CARDS + " {components}",
        "make -j{jobs} SHELL=sh",
    ],
}
LIBRARIES = {
    "vpx": {"out/libvpx.a": "vpx.lib"},
    "dav1d": {"build/src/libdav1d.a": "dav1d.lib"},
    "opus": {"build/src/libopus.a": "opus.lib"},
    "openh264": {"build/libopenh264.a": "openh264.lib"},
    "ffmpeg": {f"lib{name}/{name}.lib": f"{name}.lib" for name in ("avformat", "avcodec", "swresample", "avutil")},
}
HEADERS = {
    "vpx": {"vpx": "vpx"},
    "dav1d": {"include/dav1d": "dav1d", "build/include/dav1d": "dav1d"},
    "opus": {"include": "opus"},
    "openh264": {"codec/api/wels": "wels"},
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
    *--libs*openh264*) echo "-L{output}/lib -lopenh264" ;;
    *) exit 1 ;;
esac
"""


def recipes(arch):
    if arch == "x64":
        return RECIPES
    return RECIPES | {
        "vpx": [RECIPES["vpx"][0].replace("x86_64-win64-gcc", "arm64-win64-gcc"), RECIPES["vpx"][1]],
        "opus": [RECIPES["opus"][0] + " -Drtcd=disabled", *RECIPES["opus"][1:]],
        "ffmpeg": [RECIPES["ffmpeg"][0].replace("--arch=x86_64", "--arch=aarch64"), *RECIPES["ffmpeg"][1:]],
    }


def components(script):
    found = {kind: re.search(rf"--enable-{kind}=(\S+)", script)[1].split(",") for kind in COMPONENTS}
    return " ".join(f"--enable-{kind}={','.join(WITHOUT_APPLE.get(name, name) for name in names)}" for kind, names in found.items())


def copy(source, target):
    def copy_file(path, place):
        data = Path(path).read_bytes()
        Path(place).write_bytes(data if b"\0" in data else data.replace(b"\r\n", b"\n"))
    shutil.copytree(source, target, ignore=shutil.ignore_patterns(".git"), copy_function=copy_file)


def build(name, output, known, environment, arch):
    folder = output / "build" / name
    version, checksum = pinned(name) if name in PINS else (None, None)
    if name in DOWNLOADS:
        unpack(DOWNLOADS[name] / f"{name}-{version}.tar.gz", checksum, folder)
    else:
        copy(Path(str(TREES[name]).format(version=version)), folder)
    environment = environment | (compilers(name, output, arch) if name in ("vpx", "ffmpeg") else {"CC": "clang", "CXX": "clang++"})
    if name == "openh264":
        (folder / "test").mkdir(exist_ok=True)
        (folder / "test/meson.build").touch()
    inside = folder / "out" if name == "vpx" else folder
    inside.mkdir(exist_ok=True)
    with open(folder.with_suffix(".log"), "wb") as log:
        for line in recipes(arch)[name]:
            command = shlex.split(line.format(**known))
            program = shutil.which(command[0], path=environment["PATH"])
            if subprocess.run([program, *command[1:]], cwd=inside, env=environment, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT).returncode:
                sys.exit(f"{name} failed, see {log.name}")
    for library, target in LIBRARIES[name].items():
        shutil.copy(folder / library, output / "lib" / target)
    for source, target in HEADERS[name].items():
        for header in (folder / source).glob("*.h"):
            (output / "include" / target).mkdir(parents=True, exist_ok=True)
            shutil.copy(header, output / "include" / target)


def outputs_present(output):
    paths = [*((output / "include" / name).with_suffix(".h") for name in LIBRARIES["ffmpeg"]),
             *(output / "lib" / name for libraries in LIBRARIES.values() for name in libraries.values())]
    try:
        return all(path.is_file() and path.stat().st_size > 0 for path in paths)
    except OSError:
        return False


def main():
    parser = argparse.ArgumentParser(description="Build FFmpeg with dav1d, libvpx, OpenH264 and Opus on Windows")
    parser.add_argument("output", type=Path)
    parser.add_argument("--jobs", type=int, default=os.cpu_count())
    parser.add_argument("--arch", choices=("x64", "arm64"), default="arm64" if platform.machine().lower() in ("arm64", "aarch64") else "x64")
    parser.add_argument("--msvc-version", default="", help="an installed Visual Studio toolset, for ARM64 only")
    options = parser.parse_args()
    if sys.platform != "win32":
        sys.exit("run this on Windows")
    output = options.output.resolve()
    if " " in str(output):
        sys.exit("choose a folder without spaces, configure can't read them")
    formats = components(PINS["ffmpeg"].read_text())
    built = digests(tuple(RECIPES), [Path(__file__), HERE / "calls.py", HERE / "calls_windows.py"], options.arch, formats)
    if outputs_present(output) and ffmpeg_licences_present(output) and stamp.is_current(output, output / "include/libavutil/avutil.h", *built):
        return
    environment = clean_environment(output, visual_studio(options.arch, options.msvc_version))
    environment["PATH"] = swift_first(environment["PATH"])
    missing = [name for name in TOOLS if (options.arch == "x64" or name != "nasm") and shutil.which(name, path=environment["PATH"]) is None]
    if missing:
        sys.exit(f"put {', '.join(missing)} on the PATH, see core-xprojects/ffmpeg/README.md")
    swift = Path(shutil.which("swiftc", path=environment["PATH"])).parent
    if any(Path(shutil.which(name, path=environment["PATH"])).parent != swift for name in ("clang", "clang-cl")):
        sys.exit("use clang and clang-cl from the Swift for Windows toolchain, not Visual Studio")
    os.environ["PATH"] = environment["PATH"]
    if options.arch == "arm64":
        check_arm64_compilers(environment)
    stamp.clear(output)
    stamp.begin(output)
    for name in ("build/temporary", "include", "lib"):
        (output / name).mkdir(parents=True)
    (output / "pkg-config").write_text(PKG_CONFIG.replace("{output}", output.as_posix()), encoding="utf-8", newline="\n")
    known = {"jobs": options.jobs, "output": output.as_posix(), "c": C_FLAGS, "components": formats}
    started = time.monotonic()
    with ThreadPoolExecutor() as pool:
        for name in pool.map(lambda name: build(name, output, known, environment, options.arch) or name, ("vpx", "dav1d", "opus", "openh264")):
            print(f"{name} is ready after {time.monotonic() - started:.0f} s", flush=True)
    build("ffmpeg", output, known, environment, options.arch)
    publish_ffmpeg_licences(output, *built)
    stamp.finish(output, *built)
    print(f"ffmpeg is ready after {time.monotonic() - started:.0f} s")


if __name__ == "__main__":
    main()
