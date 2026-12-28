import json
import os
import plistlib
import re
import secrets
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

import fixtures


ROOT = Path(__file__).resolve().parents[2]
FARM = os.environ.get("FW_LANE") and os.environ.get("LANE_DIR")
CACHE = Path(FARM) if FARM else Path(os.environ.get("STRESS_CHAT_CACHE", ROOT / ".build/stress-chat")).resolve()
STATE = CACHE / "running.json"
SEED = CACHE / "seed"
REDRAWS = CACHE / "rust-draws.tsv"
MAC = sys.platform == "darwin"


def application(given, *, sampling=False):
    if given:
        path = Path(given).expanduser().resolve()
        if not path.exists():
            raise ValueError(f"App not found at {path}")
        if MAC and path.name == "Telegram" and path.parent.name == "MacOS" and path.parents[2].suffix == ".app":
            return path.parents[2]
        return path
    if FARM:
        path = CACHE.parent / "dd/Build/Products/Debug/Telegram.app"
        if path.exists():
            return path
    paths = []
    if MAC:
        paths.extend((Path.home() / "Library/Developer/Xcode/DerivedData").glob("Telegram*/Build/Products/Debug/Telegram.app"))
        if sampling and paths:
            return max(paths, key=lambda path: path.stat().st_mtime)
    name = "Telegram gpui.app" if MAC else "Telegram.exe" if os.name == "nt" else "Telegram"
    products = ROOT / "packages/TelegramHost/.build"
    for config in ("debug", "release"):
        paths.extend(products.glob(f"*/{config}/{name}"))
        paths.extend(products.glob(f"{config}/{name}"))
        paths.extend(products.glob(f"*/Products/{config.capitalize()}/{name}"))
    if not paths:
        raise ValueError("No app found. Build Telegram in Xcode (Debug) or run python3 packages/TelegramHost/build.py --engine FOLDER, then pass --app PATH")
    return max(paths, key=lambda path: path.stat().st_mtime)


def opened(root, peer):
    marker = root / "stress-peer"
    return marker.is_file() and marker.read_bytes() == str(peer).encode()


def process_command(pid):
    if os.name == "nt":
        cmd = ["powershell", "-NoProfile", "-Command", f"(Get-CimInstance Win32_Process -Filter 'ProcessId={int(pid)}').CommandLine"]
    else:
        cmd = ["ps", "-ww", "-p", str(pid), "-o", "command="]
    return subprocess.run(cmd, text=True, errors="replace", capture_output=True).stdout


def stop():
    if not STATE.exists():
        return
    info = json.loads(STATE.read_text())
    pid = int(info["pid"])
    marker = info["marker"]
    if not re.fullmatch(r"stress-[0-9a-f]{10}", info.get("session", "")) or pid <= 0:
        raise ValueError("Invalid lab session")
    expected = str(CACHE / "Telegram.app") if FARM and info.get("native") else info["session"]
    if marker != expected:
        raise ValueError("The cache belongs to another session")
    if marker in process_command(pid):
        if FARM:
            if (CACHE / "app.pid").read_text().strip() != str(pid):
                raise ValueError("fw is running a different app")
            subprocess.run(["fw", "app", "stop"], check=True)
        else:
            for force in (False, True):
                if force:
                    print(f"Stress chat process {pid} ignored SIGTERM, killing it", file=sys.stderr, flush=True)
                try:
                    os.kill(pid, getattr(signal, "SIGKILL", signal.SIGTERM) if force else signal.SIGTERM)
                except ProcessLookupError:
                    break
                for _ in range(60):
                    if marker not in process_command(pid):
                        break
                    time.sleep(0.1)
                else:
                    continue
                break
            else:
                raise ValueError(f"Stress chat process {pid} did not stop")
    home = CACHE / "sessions" / info["session"]
    if home.exists():
        shutil.rmtree(home)
    STATE.unlink(missing_ok=True)


def dev(*args):
    if not STATE.exists():
        raise ValueError("Start a lab with stress-chat open first")
    info = json.loads(STATE.read_text())
    if not info["native"]:
        raise ValueError("Live inspection needs a Mac Xcode Debug app")
    if FARM:
        cmd = ["fw", "app", "dev", "--json"]
        env = os.environ
    else:
        cmd = [sys.executable, "-B", str(ROOT / "tools/tgdev/tgdev"), "--json"]
        env = dict(os.environ, TGDEV_INFO=info["inspector"])
    response = subprocess.run([*cmd, *map(str, args)], capture_output=True, text=True, env=env, timeout=130)
    if response.returncode:
        raise ValueError((response.stdout + response.stderr).strip())
    return json.loads(response.stdout)


