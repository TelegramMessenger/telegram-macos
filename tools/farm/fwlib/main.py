"""fw: the one program farm agents work through. Every command works in the slot of the current lane.

  fw start <lane> [--base beta|<commit>]   take a slot, bring it to the newest beta and print its folders
  fw sync [<commit>]                       bring the slot's tree and pins to the newest beta (edits must be committed; they are rebased)
  fw build app | package <P> | loom | rust <folder>
  fw test <package> [<target>|<Class>[/<test>]]
  fw app run | stop | shot [<file>] | dev <tgdev command>
  fw vm linux|windows [--build] <command>  run a command in this lane's folder of a virtual machine; builds take turns
  fw vm put linux|windows <file>...        copy files into that folder
  fw commit <message> <path>...            commit as tmacos in Dubai time with [skip ci]
  fw push                                  rebase on beta and push, again when beta moved
  fw run <lane> <prompt file> [--codex] [--resume <session>]   start an agent in a slot and a sandbox, clean up when it ends
  fw status                                slots, lanes, sizes, load and disk
  fw end [<lane>]                          save the work, stop what runs, clean the slot and give it back
  fw shell <command>                       one command in this slot's sandbox, to see what an agent can do
  fw pins send <host>                      copy the shared libraries for the newest beta to another Mac
  fw reap                                  clean up after agents that died (launchd runs it)
  fw install                               copy this program to ~/farm/bin and let launchd run `fw reap` every 10 minutes
"""
import os
import plistlib
import shutil
import subprocess
import sys
import time

from . import build, pins, slots, vm
from .host import CONFIG, HOME, MAIN, TOOL, Failure, busy, free_gb, git, out, remove, run, say, size_gb


def option(arguments, name, default=None):
    if name not in arguments:
        return default
    at = arguments.index(name)
    if at + 1 >= len(arguments):
        raise Failure(f"{name} needs a value")
    value = arguments[at + 1]
    del arguments[at:at + 2]
    return value


def start(arguments):
    base = option(arguments, "--base", "beta")
    if len(arguments) != 1:
        raise Failure("usage: fw start <lane> [--base beta|<commit>]")
    slot = slots.start(arguments[0], base)
    for name in ("tree", "dd", "spm", "out", "tmp"):
        print(f"{name:5}{getattr(slot, name)}")


def sync(arguments):
    slot = slots.current()
    if git(slot.tree, "status", "--porcelain", "--untracked-files=no", "--ignore-submodules=all").stdout.strip():
        raise Failure("commit your edits first")
    commit = slots.resolve(slot.tree, arguments[0] if arguments else "beta")
    rebase(slot.tree, commit)
    slots.checkout_real(slot.tree)
    print(slots.pins.sync(slot.tree, "HEAD") or "pins unchanged")


def builds(arguments):
    slot, kind, rest = slots.current(), arguments[0] if arguments else "", arguments[1:]
    if kind == "app":
        build.app(slot)
    elif kind == "loom":
        build.loom(slot)
    elif kind == "package" and rest:
        build.package(slot, rest[0])
    elif kind == "rust" and rest:
        build.rust(slot, rest[0])
    else:
        raise Failure("usage: fw build app | package <P> | loom | rust <folder>")


def test(arguments):
    if len(arguments) not in (1, 2):
        raise Failure("usage: fw test <package> [<target>|<Class>[/<test>]]")
    build.test(slots.current(), *arguments)


def app(arguments):
    slot, verb, rest = slots.current(), arguments[0] if arguments else "", arguments[1:]
    if verb == "run":
        build.run_app(slot, rest)
    elif verb == "stop":
        build.stop_app(slot)
    elif verb == "shot":
        build.shot(slot, rest[0] if rest else None)
    elif verb == "dev":
        done = build.tgdev(slot, *rest, check=False)
        print(done.stdout + done.stderr, end="")
        raise SystemExit(done.returncode)
    else:
        raise Failure("usage: fw app run | stop | shot [<file>] | dev <tgdev command>")


