import argparse
import datetime
import json
import os
import plistlib
import posixpath
import re
import subprocess
import sys

APPS = ("telegram", "dictator", "loom")
BUILD = 0
SKIP = 10
REFUSED = 2

BUNDLE_PLISTS = ("Telegram-Mac/Info.plist", "TelegramShare/Info.plist")
TELEGRAM_VERSION_PLIST = "Telegram-Mac/Info.plist"
TELEGRAM_IGNORED = re.compile(r"""^(?:
      tools/(?:agent-harness|robustness|tests|voxel-clash|widget-serverless-demo)/
    | tools/agent-harness$
    | (?:docs|\.claude|\.github|images)/
    | [^/]+\.md$
    | LICENSE$
    | \.gitlab-ci\.yml$
    | packages/[^/]+/Tests/
    | buildbox/(?:test_[^/]+\.py|harness[^/]*\.sh|teleharness-appcast\.py|ship-gate\.py|beta-notes\.py|symbols\.sh|loom-publish\.sh|loom-update\.sh)$
)""", re.X)

DICTATOR_ROOT = "tools/agent-harness"
DICTATOR_FILES = (
    ".gitmodules",
    "buildbox/harness.sh",
    "buildbox/harness-publish.sh",
    "buildbox/harness-dsyms.sh",
    "buildbox/teleharness-appcast.py",
    "buildbox/ed25519-sign.swift",
)
DICTATOR_PREFIXES = ("Resources/keys/",)
TELEGRAM_FROM_DICTATOR = ("Packages/",)
DICTATOR_SUBMODULES = {
    DICTATOR_ROOT: ("",),
    "third-party/widget-sandbox": ("docs/", "corpus/"),
}
DICTATOR_IGNORED = re.compile(r"^packages/[^/]+/Tests/")
SUBMODULE_IGNORED = re.compile(r"(?:^|/)Tests/|^\.github/")
DICTATOR_INSIDE_IGNORED = re.compile(r"(?:^|/)Tests/|^\.github/|^[^/]+\.md$")
LOOM_CONTENT = re.compile(r"^(?:packages/[^/]+/Sources/(?:[^/]+/)?Loom/[^/]+\.(?:loom|mock\.json)|packages/LoomTelegram/Sources/LoomTelegram/Resources/(?:prelude|families/[^/]+)\.loom)$")
LOOM_STRINGS = "Telegram-Mac/en.lproj/Localizable.strings"
LOOM_SKIN = re.compile(r"^skins/(?!OfficialSkins/)[^/]+/.+$")
STRING_ENTRY = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', re.M)
MAX_LOOM_STRINGS = 400

TRAILER = re.compile(r"^(deploy|skip-deploy)[ \t]*:[ \t]*(.*?)[ \t]*$", re.I | re.M)
MAX_RANGE = 500
ZERO = re.compile(r"^0+$")


class GateError(Exception):
    pass


def git(repository, *arguments, check=True):
    result = subprocess.run(["git", "-C", repository, "-c", "core.quotepath=off"] + list(arguments), capture_output=True)
    if result.returncode != 0:
        if check:
            raise GateError("git %s failed: %s" % (" ".join(arguments[:3]), result.stderr.decode(errors="replace").strip()))
        return None
    return result.stdout


def resolve(repository, revision):
    output = git(repository, "rev-parse", "--verify", "--quiet", revision + "^{commit}", check=False)
    return output.decode().strip() if output else None


def is_ancestor(repository, older, newer):
    return subprocess.run(["git", "-C", repository, "merge-base", "--is-ancestor", older, newer], capture_output=True).returncode == 0


def show(repository, revision, path):
    output = git(repository, "show", "%s:%s" % (revision, path), check=False)
    return output


def parse_apps(value, source, strict):
    apps = set()
    for token in re.split(r"[\s,]+", (value or "").strip().lower()):
        if not token:
            continue
        if token in ("all", "both"):
            apps.update(APPS)
        elif token in APPS:
            apps.add(token)
        elif strict:
            raise GateError("%s names %r; use telegram, dictator, loom or all" % (source, token))
        else:
            sys.stderr.write("ship-gate: ignoring the line %s: %s (only telegram, dictator, loom or all)\n" % (source, value))
            return set()
    return apps


def trailers(message):
    found = {"deploy": [], "skip-deploy": []}
    for key, value in TRAILER.findall(message):
        found[key.lower()].append(value)
    return found


