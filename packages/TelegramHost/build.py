#!/usr/bin/env python3
import argparse
import os
import platform
import plistlib
import shutil
import subprocess
import sys
from pathlib import Path

PACKAGE = Path(__file__).resolve().parent
sys.path.insert(0, str(PACKAGE))
import mac

ROOT = PACKAGE.parents[1]
WINDOW = ROOT / "packages/Loom/Devkit/gpui"
CALLS = ROOT / "core-xprojects/calls/calls.py"
CALL_ENGINE = ROOT / "core-xprojects/calls/build"
FFMPEG = ROOT / "core-xprojects/ffmpeg/build"
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "tools/package-app"))
from package import ARCHITECTURES, app_information
HELPERS = {"DocumentXPC": ["DocumentService", "DocumentFastService"], "ImageDecodeXPC": ["ImageDecodeService"], "MediaDecodeXPC": ["MediaDecodeService", "MediaDecodeStandbyService"], "ModelPreviewUI": ["ModelPreviewService"], "TelegramXPC": ["LottieRenderService"]}


def run(*command, cwd=PACKAGE, output=None, **environment):
    return subprocess.run([str(part) for part in command], cwd=cwd, env=os.environ | environment, check=True, stdout=output, encoding="utf-8").stdout


def call_engine(system, jobs):
    windows = system == "Windows"
    machine = platform.machine().lower()
    arch = ARCHITECTURES.get(machine, machine)
    if arch not in ("x64", "arm64"):
        sys.exit(f"Unsupported call engine architecture: {machine}")
    library = CALL_ENGINE / arch / "lib" / ("call_engine.dll" if windows else "libcall_engine.so")
    if not library.is_file():
        run(sys.executable, "-B", CALLS.with_name("calls_windows.py") if windows else CALLS, CALL_ENGINE, "--jobs", jobs, "--arch", arch)
    if not library.is_file():
        sys.exit(f"Call engine library not found: {library}")
    return library.parent


def build_helper(output, jobs, package, name, suffix=""):
    folder = ROOT / "packages" / package
    flags = ["--manifest-cache", "none", "--configuration", "release", "--jobs", jobs]
    run("swift", "build", *flags, "--product", name, cwd=folder)
    binaries = Path(run("swift", "build", *flags, "--show-bin-path", cwd=folder, output=subprocess.PIPE).strip())
    shutil.copy2(binaries / (name + suffix), output)


def build_windows_helper(output, jobs):
    build_helper(output, jobs, "ModelPreviewUI", "ModelPreviewService", ".exe")
    runtime = next((Path(path) for path in os.get_exec_path() if (Path(path) / "swiftCore.dll").is_file()), None)
    if runtime is None:
        sys.exit("Add the Swift runtime folder to PATH to build ModelPreviewService")
    for library in runtime.glob("*.dll"):
        shutil.copy2(library, output)


def build_helpers(output, jobs):
    run("bash", ROOT / "core-xprojects/loom-media/build.sh")
    run("sh", ROOT / "core-xprojects/tlottie/build.sh")
    if not any(FFMPEG.glob("*/include/libavformat/avformat.h")):
        run(sys.executable, "-B", CALLS, FFMPEG, "--ffmpeg", "--jobs", jobs)
    for package, names in HELPERS.items():
        for name in names:
            build_helper(output, jobs, package, name)


