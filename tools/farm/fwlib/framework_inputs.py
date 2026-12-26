import fnmatch
import hashlib
import os
import re
from pathlib import Path
import subprocess
import sys


def exclusions(project):
    names = ["*_windows.py", "test_*.py"]
    if project == "calls":
        names += ["calls.py", "opus.py", "linux.cmake", "windows.cmake"]
    return names


def mac_tree(repo, project, tree):
    entries = subprocess.check_output(["git", "ls-tree", "--full-tree", "-z", tree], cwd=repo, stderr=subprocess.PIPE)
    patterns = exclusions(project)
    data = bytearray()
    excluded = False
    for row in entries.split(b"\0"):
        if not row:
            continue
        header, name = row.split(b"\t", 1)
        mode, kind, oid = header.split()
        if kind == b"blob" and any(fnmatch.fnmatchcase(os.fsdecode(name), p) for p in patterns):
            excluded = True
            continue
        data.extend(mode.lstrip(b"0") + b" " + name + b"\0" + bytes.fromhex(oid.decode()))
    if not excluded:
        return tree
    digest = hashlib.sha1 if len(tree) == 40 else hashlib.sha256
    return digest(f"tree {len(data)}\0".encode() + data).hexdigest()


def same_inputs(repo, path, previous, current):
    project = Path(path)
    if previous == current:
        return True
    if project.parent == Path("core-xprojects") and current and re.fullmatch("[a-f0-9]{40}|[a-f0-9]{64}", previous):
        try:
            return mac_tree(repo, project.name, previous) == mac_tree(repo, project.name, current)
        except subprocess.CalledProcessError:
            pass
    return False


def fingerprint(root, tree, dirty):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root)

    paths = ["."]
    if root.parent.name == "core-xprojects":
        project = root.name
        paths += [f":(exclude,glob){pattern}" for pattern in exclusions(project)]
        filtered = mac_tree(root, project, tree) if tree != "untracked" else tree
        stamp = root / "build/.framework-stamp"
        if stamp.is_file():
            prefix = f"input:core-xprojects/{project}="
            for line in stamp.read_text().splitlines():
                if line.startswith(prefix):
                    previous = line[len(prefix):].split(".")[0]
                    if previous != filtered and same_inputs(root, f"core-xprojects/{project}", previous, tree):
                        filtered = previous
        tree = filtered
    digest = hashlib.sha256()
    if dirty:
        digest.update(git("diff", "HEAD", "--binary", "--", *paths))
        for name in sorted(git("ls-files", "--others", "--exclude-standard", "-z", "--", *paths).split(b"\0")):
            if name:
                path = root / os.fsdecode(name)
                digest.update(name + b"\0")
                digest.update(os.fsencode(os.readlink(path)) if path.is_symlink() else path.read_bytes())
                digest.update(b"\0")
    return f"{tree}.{digest.hexdigest()[:12]}"


if __name__ == "__main__":
    print(fingerprint(Path(sys.argv[1]), sys.argv[2], sys.argv[3]))