def raw_diff(repository, base, head, paths=()):
    arguments = ["diff", "--raw", "-z", "--no-renames", "--no-abbrev", "--ignore-submodules=none", base, head]
    if paths:
        arguments += ["--"] + list(paths)
    output = git(repository, *arguments)
    fields = output.decode(errors="surrogateescape").split("\0")
    changes = []
    index = 0
    while index + 1 < len(fields):
        meta = fields[index]
        path = fields[index + 1]
        index += 2
        if not meta.startswith(":"):
            continue
        old_mode, new_mode, old_sha, new_sha, _ = meta[1:].split(" ", 4)
        changes.append({"path": path, "old_mode": old_mode, "new_mode": new_mode, "old": old_sha, "new": new_sha})
    return changes


def is_gitlink(change):
    return change["old_mode"] == "160000" or change["new_mode"] == "160000"


def is_loom_edit(change):
    if LOOM_SKIN.match(change["path"]) and not is_gitlink(change):
        return True
    return (LOOM_CONTENT.match(change["path"]) is not None and change["new_mode"] == "100644" and not ZERO.match(change["new"])
            and (change["old_mode"] == "100644" or (change["old_mode"] == "000000" and ZERO.match(change["old"]))))


def string_table(data):
    if data is None:
        return None
    text = data.decode("utf-16") if data[:2] in (b"\xff\xfe", b"\xfe\xff") else data.decode("utf-8", errors="replace")
    return dict(STRING_ENTRY.findall(text))


def is_loom_strings_change(repository, base, head, change):
    if change["path"] != LOOM_STRINGS or change["old_mode"] != "100644" or change["new_mode"] != "100644":
        return False
    old = string_table(show(repository, base, LOOM_STRINGS))
    new = string_table(show(repository, head, LOOM_STRINGS))
    if old is None or new is None or any(key not in new for key in old):
        return False
    changed = sorted(key for key, value in new.items() if old.get(key) != value)
    if not changed or len(changed) > MAX_LOOM_STRINGS:
        return False
    patterns = []
    for key in changed:
        patterns += ["-e", '"%s"' % key]
    used = git(repository, "grep", "-l", "-F", *patterns, head, "--", "*.swift", check=False)
    return not used


def plist_without_build(data):
    try:
        values = plistlib.loads(data)
    except Exception:
        return None
    if isinstance(values, dict):
        values.pop("CFBundleVersion", None)
    return values


def only_build_number_changed(repository, base, head, path):
    old = show(repository, base, path)
    new = show(repository, head, path)
    if old is None or new is None:
        return False
    old_values = plist_without_build(old)
    return old_values is not None and old_values == plist_without_build(new)


def submodule_paths(repository, revision):
    output = git(repository, "ls-tree", "-r", "-z", "--full-tree", revision)
    found = {}
    for entry in output.decode(errors="surrogateescape").split("\0"):
        if entry.startswith("160000 "):
            meta, path = entry.split("\t", 1)
            found[path] = meta.split()[2]
    return found


def submodule_diff(repository, submodule, old, new, prefixes, label=None):
    label = label or submodule
    if ZERO.match(old) or ZERO.match(new):
        return ["submodule %s added or removed" % label]
    checkout = os.path.join(repository, submodule)
    if not os.path.exists(os.path.join(checkout, ".git")):
        return ["submodule %s is not checked out" % label]
    for sha in (old, new):
        if resolve(checkout, sha) is None:
            return ["submodule %s has no commit %s" % (label, sha[:10])]
    selected = [prefix.rstrip("/") for prefix in prefixes if prefix]
    try:
        changes = raw_diff(checkout, old, new, selected if selected and "" not in prefixes else ())
    except GateError:
        return ["submodule %s could not be compared" % label]
    ignored = DICTATOR_INSIDE_IGNORED if label == DICTATOR_ROOT else SUBMODULE_IGNORED
    names = []
    nested = []
    for change in changes:
        if ignored.search(change["path"]):
            continue
        if change["new_mode"] == "160000" or change["old_mode"] == "160000":
            nested += submodule_diff(checkout, change["path"], change["old"], change["new"], ("",), "%s/%s" % (label, change["path"]))
        else:
            names.append(change["path"])
    if names:
        nested.insert(0, "%s: %s" % (label, ", ".join(names[:3]) + (" (+%d)" % (len(names) - 3) if len(names) > 3 else "")))
    return nested


