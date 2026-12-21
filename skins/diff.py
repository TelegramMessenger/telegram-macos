import argparse
import json
from pathlib import Path


def changes(before, after):
    for name in sorted(set(before) | set(after)):
        if name not in after:
            yield f"{name} removed"
        elif name not in before:
            yield f"{name} added"
        else:
            old, new = before[name], after[name]
            if old["version"] != new["version"]:
                yield f'{name} v{old["version"]} -> v{new["version"]}'
            for field in ("states", "events", "handlers"):
                for key in sorted(set(old[field]) | set(new[field])):
                    a, b = old[field].get(key), new[field].get(key)
                    if a != b:
                        yield f"{name} {field} {key} {a} -> {b}"
            for key in sorted(set(old["ids"]) ^ set(new["ids"])):
                change = "added" if key in new["ids"] else "removed"
                yield f"{name} id {key} {change}"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    args = parser.parse_args()
    for change in changes(json.loads(args.before.read_text()), json.loads(args.after.read_text())):
        print(change)
