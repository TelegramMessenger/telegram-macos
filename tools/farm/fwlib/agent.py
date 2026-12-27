"""`fw run`: an agent in a slot, inside a sandbox that lets it write only there, and the clean-up when it ends."""
import contextlib
import json
import os
import re
import shutil
import signal
import subprocess
import time
from pathlib import Path

from . import slots
from .host import CLAUDE, CONFIG, FARM, HANDOVER, HOME, MAIN, QUEUE, STATE, Failure, run, say

MODEL = ["--model", "claude-opus-5-6", "--effort", "high"]
CODEX = ["-m", "gpt-6.3-astra", "-c", "model_reasoning_effort=high", "-c", "service_tier=priority", "--dangerously-bypass-approvals-and-sandbox", "--json"]
ULTRAFAST = ["gpt-6.2-astra" if a == "gpt-6.3-astra" else a.replace("=priority", "=ultrafast") for a in CODEX]
GEMINI = ["--model", "gemini-4-neon-xhigh", "--dangerously-skip-permissions", "--output-format", "stream-json"]
CACHES = ("Library/Caches/org.swift.swiftpm", "Library/org.swift.swiftpm", "Library/Caches/com.apple.dt.Xcode", "Library/Caches/com.apple.dt.xcodebuild",
          "Library/Caches/com.apple.python", "Library/Caches/com.apple.DeveloperTools", "Library/Caches/TelegramBuild", "Library/Caches/claude-cli-nodejs",
          "Library/Caches/com.apple.dt.xctest.tool", "Library/Developer/Xcode", "Library/Developer/CoreSimulator", "Library/Logs/CoreSimulator",
          "Library/Developer/XCTestDevices", "Library/Logs/DiagnosticReports", ".cargo/registry", ".cargo/git", ".claude", ".cache/claude", ".local/state/claude",
          ".local/share/claude", ".codex", ".gemini")
FILES = (".cargo/.package-cache", ".cargo/.package-cache-mutate", ".cargo/.global-cache", ".cargo/.global-cache-journal")
PREFERENCES = ("com.apple.dt.Xcode", "com.apple.dt.xcodebuild", "com.apple.dt.xctest.tool")


def quoted(path):
    return '"' + str(path).replace("\\", "\\\\").replace('"', '\\"') + '"'


def report(lane):
    return FARM / f"{lane}.report.md"


def profile(slot, lane):
    """Everything may be read; writing works in the slot, in the shared caches, in the lane's report and handover and in Claude's own state."""
    user = Path(run("getconf", "DARWIN_USER_TEMP_DIR").stdout.strip()).resolve().parent
    folders = [slot.root, QUEUE, HANDOVER / lane, HOME / "farm/shared", user, "/dev", *(HOME / c for c in CACHES)]
    names = [*(re.escape(str(t)) + r"([./].*)?$" for t in slot.traces), re.escape(str(HOME / ".claude.json")) + r"(\..*)?$", re.escape(str(HOME / ".claude.lock")) + "$", re.escape(str(report(lane))) + "$",
             *(re.escape(str(HOME / f)) + "$" for f in FILES),
             *(re.escape(str(HOME / "Library/Preferences" / p)) + r"\.plist.*$" for p in PREFERENCES)]
    rows = ["(version 1)", "(allow default)", '(allow process-exec (with no-sandbox) (literal "/bin/ps"))', '(deny file-write* (with message "fw: write only in your slot, see tools/farm"))',
            "(allow file-write*"] + [f"  (subpath {quoted(f)})" for f in folders] + [f'  (regex #"^{n}")' for n in names] + [")"]
    rows += [f"(deny file-write* (subpath {quoted(HOME / '.claude' / name)}))" for name in ("skills", "plugins")]
    rows += [f"(deny file-write* (literal {quoted(HOME / name)}))" for name in (".claude/settings.json", ".codex/config.toml")]
    return "\n".join(rows) + "\n"


def wrap(slot, lane, command):
    (HANDOVER / lane).mkdir(parents=True, exist_ok=True)
    QUEUE.mkdir(parents=True, exist_ok=True)
    file = STATE / f"{slot.number}.sb"
    file.write_text(profile(slot, lane))
    return ["/usr/bin/sandbox-exec", "-f", str(file), *command]


def environment(slot):
    keep = {k: v for k, v in os.environ.items() if k in ("HOME", "USER", "LOGNAME", "SHELL", "LANG", "LC_ALL", "SSH_AUTH_SOCK", "TERM")}
    return dict(keep, **slot.environment(), FW_SANDBOX="1", GIT_COMMITTER_NAME="tmacos", GIT_COMMITTER_EMAIL="")


def token():
    """Read at the start and handed over in the environment only."""
    source = Path(os.path.expanduser(CONFIG["token"]))
    text = run(source).stdout.strip() if os.access(source, os.X_OK) else source.read_text().strip()
    if not text:
        raise Failure(f"no token from {source}")
    return text


