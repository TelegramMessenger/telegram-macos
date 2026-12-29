"""The shared, once per machine part: pinned submodules and the built libraries of core-xprojects.

~/projects/pins/refresh-pins.sh builds one set per stamp under its own lock. A slot gets APFS clones of the set at paths that
never change. Only files whose contents differ are replaced, so a new set rebuilds what really changed and nothing else, and
an agent that edits its clone can't harm the others.
"""
import ctypes
import filecmp
import json
import os
import stat
import time
from pathlib import Path

from .framework_inputs import same_inputs
from .host import MAIN, PINS, XCODE, Failure, git, lock, out, remove, run, say

REAL = ("packages/Loom", "tools/agent-harness")
WAITS = 150
WALLET = "packages/WalletEngine/Sources/WalletEngineFFI/WalletEngineFFI.swift"
_clonefile = ctypes.CDLL(None, use_errno=True).clonefile
_clonefile.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint32]


def clone(source, target):
    if _clonefile(os.fsencode(source), os.fsencode(target), 1):
        run("cp", "-c", "-R", "-p", source, target)


def gitlinks(repo, commit):
    rows = (line.split(None, 3) for line in out(repo, "ls-tree", "-r", commit).splitlines() if line.startswith("160000"))
    return {path: sha for _, _, sha, path in rows}


def fitting_set(repo, commit, links):
    """The newest complete set built from the same submodules, libraries and generators as the commit."""
    sets = sorted((PINS / "sets").glob("*/SET.txt"), reverse=True)
    parsed = [(file, [line.split() for line in file.read_text().splitlines()]) for file in sets]
    paths = sorted({row[1] for _, rows in parsed for row in rows if row[0] == "input"})
    answers = run("git", "-C", repo, "rev-parse", *(f"{commit}:{p}" for p in paths), check=False).stdout.split() if paths else []
    if len(answers) != len(paths):
        answers = [git(repo, "rev-parse", "-q", "--verify", f"{commit}:{p}", check=False).stdout.strip() for p in paths]
    have = dict(zip(paths, answers))
    for file, rows in parsed:
        native = {row[1]: row for row in rows if row[0] == "native"}
        if all(links.get(p) == row[2] and (PINS / row[3]).exists() for p, row in native.items()) and \
                all(same_inputs(repo, row[1], row[2], have[row[1]]) for row in rows if row[0] == "input"):
            return file.parent, native
    return None, {}


def sources(repo, commit):
    """Where every managed path of a tree comes from: {path in the tree: folder or file of the pins}."""
    links = gitlinks(repo, commit)
    plain = {p: PINS / "subs" / f"{p.rsplit('/', 1)[-1]}-{sha[:8]}" for p, sha in links.items() if p not in REAL}
    inside, attempt = bool(os.environ.get("FW_SANDBOX")), 0
    while True:
        folder, native = fitting_set(repo, commit, links)
        missing = [p for p in plain if p not in native and not plain[p].exists()]
        if folder and not missing:
            break
        attempt += 1
        if attempt > (WAITS if inside else 1):
            raise Failure(f"no set of pins fits {commit[:10]}; see {PINS}/sets/*/configure.log")
        if inside:
            if attempt == 1:
                say(f"`fw reap` builds the shared libraries for {commit[:10]} outside the sandbox; waiting for them")
            time.sleep(20)
            continue
        say(f"building the shared libraries for {commit[:10]} once ({'libraries' if not folder else ', '.join(missing)}); others wait")
        git(MAIN, "fetch", "-q", "--no-recurse-submodules", "origin", check=False)
        done = run(PINS / "refresh-pins.sh", commit, check=False, env=dict(os.environ, DEVELOPER_DIR=XCODE))
        if done.returncode:
            raise Failure(f"refresh-pins.sh failed: {(done.stdout + done.stderr)[-800:]}")
    found = {p: (PINS / native[p][3] if p in native else plain[p]).resolve() for p in plain}
    for rel in (folder / "builds/LINKS.txt").read_text().split():
        if not any(rel.startswith(p + "/") for p in found):
            found[rel] = (folder / "builds" / rel).resolve()
    for state in (folder / "dot-build").iterdir():
        found[f".build/{state.name}"] = state.resolve()
    return found