def launch(args, rate):
    sampling = args.action in ("glitches", "measure")
    app = application(args.app, sampling=sampling)
    native = MAC and app.suffix == ".app" and "gpui" not in app.name.lower()
    binary = app / "Contents/MacOS/Telegram" if app.suffix == ".app" else app
    if not binary.is_file():
        raise ValueError(f"Expected the Telegram executable at {binary}")
    if sampling and not native:
        raise ValueError("The TelegramHost app supports open. Live sampling needs the Mac Xcode Debug app")
    if native and FARM and app.resolve() == (CACHE / "Telegram.app").resolve():
        raise ValueError("Pass the original build, outside the lab cache")
    if native and plistlib.loads((app / "Contents/Info.plist").read_bytes()).get("SOURCE") != "DEBUG":
        raise ValueError("An isolated Mac profile needs a Debug build or SAMPLE_ACCOUNT build with SOURCE=DEBUG")
    if FARM and (CACHE / "app.pid").exists() and not STATE.exists():
        raise ValueError("A different app already owns this fw slot")
    utility = "powershell" if os.name == "nt" else "ps"
    if not shutil.which(utility):
        raise ValueError(f"Install {utility} on PATH to identify the isolated app process")
    rows = fixtures.history(args.count, args.only, args.without, args.hard)
    stop()
    fixtures.prepare(SEED, rows)
    profile = "stress-" + secrets.token_hex(5)
    home = CACHE / "sessions" / profile
    for part in ("Library/Application Support", "Library/Preferences", "Library/Caches"):
        (home / part).mkdir(parents=True)
    peer = (2 << 32) + 7770400 + int(args.channel)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("TG_OFFLINE_SEED", "TGDEV_"))}
    env.update(TG_ISOLATED_PROFILE=profile, TG_OFFLINE_SEED=str(SEED), TG_OFFLINE_SEED_STRESS=str(args.count),
               TG_OFFLINE_SEED_STRESS_RATE=str(rate), TG_OFFLINE_SEED_STRESS_PEER=str(peer), TG_OFFLINE_SEED_STRESS_ROOT=str(home),
               TG_OFFLINE_SEED_STRESS_THEME="night" if args.night else "classic", TG_OFFLINE_SEED_ONLINE="1", TG_RUST_ONLY="1", SWIFT_DETERMINISTIC_HASHING="1")
    if args.action == "measure":
        REDRAWS.write_bytes(b"")
        env["TG_RUST_UI_TIMES"] = str(REDRAWS)
    if getattr(args, "frames", None):
        env["TG_OFFLINE_SEED_STRESS_FRAMES"] = str(args.frames)
        env["TG_OFFLINE_SEED_STRESS_DRAFT"] = fixtures.CONTENT["text"]["draft"]
    log = CACHE / "app.log"
    if FARM and native:
        if app.resolve() != (CACHE.parent / "dd/Build/Products/Debug/Telegram.app").resolve():
            raise ValueError("fw runs the slot's Debug product")
        subprocess.run(["fw", "app", "run", "-AppleInterfaceStyle", "Dark" if args.night else "Light"], env=env, check=True)
        pid = int((CACHE / "app.pid").read_text())
        marker = str(CACHE / "Telegram.app")
    else:
        if native:
            sys.path.insert(0, str(ROOT / "tools/render-compare"))
            import apps
            copy = home / "Telegram.app"
            missing = [tool for tool in ("codesign", "xcrun") if not shutil.which(tool)]
            if missing:
                raise ValueError("Install the Xcode command line tools for " + ", ".join(missing))
            apps.own_copy(app, copy)
            env["CFFIXED_USER_HOME"] = str(home)
            command = [str(copy / "Contents/MacOS/Telegram"), "-DevInspectorEnabled", "YES", "-DevInspectorAllowInput", "YES",
                       "-ApplePersistenceIgnoreState", "YES", "-AppleInterfaceStyle", "Dark" if args.night else "Light", "-StressSession", profile]
        else:
            command = [str(binary), "--root", str(home / profile), "--sample", str(SEED), "--open", "chat.screen", "--peer", str(peer), "--night" if args.night else "--day"]
        marker = profile
        with log.open("w") as output:
            process = subprocess.Popen(command, env=env, cwd=CACHE, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
        pid = process.pid
    inspector = home / "Library/Application Support/Telegram Desktop Dev" / f"inspector-{profile}.json"
    STATE.write_text(json.dumps(dict(pid=pid, session=profile, marker=marker, inspector=str(inspector), native=native, rate=rate, peer=peer)))
    for attempt in range(240):
        if native:
            text = log.read_text(errors="replace")
            ready = "StressChat: seeded" in text and f"StressChat: opened {peer}" in text
        else:
            ready = opened(home / profile, peer)
        if ready:
            print(f"Stress {'Channel' if args.channel else 'Lab'} · {args.count} messages · rate {rate} · PID {pid} · {log}", flush=True)
            return pid
        if attempt % 8 == 0 and marker not in process_command(pid):
            break
        time.sleep(0.25)
    stop()
    raise ValueError(f"Offline chat did not open. Use a current Debug or SAMPLE_ACCOUNT build. See {log}")
