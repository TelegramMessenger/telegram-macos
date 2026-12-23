import os
from pathlib import Path
import re
import subprocess


def checkout_links(root, *, include_submodules=False, index_root=None):
    if index_root is None and not os.path.exists(os.path.join(root, ".git")):
        return {}
    try:
        index = subprocess.check_output(["git", "ls-files", "--stage", "-z", "--", "packages"], cwd=index_root or root)
    except (OSError, subprocess.CalledProcessError) as error:
        raise ValueError(f"cannot identify source links: {error}") from error
    packages_root = os.path.realpath(os.path.join(root, "packages"))
    submodules = os.path.join(os.path.realpath(root), "submodules")
    links = {}
    for entry in index.split(b"\0"):
        if not entry.startswith(b"120000 "):
            continue
        path = os.path.normpath(os.path.join(root, os.fsdecode(entry.split(b"\t", 1)[1])))
        if os.path.islink(path) or not os.path.isfile(path):
            continue
        links[path] = None
        try:
            with open(path, encoding="utf-8") as file:
                relative = file.read()
        except (OSError, UnicodeError):
            continue
        if not relative or relative.startswith(("/", "\\")) or re.search(r"[:\x00\r\n]", relative):
            continue
        source = os.path.realpath(os.path.join(os.path.dirname(path), relative))
        if source.startswith(packages_root + os.sep) and os.path.isfile(source):
            links[path] = source
        elif include_submodules and source.startswith(submodules + os.sep):
            links[path] = source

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
