import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "tools"))
from native_bash import wrapper_command

engine = root / "packages/Loom/tools/drive/drive.py"


def telegram(args, temp):
    if not args.screen or not all(c.isalnum() or c in "._-" for c in args.screen):
        raise ValueError("expected a screen id")
    files = list(root.glob(f"packages/*/Sources/Loom/{args.screen}.loom"))
    files.extend(root.glob(f"packages/*/Sources/*/Loom/{args.screen}.loom"))
    if len(files) != 1:
        raise ValueError(f"cannot open {args.screen}, found {len(files)} matching documents")
    if not isinstance(args.language, str) or not args.language.replace("-", "").isalnum():
        raise ValueError("expected a language code")
    strings = root / f"Telegram-Mac/{args.language}.lproj/Localizable.strings"
    if not strings.is_file():
        raise ValueError(f"no local strings for {args.language}, use --strings for translations")
    resources = root / "packages/LoomTelegram/Sources/LoomTelegram/Resources"
    extra = ["--strings", strings, "--theme", root / "tools/loom/theme/themes.json"]
    if args.skin != "builtin":
        if args.skin not in ("desktop-base", "tdesktop"):
            raise ValueError("available skins are builtin, desktop-base and tdesktop")
        cli = os.environ.get("LOOM_BIN") or shutil.which("loomc-telegram")
        command = [cli] if cli else wrapper_command(root / "tools/loom/loom")
        subprocess.run([*command, "export-profile", temp, "--prelude-telegram"], cwd=root, check=True,
                       env=dict(os.environ, LOOM_SKIN_SOURCE=str(root / "skins" / args.skin), LOOM_SKIN_STRICT="1"),
                       stdout=subprocess.DEVNULL)
        shutil.copyfile(resources / "TelegramLibraries.json", temp / "TelegramLibraries.json")
        shutil.copytree(resources / "modules", temp / "modules")
        resources = temp
        if (temp / "icons.lvt").is_file():
            extra.extend(["--icons", temp / "icons.lvt"])
    return files[0], ["--prelude", resources / "prelude.loom", *extra]


if __name__ == "__main__":
    if not engine.is_file():
        raise SystemExit("Missing Loom driver. Run git submodule update --init -- packages/Loom")
    if any(option.partition("=")[0] == "--route" for option in sys.argv[1:]):
        runpy.run_path(str(Path(__file__).with_name("drive_live.py")))["main"](engine)
    else:
        runpy.run_path(str(engine))["main"](host=telegram, root=root)
