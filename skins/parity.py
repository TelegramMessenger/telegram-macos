import argparse
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]


def snapshot(revision, folder):
    commit = subprocess.check_output(["git", "rev-parse", "--verify", revision + "^{commit}"], cwd=root, text=True).strip()
    paths = subprocess.check_output(["git", "ls-tree", "-r", "--name-only", commit, "packages"], cwd=root, text=True)
    directories = sorted({name.split("/Loom/")[0] + "/Loom" for name in paths.splitlines()
                          if "/Sources/" in name and "/Loom/" in name and name.endswith(".loom")})
    archive = subprocess.check_output(["git", "archive", commit, "Telegram-Mac/en.lproj/Localizable.strings",
                                       "tools/loom/theme", *directories], cwd=root)
    subprocess.run(["tar", "xf", "-", "-C", folder], input=archive, check=True)


def render(binary, repo, path, flags, target):
    target.unlink(missing_ok=True)
    result = subprocess.run([binary, "shot", repo / path, "--repo", repo, *flags, target], cwd=repo,
                            capture_output=True, timeout=30)
    if result.returncode:
        diagnostic = (result.stdout + result.stderr).decode(errors="replace").strip()
        if diagnostic == "0:0: no views":
            return None
        raise RuntimeError(f"{path} {diagnostic}")
    return target.read_bytes()


def compare(base, scratch, rtl):
    previous = scratch / "original"
    previous.mkdir()
    snapshot(base, previous)
    before = Path(os.environ["LOOM_BASE_BIN"]).resolve()
    after = Path(os.environ["LOOM_BIN"]).resolve()
    variants = [[], ["--dark"]]
    if rtl:
        variants += [["--rtl"], ["--dark", "--rtl"]]
    failures = []
    matched = skipped = 0
    for file in sorted(previous.glob("packages/*/Sources/*/Loom/**/*.loom")):
        if file.name.endswith((".mock.loom", ".test.loom")):
            continue
        path = file.relative_to(previous)
        for flags in variants:
            first = render(before, previous, path, flags, scratch / "before.png")
            second = render(after, root, path, flags, scratch / "after.png")
            if first is None and second is None:
                skipped += 1
                break
            if first != second:
                failures.append(f"{path} {' '.join(flags)}")
                print("Changed", failures[-1], flush=True)
            else:
                matched += 1
    print(f"{matched} byte-identical shots, {skipped} inputs without views, {len(failures)} differences")
    if failures or not matched:
        raise SystemExit(1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", required=True)
    parser.add_argument("--rtl", action="store_true")
    args = parser.parse_args()
    for key in ["LOOM_SKIN_SOURCE", "LOOM_SHOT_SYMBOLS"]:
        os.environ.pop(key, None)
    with tempfile.TemporaryDirectory() as temp:
        compare(args.base, Path(temp), args.rtl)
