"""Slots: who works where, the start on a clean tree, and the end that saves the work and leaves nothing behind."""
import contextlib
import json
import os
import plistlib
import shutil
import signal
import subprocess
import time
from pathlib import Path

from . import pins, vm
from .host import CONFIG, HANDOVER, HOME, MAIN, SLOTS, STATE, TOOL, XCODE, Failure, born, empty, free_gb, git, lock, out, remove, run, say, size_gb

SAVE_FILE, SAVE_ALL = 50 << 20, 1 << 30
DERIVED = HOME / "Library/Developer/Xcode/DerivedData"
SHARED = [DERIVED / "ModuleCache.noindex", DERIVED / "SDKExplicitPrecompiledModules", HOME / "Library/Caches/org.swift.swiftpm/repositories",
          HOME / ".cargo/registry/src", HOME / ".cargo/registry/cache", HOME / ".cargo/git/checkouts"]
BUILDERS = {"xcodebuild", "swift-build", "swift-package", "swift-test", "cargo", "rustc", "swift-frontend", "clang"}


class Slot:
    def __init__(self, number):
        self.number, self.root = int(number), SLOTS / str(number)
        self.tree, self.dd, self.spm, self.out, self.tmp = (self.root / n for n in ("tree", "dd", "spm", "out", "tmp"))
        self.file = STATE / f"{number}.json"

    @property
    def profile(self):
        return f"fw{self.number}"

    @property
    def traces(self):
        """What the app writes outside the slot for this profile, whatever its home folder is."""
        return [HOME / "Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram" / f"debug-{self.profile}",
                HOME / "Library/Preferences" / f"ru.keepcoder.Telegram.isolated.{self.profile}.plist"]

    @property
    def lease(self):
        try:
            return json.loads(self.file.read_text())
        except (FileNotFoundError, ValueError):
            return None

    def write(self, lease):
        STATE.mkdir(parents=True, exist_ok=True)
        fresh = self.file.with_suffix(".new")
        fresh.write_text(json.dumps(lease, indent=1))
        fresh.replace(self.file)

    def alive(self):
        """A lease lives as long as its owner; one without an owner ends after twelve quiet hours."""
        lease = self.lease
        if not lease:
            return False
        if lease["pid"]:
            try:
                os.kill(lease["pid"], 0)
            except ProcessLookupError:
                return False
            except PermissionError:
                pass
            return born(lease["pid"]) in ("", lease["born"])
        return time.time() - max(lease["since"], self.touched()) < 12 * 3600

    def touched(self):
        return max((p.stat().st_mtime for p in (self.out, self.tmp, self.dd, self.tree / ".git") if p.exists()), default=0)

    def environment(self):
        lane = (self.lease or {}).get("lane", "")
        return {"FW_SLOT": str(self.number), "FW_LANE": lane, "LANE_DIR": str(self.out), "TMPDIR": f"{self.tmp}/", "TMPPREFIX": f"{self.tmp}/zsh",
                "CLAUDE_CODE_TMPDIR": str(self.tmp), "TGCHECK_DD": str(self.dd / "Build"), "FW_HANDOVER": str(HANDOVER / lane),
                "DEVELOPER_DIR": XCODE, "PATH": f"{TOOL}/shims:{TOOL}:{HOME}/.local/bin:/opt/homebrew/bin:{HOME}/.cargo/bin:/usr/bin:/bin:/usr/sbin:/sbin"}


def slots():
    return [Slot(n) for n in range(1, CONFIG["slots"] + 1)]


def current(lane=None):
    """The slot of a lane, of this program's environment or of the current folder."""
    for slot in slots():
        lease = slot.lease
        if lease and (lane == lease["lane"] if lane else os.environ.get("FW_SLOT") == str(slot.number) or
                      slot.root in (Path.cwd(), *Path.cwd().parents)):
            return slot
    raise Failure(f"lane {lane} has no slot" if lane else "not in a slot: run `fw start <lane>` first")


def owner():
    """The agent this program runs for: the lease ends when that process does."""
    pid = os.getppid()
    while pid > 1:
        row = run("ps", "-o", "ppid=,command=", "-p", pid, check=False).stdout.split(None, 2)
        if len(row) < 2:
            break
        if os.path.basename(row[1]) in ("claude", "codex"):
            return pid
        pid = int(row[0])
    return 0