def manifest_references(text):
    stripped = re.sub(r"//[^\n]*", "", text.decode(errors="replace"))
    stripped = re.sub(r"/\*.*?\*/", "", stripped, flags=re.S)
    directory_default = re.compile(
        r'(?m)^[ \t]*let[ \t]+([A-Za-z_]\w*)\s*=\s*'
        r'ProcessInfo\.processInfo\.environment\s*\[\s*"[^"\n]+"\s*\]\s*\?\?\s*"(\.\.?/[^"\\\n]*)"'
    )
    defaults = directory_default.findall(stripped)
    stripped = directory_default.sub("", stripped)
    for name, directory in defaults:
        stripped = stripped.replace(f'"\\({name})/', f'"{directory.rstrip("/")}/')
    return re.findall(r'"(\.\.?/[^"\\]*)"', stripped)


def package_closure(repository, revision, root):
    gitlinks = submodule_paths(repository, revision)
    directories = set()
    inner = {}
    pending = [root]
    seen = set()
    while pending:
        directory = pending.pop()
        if directory in seen:
            continue
        seen.add(directory)
        if directory.startswith("..") or directory.startswith("/"):
            raise GateError("%s refers outside the repository" % directory)
        submodule = next((path for path in gitlinks if directory == path or directory.startswith(path + "/")), None)
        if submodule:
            relative = directory[len(submodule) + 1:]
            prefix = relative + "/" if relative else ""
            inner.setdefault(submodule, set()).add(prefix)
            manifest = None
            checkout = os.path.join(repository, submodule)
            if os.path.exists(os.path.join(checkout, ".git")):
                manifest = show(checkout, gitlinks[submodule], prefix + "Package.swift")
        else:
            directories.add(directory + "/")
            manifest = show(repository, revision, directory + "/Package.swift")
        if manifest is None:
            continue
        for reference in manifest_references(manifest):
            pending.append(posixpath.normpath(posixpath.join(directory, reference)))
    return directories, inner


def telegram_reasons(repository, base, head, changes):
    reasons = []
    for change in changes:
        path = change["path"]
        if path in BUNDLE_PLISTS:
            if not only_build_number_changed(repository, base, head, path):
                reasons.append(path)
        elif path == DICTATOR_ROOT and is_gitlink(change):
            reasons += submodule_diff(repository, path, change["old"], change["new"], TELEGRAM_FROM_DICTATOR)
        elif not TELEGRAM_IGNORED.match(path):
            reasons.append(path + (" (submodule)" if is_gitlink(change) else ""))
    return reasons


def dictator_manifest_missing(repository, revision):
    pinned = submodule_paths(repository, revision).get(DICTATOR_ROOT)
    if pinned is None:
        return None
    checkout = os.path.join(repository, DICTATOR_ROOT)
    if os.path.exists(os.path.join(checkout, ".git")) and show(checkout, pinned, "Package.swift") is not None:
        return None
    return "submodule %s has no commit %s checked out, so the packages Dictator is built from are unknown" % (DICTATOR_ROOT, pinned[:10])


def dictator_reasons(repository, base, head, changes):
    directories, inner = package_closure(repository, head, DICTATOR_ROOT)
    submodules = {path: set(prefixes) for path, prefixes in DICTATOR_SUBMODULES.items()}
    for path, prefixes in inner.items():
        submodules.setdefault(path, set()).update(prefixes)
    reasons = []
    missing = dictator_manifest_missing(repository, head)
    if missing:
        reasons.append(missing)
    for change in changes:
        path = change["path"]
        if is_gitlink(change):
            if path in submodules:
                for reason in submodule_diff(repository, path, change["old"], change["new"], submodules[path]):
                    if reason not in reasons:
                        reasons.append(reason)
            continue
        if DICTATOR_IGNORED.match(path):
            continue
        if path in DICTATOR_FILES or path.startswith(DICTATOR_PREFIXES) or any(path.startswith(directory) for directory in directories):
            reasons.append(path)
    return reasons


def loom_only(repository, base, head, changes):
    edits = [change for change in changes if is_loom_edit(change) or is_loom_strings_change(repository, base, head, change)]
    if not edits or bundle_build(repository, base) != bundle_build(repository, head):
        return None
    edited = set(change["path"] for change in edits)
    if any(reason not in edited for reason in telegram_reasons(repository, base, head, changes)):
        return None
    return sorted(edited)


def bundle_build(repository, revision):
    data = show(repository, revision, TELEGRAM_VERSION_PLIST)
    try:
        return int(str(plistlib.loads(data).get("CFBundleVersion")).split(".")[0])
    except Exception:
        return None


def range_messages(repository, base, head):
    span = "%s..%s" % (base, head) if base else head
    arguments = ["log", "--format=%B%x00", "-n", str(MAX_RANGE if base else 1), span]
    output = git(repository, *arguments, check=False) or b""
    return [message for message in output.decode(errors="replace").split("\0") if message.strip()]


