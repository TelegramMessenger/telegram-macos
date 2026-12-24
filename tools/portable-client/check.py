import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
CRATES = {
    "CLIENT_NATIVE_LIBRARY": ("native", ["build", "--release"]),
    "LOOM_HOST_LIBRARY": ("host/gpui", ["rustc", "--locked", "--release", "--lib", "--crate-type", "cdylib", "--features", "capture"]),
    "CLIENT_MEDIA_LIBRARY": ("host/media", ["build", "--release", "--lib"]),
    "CLIENT_PLAYBACK_LIBRARY": ("playback", ["build", "--release", "--lib"]),
}


def cargo_environment(environment, jobs):
    return {name: value for name, value in environment.items() if name != "CARGO_TARGET_DIR"} | {"CARGO_BUILD_JOBS": str(jobs)}


def swift_environment(environment, tree, platform):
    found = {name: str(tree / folder / "target/release") for name, (folder, _) in CRATES.items()}
    if platform == "win32":
        path = next((name for name in environment if name.upper() == "PATH"), "PATH")
        found[path] = os.pathsep.join([found["LOOM_HOST_LIBRARY"], environment.get(path, "")])
    return environment | found


def test_command(platform):
    return [sys.executable, "-B", "run_tests.py", "--skip-build"] if platform == "darwin" else ["swift", "test", "--skip-build"]


def main():
    parser = argparse.ArgumentParser(description="Stages the client, builds its libraries, the client and its tests in debug mode, and runs the tests")
    parser.add_argument("folder", type=Path)
    parser.add_argument("--jobs", type=int, default=os.cpu_count())
    arguments = parser.parse_args()
    tree = arguments.folder.resolve() / "tree"
    subprocess.run([sys.executable, "-B", HERE / "stage.py", arguments.folder], check=True)
    environment = cargo_environment(dict(os.environ), arguments.jobs)
    for folder, command in CRATES.values():
        subprocess.run(["cargo", *command], cwd=tree / folder, env=environment, check=True)
    if sys.platform == "win32":
        release = tree / "host/gpui/target/release"
        shutil.copy(release / "loom_gpui.dll.lib", release / "loom_gpui.lib")
    environment = swift_environment(environment, tree, sys.platform)
    subprocess.run(["swift", "build", "--build-tests", "-j", str(arguments.jobs)], cwd=tree, env=environment, check=True)
    subprocess.run(test_command(sys.platform), cwd=tree, env=environment, check=True)


if __name__ == "__main__":
    main()
