"""The machine: its folders, its numbers from hosts.json, running programs and small helpers."""
import contextlib
import fcntl
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

HOME = Path(os.environ.get("FW_HOME") or Path.home()).resolve()
FARM, PROJECTS = HOME / "farm", HOME / "projects"
SLOTS = FARM / "slots"
STATE, QUEUE = SLOTS / "state", SLOTS / "queue"
HANDOVER, CLAUDE = FARM / "handover", FARM / "claude"
MAIN, PINS = PROJECTS / "telegrammacos", PROJECTS / "pins"
TOOL = Path(__file__).resolve().parent.parent
DEFAULTS = {"slots": 1, "slot_gb": 35, "shared_gb": 12, "free_gb": 50, "builds": 1, "jobs": 6, "token": "~/projects/claude-token.sh"}
CONFIG = dict(DEFAULTS, **json.loads((TOOL / "hosts.json").read_text()).get(os.environ.get("FW_HOST") or HOME.name, {}))
XCODE = "/Applications/Xcode.app/Contents/Developer"
PATHS = f"{HOME}/.local/bin:/opt/homebrew/bin:{HOME}/.cargo/bin"


class Failure(Exception):
    pass


def say(*words):
    print("fw:", *words, file=sys.stderr, flush=True)


def run(*command, check=True, cwd=None, env=None, timeout=None, text=True):
    done = subprocess.run([str(c) for c in command], cwd=cwd, env=env, timeout=timeout, capture_output=True, text=text,
                          errors="replace" if text else None, stdin=subprocess.DEVNULL)
    if check and done.returncode:
        problem = done.stderr if text else done.stderr.decode(errors="replace")
        raise Failure(f"{' '.join(str(c) for c in command[:6])}: {problem.strip()[-600:] or done.returncode}")
    return done


def git(repo, *arguments, check=True, **options):
    return run("git", "-C", repo, *arguments, check=check, **options)


def out(repo, *arguments):
    return git(repo, *arguments).stdout.strip()


def free_gb():
    return shutil.disk_usage(HOME).free / 1e9


def size_gb(folder):
    if not folder.exists():
        return 0
    return int((run("du", "-xsk", folder, check=False).stdout.split() or ["0"])[0]) * 1024 / 1e9


def remove(path):
    """Deletes a file, a link or a folder with read-only parts. A link is never followed."""
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.exists():
        if subprocess.run(["rm", "-rf", "--", str(path)], capture_output=True).returncode:
            subprocess.run(["chmod", "-R", "u+w", str(path)], capture_output=True)
            run("rm", "-rf", "--", path)


def empty(folder):
    folder.mkdir(parents=True, exist_ok=True)
    for entry in list(folder.iterdir()):
        remove(entry)


def born(pid):
    """When a process started, or an empty text when there is none: tells a process from a later one with its number.
    `ps` writes the time in the caller's language and time zone, so both are fixed: launchd has others than a shell."""
    return run("ps", "-o", "lstart=", "-p", pid, check=False, env={"LC_ALL": "C", "TZ": "UTC", "PATH": "/bin"}).stdout.strip() if pid else ""


@contextlib.contextmanager
def lock(path, wait=True):
    """The kernel frees it when its owner dies, so no lock outlives a program."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "a+") as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | (0 if wait else fcntl.LOCK_NB))
        except OSError:
            raise Failure(f"{path.name} is held by another fw")
        yield handle


@contextlib.contextmanager
def turn(kind, places):
    """Waits for one of the machine's places for heavy work and holds it; the build it starts holds it too."""
    QUEUE.mkdir(parents=True, exist_ok=True)
    began, told = time.time(), False
    with contextlib.ExitStack() as stack:
        line = stack.enter_context(lock(QUEUE / f"{kind}.line"))
        while True:
            for number in range(1, places + 1):
                place = open(QUEUE / f"{kind}.{number}", "a+")
                try:
                    fcntl.flock(place, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except OSError:
                    place.close()
                    continue
                stack.callback(place.close)
                fcntl.flock(line, fcntl.LOCK_UN)
                place.seek(0)
                place.truncate()
                place.write(f"{os.getpid()} {os.environ.get('FW_LANE', '')}\n")
                place.flush()
                if told:
                    say(f"waited {time.time() - began:.0f} s for a {kind} place")
                yield place.fileno()
                return
            if not told:
                say(f"all {places} {kind} places are busy, waiting")
                told = True
            time.sleep(1)


def calm(minutes=5):
    """A heavy step waits a little while the machine has twice as much to do as it has cores, but never for long."""
    limit, told = time.time() + minutes * 60, False
    while os.getloadavg()[0] > 2 * os.cpu_count() and time.time() < limit:
        if not told:
            say(f"load {os.getloadavg()[0]:.0f} on {os.cpu_count()} cores, waiting up to {minutes} minutes")
            told = True
        time.sleep(3)


def busy(kind, places):
    count = 0
    for number in range(1, places + 1):
        with contextlib.suppress(FileNotFoundError), open(QUEUE / f"{kind}.{number}") as place:
            try:
                fcntl.flock(place, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                count += 1
    return count
