import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from measure import fixtures
from pack import official_folders, package

root = Path(__file__).resolve().parents[1]
loom = root / "tools/loom/loom"
native = {"text": "text", "secondary": "grayText", "gray": "grayText", "listGray": "listGrayText", "accent": "accent", "blue": "accent",
          "background": "listBackground", "card": "background", "separator": "border", "highlight": "grayHighlight",
          "surface": "grayBackground", "link": "link", "grayIcon": "grayIcon", "chatBadge": "badge", "chatBadgeMuted": "badgeMuted",
          "listSelection": "accentSelect", "red": "redUI", "green": "greenUI"}


def render(file, out, env, external, repo=root):
    args = [file, "--repo", repo]
    if external:
        args += ["--trust", "user"]
        if file.with_suffix(".test.loom").exists():
            subprocess.run([loom, "test", *args], check=True, env=env)
    for direction in ("ltr", "rtl"):
        dest = out / direction
        dest.mkdir(parents=True, exist_ok=True)
        flags = ["--rtl"] if direction == "rtl" else []
        subprocess.run([loom, "shot", *args, *flags, "--all", dest], check=True, env=env)
        if not any(dest.glob("*.png")) or not any(dest.glob("*-dark*.png")):
            raise SystemExit(f"Missing day or night shots for {file}")


def check(folder, artifacts):
    subprocess.run([sys.executable, "-B", str(root / "skins/pack.py"), folder, "--check"], check=True)
    env = dict(os.environ, LOOM_SKIN_SOURCE=str(folder), LOOM_SHOT_SYMBOLS="1")
    with tempfile.TemporaryDirectory() as scratch:
        repo = Path(scratch)
        export = repo / "tools/loom/theme"
        export.mkdir(parents=True)
        original = root / "tools/loom/theme"
        (export / "images").symlink_to(original / "images")
        (repo / "Telegram-Mac").symlink_to(root / "Telegram-Mac")
        themes = json.loads((original / "themes.json").read_text())
        skin = package(folder)
        style = skin.get("style", {})
        for name in themes["order"]:
            theme = themes[name]
            side = "night" if theme["isDark"] else "day"
            palette = style.get("palette", {}).get(side, {})
            theme["colors"].update({key: palette[source][:7] for key, source in native.items() if source in palette})
            theme["colors"].update(style.get(side, {}))
            for key, token in [("body", "fontSize"), ("row", "rowFontSize")]:
                if token in style.get("tokens", {}):
                    theme["fonts"][key][0] = style["tokens"][token]
        (export / "themes.json").write_text(json.dumps(themes))
        for file in sorted(folder.rglob("*.loom")):
            if "components" not in file.relative_to(folder).parts and not file.name.endswith((".mock.loom", ".test.loom")):
                render(file, artifacts / file.relative_to(folder).with_suffix(""), env, True, repo)
        files = fixtures(root, repo, folder)
        rows = files["chatlist.list"].with_suffix(".mock.json")
        mock = json.loads(rows.read_text())
        chats = mock["state"]["rows"]["rest"]
        chats[0].update(pinned=True, text=[{"text": "Saturday at ten?"}])
        chats[1].update(muted=True, badgeMuted=True, badge="12", text=[{"text": "Two new links"}])
        chats[2].update(text=[{"text": "The update is ready"}])
        chats[3].update(muted=True, text=[{"text": "A photo from the coast"}])
        mock["state"]["selected"] = "chat-4"
        mock.setdefault("scenarios", {}).update(narrow={"width": 300}, wide={"width": 480})
        rows.write_text(json.dumps(mock))
        for screen in ["chatlist.list", "settings.root"]:
            render(files[screen], artifacts / "hosts" / screen, env, False, repo)
        if "chatList.leading" in skin.get("slots", {}):
            header = files["chatlist.list"].with_name("chatlist.header-control.loom")
            mock = {"width": 30, "height": 30, "state": {"presentation": {"kind": "skin"}}}
            header.with_suffix(".mock.json").write_text(json.dumps(mock))
            render(header, artifacts / "hosts" / header.stem, env, False, repo)


if __name__ == "__main__":
    output = Path(sys.argv[1]).resolve()
    built_in = os.environ.copy()
    built_in.pop("LOOM_SKIN_SOURCE", None)
    picker = root / "packages/SettingsUI/Sources/SettingsUI/Loom/settings.skins.loom"
    subprocess.run([loom, "test", picker, "--repo", root], check=True, env=built_in)
    render(picker, output / picker.stem, built_in, False)
    for folder in official_folders():
        check(folder, output / folder.name)
