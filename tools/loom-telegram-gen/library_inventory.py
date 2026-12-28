#!/usr/bin/env python3
import argparse
import collections
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from swift_masking import mask_source

CATALOG_PATH = pathlib.Path("packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json")
CATALOG_KIND = {"source": "Source", "async": "Async", "action": "Action", "pure": "pure"}

IMPLEMENT = re.compile(r'implement(Source|Async|Action)?\(\s*"([\w.]+)"')
BOUND_LIBRARY = re.compile(r'\b(?:class|struct|actor|enum|extension)\s+[A-Za-z_]\w*(?:<[^>]*>)?\s*:\s*[^{]*\bLoomBoundLibrary\b')
BIND_ALIAS = re.compile(r'\b(\w+)\s*=\s*[\w.]+\.bind\b')
ENGINE_CALL = re.compile(r'\bengine\.(\w+)\.(\w+)')
ENGINE_ITEM = re.compile(r'EngineData\.Item\.(\w+)\.(\w+)')
POSTBOX = re.compile(r'\b(?:account\.)?postbox\.(\w+)')
VIEW_TRACKER = re.compile(r'viewTracker\.(\w+)')
APP_ACTION = re.compile(r'AppActions\.perform\(\s*\.(\w+)')
NAVIGATION = re.compile(r'\b(FeatureNavigationHooks\.\w+|LoomScreens\.(?:open|present)|navigationController\?*\.push|alert\(|verifyAlert|showModalText|confirm\()')
FREE_CORE = re.compile(r'\b(\w+)\((?:account|postbox|network|engine):')


def load_catalog(root=None):
    base = ROOT if root is None else pathlib.Path(root)
    path = base / CATALOG_PATH
    if not path.is_file():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    catalog = {}
    for library in data:
        lib_name = library.get("name")
        if not lib_name:
            continue
        for fn in library.get("functions", ()):
            fn_name = fn.get("name")
            if fn_name:
                catalog[(lib_name, fn_name)] = CATALOG_KIND.get(fn.get("kind"), "pure")
    return catalog


def _is_library_file(path):
    if "LoomLibrary" in path.name:
        return True
    text = path.read_text(encoding="utf-8", errors="replace")
    if "LoomBoundLibrary" not in text:
        return False
    return BOUND_LIBRARY.search(mask_source(text)) is not None


def libraries(root=None):
    base = ROOT if root is None else pathlib.Path(root)
    seen = set()
    for path in sorted(base.glob("packages/*/Sources/**/*.swift")):
        if path in seen or not path.is_file():
            continue
        if _is_library_file(path):
            seen.add(path)
            yield path


def _extract_functions(text, masked, catalog):
    functions = []
    seen = set()

    def add(kind, name):
        entry = (kind, name)
        if entry not in seen:
            seen.add(entry)
            functions.append(entry)

    for match in IMPLEMENT.finditer(text):
        if masked[match.start()] == " ":
            continue
        add(match.group(1) or "pure", match.group(2))

    if catalog:
        aliases = {"bind"}
        aliases.update(BIND_ALIAS.findall(masked))
        alias_pattern = "|".join(re.escape(name) for name in sorted(aliases))
        typed_call = re.compile(rf'\b(?:{alias_pattern})\.(\w+)\.(\w+)\b')
        for lib_name, fn_name in typed_call.findall(masked):
            kind = catalog.get((lib_name, fn_name))
            if kind is not None:
                add(kind, f"{lib_name}.{fn_name}")
    return functions


def scan(path, catalog=None, root=None):
    base = ROOT if root is None else pathlib.Path(root)
    if catalog is None:
        catalog = load_catalog(base)
    text = path.read_text(encoding="utf-8", errors="replace")
    masked = mask_source(text)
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
    functions = _extract_functions(text, masked, catalog)
    actions = collections.Counter(APP_ACTION.findall(text))
    navigation = collections.Counter(NAVIGATION.findall(text))
    lines = text.count("\n")
    return {
        "path": str(path.relative_to(base)),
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
    catalog = load_catalog(ROOT)
    entries = [scan(path, catalog=catalog, root=ROOT) for path in libraries(ROOT)]
    if args.max_lines:
        entries = [e for e in entries if e["lines"] < args.max_lines]
    if args.json:
        json.dump(entries, sys.stdout, indent=1)
        sys.stdout.write("\n")
    else:
        print(report(entries, args.limit))


if __name__ == "__main__":
    main()
