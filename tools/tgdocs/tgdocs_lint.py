import os
import re

from tgdocs_core import next_fence

PATH_ROOTS = ("packages/", "docs/", "tools/", "Telegram-Mac/", "buildbox/", "scripts/", "TelegramShare/", "third-party/", "submodules/")
CODE_SPAN = re.compile(r"`([^`\n]+)`")
LINK = re.compile(r"(?<!!)\[[^\]]*\]\(([^)\s]+)\)")
PLACEHOLDER = re.compile(r"[<>*{}$|]|\.\.\.|…|\[")
GENERATED_HINTS = (".build/", "DerivedData", "/out/", ".loomb", "agent-scratch", "Products/")
CONTEXT_HINTS = ("coordination", "engine repo", "telegram-ios", "ignored by git", "gitignored", "do not exist", "does not exist",
                 "mirrored", "loom-ui-refactoring", "deploy repo", "../deploy", "Create `")


def submodule_missing(root, relative):
    parts = relative.split("/")
    if parts[0] not in ("submodules", "third-party") or len(parts) < 2:
        return False
    return not os.path.exists(os.path.join(root, parts[0], parts[1], ".git"))


def ignored(root, paths):
    if not paths:
        return set()
    import subprocess
    try:
        result = subprocess.run(["git", "-C", root, "check-ignore", "--no-index", "--stdin", "-z"], input=b"\0".join(p.encode("utf-8") for p in paths) + b"\0",
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=20)
    except (OSError, subprocess.SubprocessError):
        return set()
    return {item.decode("utf-8", errors="surrogateescape") for item in result.stdout.split(b"\0") if item}


def candidate_paths(span):
    for token in re.split(r"[\s,;()]+", span):
        token = token.strip("'\".:")
        if token.startswith(PATH_ROOTS) and len(token) > 6:
            yield token


def path_exists(root, base_dir, token):
    token = token.split("#", 1)[0].rstrip("/")
    token = re.sub(r":\d+(-\d+)?$", "", token)
    if os.path.exists(os.path.join(root, token)):
        return True
    directory = base_dir
    while directory.startswith(root):
        if os.path.exists(os.path.join(directory, token)):
            return True
        parent = os.path.dirname(directory)
        if parent == directory:
            break
        directory = parent
    return False


def lint(root, doc_paths):
    problems = []
    for path in doc_paths:
        if path.startswith(("tools/agent-harness/", "packages/Loom/")) and not path.startswith("packages/Loom/Sources/LoomCompiler/Docs"):
            continue
        full = os.path.join(root, path)
        try:
            with open(full, encoding="utf-8", errors="replace") as handle:
                lines = handle.read().split("\n")
        except OSError:
            continue
        base_dir = os.path.dirname(full)
        fence = ""
        for number, line in enumerate(lines, 1):
            updated = next_fence(line, fence)
            if updated != fence:
                fence = updated
                continue
            if "macosswift/" in line and "github.com/macosswift/telegram" not in line and "macosswift/sparkle" not in line and "macosswift/tg_owt" not in line:
                problems.append({"path": path, "line": number, "message": "repo name: the submodules live under TelegramMessenger, not macosswift"})
            if fence:
                continue
            if any(hint in line for hint in CONTEXT_HINTS):
                continue
            visible = CODE_SPAN.sub("", line)
            for target in LINK.findall(visible):
                if re.match(r"^[a-z]+:", target) or target.startswith("#"):
                    continue
                file_part = target.split("#", 1)[0]
                resolved = os.path.normpath(os.path.join(base_dir, file_part))
                from urllib.parse import unquote
                if file_part and not os.path.exists(resolved) and not os.path.exists(unquote(resolved)) and not submodule_missing(root, os.path.relpath(resolved, root)):
                    problems.append({"path": path, "line": number, "message": "broken link: %s" % target})
            for span in CODE_SPAN.findall(line):
                for token in candidate_paths(span):
                    if PLACEHOLDER.search(token) or any(hint in token for hint in GENERATED_HINTS):
                        continue
                    if submodule_missing(root, token):
                        continue
                    if not path_exists(root, base_dir, token):
                        problems.append({"path": path, "line": number, "message": "missing path: %s" % token, "token": token})
    hidden = ignored(root, sorted({p["token"] for p in problems if "token" in p}))
    kept = [p for p in problems if p.get("token") not in hidden]
    for problem in kept:
        problem.pop("token", None)
    return kept
