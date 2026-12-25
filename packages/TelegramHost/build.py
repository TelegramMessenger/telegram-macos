#!/usr/bin/env python3
import argparse
import os
import platform
import plistlib
import shutil
import string
import subprocess
import sys
from contextlib import contextmanager
from pathlib import Path

PACKAGE = Path(__file__).resolve().parent
sys.path.insert(0, str(PACKAGE))
import mac

ROOT = PACKAGE.parents[1]
WINDOW = ROOT / "packages/Loom/Devkit/gpui"
LIBRARY = WINDOW / "target/release"
CALLS = ROOT / "core-xprojects/calls/calls.py"
CALL_ENGINE = ROOT / "core-xprojects/calls/build"
FFMPEG = ROOT / "core-xprojects/ffmpeg/build"
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "tools/package-app"))
from package import ARCHITECTURES, PROGRAM, SYSTEM, app_information, windows_resource
HELPERS = {"DocumentXPC": ["DocumentService", "DocumentFastService"], "ImageDecodeXPC": ["ImageDecodeService"], "LiveCaptions": ["LiveCaptionsService"], "MediaDecodeXPC": ["MediaDecodeService", "MediaDecodeStandbyService"], "ModelPreviewUI": ["ModelPreviewService"], "TelegramXPC": ["LottieRenderService"]}
NEWER_VISUAL_STUDIO = ["-Xcxx", "-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH"]


def run(*command, cwd=PACKAGE, output=None, **environment):
    return subprocess.run([str(part) for part in command], cwd=cwd, env=os.environ | environment, check=True, stdout=output, encoding="utf-8").stdout


def bash(script, *arguments):
    program = "bash"
    if SYSTEM == "Windows":
        folders = Path(shutil.which("git") or "").resolve().parents
        program = next((folder / "bin/bash.exe" for folder in folders if (folder / "bin/bash.exe").is_file()), None) or sys.exit("Install Git for Windows, its bash runs the scripts of the libraries")
    run(program, ROOT / "core-xprojects" / script, *arguments)


def architecture():
    machine = platform.machine().lower()
    arch = ARCHITECTURES.get(machine, machine)
    if arch not in ("x64", "arm64"):
        sys.exit(f"Unsupported call engine architecture: {machine}")
    return arch


def call_engine(system, jobs=os.cpu_count() or 1):
    windows = system == "Windows"
    arch = architecture()
    library = CALL_ENGINE / arch / "lib" / ("call_engine.dll" if windows else "libcall_engine.so")
    if not library.is_file():
        run(sys.executable, "-B", CALLS.with_name("calls_windows.py") if windows else CALLS, CALL_ENGINE, "--jobs", jobs, "--arch", arch)
    if not library.is_file():
        sys.exit(f"Call engine library not found: {library}")
    return library.parent


def helper_packages():
    return list(HELPERS)


def build_helper(output, jobs, package, name, suffix=""):
    folder = ROOT / "packages" / package
    flags = ["--manifest-cache", "none", "--jobs", jobs]
    if suffix:
        flags += ["--build-system", "native", *NEWER_VISUAL_STUDIO]
    run("swift", "build", "--configuration", "release", "--product", name, *flags, cwd=folder)
    built = products("release", *flags, cwd=folder)
    shutil.copy2(built / (name + suffix), output)
    if suffix:
        for bundle in built.glob("*.resources"):
            shutil.copytree(bundle, output / bundle.name, dirs_exist_ok=True)


def copy_swift_runtime(output):
    runtime = next((Path(path) for path in os.get_exec_path() if (Path(path) / "swiftCore.dll").is_file()), None)
    if runtime is None:
        sys.exit("Add the Swift runtime folder to PATH: the helpers that run isolated load it from the folder of the app")
    for library in runtime.glob("*.dll"):
        shutil.copy2(library, output)


def build_ffmpeg(jobs):
    arch = architecture()
    if (FFMPEG / arch / "include/libavformat/avformat.h").is_file():
        return
    if SYSTEM == "Windows":
        run(sys.executable, "-B", FFMPEG.with_name("ffmpeg_windows.py"), FFMPEG / arch, "--jobs", jobs, "--arch", arch)
    else:
        run(sys.executable, "-B", CALLS, FFMPEG, "--ffmpeg", "--jobs", jobs, "--arch", arch)


def build_helpers(output, jobs):
    for library in ("loom-media", "tlottie", "tinyasr"):
        bash(library + "/build.sh")
    build_ffmpeg(jobs)
    for package in helper_packages():
        for name in HELPERS[package]:
            build_helper(output, jobs, package, name, ".exe" if SYSTEM == "Windows" else "")
    if SYSTEM == "Windows":
        copy_swift_runtime(output)


def variables(engine, jobs=os.cpu_count() or 1):
    folders = {"TELEGRAM_ENGINE": str(engine), "LOOM_HOST_LIBRARY": LIBRARY.as_posix()}
    if SYSTEM != "Darwin":
        calls = call_engine(SYSTEM, jobs)
        folders["CLIENT_CALLS_LIBRARY"] = calls.as_posix()
        if SYSTEM == "Linux":
            folders["VOICE_OPUS_LIBRARY"] = calls.parent.as_posix()
    return folders


