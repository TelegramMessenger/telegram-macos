import argparse
import hashlib
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

PACKAGE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PACKAGE))
import build
from package import app_information, copy_data

IDENTIFIER = "org.telegram.loom.preview"
CREDENTIALS = ("TELEGRAM_API_ID", "TELEGRAM_API_HASH")
NEEDED = re.compile(r"\(NEEDED\)\s+Shared library: \[(.+)\]")


def commit():
    return os.environ.get("COMMIT") or subprocess.run(["git", "-C", PACKAGE, "describe", "--always", "--dirty", "--abbrev=10", "--exclude=*"], capture_output=True, text=True).stdout.strip()


def copy(source, target):
    if source.is_dir():
        shutil.copytree(source, target, dirs_exist_ok=True, ignore=shutil.ignore_patterns(".DS_Store"))
    else:
        shutil.copyfile(source, target)


def gather(products, output, configuration):
    shutil.rmtree(output, ignore_errors=True)
    output.mkdir(parents=True)
    bundles = [*products.glob("*.bundle"), *products.glob("*.resources")]
    if not bundles:
        print(f"warning: {products} has no resource bundles, so the app has no screens", file=sys.stderr)
    for bundle in bundles:
        copy(bundle, output / bundle.name)
    for resource in build.resources():
        copy(resource, output / resource.name)
    copy_data(build.ROOT, "Telegram-Mac/*.lproj/Localizable.strings", output)
    copy_data(build.ROOT, "packages/Loom/Devkit/desktop/zoneinfo", output)
    build.copy_plane(output)
    named = {"Commit": commit()} | {name: os.environ.get(name) for name in CREDENTIALS}
    (output / "Info.plist").write_bytes(plistlib.dumps(app_information(PACKAGE, configuration.capitalize()) | {"CFBundleIdentifier": IDENTIFIER, "CFBundleName": "Telegram"} | {name: value for name, value in named.items() if value}))
    if not all(os.environ.get(name) for name in CREDENTIALS):
        print(f"warning: {' and '.join(CREDENTIALS)} are not set, so nobody can sign in", file=sys.stderr)
    program = output / "Telegram"
    program.touch()
    program.chmod(0o755)
    print(f"{len(bundles)} resource bundles")


def plain(entry):
    entry.uid = entry.gid = entry.mtime = 0
    entry.uname = entry.gname = ""
    entry.mode = 0o755 if entry.isdir() or entry.mode & 0o100 else 0o644
    return entry


def archive(folder, output):
    output.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(output, "w", format=tarfile.GNU_FORMAT, dereference=True) as made:
        for path in sorted(folder.iterdir()):
            made.add(path, path.name, filter=plain)
    with output.open("rb") as file:
        output.with_suffix(".sha256").write_text(hashlib.file_digest(file, "sha256").hexdigest())


def libraries(readelf, system, folders, output, roots):
    known = {path.name for path in system.glob("*.so")}
    shutil.rmtree(output, ignore_errors=True)
    output.mkdir(parents=True)
    waiting, found = [(root.name, root, "the app") for root in roots], {}
    while waiting:
        name, path, asker = waiting.pop()
        if name in found or name in known:
            continue
        path = path or next((folder / name for folder in folders if (folder / name).is_file()), None)
        if path is None or not path.is_file():
            sys.exit(f"{asker} needs {name}, which is neither in Android nor in {', '.join(map(str, folders))}")
        found[name] = path
        dynamic = subprocess.run([readelf, "-d", "--wide", path], check=True, capture_output=True, text=True).stdout
        waiting += [(needed, None, name) for needed in NEEDED.findall(dynamic)]
    for name, path in found.items():
        subprocess.run([readelf.with_name("llvm-strip"), "--strip-unneeded", "-o", output / name, path], check=True)
    print(" ".join(sorted(found)))


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    files = commands.add_parser("files")
    files.add_argument("--products", type=Path, required=True)
    files.add_argument("--configuration", required=True)
    files.add_argument("--folder", type=Path, required=True)
    files.add_argument("--archive", type=Path, required=True)
    linked = commands.add_parser("libraries")
    linked.add_argument("--readelf", type=Path, required=True)
    linked.add_argument("--system", type=Path, required=True)
    linked.add_argument("--search", type=Path, action="append", required=True)
    linked.add_argument("--output", type=Path, required=True)
    linked.add_argument("roots", type=Path, nargs="+")
    options = parser.parse_args()
    if options.command == "files":
        gather(options.products, options.folder, options.configuration)
        if options.configuration == "release":
            subprocess.run([sys.executable, "-I", build.ROOT / "buildbox/loom-strip-sources.py", options.folder], check=True)
        archive(options.folder, options.archive)
    else:
        libraries(options.readelf, options.system, options.search, options.output, options.roots)


if __name__ == "__main__":
    main()