def take(lane, pid):
    if not lane or not all(c.isalnum() or c in "-_." for c in lane) or lane.startswith("."):
        raise Failure("a lane is named with letters, digits, dashes, dots and underscores")
    reap()
    with lock(STATE / "lock"):
        rows = [(slot, slot.lease) for slot in slots()]
        for slot, lease in rows:
            if lease and lease["lane"] == lane:
                if lease["pid"] not in (0, pid) and slot.alive():
                    raise Failure(f"lane {lane} already runs in slot {slot.number} (process {lease['pid']})")
                lease.update(pid=pid, born=born(pid))
                slot.write(lease)
                return slot, lease
        free = [slot for slot, lease in rows if not lease]
        if not free:
            raise Failure("no free slot: " + ", ".join(f"{s.number} {l['lane']}" for s, l in rows))
        slot = max(free, key=lambda s: (s.dd / "Build").exists() * 2 + (s.tree / ".git").exists())
        for other in sorted((s for s in free if s is not slot), key=Slot.touched):
            if free_gb() < CONFIG["free_gb"] and any(p.exists() and any(p.iterdir()) for p in (other.dd, other.spm)):
                say(f"little room on the disk: the builds of free slot {other.number} go")
                empty(other.dd)
                empty(other.spm)
        if free_gb() < CONFIG["free_gb"]:
            raise Failure(f"{free_gb():.0f} GB free, this machine keeps {CONFIG['free_gb']}: nothing starts until there is room (fw status)")
        lease = {"lane": lane, "pid": pid, "born": born(pid), "since": time.time(), "base": ""}
        slot.write(lease)
        return slot, lease


def fetch(tree, branch):
    git(tree, "fetch", "-q", "--no-recurse-submodules", "--no-tags", "origin", f"+refs/heads/{branch}:refs/remotes/origin/{branch}")


def create(slot):
    """A repository of its own that borrows the main checkout's objects: nothing an agent does reaches the other checkouts."""
    tree = slot.tree
    remove(tree)
    tree.mkdir(parents=True)
    git(tree, "init", "-q")
    (tree / ".git/objects/info/alternates").write_text(f"{MAIN}/.git/objects\n")
    (tree / ".git/info/exclude").write_text(".build\n")
    git(tree, "remote", "add", "origin", out(MAIN, "remote", "get-url", "origin"))
    for key, value in (("user.name", "tmacos"), ("user.email", ""), ("submodule.recurse", "false"), ("fetch.recurseSubmodules", "false"),
                       ("filter.lfs.smudge", "cat"), ("filter.lfs.clean", "cat"), ("filter.lfs.process", ""), ("filter.lfs.required", "false")):
        git(tree, "config", key, value)
    known = git(MAIN, "rev-parse", "-q", "--verify", "refs/remotes/origin/beta", check=False).stdout.strip()
    if known:
        git(tree, "update-ref", "refs/remotes/origin/beta", known)


def checkout_real(tree):
    """Loom and Dictator are edited and pushed, so they are real submodules that borrow objects too."""
    links = pins.gitlinks(tree, "HEAD")
    for path in pins.REAL:
        if path not in links:
            continue
        have = git(tree / path, "rev-parse", "HEAD", check=False).stdout.strip() if (tree / path / ".git").exists() else ""
        if have != links[path]:
            lender = MAIN / path
            borrow = ["--reference", lender] if (lender / ".git").exists() and not have else []
            git(tree, "submodule", "update", "--init", "--checkout", "--force", *borrow, "--", path)
        exclude = Path(out(tree / path, "rev-parse", "--path-format=absolute", "--git-path", "info/exclude"))
        if not exclude.exists() or exclude.read_text() != ".build\n":
            exclude.parent.mkdir(parents=True, exist_ok=True)
            exclude.write_text(".build\n")
        if path == pins.REAL[1] and (tree / path / ".gitmodules").exists():
            nested = git(tree / path, "submodule", "status", "--recursive").stdout
            if any(line[0] in "-+" for line in nested.splitlines()):
                git(tree / path, "submodule", "update", "--init", "--recursive", "--force")