def file_record(info):
    return ("f", info.st_size, info.st_mtime_ns, info.st_mode & 0o111)


def walk(root):
    """Records per relative path, excluding .git. Files carry size, time and execute bits."""
    found, stack = {}, [""]
    if root.is_file():
        return {"": file_record(root.stat())}
    while stack:
        base = stack.pop()
        for entry in os.scandir(root / base):
            if entry.name == ".git":
                continue
            rel = f"{base}{entry.name}"
            info = entry.stat(follow_symlinks=False)
            if stat.S_ISDIR(info.st_mode):
                found[rel] = ("d", 0, 0)
                stack.append(rel + "/")
            elif stat.S_ISLNK(info.st_mode):
                found[rel] = ("l", os.readlink(entry.path), 0)
            else:
                found[rel] = file_record(info)
    return found


def mirror(source, target, known):
    """Makes target equal to source and leaves equal files alone. Returns the state to compare with next time."""
    copy_exists = not target.is_symlink() and target.exists()
    if copy_exists and known and known[0] == str(source) and walk(target) == {k: tuple(v) for k, v in known[1].items()}:
        return known, 0
    if not copy_exists or target.is_dir() != source.is_dir():
        remove(target)
        target.parent.mkdir(parents=True, exist_ok=True)
        clone(source, target)
        return [str(source), walk(target)], 1
    changed, wanted, have = 0, walk(source), walk(target)
    for rel in sorted(have, reverse=True):
        if rel not in wanted or wanted[rel][0] != have[rel][0]:
            remove(target / rel)
            changed += 1
            del have[rel]
    for rel in sorted(wanted):
        new, old = wanted[rel], have.get(rel)
        if new == old:
            continue
        path = target / rel
        if old and new[0] == "f" and new[1] == old[1] and filecmp.cmp(source / rel, path, shallow=False):
            if new[3] == old[3]:
                continue
            info = path.lstat()
            if info.st_nlink == 1:
                os.chmod(path, (stat.S_IMODE(info.st_mode) & ~0o111) | new[3], follow_symlinks=False)
                changed += 1
                continue
        if new[0] == "d":
            path.mkdir()
        else:
            if old:
                path.unlink()
            clone(source / rel, path)
        changed += 1
    if (source / ".git").exists() and (not known or known[0] != str(source)):
        remove(target / ".git")
        clone(source / ".git", target / ".git")
    return [str(source), walk(target)], changed


def wallet(tree):
    """The wallet package's bindings are cut from the library's own by the repository's script; written only when they differ."""
    scripts, built, place = tree / "core-xprojects/wallet-engine/wallet-engine", tree / "core-xprojects/wallet-engine/build/WalletEngineFFI.swift", tree / WALLET
    if not built.exists() or not (scripts / "prune-ffi.py").exists():
        return
    text = run("python3", "-I", scripts / "prune-ffi.py", scripts / "ffi-allowlist.txt", built).stdout
    if not place.exists() or place.read_text() != text:
        place.parent.mkdir(parents=True, exist_ok=True)
        place.write_text(text)


def book(tree):
    file = tree / ".git/fw-pins.json"
    return json.loads(file.read_text()) if file.exists() else {}


def sync(tree, commit):
    """Brings every managed path of a slot's tree to the pins of a commit."""
    wanted = sources(tree, commit)
    with lock(tree / ".git/fw-pins.lock"):
        known = book(tree)
        for rel in set(known) - set(wanted):
            remove(tree / rel)
        changed = bring(tree, wanted, known)
    wallet(tree)
    return changed