def decide(app, repository, head, state, environment):
    head_sha = resolve(repository, head)
    if head_sha is None:
        raise GateError("unknown revision %s" % head)
    result = {"app": app, "head": head_sha, "base": None, "paths": []}

    def finish(decision, reason, paths=()):
        result.update(decision=decision, reason=reason, paths=list(paths))
        if decision == "build" and app == "telegram" and state and state.get("build"):
            build = bundle_build(repository, head_sha)
            if build is not None and build <= int(state["build"]):
                result.update(decision="refuse", reason="Telegram %s is already published (commit %s), so this build can't be published: bump the build number, or add Skip-Deploy: telegram" % (state["build"], str(state.get("commit", ""))[:10]))
        return result

    skipped_by_variable = parse_apps(environment.get("SKIP_APPS"), "SKIP_APPS", True)
    forced_by_variable = parse_apps(environment.get("DEPLOY_APPS"), "DEPLOY_APPS", True)
    if app in skipped_by_variable:
        return finish("skip", "SKIP_APPS=%s" % environment.get("SKIP_APPS"))
    if app in forced_by_variable:
        return finish("build", "DEPLOY_APPS=%s" % environment.get("DEPLOY_APPS"))
    if app == "dictator" and environment.get("HARNESS_PUBLISH_ONLY"):
        return finish("build", "HARNESS_PUBLISH_ONLY")

    head_message = (git(repository, "log", "-1", "--format=%B", head_sha) or b"").decode(errors="replace")
    skip_trailer = set()
    for value in trailers(head_message)["skip-deploy"]:
        skip_trailer |= parse_apps(value, "Skip-Deploy", False)
    if app in skip_trailer:
        return finish("skip", "Skip-Deploy trailer on %s" % head_sha[:10])

    base = state.get("commit") if state else None
    base_sha = resolve(repository, base) if base else None
    result["base"] = base_sha
    if base_sha == head_sha:
        return finish("skip", "%s is already published" % head_sha[:10])
    if base_sha and is_ancestor(repository, head_sha, base_sha):
        return finish("skip", "a newer commit %s is already published" % base_sha[:10])

    for message in range_messages(repository, base_sha, head_sha):
        for value in trailers(message)["deploy"]:
            if app in parse_apps(value, "Deploy", False):
                return finish("build", "Deploy trailer: %s" % value)

    if app == "loom" and not base:
        return finish("skip", "no app build of this branch has published its Loom screens yet; a Telegram build publishes them")
    if not base:
        return finish("build", "no record of an earlier %s publish" % app)
    if base_sha is None:
        return finish(("skip" if app == "loom" else "build"), "the last published commit %s is not in this checkout" % base[:10])

    changes = raw_diff(repository, base_sha, head_sha)
    if app == "loom":
        edits = loom_only(repository, base_sha, head_sha, changes)
        if edits:
            return finish("build", "%d Loom screen file(s) changed since %s and nothing else the app is built from" % (len(edits), base_sha[:10]), edits)
        reasons = telegram_reasons(repository, base_sha, head_sha, changes)
        if reasons:
            return finish("skip", "%d change(s) since %s need a Telegram build, not a Loom update" % (len(reasons), base_sha[:10]), reasons)
        return finish("skip", "no Loom screen changed since %s" % base_sha[:10])
    if app == "telegram":
        reasons = telegram_reasons(repository, base_sha, head_sha, changes)
        edits = loom_only(repository, base_sha, head_sha, changes)
        if edits:
            return finish("skip", "only Loom screens changed since %s (%d file(s)) and the build number did not, so they ship as a Loom update; bump the build number or add Deploy: telegram to build the app" % (base_sha[:10], len(edits)), edits)
    else:
        reasons = dictator_reasons(repository, base_sha, head_sha, changes)
    if reasons:
        return finish("build", "%d changed input(s) since %s" % (len(reasons), base_sha[:10]), reasons)
    return finish("skip", "nothing it is built from changed since %s (%d path(s) changed elsewhere)" % (base_sha[:10], len(changes)))


def state_path(root, project, ref, app):
    return os.path.join(root, project, ref, app + ".json")


def default_location(arguments):
    root = arguments.state_dir or os.environ.get("TELEGRAM_SHIP_STATE_DIR") or os.path.join(os.path.expanduser("~"), "telegram-ship-state")
    project = os.environ.get("CI_PROJECT_ID") or "local"
    ref = os.environ.get("CI_COMMIT_REF_NAME") or "local"
    return root, project, ref


def load_state(path):
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
        return data if isinstance(data, dict) and data.get("commit") else None
    except FileNotFoundError:
        return None
    except (OSError, ValueError) as error:
        sys.stderr.write("ship-gate: ignoring unreadable %s: %s\n" % (path, error))
        return None


