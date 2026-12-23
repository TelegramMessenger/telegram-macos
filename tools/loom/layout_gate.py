import argparse
import json
import os
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BASELINE = ROOT / "tools/loom/layout-baseline.json"


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, stdout=subprocess.PIPE, check=True).stdout


def changed_screens(base):
    names = git("diff", "--no-renames", "--name-only", "-z", base, "--") + git("ls-files", "--others", "--exclude-standard", "-z")
    paths = set()
    for name in names.decode().split("\0"):
        if "/Loom/" not in name or not name.startswith("packages/"):
            continue
        for suffix in [".mock.json", ".mock.loom", ".test.loom", ".budget.json", ".loom"]:
            if name.endswith(suffix):
                screen = ROOT / (name[:-len(suffix)] + ".loom")
                if screen.is_file() and (screen.with_suffix(".mock.json").exists() or screen.with_suffix(".mock.loom").exists() or screen.with_suffix(".test.loom").exists()):
                    paths.add(screen)
                break
    return sorted(paths)


def signature(issue):
    return issue["rule"] + "/" + issue["element"]


def counts(issues):
    return Counter(signature(issue) for issue in issues)


def regressions(issues, allowed):
    left = Counter(allowed)
    problems = []
    for issue in issues:
        key = signature(issue)
        if left[key] <= 0:
            problems.append(issue)
        left[key] -= 1
    return problems


def baseline():
    return json.loads(BASELINE.read_text())


def compare_shot(screen, skin, name, issues, prior=None):
    key = "/".join((skin, screen, name))
    allowed = baseline().get(key)
    if prior is not None:
        measured = counts(prior)
        allowed = measured if allowed is None else measured & Counter(allowed)
    if allowed is None:
        return []
    return [f"{key}: {signature(issue)} {issue['detail']}" for issue in regressions(issues, allowed)]


def is_module(binary, file):
    if file.with_suffix(".mock.json").exists() or file.with_suffix(".mock.loom").exists():
        return False
    env = dict(os.environ, LOOM_DEVELOPER_CLI="1")
    result = subprocess.run([binary, "validate", file, "--json"], cwd=ROOT, env=env, capture_output=True, text=True)
    return result.returncode != 0 and "no views" in result.stdout + result.stderr


def render(binary, file, skin, root=ROOT):
    env = dict(os.environ, LOOM_DEVELOPER_CLI="1")
    env.pop("LOOM_SKIN_SOURCE", None)
    env["LOOM_LAYOUT_RESOURCES"] = str(root / "packages/LoomTelegram/Sources/LoomTelegram/Resources")
    if skin != "builtin":
        env["LOOM_SKIN_SOURCE"] = str(root / "skins" / skin)
    result = subprocess.run([binary, "validate", file, "--json"], cwd=ROOT, env=env, capture_output=True, encoding="utf-8")
    if result.returncode:
        raise ValueError((result.stdout or result.stderr)[-1000:])
    return json.loads(result.stdout)["findings"]


def previous(file, base, directory):
    relative = file.relative_to(ROOT)
    if not git("ls-tree", base, "--", relative.as_posix()):
        moves = git("diff", "-M100%", "--diff-filter=R", "--name-status", "-z", base, "--", "*.loom").decode().split("\0")
        old = dict(zip(moves[2::3], moves[1::3])).get(relative.as_posix())
        if not old or Path(old).name != file.name:
            return None
        relative = Path(old)
    paths = [relative.parent.as_posix()]
    if not (directory / "skins").exists():
        paths.extend(["skins", "packages/LoomTelegram/Sources/LoomTelegram/Resources"])
    with subprocess.Popen(["git", "archive", base, "--", *paths], cwd=ROOT, stdout=subprocess.PIPE) as archive:
        subprocess.run(["tar", "-x", "-C", directory], stdin=archive.stdout, check=True)
        if archive.wait():
            raise ValueError(f"Could not load layout fixtures from {base}")
    return directory / relative


def budget(binary, file):
    env = dict(os.environ, LOOM_DEVELOPER_CLI="1")
    result = subprocess.run([binary, "budget", file, "--json"], env=env, cwd=ROOT, encoding="utf-8", capture_output=True)
    if not result.stdout:
        raise ValueError(result.stderr[-1000:])
    report = json.loads(result.stdout)
    if "measured" not in report:
        raise ValueError(report.get("error", "No budget measurements"))
    print(file.stem, " ".join(f"{key}={value:.3f}" for key, value in sorted(report["measured"].items())))
    for regression in report["regressions"]:
        print(f"  {file.stem} exceeds {regression}")
    return int(not report["passed"] or result.returncode != 0)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", default="HEAD")
    parser.add_argument("--budgets", action="store_true")
    parser.add_argument("--budget-only", action="store_true")
    parser.add_argument("--skin", action="append")
    parser.add_argument("--update-baseline", action="store_true")
    parser.add_argument("files", type=Path, nargs="*")
    args = parser.parse_args()
    files = [f.resolve() for f in args.files] or changed_screens(args.base)
    if not files:
        return 0
    binary = os.environ.get("LOOM_BIN") or subprocess.check_output([ROOT / "tools/loom/loom", "--print-bin-path"], text=True).strip()
    limits = baseline()
    status = 0
    with tempfile.TemporaryDirectory() as folder:
        for file in files:
            if is_module(binary, file):
                print(f"{file.stem}: module without views, nothing to render")
                continue
            if args.budgets or args.budget_only:
                status = max(status, budget(binary, file))
            if args.budget_only:
                continue
            old = None
            for skin in args.skin or ["builtin", "desktop-base", "tdesktop"]:
                issues = render(binary, file, skin)
                prior = None
                for theme in ["light", "dark"]:
                    name = file.stem + "-default" + ("-dark" if theme == "dark" else "")
                    key = "/".join([skin, file.stem, name])
                    current = [issue for issue in issues if issue["theme"] == theme]
                    allowed = limits.get(key)
                    if allowed is None:
                        if current and prior is None:
                            old = old or previous(file, args.base, Path(folder))
                            prior = render(binary, old, skin, Path(folder)) if old else []
                        allowed = counts(issue for issue in prior or [] if issue["theme"] == theme)
                    new = regressions(current, allowed)
                    print(f"{key}: {len(current)} findings, {len(new)} new")
                    for issue in new[:20]:
                        print(f"  {signature(issue)} {issue.get('source', '')} {issue['detail']}")
                    if new:
                        status = 1
                    if args.update_baseline and key in limits:
                        limits[key] = dict(counts(current) & Counter(allowed))
    if args.update_baseline and not status:
        BASELINE.write_text(json.dumps(limits, sort_keys=True, indent=2) + "\n")
    return status


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
