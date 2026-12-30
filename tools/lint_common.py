import json
import os
import re
import subprocess


SWIFT_ROOTS = ("packages/", "Telegram-Mac/", "TelegramShare/")
EXCLUDED = ("submodules/", "third-party/", "packages/Loom/", "tools/agent-harness/")
SWIFT_PATHS = [root + "*.swift" for root in SWIFT_ROOTS] + [":!" + path for path in EXCLUDED]
MISSING = object()


def in_swift_roots(path):
    return path.endswith(".swift") and path.startswith(SWIFT_ROOTS) and not path.startswith(EXCLUDED)


def production_swift(path):
    return in_swift_roots(path) and "/Tests/" not in path and not path.endswith("Tests.swift")


def load_json(path, default):
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except FileNotFoundError:
        return default
    except ValueError as error:
        raise ValueError(f"{path} is not valid JSON: {error}") from error


def allow_entries(root, path):
    data = load_json(os.path.join(root, path), {"allow": []})
    entries = data.get("allow") if isinstance(data, dict) else None
    if not isinstance(entries, list):
        raise ValueError(f'{path}: expected {{"allow": [entries]}}')
    return entries


def write_lines(root, name, lines):
    with open(os.path.join(root, name), "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")


def json_rows(mapping):
    for index, (key, value) in enumerate(mapping.items(), 1):
        comma = "," if index < len(mapping) else ""
        yield f"    {json.dumps(key)}: {json.dumps(value)}{comma}"


def git_paths(root, pattern):
    command = ["git", "-C", root, "-c", "core.quotePath=false", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", pattern]
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode:
        raise RuntimeError("git ls-files failed: " + result.stderr.decode("utf-8", "replace").strip())
    return sorted(set(filter(None, result.stdout.decode("utf-8", "replace").split("\0"))))


def check_complete_sources(root: str, pathspec, counted) -> None:
    command = ["git", "-C", root, "ls-files", "-t", "-z", "--cached", "--", *pathspec]
    result = subprocess.run(command, capture_output=True, check=True)
    omitted = [
        entry[2:] for entry in os.fsdecode(result.stdout).split("\0")
        if entry.startswith("S ") and counted(entry[2:]) and not os.path.lexists(os.path.join(root, entry[2:]))
    ]
    if omitted:
        raise RuntimeError(f"sparse checkout omits {plural(len(omitted), 'platform source')} (first: {omitted[0]}). "
                           "Use a complete checkout before running CI or updating the baseline.")


def package_of(path):
    return path.split("/")[1]


def source_owner(path):
    parts = path.split("/")
    return parts[1] if parts[0] == "packages" and len(parts) > 1 else parts[0]


def path_matcher(path):
    prefix = path.endswith("/")
    body = "".join("[^/]*" if part == "*" else re.escape(part) for part in re.split(r"(\*)", path))
    return re.compile(body + (".*" if prefix else "") + r"\Z")


def plural(count, word, many=None):
    return f"{count} {word if count == 1 else many or word + 's'}"


def lowered_counts(current, ceilings):
    kept = {}
    for path, found in ceilings.items():
        for name, ceiling in found.items():
            count = min(ceiling, current.get(path, {}).get(name, 0))
            if count:
                kept.setdefault(path, {})[name] = count
    return kept


def grown_totals(names, before, after):
    return [f"{name} {before.get(name, 0)} -> {after[name]}" for name in names if after[name] > before.get(name, 0)]


class CountBaseline:
    def __init__(self, path, field, names):
        self.path = path
        self.field = field
        self.names = names

    def counts(self, uses):
        files = {}
        for use in uses:
            found = files.setdefault(use["path"], {})
            name = use[self.field]
            found[name] = found.get(name, 0) + 1
        return {path: dict(sorted(found.items())) for path, found in sorted(files.items())}

    def totals(self, files):
        totals = dict.fromkeys(self.names, 0)
        for found in files.values():
            for name, count in found.items():
                totals[name] = totals.get(name, 0) + count
        return totals

    def validate(self, data):
        if not isinstance(data, dict):
            raise ValueError(f"{self.path}: expected a JSON object")
        files = data.get("files")
        if not isinstance(files, dict) or not all(
            isinstance(v, dict) and all(type(n) is int and n >= 0 for n in v.values())
            for v in files.values()
        ):
            raise ValueError(f'{self.path}: "files" must map a path to {{{self.field}: count}}')
        group = self.field + "s"
        unknown = sorted({name for found in files.values() for name in found} - set(self.names))
        if unknown:
            raise ValueError(f"{self.path}: unknown {group} {', '.join(unknown)}")
        totals = self.totals(files)
        raw_total = data.get("total")
        raw_group = data.get(group)
        if (
            type(raw_total) is not int
            or raw_total != sum(totals.values())
            or not isinstance(raw_group, dict)
            or any(type(v) is not int for v in raw_group.values())
            or raw_group != totals
        ):
            raise ValueError(f'{self.path}: "total" and "{group}" don\'t add up to "files"; change it only with --update-baseline')
        return files

    def load(self, root):
        data = load_json(os.path.join(root, self.path), MISSING)
        return None if data is MISSING else self.validate(data)

    def write(self, root, files):
        files = {path: {name: n for name, n in sorted(found.items()) if n > 0} for path, found in sorted(files.items())}
        files = {path: found for path, found in files.items() if found}
        totals = self.totals(files)
        named_totals = {name: totals[name] for name in self.names}
        lines = ["{", f'  "total": {sum(totals.values())},', f'  "{self.field}s": {{',
                 *json_rows(named_totals), "  },", '  "files": {', *json_rows(files), "  }", "}"]
        write_lines(root, self.path, lines)

    def evaluate(self, uses, ceilings):
        current = self.counts(uses)
        new = []
        for path, found in current.items():
            for name, count in found.items():
                ceiling = ceilings.get(path, {}).get(name, 0)
                if count > ceiling:
                    new.append({"path": path, self.field: name, "uses": count, "ceiling": ceiling})
        fixed = sum(max(0, ceiling - current.get(path, {}).get(name, 0))
                    for path, found in ceilings.items() for name, ceiling in found.items())
        return current, new, fixed