AS_TMACOS = {"GIT_AUTHOR_NAME": "tmacos", "GIT_AUTHOR_EMAIL": "", "GIT_COMMITTER_NAME": "tmacos", "GIT_COMMITTER_EMAIL": "", "TZ": "Asia/Dubai", "GIT_EDITOR": "true"}


def commit(arguments):
    slot = slots.current()
    if len(arguments) < 2:
        raise Failure("usage: fw commit <message> <path>...")
    message = arguments[0] if "[skip ci]" in arguments[0] else arguments[0] + " [skip ci]"
    here = out(os.getcwd(), "rev-parse", "--show-toplevel") if slot.tree in (slots.Path.cwd(), *slots.Path.cwd().parents) else slot.tree
    git(here, "add", "--", *arguments[1:])
    git(here, "commit", "-q", "-m", message, env=dict(os.environ, **AS_TMACOS))
    print(out(here, "log", "-1", "--stat", "--format=%h %an %ad %s"))


def rebase(tree, onto):
    done = git(tree, "rebase", "-q", "--no-autostash", onto, check=False, env=dict(os.environ, **AS_TMACOS))
    if done.returncode:
        conflicts = git(tree, "diff", "--name-only", "--diff-filter=U", check=False).stdout.split()
        git(tree, "rebase", "--abort", check=False)
        raise Failure(f"the rebase stops at {', '.join(conflicts) or done.stderr.strip()[-300:]}; nothing changed, rebase by hand")


def push(arguments):
    if arguments:
        raise Failure("usage: fw push, without arguments")
    slot = slots.current()
    tree = slot.tree
    if git(tree, "status", "--porcelain", "--untracked-files=no", "--ignore-submodules=all").stdout.strip():
        raise Failure("commit your edits first")
    for attempt in range(8):
        slots.fetch(tree, "beta")
        beta = out(tree, "rev-parse", "refs/remotes/origin/beta")
        if not git(tree, "rev-list", "-n", "1", f"{beta}..HEAD").stdout.strip():
            raise Failure("nothing to push")
        if git(tree, "merge-base", "--is-ancestor", beta, "HEAD", check=False).returncode:
            rebase(tree, beta)
        check_outgoing(tree, beta)
        done = git(tree, "push", "-q", "-o", "ci.skip", "origin", f"HEAD:refs/heads/beta", f"--force-with-lease=refs/heads/beta:{beta}", check=False)
        if done.returncode == 0:
            print(out(tree, "log", "--format=%h %s", f"{beta}..HEAD"))
            return
        if "stale info" not in done.stderr and "rejected" not in done.stderr:
            raise Failure(done.stderr.strip()[-600:])
        say("beta moved, once more")
        time.sleep(1 + attempt)
    raise Failure("beta keeps moving, try again")


def check_outgoing(tree, beta):
    for line in out(tree, "log", "--format=%H%x09%an%x09%ae%x09%cn%x09%B%x00", f"{beta}..HEAD").split("\0"):
        fields = line.strip().split("\t", 4)
        if len(fields) < 5:
            continue
        sha, author, mail, _, body = fields
        if (author, mail) != ("tmacos", ""):
            raise Failure(f"{sha[:10]} is by {author}, not tmacos: commit with `fw commit`")
        if "[skip ci]" not in body or "Co-Authored-By" in body:
            raise Failure(f"{sha[:10]} needs [skip ci] and no trailers")
    for row in out(tree, "-c", "diff.ignoreSubmodules=none", "diff", "--raw", "--no-abbrev", "--ignore-submodules=none", beta, "HEAD").splitlines():
        if row.split()[1] == "120000" or ".loomb" in row:
            raise Failure(f"a link or a built screen is in the commits: {row.split(None, 5)[-1]}")


