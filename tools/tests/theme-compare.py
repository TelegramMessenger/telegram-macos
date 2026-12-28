#!/usr/bin/env python3
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = "packages/TelegramTheme"
TEST = f"{PACKAGE}/Tests/TelegramThemeTests/ThemeDumpTests.swift"


class Dump:
    def __init__(self, path):
        self.colors, self.icons, self.pixels, self.draws_icons, self.spare = {}, {}, [], False, []
        ended = False
        with open(path, "rb") as file:
            head = json.loads(file.readline() or b"{}")
            if head.get("kind") != "theme dump" or head.get("version") != 1:
                raise SystemExit(f"error: {path} is not a theme dump")
            self.draws_icons = head["icons"]
            while (line := file.readline()).endswith(b"\n"):
                record = json.loads(line)
                if record["kind"] == "color":
                    self.colors[record["palette"], record["name"]] = tuple(float(value) for value in record["value"].split())
                elif record["kind"] == "icon":
                    expected = record["width"] * record["height"] * 4
                    if "bytes" in record:
                        self.pixels.append(file.read(record["bytes"]))
                    index = record["pixels"]
                    if not 0 <= index < len(self.pixels) or len(self.pixels[index]) != expected:
                        break
                    key = record["palette"], record["name"], record["scale"], record["bubbled"]
                    self.icons[key] = record["width"], record["height"], index
                elif record["kind"] == "end":
                    ended, self.spare = (record["colors"], record["icons"]) == (len(self.colors), len(self.icons)) and not file.read(), record["spare"]
                    break
        if not ended:
            raise SystemExit(f"error: {path} is incomplete")


def named(key):
    palette, name, scale, bubbled = key
    return f"{name}, {palette}, {scale}x, {'bubbles' if bubbled else 'list'}"


def difference(old, new):
    if old == new:
        return 0, 0
    gaps = [abs(a - b) for a, b in zip(old, new)]
    return max(gaps), sum(1 for start in range(0, len(gaps), 4) if any(gaps[start:start + 4]))


def compare(old, new, tolerance=0, live=True):
    failures = []
    def wanted(keys):
        return {key for key in keys if live or key[0] != "system"}
    def missing(what, first, second, name):
        for key in sorted(wanted(first) - wanted(second)):
            failures.append(f"{what} only in the old dump: {name(key)}")
        for key in sorted(wanted(second) - wanted(first)):
            failures.append(f"{what} only in the new dump: {name(key)}")
        return sorted(wanted(first) & wanted(second))
    colors = missing("color", old.colors, new.colors, " ".join)
    changed = [key for key in colors if old.colors[key] != new.colors[key]]
    failures += [f"color {key[0]} {key[1]}: {old.colors[key]} became {new.colors[key]}" for key in changed]
    lines = [f"colors: {len(colors) - len(changed)} of {len(colors)} the same"]
    if not (old.draws_icons and new.draws_icons):
        return lines + ["icons: not compared, one dump has none"], failures
    icons = missing("icon", old.icons, new.icons, named)
    known, same, close, far, largest = {}, 0, 0, [], 0
    for key in icons:
        (width, height, before), (wide, high, after) = old.icons[key], new.icons[key]
        if (width, height) != (wide, high):
            failures.append(f"icon {named(key)}: {width} x {height} became {wide} x {high}")
            continue
        if (before, after) not in known:
            known[before, after] = difference(old.pixels[before], new.pixels[after])
        gap, count = known[before, after]
        largest = max(largest, gap)
        if gap == 0:
            same += 1
        elif gap <= tolerance:
            close += 1
        else:
            far.append((gap, count, width * height, key))
    far.sort(key=lambda item: (-item[0], -item[1], item[3]))
    failures += [f"icon {named(key)}: {count} of {total} pixels differ, by up to {gap}" for gap, count, total, key in far]
    lines.append(f"icons: {same} of {len(icons)} the same" + (f", {close} within {tolerance}" if tolerance else "") + f", largest difference of a channel {largest} of 255")
    if old.spare != new.spare:
        failures.append(f"images without a drawing: {old.spare} became {new.spare}")
    return lines, failures


def git(*arguments):
    return subprocess.run(["git", "-C", str(ROOT), *arguments], check=True, stdout=subprocess.PIPE, text=True).stdout.strip()


def switch(commit):
    git("checkout", "--quiet", commit)
    moved = [line.split()[1] for line in git("submodule", "status").splitlines() if line.startswith("+")]
    if moved:
        git("submodule", "update", "--", *moved)


def dump(commit, path, test):
    switch(commit)
    target, before = ROOT / TEST, None
    if target.exists():
        before = target.read_bytes()
    target.write_bytes(test)
    path.unlink(missing_ok=True)
    try:
        print(f"Drawing every icon of {git('log', '-1', '--format=%h %s')}", flush=True)
        subprocess.run(["swift", "test", "--package-path", str(ROOT / PACKAGE), "--filter", "ThemeDumpTests"], check=True, env={**os.environ, "THEME_DUMP": str(path)})
    finally:
        if before is None:
            target.unlink()
        else:
            target.write_bytes(before)
    if not path.exists():
        raise SystemExit(f"error: the test wrote no {path}")


def main():
    parser = argparse.ArgumentParser(description="Draw every color and icon of the built-in themes with two commits and compare them.")
    parser.add_argument("dumps", nargs="*", type=Path, help="compare these two files instead of drawing")
    parser.add_argument("--old", default="upstream/loom", help="commit to compare with (default: upstream/loom)")
    parser.add_argument("--output", type=Path, default=ROOT / ".build" / "theme-compare", help="folder for the dumps and the report")
    parser.add_argument("--tolerance", type=int, default=0, help="largest difference of a channel that counts as the same (default: 0)")
    parser.add_argument("--skip-system", action="store_true", help="leave out the palette that follows the system colors")
    options = parser.parse_args()
    if options.dumps and len(options.dumps) != 2:
        parser.error("name two dumps, or none")
    options.output.mkdir(parents=True, exist_ok=True)
    paths = options.dumps
    if not paths:
        if git("status", "--porcelain", "--untracked-files=no", "--ignore-submodules=all"):
            raise SystemExit("error: commit or stash your changes first")
        test, old, new = (ROOT / TEST).read_bytes(), git("rev-parse", options.old + "^{commit}"), git("rev-parse", "HEAD")
        start = git("branch", "--show-current") or new
        paths = [(options.output / name).resolve() for name in ("old.dump", "new.dump")]
        try:
            dump(old, paths[0], test)
            dump(new, paths[1], test)
        finally:
            switch(start)
    lines, failures = compare(Dump(paths[0]), Dump(paths[1]), options.tolerance, not options.skip_system)
    report = options.output / "report.txt"
    report.write_text("\n".join(lines + failures) + "\n", encoding="utf-8")
    print("\n".join(lines + failures[:40]))
    if failures:
        print(f"Differences: {len(failures)}, listed in {report}")
    return int(bool(failures))


if __name__ == "__main__":
    sys.exit(main())