def main():
    parser = argparse.ArgumentParser(description="Builds Telegram for Linux or Windows, or for macOS in a window that gpui draws, from packages/ and prints where it is.")
    parser.add_argument("--engine", type=Path, default=os.environ.get("TELEGRAM_ENGINE"), help="the folder of tools/engine/stage.py (default: TELEGRAM_ENGINE)")
    parser.add_argument("--configuration", choices=("debug", "release"), default="debug")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    parser.add_argument("--scratch", type=Path, default=PACKAGE / ".build", help="the build folder (default: .build)")
    parser.add_argument("--sample-account", action="store_true", help="a release build starts with --sample too, as tools/render-compare needs it")
    parser.add_argument("--services", type=Path, help="on macOS, a Telegram.app of the same commit, whose helper services decode photos, stickers and films here too")
    parser.add_argument("--test", action="store_true", help="also run the tests")
    options = parser.parse_args()
    system = platform.system()
    if system not in ("Linux", "Windows", "Darwin"):
        sys.exit("The window of this app is ready on Linux, Windows and macOS only")
    if not options.engine or not (options.engine / "Package.swift").is_file():
        sys.exit("Stage the engine first: python3 -B tools/engine/stage.py <folder>, then pass --engine <folder>")
    engine = options.engine.resolve()
    if system == "Darwin":
        os.environ |= {"MACOSX_DEPLOYMENT_TARGET": mac.DEPLOYMENT, "LOOM_PORTABLE": "1", "CARGO_PROFILE_RELEASE_STRIP": "false"}
    run("cargo", "build", "--release", "--jobs", options.jobs, cwd=engine / "native")
    run("cargo", "rustc", "--locked", "--release", "--lib", "--crate-type", "cdylib", "--features", "capture", "--jobs", options.jobs, *(mac.WINDOW_FLAGS if system == "Darwin" else []), cwd=WINDOW)
    library = WINDOW / "target/release"
    folders = {"TELEGRAM_ENGINE": str(engine), "LOOM_HOST_LIBRARY": library.as_posix()}
    flags = ["--configuration", options.configuration, "--jobs", options.jobs, "--scratch-path", options.scratch.resolve()]
    if system != "Darwin":
        calls = call_engine(system, options.jobs)
        folders["CLIENT_CALLS_LIBRARY"] = calls.as_posix()
    if system == "Windows":
        shutil.copyfile(library / "loom_gpui.dll.lib", library / "loom_gpui.lib")
        flags += ["-Xcxx", "-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH"]
    else:
        if system == "Linux":
            folders["VOICE_OPUS_LIBRARY"] = calls.parent.as_posix()
        flags += mac.FLAGS if system == "Darwin" else ["-Xswiftc", "-use-ld=lld", "-Xlinker", "-z", "-Xlinker", "nostart-stop-gc", "-Xlinker", "-lfreetype", "-Xlinker", "-lfontconfig"]
    if options.sample_account:
        flags += ["-Xswiftc", "-DSAMPLE_ACCOUNT"]
    run("swift", "build", *(["--build-tests"] if options.test else []), *flags, **folders)
    output = Path(run("swift", "build", *flags, "--show-bin-path", output=subprocess.PIPE, **folders).strip())
    (output / "Info.plist").write_bytes(plistlib.dumps(app_information(PACKAGE, options.configuration.capitalize())))
    resources = [*(ROOT / "Resources/tgs").rglob("*.tgs"), *(file for folder in ("notifies", "premium", "sounds") for file in (ROOT / "Resources" / folder).glob("[!.]*")), *(ROOT / "Resources/data" / name for name in ("PhoneCountries.txt", "builtin-wallpaper-svg", "mime-types.txt", "countries")), ROOT / "Telegram-Mac/Assets.xcassets/AppIcon.appiconset/Logo_64.png"]
    files = [ROOT / "Telegram-Mac/en.lproj", *resources]
    if system == "Windows":
        build_windows_helper(output, options.jobs)
        for file in [*files, library / "loom_gpui.dll", calls / "call_engine.dll", *(engine / "native/target/release").glob("*.dll")]:
            (shutil.copytree if file.is_dir() else shutil.copy2)(file, output / file.name, **({"dirs_exist_ok": True} if file.is_dir() else {}))
    else:
        if system == "Linux":
            build_helpers(output, options.jobs)
        for file in files:
            if not (output / file.name).exists():
                (output / file.name).symlink_to(file, target_is_directory=file.is_dir())
    if options.test:
        run("swift", "test", "--skip-build", *flags, **folders)
    program = output / ("Telegram.exe" if system == "Windows" else "Telegram")
    print(mac.bundle(ROOT, output, resources, options.configuration, options.services) if system == "Darwin" else program)


if __name__ == "__main__":
    main()