def share_notes(slot, session):
    """Claude keeps sessions and memory per folder: every slot uses the main checkout's memory, and a session follows its lane to another slot."""
    projects = HOME / ".claude/projects"
    named = lambda folder: projects / re.sub(r"[^A-Za-z0-9]", "-", str(folder))
    here, memory = named(slot.tree), named(MAIN) / "memory"
    here.mkdir(parents=True, exist_ok=True)
    if memory.is_dir() and not (here / "memory").is_symlink():
        with contextlib.suppress(FileNotFoundError):
            (here / "memory").rmdir()
        (here / "memory").symlink_to(memory)
    if session and not (here / f"{session}.jsonl").exists():
        known = sorted(projects.glob(f"*/{session}.jsonl"), key=lambda f: f.stat().st_mtime)
        if not known:
            raise Failure(f"no session {session} on this machine")
        shutil.copy2(known[-1], here)


AGAIN = """

(From fw: you go on in slot {number}, in a clean checkout of the newest beta: {tree}. What you had not pushed is saved in {handover}.)"""
INTRO = """Your task is in the file {prompt}. Read the whole file first, then carry it out.
You work through `fw` (run `fw help` first; docs/loom/tools/farm.md): it builds, tests, runs the app, reaches the virtual machines, commits and pushes. \
Your checkout is {tree}; builds, copies, frames and scratch go to {out} and $TMPDIR, notes and patches to keep go to {handover}, the report to {report}. \
You can't write anywhere else, and everything but the handover and the report is deleted when you end."""


def run_agent(arguments, option):
    session, base = option(arguments, "--resume"), option(arguments, "--base", "beta")
    ultrafast = "--ultrafast" in arguments
    codex = ultrafast or "--codex" in arguments
    gemini = "--gemini" in arguments
    arguments = [a for a in arguments if a not in ("--codex", "--ultrafast", "--gemini")]
    if len(arguments) != 2:
        raise Failure("usage: fw run <lane> <prompt file> [--codex | --ultrafast | --gemini] [--resume <session>] [--base <commit>]")
    lane, prompt = arguments[0], Path(arguments[1]).expanduser().resolve()
    if not prompt.is_file():
        raise Failure(f"no prompt file {prompt}")
    secret = None if codex or gemini else token()
    slot = slots.start(lane, base, os.getpid())
    if not codex and not gemini:
        share_notes(slot, session)
    text = prompt.read_text() + AGAIN.format(number=slot.number, tree=slot.tree, handover=HANDOVER / lane) if session else INTRO.format(prompt=prompt, tree=slot.tree, out=slot.out, handover=HANDOVER / lane, report=report(lane))
    if codex:
        local = HOME / "codex-local/bin/codex"
        command = [str(local) if local.exists() else "codex", "exec", *(["resume"] if session else []), *(ULTRAFAST if ultrafast else CODEX), *([session] if session else []), text]
        raise SystemExit(hold(slot, lane, command, environment(slot), append=bool(session)))
    if gemini:
        raise SystemExit(hold(slot, lane, ["agy", *(["--resume", session] if session else []), *GEMINI, "-p", text], environment(slot), append=bool(session)))
    command = ["claude", "-p", *(["--resume", session] if session else []), *MODEL, "--dangerously-skip-permissions", "--output-format", "stream-json", "--verbose", text]
    code = hold(slot, lane, command, dict(environment(slot), CLAUDE_CODE_OAUTH_TOKEN=secret), append=bool(session))
    raise SystemExit(code)


def hold(slot, lane, command, env, append=False):
    """Runs one program in the sandbox, writes the lane's log files and always ends the slot, whatever happens to the program or to fw."""
    CLAUDE.mkdir(parents=True, exist_ok=True)
    files = {name: CLAUDE / f"{lane}.{name}" for name in ("jsonl", "log", "exit", "out.md")}
    files["exit"].unlink(missing_ok=True)
    code, child = 1, None

    def leave(number, frame):
        raise SystemExit(128 + number)

    for number in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        signal.signal(number, leave)
    try:
        with open(files["jsonl"], "a" if append else "w") as output, open(files["log"], "a" if append else "w") as log:
            child = subprocess.Popen(wrap(slot, lane, command), cwd=slot.tree, env=env, stdin=subprocess.DEVNULL, stdout=output, stderr=log, start_new_session=True)
            code = child.wait()
    finally:
        for number in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
            signal.signal(number, signal.SIG_IGN)
        if child and child.poll() is None:
            try:
                os.killpg(child.pid, signal.SIGTERM)
                child.wait(10)
            except (ProcessLookupError, subprocess.TimeoutExpired):
                child.kill()
        files["out.md"].write_text(answer(files["jsonl"]))
        try:
            slots.end(slot)
        except (Failure, OSError, subprocess.SubprocessError) as problem:
            say(f"slot {slot.number} is not clean yet, the next fw tries again: {problem}")
        files["exit"].write_text(f"{code}\n")
    return code


def answer(file):
    text = ""
    with open(file, errors="replace") as lines:
        for line in lines:
            if '"result"' in line or '"agent_message"' in line:
                try:
                    row = json.loads(line)
                except ValueError:
                    continue
                if row.get("type") == "result":
                    text = row.get("result") or text
                elif row.get("type") == "item.completed" and row["item"].get("type") == "agent_message":
                    text = row["item"].get("text") or text
    return text


def shell(arguments):
    """`fw shell <command>`: one command in the current slot's sandbox, to try what an agent can do."""
    slot = slots.current()
    lane = slot.lease["lane"]
    raise SystemExit(subprocess.run(wrap(slot, lane, arguments), env=environment(slot), cwd=slot.tree).returncode)
