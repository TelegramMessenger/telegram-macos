#!/usr/bin/env python3
import argparse
import json
import runpy
import os
import re
import sys

sys.dont_write_bytecode = True

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from swift_masking import mask_source

RESOURCES = "packages/LoomTelegram/Sources/LoomTelegram/Resources"
PRELUDE = RESOURCES + "/prelude.loom"
FAMILIES = RESOURCES + "/families"
CONTRACTS = RESOURCES + "/contracts.json"

CORE_FAMILIES = frozenset(("primitive", "control", "list", "data", "identity", "feedback", "navigation", "modal"))
MERGED_FAMILIES = {"location": "media", "wallpaper": "settings"}

DECLARATION = re.compile(r"^(component|let|type|enum|func)[ \t]+([A-Za-z_][A-Za-z0-9_]*)")
WORD = re.compile(r"[0-9][A-Za-z0-9_]*|[A-Za-z_][A-Za-z0-9_]*")


class Item:
    def __init__(self, kind, name, lines):
        self.kind = kind
        self.name = name
        self.shader_family = ""
        while lines and not lines[-1].strip():
            lines.pop()
        self.text = "\n".join(lines)
        code = mask_source(self.text)
        self.words = {word for word in WORD.findall(code) if not word[0].isdigit()}


def _update_multiline(line, in_multiline):
    i = 0
    in_string = False
    while i < len(line):
        if in_multiline:
            if line.startswith('"""', i):
                in_multiline = False
                i += 3
                continue
            i += 1
            continue
        if in_string:
            if line[i] == "\\" and i + 1 < len(line):
                i += 2
                continue
            if line[i] == '"':
                in_string = False
            i += 1
            continue
        if line.startswith("//", i):
            break
        if line.startswith('"""', i):
            in_multiline = True
            i += 3
            continue
        if line[i] == '"':
            in_string = True
        i += 1
    return in_multiline


def items_of(text, source):
    items = []
    current = None
    in_multiline = False
    has_shaders = False
    for line in text.split("\n"):
        if not in_multiline and line.startswith("shader "):
            has_shaders = True
        match = None if in_multiline else DECLARATION.match(line)
        if match:
            current = [match.group(1), match.group(2), [line]]
            items.append(current)
        elif current is not None:
            current[2].append(line)
        elif line.strip():
            raise SystemExit("%s: text before the first declaration: %r" % (source, line[:80]))
        in_multiline = _update_multiline(line, in_multiline)
    result = [Item(kind, name, lines) for kind, name, lines in items]
    if has_shaders and source.startswith(FAMILIES + "/"):
        for item in result:
            item.shader_family = os.path.splitext(os.path.basename(source))[0]
    return result


def reason(error):
    if isinstance(error, UnicodeDecodeError):
        return "not UTF-8 text"
    if isinstance(error, OSError):
        return error.strerror
    if isinstance(error, json.JSONDecodeError):
        return "not JSON: %s" % error
    text = str(error)
    return text[len("contracts.json: "):] if text.startswith("contracts.json: ") else text


def read(root, name):
    try:
        with open(os.path.join(root, name), encoding="utf-8") as handle:
            return handle.read()
    except (OSError, UnicodeDecodeError) as error:
        raise SystemExit("%s: %s" % (name, reason(error)))


def load(root):
    families = os.path.join(root, FAMILIES)
    sources = [(PRELUDE, read(root, PRELUDE))]
    for name in sorted(os.listdir(families)) if os.path.isdir(families) else []:
        if name.endswith(".loom"):
            sources.append((FAMILIES + "/" + name, read(root, FAMILIES + "/" + name)))
    items = []
    seen = {}
    for path, text in sources:
        for item in items_of(text, path):
            if item.name in seen:
                raise SystemExit("%s: %s is declared again (first in %s)" % (path, item.name, seen[item.name]))
            seen[item.name] = path
            items.append(item)
    tree = runpy.run_path(os.path.join(ROOT, "tools/skins/contracts.py"))
    try:
        contracts = tree["components"](tree["read_contracts"](os.path.join(root, CONTRACTS)))
    except (OSError, ValueError) as error:
        raise SystemExit("%s: %s" % (CONTRACTS, reason(error)))
    return items, contracts


def module_of(family):
    if family in CORE_FAMILIES:
        return ""
    return MERGED_FAMILIES.get(family, family)


