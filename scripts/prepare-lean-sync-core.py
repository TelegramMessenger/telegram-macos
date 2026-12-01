#!/usr/bin/env python3
import fcntl
import os
from pathlib import Path
import platform
import subprocess
import tempfile

VERSION = "4.34.1"
RELEASES = {
    "arm64": ("darwin_aarch64", "65f22a4f047738ec742667b3247e836a86ebf06eabc12655c3dee00637e37866"),
    "x86_64": ("darwin", "c2fee70250444e46c1106a27bddfef948d1e563eef431eaac05bb946b2f73d3a"),
}
ROOT = Path(__file__).resolve().parent.parent
GENERATOR = ROOT / "submodules/telegram-ios/submodules/TelegramCore/SyncCore/generate-swiftpm.sh"


def lean_toolchain():
    if override := os.environ.get("LEAN_TOOLCHAIN"):
        return Path(override).expanduser().resolve()

    elan = Path.home() / f".elan/toolchains/leanprover--lean4---v{VERSION}"
    if (elan / "bin/lean").is_file():
        return elan

    architecture = platform.machine()
    if architecture not in RELEASES:
        raise SystemExit(f"No pinned Lean toolchain for macOS {architecture}")
    platform_name, checksum = RELEASES[architecture]
    release = f"lean-{VERSION}-{platform_name}"
    cache = Path.home() / "Library/Caches/TelegramBuild/Lean"
    cache.mkdir(parents=True, exist_ok=True)
    toolchain = cache / release
    with (cache / "install.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not (toolchain / "bin/lean").is_file():
            with tempfile.TemporaryDirectory(dir=cache) as temporary:
                work = Path(temporary)
                archive = f"{release}.tar.zst"
                url = f"https://github.com/leanprover/lean4/releases/download/v{VERSION}/{archive}"
                subprocess.run(
                    ["/usr/bin/curl", "-fL", "--retry", "3", "--connect-timeout", "30", "-o", archive, url],
                    cwd=work,
                    check=True,
                )
                subprocess.run(
                    ["/usr/bin/shasum", "-a", "256", "-c"],
                    input=f"{checksum}  {archive}\n",
                    text=True,
                    cwd=work,
                    check=True,
                )
                subprocess.run(["/usr/bin/tar", "-xf", archive], cwd=work, check=True)
                (work / release).rename(toolchain)
    return toolchain


if __name__ == "__main__":
    environment = dict(os.environ, LEAN_TOOLCHAIN=str(lean_toolchain()))
    subprocess.run(["/bin/bash", str(GENERATOR)], env=environment, check=True)