def products(configuration, *flags, **options):
    return Path(run("swift", "build", "--configuration", configuration, *flags, "--show-bin-path", output=subprocess.PIPE, **options).strip())


def forget_modules_of_another_path(folder, drive):
    cache, built_on = folder / "out/ModuleCache.noindex", folder / "module-cache-drive"
    if built_on.is_file() and built_on.read_text() == drive:
        return
    if cache.exists():
        shutil.rmtree(cache)
    built_on.write_text(drive)


@contextmanager
def short_folder(folder):
    if SYSTEM != "Windows":
        yield ["--scratch-path", folder]
        return
    folder.mkdir(parents=True, exist_ok=True)
    free = (f"{letter}:" for letter in reversed(string.ascii_uppercase) if not Path(f"{letter}:/").exists())
    drive = next((drive for drive in free if subprocess.run(["subst", drive, str(folder)]).returncode == 0), None)
    if not drive:
        sys.exit("Free one drive letter: the command that links the app is too long for Windows without it")
    try:
        forget_modules_of_another_path(Path(f"{drive}/"), drive)
        yield ["--scratch-path", f"{drive}\\"]
    finally:
        subprocess.run(["subst", drive, "/d"])


def resources():
    return [*(ROOT / "Resources/tgs").rglob("*.tgs"), *(file for folder in ("notifies", "premium", "sounds") for file in (ROOT / "Resources" / folder).glob("[!.]*")), *(ROOT / "Resources/data" / name for name in ("PhoneCountries.txt", "builtin-wallpaper-svg", "mime-types.txt", "countries")), ROOT / "Telegram-Mac/Assets.xcassets/AppIcon.appiconset/Logo_64.png"]


def files(engine):
    return [ROOT / "Telegram-Mac/en.lproj", *resources()] + ([LIBRARY / "loom_gpui.dll", call_engine(SYSTEM) / "call_engine.dll", *(engine / "native/target/release").glob("*.dll")] if SYSTEM == "Windows" else [])


def place(file, output):
    if SYSTEM != "Windows":
        if not (output / file.name).exists():
            (output / file.name).symlink_to(file, target_is_directory=file.is_dir())
    elif file.is_dir():
        shutil.copytree(file, output / file.name, dirs_exist_ok=True)
    else:
        shutil.copy2(file, output / file.name)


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
    if SYSTEM not in ("Linux", "Windows", "Darwin"):
        sys.exit("The window of this app is ready on Linux, Windows and macOS only")
    if not options.engine or not (options.engine / "Package.swift").is_file():
        sys.exit("Stage the engine first: python3 -B tools/engine/stage.py <folder>, then pass --engine <folder>")
    engine, scratch = options.engine.resolve(), options.scratch.resolve()
    if SYSTEM == "Darwin":
        os.environ |= {"MACOSX_DEPLOYMENT_TARGET": mac.DEPLOYMENT, "LOOM_PORTABLE": "1", "CARGO_PROFILE_RELEASE_STRIP": "false"}
    run("cargo", "build", "--release", "--jobs", options.jobs, cwd=engine / "native")
    run("cargo", "rustc", "--locked", "--release", "--lib", "--crate-type", "cdylib", "--features", "capture", "--jobs", options.jobs, *(mac.WINDOW_FLAGS if SYSTEM == "Darwin" else []), cwd=WINDOW)
    folders, information = variables(engine, options.jobs), app_information(PACKAGE, options.configuration.capitalize())
    if SYSTEM != "Darwin":
        bash("speech-native/speech-native/build.sh", ROOT / "third-party/speech-native", ROOT / "core-xprojects/speech-native/build")
    flags = ["--manifest-cache", "none", "--configuration", options.configuration, "--jobs", options.jobs]
    if SYSTEM == "Windows":
        shutil.copyfile(LIBRARY / "loom_gpui.dll.lib", LIBRARY / "loom_gpui.lib")
        flags += [*NEWER_VISUAL_STUDIO, "-Xlinker", windows_resource(PACKAGE, scratch, information)]
    else:
        flags += mac.FLAGS if SYSTEM == "Darwin" else ["-Xswiftc", "-use-ld=lld", "-Xlinker", "-z", "-Xlinker", "nostart-stop-gc", "-Xlinker", "-lfreetype", "-Xlinker", "-lfontconfig"]
    if options.sample_account:
        flags += ["-Xswiftc", "-DSAMPLE_ACCOUNT"]
    with short_folder(scratch) as short:
        run("swift", "build", *(["--build-tests"] if options.test else ["--product", "Telegram"]), *short, *flags, **folders)
    output = products(options.configuration, "--manifest-cache", "none", "--scratch-path", scratch, **folders)
    if SYSTEM != "Darwin":
        build_helpers(output, options.jobs)
    for file in files(engine):
        place(file, output)
    (output / "Info.plist").write_bytes(plistlib.dumps(information))
    if options.test:
        with short_folder(scratch) as short:
            run("swift", "test", "--skip-build", *short, *flags, **folders)
    print(mac.bundle(ROOT, output, resources(), options.configuration, options.services) if SYSTEM == "Darwin" else output / PROGRAM("Telegram"))


if __name__ == "__main__":
    main()
