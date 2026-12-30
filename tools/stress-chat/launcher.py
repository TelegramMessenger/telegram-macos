import errno
import json
import os
import platform
import plistlib
import re
import secrets
import shutil
import signal
import subprocess
import sys
import time
from contextlib import contextmanager
from contextvars import ContextVar
from pathlib import Path

import fixtures


ROOT = Path(__file__).resolve().parents[2]
FARM = os.environ.get("FW_LANE") and os.environ.get("LANE_DIR")
CACHE = Path(FARM) if FARM else Path(os.environ.get("STRESS_CHAT_CACHE", ROOT / ".build/stress-chat")).resolve()
STATE = CACHE / "running.json"
SEED = CACHE / "seed"
REDRAWS = CACHE / "rust-draws.tsv"
MAC = sys.platform == "darwin"
_owner = ContextVar("stress_chat_session", default=None)


def rates(args, defaults):
    if args.rate is not None:
        return [args.rate]
    return [100] if args.hard else list(defaults)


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
    arches = ()
    if os.name == "nt":
        machine = platform.machine().lower()
        arches = next((pair for pair in (("amd64", "x86_64"), ("arm64", "aarch64")) if machine in pair), ())
    for config in ("debug", "release"):
        paths.extend(products.glob(f"*/{config}/{name}"))
        paths.extend(products.glob(f"{config}/{name}"))
        paths.extend(products.glob(f"*/Products/{config.capitalize()}/{name}"))
        for arch in arches:
            path = products / f"out/Products/{config.capitalize()}-windows-{arch}/{name}"
            if path.is_file():
                paths.append(path)
    if not paths:
        raise ValueError("No app found. Build Telegram in Xcode (Debug) or run python3 packages/TelegramHost/build.py --engine FOLDER, then pass --app PATH")
    return max(paths, key=lambda path: path.stat().st_mtime)


def opened(root, peer):
    marker = root / "stress-peer"
    return marker.is_file() and marker.read_bytes() == str(peer).encode()


def process_command(pid):
    if os.name == "nt":
        script = ("$ErrorActionPreference = 'Stop'; "
                  f"$process = Get-CimInstance Win32_Process -Filter 'ProcessId={int(pid)}'; "
                  "if ($null -ne $process) { "
                  "if ([string]::IsNullOrWhiteSpace($process.CommandLine)) { "
                  "throw 'Process command line is unavailable' }; $process.CommandLine }")
        cmd = ["powershell", "-NoProfile", "-NonInteractive", "-Command", script]
    else:
        cmd = ["ps", "-ww", "-p", str(pid), "-o", "command="]
    result = subprocess.run(cmd, text=True, errors="replace", capture_output=True, timeout=15)
    if result.returncode:
        if os.name != "nt" and result.returncode == 1 and not (result.stdout.strip() or result.stderr.strip()):
            return ""
        detail = result.stderr.strip() or f"exit status {result.returncode}"
        raise ValueError(f"Could not identify stress chat process {pid}: {detail}")
    return result.stdout


@contextmanager
def _session_lock():
    # Keep one lock file for the cache lifetime; unlinking it would split waiters.
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / "session.lock").open("a+b") as lock:
        if os.name == "nt":
            import msvcrt
            lock.seek(0)
            while True:
                try:
                    msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
                    break
                except OSError as error:
                    if error.errno != errno.EACCES:
                        raise
                    time.sleep(0.1)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX)
        yield  # Closing the file releases the lock, including on exceptions.


def stop(session=None):
    if CACHE.exists():
        with _session_lock():
            return _stop_locked(session)
    return False


def _stop_locked(session=None):
    if not STATE.exists():
        return False
    info = json.loads(STATE.read_text())
    if session is not None and info["session"] != session:
        return False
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
    return True


def _inspector(owner):
    info = None
    if CACHE.is_dir():
        with _session_lock():
            if STATE.exists():
                info = json.loads(STATE.read_text())
    if owner is not None and (info is None or info["session"] != owner):
        raise ValueError("Stress chat was stopped or replaced during sampling")
    if info is None:
        raise ValueError("Start a lab with stress-chat open first")
    if not info["native"]:
        raise ValueError("Live inspection needs a Mac Xcode Debug app")
    return info


def session_home():
    owner = _owner.get()
    if owner is None:
        raise ValueError("No managed stress chat session")
    _inspector(owner)
    return CACHE / "sessions" / owner


def dev(*args, timeout=130):
    owner = _owner.get()
    info = _inspector(owner)
    env = os.environ.copy()
    if FARM:
        cmd = ["fw", "app", "dev", "--json"]
    else:
        cmd = [sys.executable, "-B", str(ROOT / "tools/tgdev/tgdev"), "--json"]
        env["TGDEV_INFO"] = info["inspector"]
    if owner is not None:
        env["TGDEV_EXPECT_PID"] = str(info["pid"])
    response = subprocess.run([*cmd, *map(str, args)], capture_output=True, text=True, env=env, timeout=timeout)
    if owner is not None:
        _inspector(owner)
    if response.returncode:
        raise ValueError((response.stdout + response.stderr).strip())
    return json.loads(response.stdout)


