#!/usr/bin/env python3
import argparse
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path

PACKAGE = Path(__file__).resolve().parent
ROOT = PACKAGE.parents[1]
WINDOW = ROOT / "packages/Loom/Devkit/gpui"
CALLS = ROOT / "core-xprojects/calls/calls.py"
FFMPEG = ROOT / "core-xprojects/ffmpeg/build"
HELPERS = {"DocumentXPC": ["DocumentService", "DocumentFastService"], "ImageDecodeXPC": ["ImageDecodeService"], "MediaDecodeXPC": ["MediaDecodeService", "MediaDecodeStandbyService"]}


def run(*command, cwd=PACKAGE, **environment):
    subprocess.run([str(part) for part in command], cwd=cwd, env=os.environ | environment, check=True)


def build_helpers(output, jobs):
    run("bash", ROOT / "core-xprojects/loom-media/build.sh")
    if not any(FFMPEG.glob("*/include/libavformat/avformat.h")):
        run(sys.executable, "-B", CALLS, FFMPEG, "--ffmpeg", "--jobs", jobs)
    for package, names in HELPERS.items():
        folder = ROOT / "packages" / package
        for name in names:
            run("swift", "build", "--manifest-cache", "none", "--product", name, "--configuration", "release", "--jobs", jobs, cwd=folder)
            shutil.copy2(folder / ".build/release" / name, output / name)


def main():
    parser = argparse.ArgumentParser(description="Builds Telegram for Linux from packages/ and prints where it is.")
    parser.add_argument("--engine", type=Path, default=os.environ.get("TELEGRAM_ENGINE"), help="the folder of tools/engine/stage.py (default: TELEGRAM_ENGINE)")
    parser.add_argument("--configuration", choices=("debug", "release"), default="debug")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    parser.add_argument("--test", action="store_true", help="also run the tests")
    options = parser.parse_args()
    if platform.system() != "Linux":
        sys.exit("The window of this app is ready on Linux only")
    if not options.engine or not (options.engine / "Package.swift").is_file():
        sys.exit("Stage the engine first: python3 -B tools/engine/stage.py <folder>, then pass --engine <folder>")
    engine = options.engine.resolve()
    run("cargo", "build", "--release", "--jobs", options.jobs, cwd=engine / "native")
    run("cargo", "rustc", "--locked", "--release", "--lib", "--crate-type", "cdylib", "--features", "capture", "--jobs", options.jobs, cwd=WINDOW)
    folders = {"TELEGRAM_ENGINE": str(engine), "LOOM_HOST_LIBRARY": str(WINDOW / "target/release")}
    flags = ["--configuration", options.configuration, "--jobs", options.jobs, "-Xlinker", "-lfreetype", "-Xlinker", "-lfontconfig"]
    run("swift", "build", *(["--build-tests"] if options.test else []), *flags, **folders)
    output = PACKAGE / ".build" / options.configuration
    build_helpers(output, options.jobs)
    strings = output / "en.lproj"
    if not strings.exists():
        strings.symlink_to(ROOT / "Telegram-Mac/en.lproj", target_is_directory=True)
    for file in [*(ROOT / "Resources/tgs").glob("*.tgs"), *(ROOT / "Resources/data" / name for name in ("PhoneCountries.txt", "builtin-wallpaper-svg")), ROOT / "Telegram-Mac/Assets.xcassets/AppIcon.appiconset/Logo_64.png"]:
        if not (output / file.name).exists():
            (output / file.name).symlink_to(file)
    if options.test:
        run("swift", "test", "--skip-build", *flags, **folders)
    print(output / "Telegram")


if __name__ == "__main__":
    main()
