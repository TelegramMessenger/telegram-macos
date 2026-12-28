import argparse
import os
import platform
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

import calls
from calls_windows import presume_neon

HEADERS = Path("include/third_party/opus/src/include")
FLAGS = "-DNDEBUG -DUSE_WEIGHTS_FILE"
RECIPES = {
    "posix": (
        f"./configure --disable-shared --enable-static --with-pic --disable-extra-programs --disable-doc --disable-asm --enable-intrinsics --enable-dred 'CFLAGS=-Os {FLAGS}'",
        "make -j{jobs}",
    ),
    "nt": (
        "cmake -G Ninja -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang-cl -DBUILD_SHARED_LIBS=OFF -DOPUS_BUILD_PROGRAMS=OFF -DOPUS_BUILD_TESTING=OFF"
        f" -DOPUS_DRED=ON '-DCMAKE_C_FLAGS={FLAGS}'",
        "ninja -C build -j{jobs} opus",
    ),
}
LIBRARIES = {"posix": ".libs/libopus.a", "nt": "build/opus.lib"}
TOOLS = {"posix": ("cc", "make"), "nt": ("cmake", "ninja", "clang-cl")}


def commands(system, jobs, machine=platform.machine()):
    configure, make = RECIPES[system]
    if system == "nt" and machine.lower() in ("arm64", "aarch64"):
        configure = presume_neon(configure)
    return [shlex.split(line.format(jobs=jobs)) for line in (configure, make)]


def build(archive, checksum, output, system=os.name, jobs=os.cpu_count()):
    source, library = output / "build/opus", output / "lib" / Path(LIBRARIES[system]).name
    for folder in (source.parent, library.parent):
        folder.mkdir(parents=True)
    calls.unpack(archive, checksum, source)
    log = output / "build/opus.log"
    with open(log, "wb") as lines:
        for command in commands(system, jobs):
            if subprocess.run(command, cwd=source, stdout=lines, stderr=lines).returncode != 0:
                sys.exit(f"opus failed, see {log}")
    shutil.copy(source / LIBRARIES[system], library)
    shutil.copytree(source / "include", output / HEADERS)
    return library


def main():
    parser = argparse.ArgumentParser(description="Build only Opus, for the voice recorder in packages/MediaRecorder")
    parser.add_argument("output", type=Path)
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    options = parser.parse_args()
    if options.jobs < 1:
        parser.error("--jobs must be a positive integer")
    missing = [tool for tool in TOOLS[os.name] if shutil.which(tool) is None]
    if missing:
        sys.exit(f"install {' '.join(missing)}")
    version, checksum = calls.pinned("opus")
    archive = calls.DOWNLOADS["opus"] / f"opus-{version}.tar.gz"
    if not archive.is_file():
        sys.exit(f"check out {calls.IOS.relative_to(calls.REPO).as_posix()} as core-xprojects/calls/README.md says")
    output = options.output.resolve()
    if output.exists():
        sys.exit(f"{output} is there already: remove it or choose another folder")
    print(build(archive, checksum, output, jobs=options.jobs))


if __name__ == "__main__":
    main()
