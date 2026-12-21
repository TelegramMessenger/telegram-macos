#!/usr/bin/env python3
import argparse
import collections
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]

IMPLEMENT = re.compile(r'implement(Source|Async|Action)?\(\s*"([\w.]+)"')
ENGINE_CALL = re.compile(r'\bengine\.(\w+)\.(\w+)')
ENGINE_ITEM = re.compile(r'EngineData\.Item\.(\w+)\.(\w+)')
POSTBOX = re.compile(r'\b(?:account\.)?postbox\.(\w+)')
VIEW_TRACKER = re.compile(r'viewTracker\.(\w+)')
APP_ACTION = re.compile(r'AppActions\.perform\(\s*\.(\w+)')
NAVIGATION = re.compile(r'\b(FeatureNavigationHooks\.\w+|LoomScreens\.(?:open|present)|navigationController\?*\.push|alert\(|verifyAlert|showModalText|confirm\()')
FREE_CORE = re.compile(r'\b(\w+)\((?:account|postbox|network|engine):')


def libraries():
    for path in sorted(ROOT.glob("packages/*/Sources/**/*LoomLibrary*.swift")):
        yield path


def scan(path):
    text = path.read_text(encoding="utf-8", errors="replace")
    reads = collections.Counter()
    writes = collections.Counter()
    for area, member in ENGINE_CALL.findall(text):
        key = f"engine.{area}.{member}"
        if member in ("subscribe", "get"):
            continue
        (reads if area == "data" else writes)[key] += 1
    for area, item in ENGINE_ITEM.findall(text):
        reads[f"data.{area}.{item}"] += 1
    for member in POSTBOX.findall(text):
        reads[f"postbox.{member}"] += 1
    for member in VIEW_TRACKER.findall(text):
        reads[f"viewTracker.{member}"] += 1
    for name in FREE_CORE.findall(text):
        writes[f"core.{name}"] += 1
    functions = [(kind or "pure", name) for kind, name in IMPLEMENT.findall(text)]
    actions = collections.Counter(APP_ACTION.findall(text))
    navigation = collections.Counter(NAVIGATION.findall(text))
    lines = text.count("\n")
    return {
        "path": str(path.relative_to(ROOT)),
        "lines": lines,
        "functions": functions,
        "reads": dict(reads),
        "writes": dict(writes),
        "appActions": dict(actions),
        "sideEffects": dict(navigation),
    }


def classify(entry):
    if not entry["reads"] and not entry["writes"]:
        return "ui-only"
    return "data"


def report(entries, limit):
    read_libs = collections.Counter()
    write_libs = collections.Counter()
    for entry in entries:
        for key in entry["reads"]:
            read_libs[key] += 1
        for key in entry["writes"]:
            write_libs[key] += 1
    out = []
    out.append(f"libraries: {len(entries)}, lines: {sum(e['lines'] for e in entries)}")
    small = [e for e in entries if e["lines"] < 300]
    out.append(f"under 300 lines: {len(small)} ({sum(e['lines'] for e in small)} lines), ui-only {sum(1 for e in small if classify(e) == 'ui-only')}")
    out.append("")
    out.append("reads (libraries using each):")
    for key, count in read_libs.most_common(limit):
        out.append(f"  {count:4d}  {key}")
    out.append("")
    out.append("writes (libraries using each):")
    for key, count in write_libs.most_common(limit):
        out.append(f"  {count:4d}  {key}")
    return "\n".join(out)


def main():
    parser = argparse.ArgumentParser(description="Inventory what screen libraries read and write through TelegramCore")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--limit", type=int, default=60)
    parser.add_argument("--max-lines", type=int, default=0)
    args = parser.parse_args()
    entries = [scan(path) for path in libraries()]
    if args.max_lines:
        entries = [e for e in entries if e["lines"] < args.max_lines]
    if args.json:
        json.dump(entries, sys.stdout, indent=1)
        sys.stdout.write("\n")
    else:
        print(report(entries, args.limit))


if __name__ == "__main__":
    main()