def link_builds(slot):
    """A bare `swift build` in a package writes to the slot's spm folder and stays warm for the next agent."""
    for manifest in [*slot.tree.glob("packages/*/Package.swift"), slot.tree / "tools/agent-harness/Package.swift"]:
        link, target = manifest.parent / ".build", slot.spm / manifest.parent.name
        if manifest.exists() and not (link.is_symlink() and os.readlink(link) == str(target)):
            remove(link)
            link.symlink_to(target)
        target.mkdir(parents=True, exist_ok=True)


def start(lane, base="beta", pid=None):
    began = time.time()
    slot, lease = take(lane, owner() if pid is None else pid)
    if lease["base"]:
        say(f"lane {lane} goes on in slot {slot.number}")
        return slot
    try:
        with lock(STATE / f"{slot.number}.lock"):
            for folder in (slot.dd, slot.spm, slot.out, slot.tmp):
                folder.mkdir(parents=True, exist_ok=True)
            forget(slot)
            if not (slot.tree / ".git").exists():
                create(slot)
            commit = resolve(slot.tree, base)
            move(slot, commit)
            slot.write(dict(lease, base=commit))
    except BaseException:
        remove(slot.file)
        raise
    say(f"slot {slot.number} at {commit[:10]} in {time.time() - began:.1f} s")
    return slot


def resolve(tree, base):
    if git(tree, "rev-parse", "-q", "--verify", f"{base}^{{commit}}", check=False).returncode == 0 and len(base) >= 7 and base != "beta":
        return out(tree, "rev-parse", f"{base}^{{commit}}")
    fetch(tree, base)
    return out(tree, "rev-parse", f"refs/remotes/origin/{base}")


def move(slot, commit):
    """Checks out a commit; git and the pins rewrite only what differs. A start that was killed can leave git's lock behind."""
    for repo in (slot.tree, *(slot.tree / path for path in pins.REAL)):
        if (repo / ".git").exists():
            remove(Path(out(repo, "rev-parse", "--path-format=absolute", "--git-path", "index.lock")))
    git(slot.tree, "checkout", "-q", "--force", "--detach", "--no-recurse-submodules", commit)
    checkout_real(slot.tree)
    changed = pins.sync(slot.tree, commit)
    if changed:
        say("changed pins:", ", ".join(f"{rel} ({count})" for rel, count in sorted(changed.items())[:12]))
    link_builds(slot)


def group(pid):
    try:
        return os.getpgid(pid)
    except ProcessLookupError:
        return 0


def programs(slot):
    """Running programs that live or work in the slot, but not the caller and what it is piped to."""
    mine = {os.getpid()}
    pid = os.getppid()
    while pid > 1:
        mine.add(pid)
        pid = int(run("ps", "-o", "ppid=", "-p", pid, check=False).stdout.strip() or 0)
    found, pid, kind = {}, 0, ""
    root = str(slot.root.resolve()) + "/"
    listing = run("lsof", "-w", "-n", "-P", "-a", "-u", os.getuid(), "-d", "cwd,txt", "-F", "pfn", check=False, timeout=60).stdout
    for line in listing.splitlines():
        if line[0] == "p":
            pid = int(line[1:])
        elif line[0] == "n" and (line[1:] + "/").startswith(root) and pid not in mine and group(pid) != os.getpgrp():
            found[pid] = line[1:]
    return found


def stop(slot):
    for step in (signal.SIGTERM, signal.SIGKILL):
        left = programs(slot)
        for pid in left:
            try:
                os.kill(pid, step)
            except (ProcessLookupError, PermissionError):
                pass
        limit = time.time() + 5
        while left and time.time() < limit:
            time.sleep(0.2)
            left = [p for p in left if born(p)]
        if not left:
            return
    raise Failure(f"slot {slot.number}: still running {sorted(programs(slot))}")


