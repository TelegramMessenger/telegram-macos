"""Plays GNOME Shell for the Telegram program: asks its search provider for a chat and chooses the result.

Run by TelegramTests as `dbus-run-session -- python3 -B check.py <activate|control> <tree file> <program> <arguments...>`.
The program runs offline with the made-up account of `--sample`. In `activate` the result is chosen, in `control` it is only asked for.
"""
import json
import subprocess
import sys
import time

import dbus

SHELL = "org.gnome.Shell"
NAME = "org.telegram.loom.SearchProvider"
PATH = "/org/telegram/loom/SearchProvider"
INTERFACE = "org.gnome.Shell.SearchProvider2"


def fail(message, program):
    program.kill()
    sys.exit(message)


mode, tree, command = sys.argv[1], sys.argv[2], sys.argv[3:]
bus = dbus.SessionBus()
assert bus.request_name(SHELL, dbus.bus.NAME_FLAG_DO_NOT_QUEUE) == dbus.bus.REQUEST_NAME_REPLY_PRIMARY_OWNER
program = subprocess.Popen(command)
deadline = time.monotonic() + 120
while not bus.name_has_owner(NAME):
    if time.monotonic() > deadline or program.poll() is not None:
        fail(f"{NAME} never appeared on the bus", program)
    time.sleep(0.05)
search = dbus.Interface(bus.get_object(NAME, PATH), INTERFACE)
found = []
while not found:
    if time.monotonic() > deadline or program.poll() is not None:
        fail("the search found no chat of the sample account", program)
    found = [str(identifier) for identifier in search.GetInitialResultSet(["alice"])]
    time.sleep(0.2)
metas = search.GetResultMetas(found)
names = [str(meta["name"]) for meta in metas]
assert len(found) == 1 and "Alice Cooper" in names[0], (found, names)
assert search.GetInitialResultSet(["nobody-has-this-name"]) == []
if mode == "activate":
    search.ActivateResult(found[0], ["alice"], 0)
status = program.wait()
with open(tree) as file:
    elements = json.load(file)
print(json.dumps({"status": status, "result": names[0], "texts": sorted({e["text"] for e in elements if isinstance(e.get("text"), str)})}))
sys.exit(0 if status == 0 else 1)
