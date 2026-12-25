#!/usr/bin/env python3
import argparse
import os
import platform
import subprocess
import sys
from pathlib import Path

PACKAGE = Path(__file__).resolve().parent
ROOT = PACKAGE.parents[1]
WINDOW = ROOT / "packages/Loom/Devkit/gpui"
TLOTTIE = ROOT / "core-xprojects/tlottie"
LOOM_MEDIA = ROOT / "core-xprojects/loom-media"


def run(*command, cwd=PACKAGE, **environment):
    subprocess.run([str(part) for part in command], cwd=cwd, env=os.environ | environment, check=True)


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
    if not (TLOTTIE / "build/libtlottie.a").is_file():
        run("sh", TLOTTIE / "build.sh", cwd=ROOT)
    if not (LOOM_MEDIA / "build/libloom_media.a").is_file():
        run("bash", LOOM_MEDIA / "build.sh", cwd=ROOT)
    folders = {"TELEGRAM_ENGINE": str(engine), "LOOM_HOST_LIBRARY": str(WINDOW / "target/release")}
    flags = ["--configuration", options.configuration, "--jobs", options.jobs, "-Xlinker", "-lfreetype", "-Xlinker", "-lfontconfig"]
    run("swift", "build", *(["--build-tests"] if options.test else []), *flags, **folders)
    output = PACKAGE / ".build" / options.configuration
    for helper in ("LottieRenderService", "ImageDecodeService"):
        if not (output / helper).is_file():
            sys.exit("The helper " + helper + " was not built: " + str(output / helper))
    strings = output / "en.lproj"
    if not strings.exists():
        strings.symlink_to(ROOT / "Telegram-Mac/en.lproj", target_is_directory=True)
    for file in [*(ROOT / "Resources/tgs").glob("*.tgs"), *(ROOT / "Resources/data" / name for name in ("PhoneCountries.txt", "builtin-wallpaper-svg"))]:
        if not (output / file.name).exists():
            (output / file.name).symlink_to(file)
    if options.test:
        run("swift", "test", "--skip-build", *flags, **folders)
    print(output / "Telegram")


main()
