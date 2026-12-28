import os
import shlex
import shutil
import sys
from pathlib import Path


def bridge_bash():
    bash = shutil.which("bash")
    if sys.platform != "win32":
        return bash

    def native(path):
        return path and Path(path).parent.name.casefold() not in {"system32", "syswow64", "windowsapps"}

    if native(bash):
        return bash
    for folder in os.environ.get("PATH", "").split(os.pathsep):
        if folder:
            candidate = Path(folder.strip('"')) / "bash.exe"
            if native(candidate) and candidate.is_file():
                return str(candidate)
    git = shutil.which("git")
    if git:
        directory = Path(git).parent
        if directory.name.casefold() in {"cmd", "bin"}:
            root = directory.parent
            if root.name.casefold() in {"mingw32", "mingw64", "mingwarm64", "clangarm64", "ucrt64"}:
                root = root.parent
            candidate = root / "bin" / "bash.exe"
            if native(candidate) and candidate.is_file():
                return str(candidate)
    return None


def missing_bash():
    return "native Git Bash or MSYS2 Bash was not found" if sys.platform == "win32" else "bash was not found on PATH"

def wrapper_command(script, *args):
    if sys.platform == "win32":
        bash = bridge_bash()
        if not bash:
            raise ValueError(missing_bash())
        return [bash, str(script), *args]
    return [str(script), *args]


def split_prefix(command):
    if sys.platform != "win32":
        return shlex.split(command)
    lexer = shlex.shlex(command, posix=True)
    lexer.whitespace_split = True
    lexer.commenters = ""
    lexer.escape = ""
    return list(lexer)
