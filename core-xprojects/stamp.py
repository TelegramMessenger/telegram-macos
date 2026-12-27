import hashlib
import json
import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

NAME, UNFINISHED = "stamp", "unfinished"
LEFT_OUT = (":(exclude,glob)**/*.md", ":(exclude,glob)**/test_*.py", ":(exclude,glob)**/__pycache__/**")


def git(folder, *arguments, text=None):
    return subprocess.run(["git", "-C", str(folder), *arguments], input=text, check=True, stdout=subprocess.PIPE).stdout


def link_bytes(path):
    target = os.readlink(path)
    if os.name == "nt":
        target = target.replace("\\", "/")
        if target.startswith(("//?/", "/??/")):
            target = target[4:]
            if target[:4].lower() == "unc/":
                target = "//" + target[4:]
    return os.fsencode(target)


def contents(path, exclude=LEFT_OUT, *, required=(), resource=False):
    path = Path(path)
    folder, chosen = (path, ".") if path.is_dir() and not path.is_symlink() else (path.parent, f":(literal){path.name}")
    found, nested, changed, links = {}, set(), set(), set()
    exclude_ignored = () if resource else ("--exclude-standard",)
    listing = git(folder, "ls-files", "-t", "-s", "-c", "-m", "-o", *exclude_ignored, "-z", "--", chosen, *exclude)
    for entry in listing.split(b"\0"):
        if not entry:
            continue
        if entry.startswith(b"? "):
            changed.add(os.fsdecode(entry[2:]))
            continue
        header, raw = entry.split(b"\t", 1)
        tag, mode, blob, _ = header.split()
        name = os.fsdecode(raw)
        found[name] = blob.decode()
        if mode == b"160000":
            nested.add(name)
        if mode == b"120000" and name in required:
            links.add(name)
        if resource or tag == b"C":
            changed.add(name)
    written = []
    changed.update(name for name in required if name not in found)
    for name in sorted(nested | changed):
        place = folder / name
        if name in changed and place.is_symlink():
            found[name] = git(folder, "hash-object", "--stdin", text=link_bytes(place)).decode().strip()
            if name in required:
                links.add(name)
        elif place.is_dir() and not place.is_symlink():
            if (place / ".git").exists():
                found[name] = contents(place, exclude)
        elif not place.is_file():
            found.pop(name, None)
        elif resource:
            digest = hashlib.sha256()
            with place.open("rb") as file:
                while block := file.read(256 * 1024):
                    digest.update(block)
            found[name] = digest.hexdigest()
        elif name in changed:
            written.append(name)
    if written:
        top, inside = git(folder, "rev-parse", "--show-toplevel", "--show-prefix").splitlines()
        hashes = git(os.fsdecode(top), "hash-object", "--stdin-paths", text=b"".join(inside + os.fsencode(name) + b"\n" for name in written))
        found |= dict(zip(written, hashes.decode().split()))
    for name in links & found.keys():
        place = folder / name
        if place.is_symlink():
            if not place.is_file():
                raise OSError(f"{place} no longer names a source file")
            found[name] = [found[name], hashlib.sha256(place.read_bytes()).hexdigest()]
    return found


def digest(paths, *options, read=None):
    try:
        with ThreadPoolExecutor() as pool:
            found = [[Path(path).name, files] for path, files in zip(paths, pool.map(read or contents, paths)) if files]
    except (OSError, subprocess.CalledProcessError):
        return ""
    return hashlib.sha256(json.dumps([options, found], sort_keys=True).encode()).hexdigest()


def saved(folder):
    file = folder / NAME
    return file.read_text().split() if file.is_file() else []


def is_current(folder, ready, *digests):
    if not ready.is_file() or (folder / UNFINISHED).is_file():
        return False
    if not saved(folder) or not all(digests):
        print(f"{folder} stays as it is: {'git cannot read its sources' if saved(folder) else 'nothing says what it was built from'}. Remove the folder to build it again", flush=True)
        return True
    return saved(folder) == list(digests)


def only_last_changed(folder, work, *digests):
    return work.is_dir() and all(digests) and len(digests) > 1 and saved(folder)[:-1] == list(digests[:-1])


def clear(folder):
    if not folder.exists():
        return
    if not any((folder / name).is_file() for name in (NAME, UNFINISHED)):
        sys.exit(f"{folder} is there already: remove it or choose another folder")
    print(f"{folder} is built again", flush=True)
    shutil.rmtree(folder)


def begin(folder):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / NAME).unlink(missing_ok=True)
    (folder / UNFINISHED).touch()


def finish(folder, *digests):
    if all(digests):
        (folder / NAME).write_text("\n".join(digests) + "\n")
    (folder / UNFINISHED).unlink(missing_ok=True)