def repair(tree):
    """Undoes what an agent changed in its clones of the pins that still exist."""
    with lock(tree / ".git/fw-pins.lock"):
        known = book(tree)
        here = {rel: Path(source) for rel, (source, _) in known.items() if Path(source).exists()}
        return bring(tree, here, known, {rel: row for rel, row in known.items() if rel not in here})


def bring(tree, wanted, known, state=None):
    state, changed = dict(state or {}), {}
    for rel, source in sorted(wanted.items()):
        state[rel], count = mirror(source, tree / rel, known.get(rel))
        if count:
            changed[rel] = count
    if changed or known != state:
        fresh = tree / ".git/fw-pins.new"
        fresh.write_text(json.dumps(state))
        fresh.replace(tree / ".git/fw-pins.json")
    return changed


def heads(repo):
    return set(out(repo, "for-each-ref", "--format=%(objectname) %(refname)").splitlines()) | {out(repo, "rev-parse", "HEAD")}


def changes(folder, known):
    """Files to copy and paths to remove when replaying edits to a pinned clone."""
    source, before, after = Path(known[0]), known[1], walk(folder)

    def changed(rel, row):
        old = tuple(before.get(rel, ()))
        if row == old:
            return False
        if row[0] == "f" and old == row[:3]:
            try:
                return row[3] != ((source / rel).lstat().st_mode & 0o111)
            except (FileNotFoundError, NotADirectoryError):
                return False
        return True

    edited = sorted(rel for rel, row in after.items() if row[0] != "d" and changed(rel, row))
    deleted = sorted(rel for rel, row in before.items() if row[0] != "d" and (rel not in after or after[rel][0] == "d"))
    return edited, deleted


def send(host, commit="origin/beta"):
    """Copies the set that fits a commit to another Mac, as pins/README.md describes: a mini has no tools to build one.
    Git makes the checkouts there; only generated files and libraries that differ from its previous set cross the network."""
    commit = out(MAIN, "rev-parse", commit)
    folder, native = fitting_set(MAIN, commit, gitlinks(MAIN, commit))
    if not folder:
        raise Failure(f"no set fits {commit[:10]} here: `fw start` builds it")
    name, there = f"sets/{folder.name}", "projects/pins"
    far = lambda command: run("ssh", host, f"cd ~/{there} && {command}")
    if far(f"test -f {name}/SET.txt && echo yes || true").stdout.strip():
        return f"{host} has {folder.name}"
    older = far("ls -d sets/*/SET.txt 2>/dev/null | tail -1").stdout.strip().rsplit("/", 1)[0]
    far(f"mkdir -p {name}" + (f" && for d in builds dot-build; do test -e {name}/$d || cp -c -R -p {older}/$d {name}/$d; done" if older else ""))
    run("scp", "-q", folder / "SET.txt", f"{host}:{there}/{name}/SET.incoming")
    far(f"sed -i '' 's/^commit .*/commit {commit}/' {name}/SET.incoming")
    inside = [row[3].rsplit("/", 1)[-1] for row in native.values() if row[3].startswith("sets/")]
    copy = ["rsync", "-a", "--checksum", "--delete"]
    for part in ("builds", "dot-build"):
        run(*copy, f"{folder}/{part}/", f"{host}:{there}/{name}/{part}/")
    far(f"git -C ~/projects/telegrammacos fetch -q --no-recurse-submodules origin && ./refresh-pins.sh --sources-only {commit} && "
        f"./refresh-pins.sh --checkouts-from {name}/SET.incoming")
    for part in inside:
        run(*copy, "--exclude=.git", "--exclude=.build", f"{folder}/{part}/", f"{host}:{there}/{name}/{part}/")
    far(f"mv {name}/SET.incoming {name}/SET.txt")
    xcode = run("xcodebuild", "-version").stdout
    if run("ssh", host, "xcodebuild -version").stdout != xcode:
        far(f"./refresh-pins.sh --state {commit}")
    return f"{host} has {folder.name} now"
