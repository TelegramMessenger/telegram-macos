import hashlib
import json
import os
from contextlib import suppress
from pathlib import Path

LEFT_OUT = (".git", ".build")
OF_THE_TERMINAL = ("_", "PWD", "OLDPWD", "SHLVL", "SSH_AUTH_SOCK", "SSH_CLIENT", "SSH_CONNECTION", "SSH_TTY", "TERM_SESSION_ID", "WINDOWID", "XDG_SESSION_ID", "CODEX_TOOL_CALL_ID")
LISTS_OLD_FOLDER_TIMES = os.name == "nt"


def footprint(folders, left_out=(), generated_in=()):
    digest = hashlib.sha256()
    seen = {os.path.realpath(path) for path in left_out}
    destinations = {os.path.realpath(path) for path in generated_in}
    waiting = [(os.path.realpath(folder), None) for folder in folders]
    while waiting:
        folder, directory = waiting.pop()
        if folder in seen or (directory is None and not os.path.isdir(folder)):
            continue
        seen.add(folder)
        with os.scandir(folder) as found:
            entries = sorted(found, key=lambda entry: entry.name)
        kept = [entry for entry in entries if entry.name not in LEFT_OUT and entry.path not in seen]
        if len(kept) == len(entries) and folder not in destinations:
            info = os.lstat(folder) if directory is None or LISTS_OLD_FOLDER_TIMES else directory.stat()
            digest.update(f"{info.st_mtime_ns}\0".encode())
        for entry in kept:
            linked = entry.is_symlink()
            path = os.path.realpath(entry.path) if linked else entry.path
            digest.update(os.fsencode(f"{entry.path}\0{path}\0"))
            if entry.is_dir():
                waiting.append((path, entry))
            else:
                info = entry.stat(follow_symlinks=not linked or os.path.exists(path))
                digest.update(f"{info.st_size} {info.st_mtime_ns} {info.st_ctime_ns}\0".encode())
    return digest.hexdigest()


def inputs(folders, left_out, *options, generated_in=(), compilers=None):
    environment = {name: value for name, value in os.environ.items() if name not in OF_THE_TERMINAL}
    sources = None
    with suppress(OSError):
        sources = footprint(folders, left_out, generated_in)
    if compilers is not None:
        options += (list(compilers),)
    if sources is not None:
        return hashlib.sha256(json.dumps([sources, environment, options], sort_keys=True).encode()).hexdigest()


def program(record, before):
    with suppress(OSError, ValueError, KeyError):
        last = json.loads(record.read_text(encoding="utf-8"))
        if not isinstance(last, dict):
            return None
        folders = last["folders"]
        made = last["program"]
        if not isinstance(folders, list) or not all(isinstance(folder, str) for folder in folders):
            return None
        if not isinstance(made, str):
            return None
        program = Path(made)
        binary = program / "Contents/MacOS/Telegram" if program.suffix == ".app" else program
        if not binary.is_file() or binary.stat().st_size == 0 or (os.name != "nt" and not os.access(binary, os.X_OK)):
            return None
        if last["inputs"] == before and last["outputs"] == footprint(folders):
            return made


def finish(record, before, folders, made):
    if before:
        with suppress(OSError):
            record.write_text(json.dumps({"inputs": before, "folders": [str(folder) for folder in folders], "outputs": footprint(folders), "program": str(made)}), encoding="utf-8")
