import io
import os
from pathlib import Path
import re
import subprocess


def relative_source(path, relative):
    if not relative or relative.startswith(("/", "\\")) or re.search(r"[:\x00\r\n]", relative):
        return None
    return os.path.realpath(os.path.join(os.path.dirname(path), relative))


def materialized_copies(index_root, pending, links, packages_root, edited_source=None):
    if not pending:
        return
    ids = list(dict.fromkeys(oid for _, oid, _ in pending))
    try:
        blobs = io.BytesIO(subprocess.check_output(
            ["git", "cat-file", "--batch"], cwd=index_root,
            input=b"".join(oid + b"\n" for oid in ids)))
    except (OSError, subprocess.CalledProcessError):
        return
    targets = {}
    for oid in ids:
        header = blobs.readline().split()
        if len(header) == 3:
            data = blobs.read(int(header[2]))
            blobs.read(1)
            if header[:2] == [oid, b"blob"]:
                targets[oid] = data
    linked = {Path(os.path.realpath(path)) for path in links}
    for path, oid, relative in pending:
        try:
            stored = targets[oid]
            if stored == relative.encode("utf-8"):
                continue
            if (edited_source is not None and links[path] is None
                    and os.path.realpath(path).startswith(packages_root + os.sep) and edited_source(relative)):
                yield path
                continue
            source = relative_source(path, stored.decode("utf-8"))
            if (source is not None and source.startswith(packages_root + os.sep)
                    and os.path.realpath(path).startswith(packages_root + os.sep)
                    and Path(source) not in linked and os.path.isfile(source)
                    and Path(path).read_bytes() == Path(source).read_bytes()):
                yield path
        except (KeyError, OSError, UnicodeError):
            continue


def checkout_links(root, *, include_submodules=False, index_root=None, recognize_materialized=False, edited_source=None):
    if index_root is None and not os.path.exists(os.path.join(root, ".git")):
        return {}
    try:
        index = subprocess.check_output(["git", "ls-files", "--stage", "-z", "--", "packages"], cwd=index_root or root)
    except (OSError, subprocess.CalledProcessError) as error:
        raise ValueError(f"cannot identify source links: {error}") from error
    packages_root = os.path.realpath(os.path.join(root, "packages"))
    submodules = os.path.join(os.path.realpath(root), "submodules")
    links, pending = {}, []
    for entry in index.split(b"\0"):
        if not entry.startswith(b"120000 "):
            continue
        header, name = entry.split(b"\t", 1)
        path = os.path.normpath(os.path.join(root, os.fsdecode(name)))
        if os.path.islink(path) or not os.path.isfile(path):
            continue
        links[path] = None
        try:
            with open(path, encoding="utf-8") as file:
                relative = file.read()
        except (OSError, UnicodeError):
            continue
        source = relative_source(path, relative)
        if source is not None and source.startswith(packages_root + os.sep) and os.path.isfile(source):
            links[path] = source
        elif source is not None and include_submodules and source.startswith(submodules + os.sep):
            links[path] = source
        if recognize_materialized and path.endswith(".swift") and header.endswith(b" 0"):
            pending.append((path, header.split()[1], relative))

    for path in materialized_copies(index_root or root, pending, links, packages_root, edited_source):
        del links[path]

    def file_id(path):
        stat = os.stat(path)
        return (stat.st_dev, stat.st_ino) if stat.st_ino else os.path.realpath(path)

    by_file = {file_id(path): path for path in links}
    for path, source in links.items():
        seen = {path}
        while source is not None and source.startswith(packages_root + os.sep):
            target = by_file.get(file_id(source))
            if target is None:
                break
            if target in seen:
                source = None
                break
            seen.add(target)
            source = links[target]
        links[path] = source
    return links


def source_paths(paths, links):
    if not links:
        yield from paths
        return
    for path in paths:
        name = os.path.normpath(path)
        if name not in links:
            yield path
            continue
        source = links[name]
        if source is None:
            raise ValueError(f"cannot resolve package source link: {path}")
        if os.path.isfile(source):
            yield Path(source)