def assign(items, contracts):
    by_name = {item.name: item for item in items}
    derived = {name for name, entry in contracts.items() if "base" in entry}
    if derived.intersection(by_name):
        raise SystemExit("Derived contracts cannot declare implementations: " + ", ".join(sorted(derived.intersection(by_name))))
    missing = sorted(contracts.keys() - derived - by_name.keys())
    if missing:
        raise SystemExit("contracts.json lists components the prelude doesn't declare: " + ", ".join(missing[:20]))
    references = {item.name: sorted(item.words & by_name.keys() - {item.name}) for item in items}
    referrers = {item.name: [] for item in items}
    for item in items:
        for name in references[item.name]:
            referrers[name].append(item.name)
    module = {}
    for item in items:
        contract = contracts.get(item.name)
        module[item.name] = module_of(contract["family"]) if contract and item.kind == "component" else item.shader_family
    pinned = set()
    changed = True
    while changed:
        changed = False
        for item in items:
            if module[item.name] != "":
                continue
            for name in references[item.name]:
                if module[name] != "":
                    module[name] = ""
                    pinned.add(name)
                    changed = True
        for item in items:
            if item.name in contracts or item.kind not in ("component", "let") or item.name in pinned or module[item.name] != "":
                continue
            users = {module[user] for user in referrers[item.name]}
            if len(users) == 1 and "" not in users:
                module[item.name] = users.pop()
                changed = True
    return module, sorted(name for name in pinned if name in contracts)


def render(items, module):
    files = {}
    for item in items:
        files.setdefault(module[item.name], []).append(item.text)
    return {name: "\n".join(texts) + "\n" for name, texts in files.items()}


def outputs(root):
    items, contracts = load(root)
    module, pinned = assign(items, contracts)
    files = render(items, module)
    core = files.pop("", "")
    return core, dict(sorted(files.items())), pinned, items, module


def main():
    parser = argparse.ArgumentParser(description="Splits the Telegram prelude into the core (prelude.loom) and one module per contract family (families/<family>.loom). Re-runnable: it reads the core and the existing family files, so a second run writes the same bytes.")
    parser.add_argument("--root", default=ROOT)
    parser.add_argument("--check", action="store_true", help="fail when the files differ from what the split writes")
    parser.add_argument("--summary", action="store_true", help="print the modules and their sizes")
    arguments = parser.parse_args()
    root = os.path.abspath(arguments.root)
    core, families, pinned, items, module = outputs(root)
    folder = os.path.join(root, FAMILIES)
    existing = sorted(name for name in os.listdir(folder) if name.endswith(".loom")) if os.path.isdir(folder) else []
    wanted = {name + ".loom": text for name, text in families.items()}
    if arguments.check:
        stale = [PRELUDE] if read(root, PRELUDE) != core else []
        stale += [FAMILIES + "/" + name for name in existing if name not in wanted]
        stale += [FAMILIES + "/" + name for name, text in wanted.items()
                  if not os.path.isfile(os.path.join(folder, name)) or read(root, FAMILIES + "/" + name) != text]
        if stale:
            print("split-prelude: run python3 -B tools/loom/split-prelude.py; these files differ: " + ", ".join(stale))
            return 1
        print("split-prelude: the prelude is split")
        return 0
    os.makedirs(folder, exist_ok=True)
    for name in existing:
        if name not in wanted:
            os.remove(os.path.join(folder, name))
    for name, text in wanted.items():
        with open(os.path.join(folder, name), "w", encoding="utf-8") as handle:
            handle.write(text)
    with open(os.path.join(root, PRELUDE), "w", encoding="utf-8") as handle:
        handle.write(core)
    if arguments.summary:
        counts = {}
        for item in items:
            counts.setdefault(module[item.name], [0, 0])[0 if item.kind == "component" else 1] += 1
        print("%-12s %8s %10s %5s" % ("module", "bytes", "components", "lets"))
        for name, text in [("core", core)] + list(families.items()):
            key = "" if name == "core" else name
            print("%-12s %8d %10d %5d" % (name, len(text.encode("utf-8")), counts.get(key, [0, 0])[0], counts.get(key, [0, 0])[1]))
        print("contracts kept in the core because core components call them: " + (", ".join(pinned) or "none"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
