import argparse
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import tempfile

from pack import package as skin_package

root = Path(__file__).resolve().parents[1]
targets = {"chat.screen": "ChatUI", "chatlist.list": "ChatListUI", "settings.root": "SettingsUI", "settings.appearance": "SettingsUI"}


def screens(package):
    return Path("packages") / package / "Sources" / package / "Loom"


def fixtures(source, destination, skin=None):
    style = skin_package(skin).get("style", {}) if skin else {}
    result = {}
    for screen, package in targets.items():
        src = source / screens(package)
        folder = destination / screens(package)
        if not folder.exists():
            shutil.copytree(src, folder)
        result[screen] = folder / (screen + ".loom")
    data = {"ready": True, "g": 1, "rounded": True, "accounts": [], "language": "English", "version": "Telegram",
            "header": {"user": {"firstName": "Alex", "username": "alex"}, "avatar": "avatar", "video": "", "markWidth": 0}}
    if "settingsOrder" in style:
        data["skin"] = {"order": style["settingsOrder"]}
    if style.get("presentations", {}).get("settings.root") == "modal":
        data["modal"] = True
    tokens = style.get("tokens", {})
    if tokens:
        rows = result["chatlist.list"].with_suffix(".mock.json")
        mock = json.loads(rows.read_text())
        mock["state"]["tokens"] = tokens
        rows.write_text(json.dumps(mock))
    result["settings.root"].with_suffix(".mock.json").write_text(json.dumps({"width": 380, "height": 730, "state": {"data": data}}))
    frame = {"x": 0, "y": 0, "w": 800, "h": 730}
    state = {"s": dict(frame, sw=800, sh=730),
             "bg": dict(frame, colors=["#FFFFFFFF"], rotation=0, pattern="", patternSize=None, intensity=50, invert=False)}
    result["chat.screen"].with_suffix(".mock.json").write_text(json.dumps({"width": 800, "height": 730, "state": state}))
    return result


def profile(files, skin, samples):
    measurements = {}
    labels = list(files)
    for run in range(samples + 1):
        start = run % len(labels)
        for label in labels[start:] + labels[:start]:
            env = os.environ.copy()
            env.pop("LOOM_SKIN_SOURCE", None)
            if label == "base" and env.get("LOOM_BASE_BIN"):
                env["LOOM_BIN"] = env["LOOM_BASE_BIN"]
            if label == "skin":
                env["LOOM_SKIN_SOURCE"] = str(skin)
            output = subprocess.check_output([root / "tools/loom/loom", "profile", files[label], "--repo", root], env=env, text=True)
            rows = re.findall(r"^(open|update|scroll)\s+(\d+) instructions\s+([\d.]+) ms.*?([+-]?\d+) KiB", output, re.M)
            if not rows:
                raise RuntimeError(output)
            if run:
                for phase, instructions, ms, kib in rows:
                    measurements.setdefault((label, phase), []).append((float(ms), int(kib), int(instructions)))
    for (label, phase), points in measurements.items():
        print(files[label].stem, label, phase, *(statistics.median(column) for column in zip(*points)), flush=True)


def measure(base, skin, samples, scratch):
    original = scratch / "original"
    original.mkdir()
    revision = subprocess.check_output(["git", "rev-parse", "--verify", base + "^{commit}"], cwd=root, text=True).strip()
    paths = [screens(package) for package in sorted(set(targets.values()))]
    archive = subprocess.check_output(["git", "archive", revision, *paths], cwd=root)
    subprocess.run(["tar", "xf", "-", "-C", original], input=archive, check=True)
    variants = {"base": fixtures(original, scratch / "base"), "default": fixtures(root, scratch / "default"),
                "skin": fixtures(root, scratch / "skin", skin)}
    print("screen variant phase ms KiB instructions")
    for screen in targets:
        profile({label: files[screen] for label, files in variants.items()}, skin, samples)
    rows = "\n".join(f'Text("Preferences {i}").padding(h: customInset).frame(height: customHeight).fillWidth()' for i in range(36))
    tokens = {}
    for kind in ["let", "state"]:
        file = scratch / (kind + ".loom")
        file.write_text(f"{kind} customHeight = 38\n{kind} customInset = 16\nScrollView {{ VStack(spacing: 0) {{\n{rows}\n}} }}.fillHeight()")
        tokens[kind] = file
    profile(tokens, skin, samples)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", required=True)
    parser.add_argument("--skin", type=Path, default=root / "skins/tdesktop")
    parser.add_argument("--samples", type=int, default=11)
    args = parser.parse_args()
    if args.samples < 1:
        parser.error("Provide at least one sample")
    with tempfile.TemporaryDirectory() as folder:
        measure(args.base, args.skin.resolve(), args.samples, Path(folder))