def save(repo, target, name, base):
    """Commits no remote has, edits and new files of one repository. Raises when something can't be saved."""
    saved = []
    if not (repo / ".git").exists() or git(repo, "rev-parse", "-q", "--verify", "HEAD", check=False).returncode:
        return saved
    outside = ["HEAD", "--all", "--not", "--remotes", *([base] if base else [])]
    if git(repo, "rev-list", "-n", "1", *outside).stdout.strip():
        target.mkdir(parents=True, exist_ok=True)
        bundle = target / f"{name}.bundle"
        git(repo, "bundle", "create", "-q", bundle, *outside)
        git(repo, "bundle", "verify", "-q", bundle)
        saved.append(bundle.name)
    edits = git(repo, "diff", "HEAD", "--binary", "--ignore-submodules=all", text=False).stdout
    if edits:
        target.mkdir(parents=True, exist_ok=True)
        (target / f"{name}.patch").write_bytes(edits)
        saved.append(f"{name}.patch")
    listing = git(repo, "ls-files", "-z", "--others", "--exclude-standard", text=False).stdout
    return saved + copy_files(repo, target, name, [os.fsdecode(raw) for raw in listing.split(b"\0") if raw])


def save_pinned(repo, target, name, known):
    """The same for a clone of a pin, which has generated files of its own: only what differs from the pin counts."""
    saved, source = [], Path(known[0])
    if source.exists() and pins.heads(repo) != pins.heads(source):
        shared = sorted({row.split()[0] for row in pins.heads(source)})
        if git(repo, "rev-list", "-n", "1", "HEAD", "--branches", "--not", *shared).stdout.strip():
            target.mkdir(parents=True, exist_ok=True)
            bundle = target / f"{name}.bundle"
            git(repo, "bundle", "create", "-q", bundle, "HEAD", "--branches", "--not", *shared)
            git(repo, "bundle", "verify", "-q", bundle)
            saved.append(bundle.name)
        remove(repo / ".git")
        pins.clone(source / ".git", repo / ".git")
    edited, deleted = pins.changes(repo, known)
    saved += copy_files(repo, target, name, edited)
    if deleted:
        target.mkdir(parents=True, exist_ok=True)
        manifest = target / f"{name}.deleted.json"
        manifest.write_text(json.dumps(deleted) + "\n")
        saved.append(manifest.name)
    return saved


def copy_files(repo, target, name, files):
    saved, total, left = [], 0, []
    for rel in files:
        file = repo / rel
        if file.is_dir() and not file.is_symlink():
            left.append(rel)
            continue
        size = file.lstat().st_size
        if size > SAVE_FILE or total + size > SAVE_ALL:
            left.append(f"{rel} {size}")
            continue
        total += size
        place = target / name / rel
        place.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(file, place, follow_symlinks=False)
    if len(files) > len(left):
        saved.append(f"{name}/")
    if left:
        target.mkdir(parents=True, exist_ok=True)
        (target / f"{name}.not-saved.txt").write_text("\n".join(left) + "\n")
        saved.append(f"{name}.not-saved.txt")
    return saved


def clean(repo, commit, keep=()):
    """Back to the commit without branches, new files or ignored leftovers. Unchanged files keep their times, so builds stay warm."""
    for state in ("rebase-merge", "rebase-apply", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "sequencer", "index.lock"):
        remove(Path(out(repo, "rev-parse", "--path-format=absolute", "--git-path", state)))
    git(repo, "checkout", "-q", "--detach", "--force", "--no-recurse-submodules", commit)
    git(repo, "clean", "-ffdq")
    ignored = git(repo, "ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory", text=False).stdout
    for raw in filter(None, ignored.split(b"\0")):
        rel = os.fsdecode(raw).rstrip("/")
        if (repo / rel).name == ".build" and (repo / rel).is_symlink():
            continue
        prune(repo, rel, keep)
    refs = out(repo, "for-each-ref", "--format=%(refname)", "refs/heads", "refs/stash").split()
    for ref in refs:
        git(repo, "update-ref", "-d", ref)


def prune(repo, rel, keep):
    if rel in keep:
        return
    if any(k.startswith(rel + "/") for k in keep) and not (repo / rel).is_symlink():
        for entry in list((repo / rel).iterdir()):
            prune(repo, f"{rel}/{entry.name}", keep)
    else:
        remove(repo / rel)


def forget(slot):
    """Deletes the app's data of this slot; its settings go through the system's settings service, which would write them back.
    macOS doesn't let launchd touch another app's container, so what is left then goes at the slot's next start."""
    data, settings = slot.traces
    try:
        remove(data)
    except Failure as problem:
        say(f"left for the next start: {problem}")
    if settings.exists():
        run("defaults", "delete", settings.stem, check=False)
        remove(settings)
    for folder in list(stray_builds(slot)):
        remove(folder)