def status(arguments):
    quick = "--quick" in arguments
    print(f"{'slot':5}{'lane':24}{'age':>7}{'app GB':>8}{'pkg GB':>8}{'out GB':>8}  tree")
    total = 0
    for slot in slots.slots():
        lease = slot.lease
        sizes = [0, 0, 0] if quick else [size_gb(slot.dd), size_gb(slot.spm), size_gb(slot.out) + size_gb(slot.tmp)]
        total += sum(sizes)
        age = f"{(time.time() - lease['since']) / 3600:.1f} h" if lease else ""
        lane = (lease["lane"] + ("" if slot.alive() else " (dead)")) if lease else "free"
        head = git(slot.tree, "log", "-1", "--format=%h %cr", check=False).stdout.strip() if (slot.tree / ".git").exists() else "not made yet"
        print(f"{slot.number:<5}{lane:24}{age:>7}" + "".join(f"{s:8.1f}" for s in sizes) + f"  {head}")
    most = CONFIG["slots"] * CONFIG["slot_gb"]
    load = os.getloadavg()[0]
    shared = "" if quick else f"shared caches {sum(map(size_gb, slots.SHARED)):.0f} of {CONFIG['shared_gb']} GB, "
    print(f"slots {total:.0f} of at most {most} GB, {shared}disk {free_gb():.0f} GB free (keeps {CONFIG['free_gb']}), "
          f"builds {busy('build', CONFIG['builds'])} of {CONFIG['builds']}, load {load:.0f} on {os.cpu_count()} cores")


def reap(arguments):
    slots.reap()
    slots.trim_shared()
    git(MAIN, "fetch", "-q", "--no-recurse-submodules", "origin", check=False)
    pins.sources(MAIN, "origin/beta")


def end(arguments):
    if os.environ.get("FW_SANDBOX"):
        raise Failure("`fw run` ends this slot by itself when you finish")
    slots.end(slots.current(arguments[0] if arguments else None))


def install(arguments):
    bin_folder = HOME / "farm/bin"
    bin_folder.mkdir(parents=True, exist_ok=True)
    fresh = bin_folder / "farm.new"
    remove(fresh)
    shutil.copytree(TOOL, fresh, ignore=shutil.ignore_patterns("__pycache__", "tests"))
    remove(bin_folder / "farm")
    fresh.rename(bin_folder / "farm")
    for name in ("fw", "shims"):
        remove(bin_folder / name)
        (bin_folder / name).symlink_to(f"farm/{name}")
    agent_file = HOME / "Library/LaunchAgents/org.telegram.farm-fw.plist"
    content = plistlib.dumps({"Label": "org.telegram.farm-fw", "ProgramArguments": ["/usr/bin/python3", "-B", str(bin_folder / "fw"), "reap"], "RunAtLoad": True,
                              "StartInterval": 600, "StandardErrorPath": str(HOME / "farm/slots/state/reap.log"), "ProcessType": "Background"})
    loaded = run("launchctl", "print", f"gui/{os.getuid()}/org.telegram.farm-fw", check=False).returncode == 0
    if not loaded or not agent_file.exists() or agent_file.read_bytes() != content:
        agent_file.write_bytes(content)
        run("launchctl", "bootout", f"gui/{os.getuid()}/org.telegram.farm-fw", check=False)
        run("launchctl", "bootstrap", f"gui/{os.getuid()}", agent_file)
    print(bin_folder / "fw")


def agent(arguments):
    from . import agent as runner
    runner.run_agent(arguments, option)


def shared(arguments):
    if len(arguments) != 2 or arguments[0] != "send":
        raise Failure("usage: fw pins send <host>")
    git(MAIN, "fetch", "-q", "--no-recurse-submodules", "origin", check=False)
    print(slots.pins.send(arguments[1]))


def shell(arguments):
    from . import agent as runner
    runner.shell(arguments)


COMMANDS = {"shell": shell, "pins": shared, "start": start, "sync": sync, "build": builds, "test": test, "app": app, "vm": lambda a: vm.command(slots.current(), a), "commit": commit,
            "push": push, "run": agent, "status": status, "end": end, "reap": reap, "install": install}


HELP = ("-h", "--help", "help")


def main(arguments):
    if not arguments or arguments[0] not in COMMANDS:
        print(__doc__.strip())
        raise SystemExit(0 if not arguments or arguments[0] in HELP else 2)
    if arguments[1:2] and arguments[1] in HELP:
        print(__doc__.strip())
        return
    try:
        COMMANDS[arguments[0]](arguments[1:])
    except Failure as problem:
        say(problem)
        raise SystemExit(1)
    except KeyboardInterrupt:
        raise SystemExit(130)
