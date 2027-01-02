import io
import os
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
from collections import deque
from fnmatch import fnmatchcase
from pathlib import Path

SKIPPED = (".build", ".swiftpm*", "target", "BUILD", "Package.swift", "*.md", ".git")
BUILT = (".build", "target", "Package.resolved", ".DS_Store")
HUNK = re.compile(rb"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


def extended(path):
    text = os.path.abspath(path)
    if sys.platform != "win32" or text.startswith("\\\\?\\"):
        return Path(text)
    return Path("\\\\?\\UNC" + text[1:] if text.startswith("\\\\") else "\\\\?\\" + text)


def unix_newlines(data):
    return data if b"\r" not in data or b"\0" in data else data.replace(b"\r\n", b"\n")


def read(path, encoding="utf-8"):
    return unix_newlines(extended(path).read_bytes()).decode(encoding)


def write(path, text):
    extended(path).write_bytes(text.encode("utf-8"))


def use_unix_newlines(folder):
    for name in listed(folder):
        path = extended(folder) / name
        data = path.read_bytes()
        if unix_newlines(data) != data:
            path.write_bytes(unix_newlines(data))


def git(folder, *arguments):
    return subprocess.run(["git", "-c", "core.autocrlf=false", "-c", "core.eol=lf", *arguments], cwd=folder, check=True, stdout=subprocess.PIPE).stdout


def rename(source, target):
    for pause in (0.1, 0.2, 0.4, 0.8, 1.6, 3.2, 6.4, None):
        try:
            return extended(source).rename(extended(target))
        except PermissionError:
            if sys.platform != "win32" or pause is None:
                raise
            time.sleep(pause)


def unpack(repository, revision, target, *paths):
    archive = git(repository, "archive", "--format=tar", revision, *paths)
    partial = extended(target.with_name(target.name + ".partial"))
    if partial.exists():
        remove(partial)
    with tarfile.open(fileobj=io.BytesIO(archive)) as contents:
        for member in contents.getmembers():
            member.name = member.name.replace("/", os.sep)
        contents.extractall(partial, **({"filter": "data"} if hasattr(tarfile, "data_filter") else {}))
    rename(partial, target)


def links(repository, folder):
    listed = git(repository, "ls-files", "-s", "-z", "--", os.path.relpath(folder, repository)).split(b"\0")
    return {Path(repository, os.fsdecode(entry.split(b"\t", 1)[1])) for entry in listed if entry.startswith(b"120000 ")}


def resolved(path, linked):
    seen = set()
    while path in linked and path.is_file() and not path.is_symlink():
        if path in seen:
            raise ValueError(f"the text links form a cycle at {path}")
        seen.add(path)
        path = Path(os.path.normpath(path.parent / path.read_text("utf-8")))
    return path


def copy(source, target, excluded=(), linked=frozenset(), make_parent=True, _parents=frozenset()):
    source = resolved(source, linked)
    if extended(source).is_dir():
        directory = os.path.realpath(extended(source))
        if not _parents:
            destination = os.path.realpath(extended(target))
            if Path(destination).is_relative_to(directory) or Path(directory).is_relative_to(destination):
                raise ValueError(f"the source and destination directories overlap: {source}, {target}")
        if directory in _parents:
            raise ValueError(f"the directory links form a cycle at {source}")
        extended(target).mkdir(parents=True, exist_ok=True)
        for entry in sorted(os.listdir(extended(source))):
            if entry not in excluded and not any(fnmatchcase(entry, pattern) for pattern in SKIPPED):
                copy(source / entry, target / entry, linked=linked, make_parent=False, _parents=_parents | {directory})
    else:
        if make_parent:
            extended(target).parent.mkdir(parents=True, exist_ok=True)
        extended(target).write_bytes(unix_newlines(extended(source).read_bytes()))


def remove(path):
    if path.is_dir() and not path.is_symlink():
        shutil.rmtree(path)
    else:
        path.unlink()


def check_mirror_target(target):
    if extended(target).is_symlink():
        raise ValueError(f"cannot mirror into symbolic link {target}")


def mirror(source, target, kept=()):
    source, target = extended(source), extended(target)
    check_mirror_target(target)
    target.mkdir(parents=True, exist_ok=True)
    names = set(os.listdir(source))
    for entry in os.listdir(target):
        if entry not in names and entry not in kept:
            remove(target / entry)
    for entry in names.difference(kept):
        old, new = target / entry, source / entry
        new_is_dir = new.is_dir()
        try:
            info = old.lstat()
        except FileNotFoundError:
            info = None
        if info and (stat.S_ISLNK(info.st_mode) or stat.S_ISDIR(info.st_mode) != new_is_dir):
            remove(old)
            info = None
        if new_is_dir:
            mirror(new, old, kept)
        elif info is None or info.st_size != new.stat().st_size or old.read_bytes() != new.read_bytes():
            with tempfile.TemporaryDirectory(dir=old.parent) as scratch:
                pending = Path(scratch) / old.name
                shutil.copyfile(new, pending)
                if info is not None:
                    shutil.copymode(old, pending)
                else:
                    shutil.copymode(new, pending)
                pending.replace(old)



def listed(folder, *, onerror=None):
    folder = extended(folder)
    found = set()
    for parent, folders, names in os.walk(folder, onerror=onerror):
        folders[:] = [name for name in folders if name not in BUILT]
        relative = Path(parent).relative_to(folder)
        found.update((relative / name).as_posix() for name in names if name not in BUILT)
    return found


def lines(data):
    return re.findall(rb"[^\n]*\n|[^\n]+\Z", data)


def sections(patch: bytes) -> dict[str, bytes]:
    found = {}
    for section in re.split(rb"(?m)^(?=--- a/[^\n]*\n\+\+\+ b/[^\n]+\n@@ )", unix_newlines(patch)):
        if section:
            header = re.match(rb"--- a/([^\n]+)\n\+\+\+ b/\1\n(?=@@ )", section)
            if header is None:
                raise ValueError(f"unreadable patch section {section[:80]!r}")
            name = header.group(1).decode()
            if name in found:
                raise ValueError(f"duplicate patch section for {name}")
            found[name] = section
    return found


def hunks(section):
    body = deque(lines(section)[2:])
    while body:
        header = HUNK.match(body.popleft())
        if header is None:
            raise ValueError("a hunk header is missing")
        start, before, after = int(header[1]), int(header[2] or 1), int(header[4] or 1)
        changes = []
        while before > 0 or after > 0 or body and body[0].startswith(b"\\"):
            line = body.popleft() if body else b""
            kind, text = (b" ", line) if line == b"\n" else (line[:1], line[1:])
            if kind == b"\\":
                changes[-1] = (changes[-1][0], changes[-1][1].removesuffix(b"\n"))
                continue
            if kind not in (b" ", b"-", b"+"):
                raise ValueError("a hunk is cut short")
            before -= kind != b"+"
            after -= kind != b"-"
            changes.append((kind, text))
        yield start, changes


def position(text, wanted, expected, first, last):
    expected = min(max(expected, first), last)
    for distance in range(len(text) + 1):
        for place in (expected + distance, expected - distance):
            if first <= place <= last and text[place:place + len(wanted)] == wanted:
                return place
    return None


def applied(data, section):
    header = section.split(b"\n", 3)[2]
    if header.endswith(b" empty source"):
        if data != b"":
            raise ValueError("expected an empty file")
    elif header.startswith(b"@@ -0,0 ") and data is not None:
        raise ValueError("file already exists")
    text, shift, first = lines(data or b""), 0, 0
    for start, changes in hunks(section):
        if not changes:
            continue
        head = next(index for index, (kind, _) in enumerate(changes) if kind != b" ")
        tail = next(index for index, (kind, _) in enumerate(reversed(changes)) if kind != b" ")
        for fuzz in range(3):
            above, below = (max(0, min(size, fuzz - max(head, tail) + size)) for size in (head, tail))
            kept = changes[above:len(changes) - below]
            old, new = ([line for kind, line in kept if kind != sign] for sign in (b"+", b"-"))
            expected = max(start - 1, 0) + above + shift
            end = len(text) - len(old)
            earliest = end if tail < head - fuzz else first + above
            latest = 0 if start <= 1 and head < tail - fuzz else end
            place = position(text, old, expected, max(earliest, first), latest)
            if place is not None:
                break
        else:
            raise ValueError(f"the change at line {start} does not fit")
        text[place:place + len(old)] = new
        shift = place - expected + shift + len(new) - len(old)
        first = place + len(new)
    return b"".join(text) if text or header.endswith(b" empty target") else None


def fits(old, section, new):
    try:
        return applied(old, section) == new
    except ValueError:
        return False


def difference(folder, name, old, new):
    if b"\0" in (old or b"") + (new or b""):
        raise ValueError("it is not text")
    header = b"--- a/%b\n+++ b/%b\n" % (name.encode(), name.encode())
    marker = b" empty source" if old == b"" else b" empty target" if new == b"" else b""
    if not old and not new and old != new:
        return header + b"@@ -0,0 +0,0 @@" + marker + b"\n"
    options = ["--no-index", "--no-color", "--no-ext-diff", "--no-textconv", "--diff-algorithm=myers", "--inter-hunk-context=0", "-U3"]
    sides = [path if data is not None else "/dev/null" for path, data in (("base/" + name, old), ("-", new))]
    result = subprocess.run(["git", "-c", "core.autocrlf=false", "diff", *options, "--", *sides], cwd=folder, input=new or b"", stdout=subprocess.PIPE)
    start = re.search(rb"(?m)^@@ ", result.stdout)
    if result.returncode != 1 or start is None:
        raise ValueError("git found no text change")
    body = re.sub(rb"(?m)^(@@ -\S+ \+\S+ @@).*$", rb"\1" + marker, result.stdout[start.start():])
    return header + body
