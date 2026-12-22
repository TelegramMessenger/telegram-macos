import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path

TREE = Path(__file__).resolve().parent
SYSTEM = platform.system()
LIBRARY = {"Windows": "loom_gpui.dll", "Darwin": "libloom_gpui.dylib"}.get(SYSTEM, "libloom_gpui.so")
LINK = {"Darwin": ["--", "-C", f"link-arg=-Wl,-install_name,@rpath/{LIBRARY}"], "Linux": ["--", "-C", f"link-arg=-Wl,-soname,{LIBRARY}"]}.get(SYSTEM, [])
PROGRAMS = [name + (".exe" if SYSTEM == "Windows" else "") for name in ("ClientApp", "ImageDecodeHelper", "MediaPlaybackHelper")]
SYSTEM_LIBRARIES = ("ld-linux", "libc.", "libm.", "libdl.", "libpthread.", "librt.", "libresolv.", "libgcc_s.", "libstdc++.", "libasound.")
LAUNCHER = """#!/bin/sh
here=$(dirname "$(readlink -f "$0")")
for folder in /lib /usr/lib /lib64 /usr/lib64 /lib/*-linux-gnu /usr/lib/*-linux-gnu; do
    [ -e "$folder/libasound.so.2" ] && exec "$here/ClientApp" "$@"
done
LD_LIBRARY_PATH="$here/lib/sound" exec "$here/ClientApp" "$@"
"""


def run(*command, cwd=TREE, **options):
    return subprocess.run([str(part) for part in command], cwd=cwd, check=True, **options)


def collect_libraries(output):
    libraries = output / "lib"
    (libraries / "sound").mkdir(parents=True)
    found = {}
    for program in (*PROGRAMS, LIBRARY):
        for line in run("ldd", output / program, capture_output=True, text=True).stdout.splitlines():
            name, _, path = line.strip().partition(" => ")
            if path == "not found":
                sys.exit(f"{program} needs {name}")
            if path.startswith("/"):
                found[name] = path.split(" ")[0]
    for name, path in found.items():
        if name.startswith("libasound."):
            shutil.copy2(path, libraries / "sound" / name)
        elif name != LIBRARY and not name.startswith(SYSTEM_LIBRARIES):
            shutil.copy2(path, libraries / name)
    launcher = output / "Telegram"
    launcher.write_text(LAUNCHER)
    launcher.chmod(0o755)


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: package.py <new folder>")
    output = Path(sys.argv[1]).resolve()
    output.mkdir(parents=True)
    targets = {name: Path(os.environ.get(name, TREE / folder / "target/release")).resolve() for name, folder in (("CLIENT_NATIVE_LIBRARY", "native"), ("LOOM_HOST_LIBRARY", "host/gpui"), ("CLIENT_MEDIA_LIBRARY", "host/media"), ("CLIENT_PLAYBACK_LIBRARY", "playback"))}
    native, host, media, playback = targets.values()
    run("cargo", "build", "--release", "--locked", "--target-dir", native.parent, cwd=TREE / "native")
    run("cargo", "build", "--release", "--locked", "--lib", "--target-dir", media.parent, cwd=TREE / "host/media")
    run("cargo", "build", "--release", "--locked", "--lib", "--target-dir", playback.parent, cwd=TREE / "playback")
    run("cargo", "rustc", "--release", "--locked", "--lib", "--crate-type", "cdylib", "--features", "capture", "--target-dir", host.parent, *LINK, cwd=TREE / "host/gpui")
    if SYSTEM == "Windows":
        shutil.copy2(host / "loom_gpui.dll.lib", host / "loom_gpui.lib")
    build = ["swift", "build", "-c", "release", *(["--static-swift-stdlib"] if SYSTEM == "Linux" else [])]
    environment = os.environ | {name: path.as_posix() for name, path in targets.items()} | {"CLIENT_PACKAGE": "1"}
    for program in PROGRAMS:
        run(*build, "--product", program.removesuffix(".exe"), env=environment)
    products = Path(run(*build, "--show-bin-path", env=environment, capture_output=True, text=True).stdout.strip())
    shutil.copy2(host / LIBRARY, output)
    for program in PROGRAMS:
        shutil.copy2(products / program, output)
        run(*{"Windows": ["llvm-strip", "--strip-debug"], "Darwin": ["strip", "-x"]}.get(SYSTEM, ["strip"]), output / program)
    shutil.copytree(TREE / "app", output / "app")
    shutil.copy2(TREE / "host/gpui/fonts/license.txt", output / "IBM-Plex-license.txt")
    for pattern in ("*.bundle", "*.resources"):
        for bundle in products.glob(pattern):
            shutil.copytree(bundle, output / bundle.name)
    if SYSTEM == "Windows":
        runtime = next(Path(folder) for folder in os.environ["PATH"].split(os.pathsep) if folder and Path(folder, "swiftCore.dll").exists())
        for library in runtime.glob("*.dll"):
            shutil.copy2(library, output)
        for name in ("vcruntime140.dll", "vcruntime140_1.dll", "msvcp140.dll"):
            shutil.copy2(Path(os.environ["SYSTEMROOT"], "System32", name), output)
    if SYSTEM == "Linux":
        collect_libraries(output)
    kind = {"Windows": "zip", "Linux": "gztar"}.get(SYSTEM)
    print(shutil.make_archive(str(output), kind, output.parent, output.name) if kind else output)


if __name__ == "__main__":
    main()
