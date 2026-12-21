#!/usr/bin/env python3
import fcntl
import filecmp
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile

VERSION = "4.36.0"
RELEASES = {
    "arm64": ("darwin_aarch64", "49acada8749ad1343eff1224a3d2510ac61ed53363d37b5e738e8c587e7deabd"),
    "x86_64": ("darwin", "476f9dcf7bee6a070e39a6b15cab7ada48b0086bd91d6e61aa1a454d3da409ce"),
}
ROOT = Path(__file__).resolve().parent.parent
UPSTREAM = ROOT / "submodules/telegram-ios"
TELEGRAM_CORE = UPSTREAM / "submodules/TelegramCore"
PACKAGE = TELEGRAM_CORE / "SyncCore"
GENERATOR = PACKAGE / "generate-swiftpm.sh"
OUTPUT_DIRECTORIES = (PACKAGE / "SwiftPMGenerated", TELEGRAM_CORE / "Sources/State/Core/SwiftPMGenerated", TELEGRAM_CORE.parent / "Postbox/Sources/SwiftPMGenerated")
STATE = ROOT / ".build/lean-sync-core-generation"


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


def digest(path):
    if path.is_symlink():
        return "link:" + os.readlink(path)
    if not path.is_file():
        return "missing"
    hasher = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1 << 20), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def tree_digests(directory, base):
    return {
        str(path.relative_to(base)): digest(path)
        for path in sorted(directory.rglob("*"))
        if (path.is_symlink() or path.is_file()) and "__pycache__" not in path.relative_to(base).parts
    }


def package_digests():
    listing = subprocess.run(
        ["git", "-C", str(PACKAGE), "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        capture_output=True,
        check=True,
    ).stdout
    names = sorted({os.fsdecode(name) for name in listing.split(b"\0") if name})
    return {name: digest(PACKAGE / name) for name in names}


def inputs(toolchain):
    version = subprocess.run([str(toolchain / "bin/lean"), "--version"], capture_output=True, text=True, check=True).stdout.strip()
    return {
        "package": package_digests(),
        "driver": tree_digests(UPSTREAM / "build-system/lean", UPSTREAM / "build-system/lean"),
        "runtimeExports": digest(UPSTREAM / "third-party/lean-runtime/runtime_lean_exports.txt"),
        "toolchain": str(toolchain),
        "lean": version,
        "preparation": digest(Path(__file__).resolve()),
    }


def outputs():
    result = {}
    for directory in OUTPUT_DIRECTORIES:
        result.update(tree_digests(directory, TELEGRAM_CORE.parent))
    return result


def recorded_inputs(toolchain):
    try:
        return inputs(toolchain)
    except (OSError, subprocess.CalledProcessError):
        return None


def keep_previous_outputs(previous):
    for directory in OUTPUT_DIRECTORIES:
        for path in directory.rglob("*"):
            if path.is_file() and not path.is_symlink():
                kept = previous / path.relative_to(TELEGRAM_CORE.parent)
                kept.parent.mkdir(parents=True, exist_ok=True)
                try:
                    os.link(path, kept)
                except OSError:
                    return


def restore_unchanged_outputs(previous):
    for kept in previous.rglob("*"):
        if not kept.is_file():
            continue
        path = TELEGRAM_CORE.parent / kept.relative_to(previous)
        if path.is_file() and not path.is_symlink() and filecmp.cmp(kept, path, shallow=False):
            os.replace(kept, path)


def prepare():
    toolchain = lean_toolchain()
    STATE.mkdir(parents=True, exist_ok=True)
    with (STATE / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        stamp = STATE / "state.json"
        current_inputs = recorded_inputs(toolchain)
        try:
            saved = json.loads(stamp.read_text())
        except (OSError, ValueError):
            saved = {}
        current_outputs = outputs()
        if current_inputs is not None and current_outputs and saved.get("inputs") == current_inputs and saved.get("outputs") == current_outputs:
            print("Lean sync core SwiftPM sources are up to date.")
            return
        stamp.unlink(missing_ok=True)
        environment = dict(os.environ, LEAN_TOOLCHAIN=str(toolchain), PYTHONDONTWRITEBYTECODE="1")
        previous = STATE / "previous-outputs"
        shutil.rmtree(previous, ignore_errors=True)
        try:
            keep_previous_outputs(previous)
            subprocess.run(["/bin/bash", str(GENERATOR)], env=environment, check=True)
            restore_unchanged_outputs(previous)
        finally:
            shutil.rmtree(previous, ignore_errors=True)
        generated = outputs()
        if current_inputs is None or not generated or recorded_inputs(toolchain) != current_inputs:
            print("Lean sync core SwiftPM sources are generated but not stamped, so the next build generates them again.")
            return
        staged = STATE / "state.json.tmp"
        staged.write_text(json.dumps({"inputs": current_inputs, "outputs": generated}, sort_keys=True) + "\n")
        os.replace(staged, stamp)


def main():
    try:
        prepare()
    except (OSError, subprocess.CalledProcessError) as error:
        print("error: Lean sync core generation: " + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
