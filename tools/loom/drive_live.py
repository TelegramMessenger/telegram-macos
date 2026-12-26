import argparse
import json
import os
from pathlib import Path
import re
import runpy
import subprocess
import sys
import time
from types import SimpleNamespace


root = Path(__file__).resolve().parents[2]
safe_settings = {"settings", "settings/privacy", "settings/folders", "settings/themes", "settings/devices",
                 "settings/privacy/phone", "settings/privacy/calls", "settings/privacy/p2p", "settings/privacy/forwards",
                 "settings/privacy/profile-photos", "settings/privacy/bio", "settings/privacy/birthday", "settings/privacy/gifts"}
protected = re.compile("wallet|passcode|password|two[._-]?step|two[._-]?factor|auth\\.|passkey|recovery|secret", re.I)


def check_profile(env):
    profile = env.get("TG_ISOLATED_PROFILE", "")
    if not re.fullmatch("[a-z0-9-]{1,32}", profile) or env.get("TGDEV_PROFILE", profile) != profile or env.get("TGDEV_INFO"):
        raise ValueError("set TG_ISOLATED_PROFILE for an isolated Debug app and remove inspector overrides")


def paired():
    reply = subprocess.run([root / "tools/loom/loom", "dev", "projects", "--json"], cwd=root,
                           stdout=subprocess.PIPE, stdin=subprocess.DEVNULL, timeout=30)
    if reply.returncode or not json.loads(reply.stdout).get("ok"):
        raise ValueError("pair this CLI in the isolated unlocked app with loom dev pair --name NAME")


def inspect(screen, route, send, authorize, api, wait_for=None):
    if protected.search(screen) or not re.fullmatch("[a-zA-Z0-9._-]+", screen):
        raise ValueError("protected or invalid live screen")
    if route not in safe_settings and not re.fullmatch(r"(?:(?:chat|profile):-?[0-9]+|message:-?[0-9]+:[0-9]+)", route):
        raise ValueError("use a supported settings section or numeric chat, message or profile route")

    def request(cmd, **args):
        reply = send(dict(cmd=cmd, **args), 3)
        if not reply.get("ok"):
            raise ValueError(f"inspector refused {cmd}, " + api.quote(reply.get("message")))
        return reply

    def check():
        if request("ping").get("input") is not True:
            raise ValueError("enable Allow Input in the isolated Debug inspector")
        pages = request("screens")
        if pages.get("hiddenChatOnScreen") or pages.get("modals") or any(protected.search(p.get("screen", "")) for p in pages["loom"]):
            raise ValueError("close protected screens and modals first")
        return pages["loom"]

    authorize()
    check()
    request("open", route=route)
    deadline = time.monotonic() + 6
    previous = None
    steady = 0
    while time.monotonic() < deadline:
        time.sleep(.1)
        pages = [p for p in check() if p.get("screen") == screen]
        if len(pages) != 1:
            previous = None
            continue
        tree = request("tree", window=pages[0]["window"], tokens=64000)
        copies = [p for p in tree["loom"] if p.get("screen") == screen]
        if len(copies) != 1 or not copies[0]["elements"]:
            previous = None
            continue
        if any(protected.search(p.get("screen", "")) for p in tree["loom"]):
            raise ValueError("protected live screen")
        rows = copies[0]["elements"]
        if any(row.get("secure") for row in rows):
            raise ValueError("a secure input is present")
        rows = api.controls(rows)
        state = list(api.summary(rows, True))
        steady = steady + 1 if state and previous == state else 0
        previous = state
        if steady >= 2 and (not wait_for or api.resolve(rows, wait_for, True)):
            authorize()
            return rows
    raise ValueError("requested screen or element did not settle on this route")


def main(engine):
    parser = argparse.ArgumentParser(description="Open and read an isolated paired Debug route. Live control input is unavailable.")
    parser.add_argument("screen", help="expected screen id")
    parser.add_argument("--route", required=True)
    parser.add_argument("--wait-for", help="visible id to wait for")
    parser.add_argument("--frames", action="store_true")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--tokens", type=int, default=650)
    args = parser.parse_args()
    try:
        check_profile(os.environ)
        if sys.platform != "darwin":
            raise ValueError("live routes need the Mac Debug inspector")
        api = SimpleNamespace(**runpy.run_path(str(engine)))
        send = runpy.run_path(str(root / "tools/tgdev/tgdev"))["send"]
        if send({"cmd": "ping"}, 3).get("input") is not True:
            raise ValueError("enable Allow Input on the isolated Debug inspector")
        rows = inspect(args.screen, args.route, send, paired, api, args.wait_for)
        report = dict(elements=list(api.summary(rows, args.frames)), findings=list(api.row_insets(rows)), missing=[])
        if args.json:
            print(api.quote(report))
        else:
            remaining = 3 * max(args.tokens, 256)
            for line in api.text(report):
                remaining -= len(line.encode()) + 1
                if remaining < 0:
                    print("… more with --tokens or --json")
                    break
                print(line)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        parser.error(str(error))