def write_state(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    temporary = "%s.%d.tmp" % (path, os.getpid())
    with open(temporary, "w", encoding="utf-8") as handle:
        json.dump(data, handle, indent=2, sort_keys=True)
        handle.write("\n")
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temporary, path)
    with open(path[:-len(".json")] + ".log", "a", encoding="utf-8") as handle:
        handle.write(json.dumps(data, sort_keys=True) + "\n")


def report(result, artifacts):
    print("ship-gate: %s %s: %s" % (result["app"], result["decision"], result["reason"]))
    for path in result["paths"][:15]:
        print("ship-gate:   %s" % path)
    if len(result["paths"]) > 15:
        print("ship-gate:   ... %d more" % (len(result["paths"]) - 15))
    if artifacts:
        try:
            os.makedirs(artifacts, exist_ok=True)
            with open(os.path.join(artifacts, "ship-gate-%s.json" % result["app"]), "w", encoding="utf-8") as handle:
                json.dump(result, handle, indent=2)
        except OSError:
            pass


def command_decide(arguments):
    root, project, ref = default_location(arguments)
    path = state_path(root, project, ref, arguments.app)
    state = load_state(path)
    if arguments.since:
        state = {"commit": arguments.since}
    print("ship-gate: %s state %s: %s" % (arguments.app, path, json.dumps(state, sort_keys=True) if state else "none"))
    result = decide(arguments.app, arguments.repository, arguments.revision, state, os.environ)
    report(result, os.environ.get("CI_BUILD_LOG_DIR"))
    return {"build": BUILD, "skip": SKIP}.get(result["decision"], REFUSED)


def command_base(arguments):
    root, project, ref = default_location(arguments)
    state = load_state(state_path(root, project, ref, arguments.app))
    if state:
        print(state["commit"])
    return 0


def command_record(arguments):
    root, project, ref = default_location(arguments)
    path = state_path(root, project, ref, arguments.app)
    commit = resolve(arguments.repository, arguments.revision)
    if commit is None:
        raise GateError("unknown revision %s" % arguments.revision)
    previous = load_state(path)
    if previous and previous.get("build") and arguments.build and int(arguments.build) < int(previous["build"]):
        print("ship-gate: %s %s is older than the recorded %s, keeping the record" % (arguments.app, arguments.build, previous["build"]))
        return 0
    data = {
        "app": arguments.app,
        "commit": commit,
        "build": int(arguments.build) if arguments.build else None,
        "pipeline_id": os.environ.get("CI_PIPELINE_ID"),
        "pipeline_iid": os.environ.get("CI_PIPELINE_IID"),
        "job_id": os.environ.get("CI_JOB_ID"),
        "recorded_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }
    write_state(path, data)
    print("ship-gate: recorded %s %s at %s in %s" % (arguments.app, data["build"], commit[:10], path))
    return 0


def command_plan(arguments):
    exit_code = 0
    since = resolve(arguments.repository, arguments.since)
    if since is None:
        raise GateError("unknown revision %s" % arguments.since)
    for app in APPS:
        state = {"commit": since, "build": bundle_build(arguments.repository, since) if app == "telegram" else None}
        result = decide(app, arguments.repository, arguments.revision, state, os.environ)
        report(result, None)
        if result["decision"] == "refuse":
            exit_code = REFUSED
    return exit_code


def main(argv):
    parser = argparse.ArgumentParser(prog="ship-gate.py")
    parser.add_argument("--repository", default=".")
    parser.add_argument("--state-dir")
    commands = parser.add_subparsers(dest="command", required=True)
    decide_parser = commands.add_parser("decide")
    decide_parser.add_argument("app", choices=APPS)
    decide_parser.add_argument("--revision", default="HEAD")
    decide_parser.add_argument("--since")
    base_parser = commands.add_parser("base")
    base_parser.add_argument("app", choices=APPS)
    record_parser = commands.add_parser("record")
    record_parser.add_argument("app", choices=APPS)
    record_parser.add_argument("--revision", default="HEAD")
    record_parser.add_argument("--build")
    plan_parser = commands.add_parser("plan")
    plan_parser.add_argument("--since", default="origin/beta")
    plan_parser.add_argument("--revision", default="HEAD")
    arguments = parser.parse_args(argv)
    handlers = {"decide": command_decide, "base": command_base, "record": command_record, "plan": command_plan}
    try:
        return handlers[arguments.command](arguments)
    except GateError as error:
        sys.stderr.write("ship-gate: %s\n" % error)
        return REFUSED


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