def end(slot, expected=None):
    """Saves, stops and empties. The lease goes last, so an end that was cut off is done again by the next `fw`."""
    with lock(STATE / f"{slot.number}.lock"):
        lease = slot.lease
        if not lease or expected and lease != expected:
            return
        stop(slot)
        target = HANDOVER / lease["lane"] / time.strftime("%Y%m%d-%H%M%S")
        saved = []
        if (slot.tree / ".git").exists() and lease["base"]:
            links, known = pins.gitlinks(slot.tree, "HEAD"), pins.book(slot.tree)
            saved += save(slot.tree, target, "telegram", lease["base"])
            for path, sha in links.items():
                name = path.rsplit("/", 1)[-1]
                if path in known:
                    saved += save_pinned(slot.tree / path, target, name, known[path])
                elif (slot.tree / path / ".git").exists():
                    here = git(slot.tree / path, "cat-file", "-e", f"{sha}^{{commit}}", check=False).returncode == 0
                    saved += save(slot.tree / path, target, name, sha if here else "")
        vm.end(slot, lease["lane"])
        empty(slot.out)
        empty(slot.tmp)
        forget(slot)
        if (slot.tree / ".git").exists() and lease["base"]:
            clean(slot.tree, lease["base"], {*known, pins.WALLET})
            for path in links:
                if (slot.tree / path / ".git").exists() and path not in known:
                    clean(slot.tree / path, "HEAD")
            checkout_real(slot.tree)
            pins.repair(slot.tree)
            pins.wallet(slot.tree)
        with contextlib.suppress(OSError):
            (HANDOVER / lease["lane"]).rmdir()
        trim(slot)
        remove(slot.file)
        say(f"slot {slot.number} is free again" + (f", saved in {target}: {', '.join(saved)}" if saved else ", nothing to save"))


def trim(slot):
    """Over the slot's limit the package builds not used for longest go first, then the index, then the app build."""
    total = size_gb(slot.dd) + size_gb(slot.spm)
    if total <= CONFIG["slot_gb"]:
        return
    oldest = sorted((p for p in slot.spm.iterdir() if any(p.iterdir())), key=lambda p: p.stat().st_mtime) if slot.spm.exists() else []
    for folder in [*oldest, slot.dd / "Index.noindex", slot.dd / "Logs", slot.dd]:
        if total <= CONFIG["slot_gb"]:
            return
        size = size_gb(folder)
        remove(folder)
        folder.mkdir(parents=True, exist_ok=True)
        total -= size
        say(f"slot {slot.number} over {CONFIG['slot_gb']} GB: removed {folder.name} ({size:.1f} GB)")


def stray_builds(slot):
    """DerivedData that an xcodebuild without -derivedDataPath made for this slot's tree."""
    for plist in DERIVED.glob("*/info.plist"):
        with contextlib.suppress(OSError, plistlib.InvalidFileException):
            if plistlib.loads(plist.read_bytes()).get("WorkspacePath", "").startswith(f"{slot.tree}/"):
                yield plist.parent


def trim_shared():
    """Over the limit the entries of the shared caches not used for longest go, and only while nothing on the machine builds."""
    if BUILDERS & {name.rsplit("/", 1)[-1] for name in run("ps", "-axo", "comm=").stdout.splitlines()}:
        return
    folders = [f for f in SHARED if f.is_dir()]
    total = sum(size_gb(f) for f in folders)
    for entry in sorted((e for f in folders for e in f.iterdir()), key=lambda e: e.lstat().st_mtime):
        if total <= CONFIG["shared_gb"]:
            return
        size = size_gb(entry)
        remove(entry)
        total -= size
        say(f"shared caches over {CONFIG['shared_gb']} GB: removed {entry.name} ({size:.1f} GB)")


def reap():
    """Ends the slots whose agent has died: after a crash, a kill or a reboot."""
    vm.sweep()
    for slot in slots():
        lease = slot.lease
        if lease and not slot.alive():
            say(f"slot {slot.number}: {lease['lane']} is gone, cleaning up")
            try:
                end(slot, lease)
            except (Failure, OSError, subprocess.SubprocessError) as problem:
                say(f"slot {slot.number} stays taken: {problem}")


def used_by(lane):
    return next((s for s in slots() if (s.lease or {}).get("lane") == lane), None)
