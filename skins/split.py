import argparse
import json
import runpy
import sys
from pathlib import Path

root = Path(__file__).resolve().parent
packer = runpy.run_path(str(root / "pack.py"))
width = 120


def dump(value, level=0, prefix=""):
    inline = json.dumps(value, ensure_ascii=False)
    nested = isinstance(value, dict) and any(isinstance(item, (dict, list)) for item in value.values()) or \
        isinstance(value, list) and any(isinstance(item, (dict, list)) for item in value)
    if not isinstance(value, (dict, list)) or not value or not nested and 2 * level + len(prefix) + len(inline) <= width:
        return inline
    pad = "  " * (level + 1)
    if isinstance(value, dict):
        items = []
        for key, item in value.items():
            label = json.dumps(key, ensure_ascii=False) + ": "
            items.append(pad + label + dump(item, level + 1, label))
        return "{\n" + ",\n".join(items) + "\n" + "  " * level + "}"
    return "[\n" + ",\n".join(pad + dump(item, level + 1) for item in value) + "\n" + "  " * level + "]"


def write(path, value):
    path.write_text(dump(value) + "\n", encoding="utf-8")


def palette(style):
    groups = {}
    for group, key in packer["palette_groups"].items():
        source = style.get(key, {}) if key else style
        if not isinstance(source, dict):
            continue
        colors = {}
        for side in packer["sides"]:
            for color, value in (source.get(side) or {}).items():
                colors.setdefault(color, {})[side] = value
        for side in packer["sides"]:
            source.pop(side, None)
        if key and key in style and not style[key]:
            style.pop(key)
        if colors:
            groups[group] = colors
    return groups


def split(folder):
    original = packer["pack"](folder)
    package = json.loads((folder / "skin.json").read_text(encoding="utf-8"))
    unknown = set(package) - {"formatVersion", "manifest", "theme", "slots", "style", "components", "screens", "replacements"}
    if unknown:
        raise ValueError(f"{folder}: move {', '.join(sorted(unknown))} by hand")
    written = []
    created_dirs = []
    try:
        for kind, directory in [("screens", folder), ("replacements", folder / "replacements"), ("components", folder / "components")]:
            for name, source in package.pop(kind, {}).items():
                path = directory / (name + ".loom")
                if path.exists():
                    raise ValueError(f"{path} exists and {folder / 'skin.json'} has an inline {name}")
                if not directory.exists():
                    directory.mkdir()
                    created_dirs.append(directory)
                written.append(path)
                path.write_text(source, encoding="utf-8")
    except Exception:
        for path in written:
            path.unlink(missing_ok=True)
        for directory in reversed(created_dirs):
            try:
                directory.rmdir()
            except OSError:
                pass
        raise
    manifest = dict(package["manifest"])
    versions = packer["contract_versions"]()
    components = packer["sources"](folder).get("components", {})
    derived = {name: versions[name] for name in components if name in versions}
    pinned = {name: version for name, version in manifest.pop("contracts", {}).items() if derived.get(name) != version}
    if pinned:
        manifest["contracts"] = pinned
    if "formatVersion" in package:
        manifest = {"formatVersion": package["formatVersion"], **manifest}
    style = package.get("style", {})
    colors = palette(style)
    theme = dict(package.get("theme", {}))
    if "slots" in package:
        theme["slots"] = package["slots"]
    files = {"manifest.json": manifest, "theme.json": theme, "style.json": style, "palette.json": colors}
    (folder / "skin.json").rename(folder / "skin.json.split")
    try:
        for name, value in files.items():
            if value or name == "manifest.json":
                write(folder / name, value)
        if packer["pack"](folder) != original:
            raise ValueError(f"{folder}: the split layout packs differently; fix split.py")
    except Exception:
        for path in written + [folder / name for name in files]:
            path.unlink(missing_ok=True)
        (folder / "skin.json.split").rename(folder / "skin.json")
        raise
    (folder / "skin.json.split").unlink()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("folders", type=Path, nargs="*")
    args = parser.parse_args()
    folders = args.folders or [path.parent for path in sorted(root.glob("*/skin.json"))]
    try:
        for folder in folders:
            split(folder)
            print(f"Split {folder}")
    except ValueError as error:
        print(error, file=sys.stderr)
        raise SystemExit(1)