def isolated(args, rate, profile=None):
    if profile is None:
        profile = _new_profile()
    home = CACHE / "sessions" / profile
    for part in ("Library/Application Support", "Library/Preferences", "Library/Caches"):
        (home / part).mkdir(parents=True)
    peer = (2 << 32) + 7770400 + int(args.channel)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("TG_OFFLINE_SEED", "TGDEV_"))}
    env.update(TG_ISOLATED_PROFILE=profile, TG_OFFLINE_SEED=str(SEED), TG_OFFLINE_SEED_STRESS=str(args.count),
               TG_OFFLINE_SEED_STRESS_RATE=str(rate), TG_OFFLINE_SEED_STRESS_PEER=str(peer), TG_OFFLINE_SEED_STRESS_ROOT=str(home),
               TG_OFFLINE_SEED_STRESS_THEME="night" if args.night else "classic", TG_OFFLINE_SEED_ONLINE="1", TG_RUST_ONLY="1", SWIFT_DETERMINISTIC_HASHING="1")
    if args.action == "check":
        env["TG_OFFLINE_SEED_STRESS_GATE"] = str(home / "arrivals")
        env["TG_LOOM_SOURCE_ROOT"] = ""
    return profile, home, peer, env


def desktop_command(binary, home, profile, peer, night):
    return [str(binary), "--root", str(home / profile), "--sample", str(SEED), "--open", "chat.screen",
            "--peer", str(peer), "--night" if night else "--day"]


def _discard_unpublished(home, process, error):
    if process is not None:
        try:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=6)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=6)
        except (OSError, subprocess.SubprocessError) as cleanup:
            raise OSError(f"{error}; could not stop unpublished child {process.pid}: {cleanup}") from error
    if not FARM:
        try:
            shutil.rmtree(home)
        except FileNotFoundError:
            pass
        except OSError as cleanup:
            raise OSError(f"{error}; could not remove unpublished profile {home}: {cleanup}") from error


def _start_locked(args, rate, profile, rows=None):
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
    if rows is None:
        rows = fixtures.history(args.count, args.only, args.without, args.hard)
    _stop_locked()
    fixtures.prepare(SEED, rows, getattr(args, "photo_pool", None) or 0)
    profile, home, peer, env = isolated(args, rate, profile)
    process = None
    try:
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
                command = desktop_command(binary, home, profile, peer, args.night)
            marker = profile
            with log.open("w") as output:
                process = subprocess.Popen(command, env=env, cwd=CACHE, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
            pid = process.pid
        inspector = home / "Library/Application Support/Telegram Desktop Dev" / f"inspector-{profile}.json"
        pending = home / "running.json"
        pending.write_text(json.dumps(dict(pid=pid, session=profile, marker=marker, inspector=str(inspector), native=native, rate=rate, peer=peer)))
        pending.replace(STATE)
    except BaseException as error:
        if not STATE.is_file():
            _discard_unpublished(home, process, error)
        raise
    return home, native, peer, pid, marker, log


def _launch(args, rate, profile, rows=None):
    with _session_lock():
        home, native, peer, pid, marker, log = _start_locked(args, rate, profile, rows)
    for attempt in range(240):
        if native:
            try:
                text = log.read_text(errors="replace")
            except FileNotFoundError:
                text = ""
            ready = "StressChat: seeded" in text and f"StressChat: opened {peer}" in text
        with _session_lock():
            if not STATE.exists() or json.loads(STATE.read_text())["session"] != profile:
                raise ValueError("Stress chat was stopped or replaced while opening")
            if not native:
                # Close the marker before a competing stop removes the profile on Windows.
                ready = opened(home / profile, peer)
        if ready:
            print(f"Stress {'Channel' if args.channel else 'Lab'} · {args.count} messages · rate {rate} · PID {pid} · {log}", flush=True)
            return pid
        if attempt % 8 == 0 and marker not in process_command(pid):
            break
        time.sleep(0.25)
    if not stop(profile):
        raise ValueError("Stress chat was stopped or replaced while opening")
    raise ValueError(f"Offline chat did not open. Use a current Debug or SAMPLE_ACCOUNT build. See {log}")


def _new_profile():
    return "stress-" + secrets.token_hex(5)


def launch(args, rate, rows=None):
    profile = _new_profile()
    try:
        return _launch(args, rate, profile, rows)
    except BaseException:
        stop(profile)
        raise


@contextmanager
def session(args, rate, rows=None):
    profile = _new_profile()
    token = _owner.set(profile)
    try:
        yield _launch(args, rate, profile, rows)
    finally:
        _owner.reset(token)
        stop(profile)
