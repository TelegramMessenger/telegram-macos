import argparse
import json
import runpy
import sys
from contextlib import ExitStack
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


def write(path, text, rollback):
    with path.open("x", encoding="utf-8") as handle:
        rollback.callback(path.unlink, missing_ok=True)
        handle.write(text)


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


def layout_files(folder, package):
    manifest = dict(package["manifest"])
    versions = packer["contract_versions"]()
    components = set(packer["sources"](folder).get("components", {}))
    for kinds in packer["variant_sources"](folder).values():
        components.update(kinds.get("components", {}))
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
    for target, raw in sorted(package.get("variants", {}).items()):
        variant = dict(raw)
        v_style = dict(variant.get("style", {}))
        v_colors = palette(v_style)
        v_theme = dict(variant.get("theme", {}))
        if "slots" in variant:
            v_theme["slots"] = variant["slots"]
        if v_theme:
            files[f"theme@{target}.json"] = v_theme
        if v_style:
            files[f"style@{target}.json"] = v_style
        if v_colors:
            files[f"palette@{target}.json"] = v_colors
    return files


def split(folder):
    original = packer["pack"](folder)
    source = folder / "skin.json"
    backup = folder / "skin.json.split"
    if backup.exists():
        raise ValueError(f"{backup} already exists")
    package = json.loads(source.read_text(encoding="utf-8"))
    unknown = set(package) - {"formatVersion", "manifest", "theme", "slots", "style", "components", "screens", "replacements", "variants"}
    if unknown:
        raise ValueError(f"{folder}: move {', '.join(sorted(unknown))} by hand")
    with ExitStack() as rollback:
        for kind, directory in [("screens", folder), ("replacements", folder / "replacements"), ("components", folder / "components")]:
            for name, text in package.get(kind, {}).items():
                path = directory / (name + ".loom")
                if path.exists():
                    raise ValueError(f"{path} exists and {source} has an inline {name}")
                if not directory.exists():
                    directory.mkdir()
                    rollback.callback(directory.rmdir)
                write(path, text, rollback)
        for target, variant in sorted(package.get("variants", {}).items()):
            for kind, suffix in [("components", ".loom"), ("icons", ".svg")]:
                items = variant.get(kind, {})
                if not items:
                    continue
                directory = folder / f"{kind}@{target}"
                for name, text in items.items():
                    path = directory / (name + suffix)
                    if path.exists():
                        raise ValueError(f"{path} exists and {source} has an inline {name}")
                    if not directory.exists():
                        directory.mkdir()
                        rollback.callback(directory.rmdir)
                    write(path, text, rollback)
        files = layout_files(folder, package)
        source.rename(backup)
        rollback.callback(backup.rename, source)
        for name, value in files.items():
            if value or name == "manifest.json":
                write(folder / name, dump(value) + "\n", rollback)
        if packer["pack"](folder) != original:
            raise ValueError(f"{folder}: the split layout packs differently; fix split.py")
        backup.unlink()
        rollback.pop_all()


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
