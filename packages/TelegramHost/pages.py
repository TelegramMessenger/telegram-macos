#!/usr/bin/env python3
import argparse
import json
import os
import platform
import queue
import re
import subprocess
import sys
import tempfile
import threading
import time
from collections import Counter, defaultdict, deque
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from fnmatch import fnmatch
from functools import cache, cached_property
from itertools import chain, groupby, tee
from pathlib import Path

PACKAGE = Path(__file__).resolve().parent
PACKAGES = PACKAGE.parent
ROOT = PACKAGES.parent
ACCOUNT_PEER, USER, GROUP_MEMBER = 7770001, 7770002, 7770003
GROUP, CHANNEL = (1 << 32) + 7770100, (2 << 32) + 7770200
MESSAGE_LAB = (1 << 32) + 7770300
PEERS = {"peerId": None, "chatId": None, "userId": USER, "fromPeerId": USER, "recipient": USER, "memberId": USER, "adminId": USER, "botId": USER, "groupId": GROUP, "channelId": CHANNEL}
GROUPS, CHANNELS = ("group", "supergroup", "forum", "topic", "permissions"), ("channel", "boost", "stats", "postsuggestion")
GROUP_PAGES = {
    "peer.permissions", "peer.restricted", "peerinfo.reactions", "peerinfo.prehistory",
    "invite.links", "invite.edit", "invite.details", "invitelinks.joinrequests",
    "calls.displayas", "calls.joinvoicechat", "calls.rtmpstart",
    "statistics.groups",
}
CHANNEL_PAGES = {
    "peer.members", "peer.blocklist", "statistics.message", "invite.privacyLimited",
    "monetization.revenue", "monetization.stars", "monetization.withdraw",
}
NATIVE_PEER_PAGES = {"channel.eventlog", "chat.export"}
MARK = re.compile(r"^page-(\w+)(?: (.*))?$")
NOISE = re.compile(r"OfflineAccountSeed|^\s*$|libEGL|MESA|dconf|^Current stack trace|^\d+\s+\S+\s+0x")
STARTUP = 90
PRESSES = 60
SURROUNDINGS = {"motion", "theme", "time"}
MAC = re.compile(r"\b(?:Macs?|macOS|Dock|Finder|Safari|Keychain|Touch ID|App ?Store|System Settings)\b|iCloud|macos\.telegram")
LINK = re.compile(r"\b[A-Za-z][\w+.-]*://\S*")


def documents():
    found = {}
    for file in sorted(PACKAGES.glob("*/Sources/**/Loom/*.loom")):
        if file.relative_to(PACKAGES).parts[0] != "Loom":
            found.setdefault(file.stem, file)
    return found


def registry(folder):
    pages, origins, conflicts = {}, {}, {}
    def inputs(page):
        return set(page.get("requires") or []), page.get("libraries") or []

    for bundle in sorted(folder.iterdir()):
        if bundle.suffix in (".bundle", ".resources"):
            for name in ("Contents/Resources/Loom/screens.json", "Loom/screens.json"):
                manifest = bundle / name
                if manifest.is_file():
                    try:
                        raw = json.loads(manifest.read_text(encoding="utf-8"))
                    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
                        sys.exit(f"Cannot read page registry {manifest}: {error}.")
                    if not isinstance(raw, list) or not all(isinstance(page, dict) and isinstance(page.get("id"), str) for page in raw):
                        sys.exit(f"Cannot read page registry {manifest}: expected a list of page objects with string ids.")
                    for page in raw:
                        for field in ("requires", "libraries"):
                            value = page.get(field, [])
                            if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
                                sys.exit(f"Cannot read page registry {manifest}: {page['id']}.{field} must be a list of strings.")
                    headers = {}
                    for page in raw:
                        screen = page["id"]
                        if screen in headers and inputs(headers[screen]) != inputs(page):
                            conflicts.setdefault(screen, f"conflicting page entries in {bundle.name}")
                        headers[screen] = page
                    for screen, page in headers.items():
                        if screen in pages and inputs(pages[screen]) != inputs(page):
                            conflicts.setdefault(screen, f"conflicting page registries in {origins[screen].name} and {bundle.name}")
                        pages[screen], origins[screen] = page, bundle
                    break
    return dict(sorted(pages.items())), conflicts


class Code:
    def __init__(self):
        waiting, found = [PACKAGE.name], set()
        while waiting:
            manifest = PACKAGES / waiting.pop() / "Package.swift"
            if manifest.is_file() and manifest.parent.name not in found:
                found.add(manifest.parent.name)
                waiting += re.findall(r'"(?:\.\./)?([\w-]+)"', manifest.read_text(encoding="utf-8"))
        packages = {manifest.parent.name: swift(manifest.parent) for manifest in sorted(PACKAGES.glob("*/Package.swift")) if manifest.parent.name != "Loom"}
        self.linked = {file: text for name, files in packages.items() if name in found for file, text in files.items()}
        self.others = {file: text for name, files in packages.items() if name not in found for file, text in files.items()}
        self.mac = swift(ROOT / "Telegram-Mac")
        libraries = json.loads((PACKAGES / "LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json").read_text(encoding="utf-8"))
        self.bindings = {library["name"]: library["binding"] for library in libraries if "binding" in library}

    def place(self, function, candidates=None):
        library, dot, _ = function.partition(".")
        prefix = f'"{library}.'
        literal = f'"{function}"'
        for files, answer in ((self.linked, "caller"), (self.others, "package"), (self.mac, "mac")):
            sources = files.items()
            if candidates is not None and dot:
                key = answer, library
                if key not in candidates:
                    candidates[key] = ((file, text) for file, text in sources if prefix in text)
                sources, candidates[key] = tee(candidates[key])
            file = next((file for file, text in sources if literal in text), None)
            if file:
                return answer, file.relative_to(PACKAGES).parts[0] if answer != "mac" else file.name
        return "nowhere", ""

    @cached_property
    def host_sources(self):
        return [text for text in self.linked.values() if "LoomScreenArguments" in text]

    @cached_property
    def _host_input_cache(self):
        return {}

    def _class_inputs(self, class_name):
        cached = self._host_input_cache.get(class_name)
        if cached is not None:
            return cached
        declaration = "class " + class_name
        pattern = re.compile(r"^(?:\w+ )*" + re.escape(declaration) + r"\b", re.M)
        extracted = []
        for text in self.host_sources:
            start = declaration in text and pattern.search(text)
            if not start:
                continue
            host = re.split(r"\n(?=[^\s#])", text[start.end():], maxsplit=1)[0]
            body = re.search(r"\n    (?:\w+ )*init\?\(_ (\w+): LoomScreenArguments\) \{(.*?)\n    \}", host, re.S)
            if body:
                guards = ", ".join(re.findall(r"guard (.*?) else", body[2], re.S))
                binding = r'let \w+(?:: [^=]+?)? = ' + body[1] + r'\.'
                extracted.extend(re.findall(binding + r'(native|peer)\("(\w+)"[^)]*\)(?!\s*\?\?)', guards))
                direct_state = binding + r'state\["(\w+)"\](?:\??\.\w+)*(?:\([\w.():]+\))?\s*(?=,|$)'
                extracted.extend(("peer", key) for key in re.findall(direct_state, guards))
        result = tuple(extracted)
        self._host_input_cache[class_name] = result
        return result

    def natives(self, header, source):
        names = [self.bindings.get(name, name) for name in header.get("libraries", [])] + re.findall(r'^\s*meta host = "([^"]+)"', source, re.M)
        sample = request({"id": ""} | header, source)
        supplied = {"peer": sample["state"], "native": {"peer"} if "peer" in sample else set()}
        needed = {key for name in names for lookup, key in self._class_inputs(name.split(".")[-1]) if key not in supplied[lookup]}
        return sorted(needed)

    def unset(self):
        def setters(sources):
            found, assignments = defaultdict(set), set()
            for file, text in sources.items():
                if "Hooks." not in text:
                    continue
                for name, member, value in re.findall(r"\b(\w+Hooks)\.(?:install\w*\(|(\w+(?:\.\w+)*)\s*=(?!=))([^\n]*)", text):
                    found[name].add((file, value))
                    if member:
                        assignments.add((name, member))
            return found, assignments

        hooks = {name: file for file, text in self.linked.items() if "Hooks" in text for name in re.findall(r"(?:struct|class|enum) (\w+Hooks)\b", text)}
        here, shared_assignments = setters(self.linked)
        mac, mac_assignments = setters(self.mac)
        actions = {name for text in self.linked.values() if "static var" in text for name in re.findall(r"static var \w+: (?:Self|AppAction<[^\n{}]+>) \{ (?:Self)?\.init\(\"([^\"]+)\"\)", text)}
        outside = {name for name in hooks if name in mac and not any(file != hooks[name] for file, _ in here[name])}
        outside.update(f"{name}.{member}" for name, member in mac_assignments - shared_assignments if name in hooks and name not in outside)
        empty = {name for name in hooks if here[name] and all(re.match(r"\.placeholder\)|" + name + r"\(\)\)", value) for _, value in here[name])}
        account = {name: file for file, text in self.linked.items() if "Self.unset" in text for name in re.findall(r'\bSelf\.unset\("(\w+)"', text)}
        idle = {name for name, file in account.items() if not any(re.search(r"(?<![\w\"])" + name + r" = (?!=)|\bself\." + name + r"[,)]", text) for other, text in self.linked.items() if other != file and name in text)}
        return sorted(outside), sorted(empty), sorted(idle), actions


def swift(folder):
    files = []
    for directory, subdirectories, names in os.walk(folder):
        if folder.name != "Telegram-Mac":
            subdirectories[:] = [name for name in subdirectories if name not in {"Tests", ".build"}]
        files.extend(Path(directory, name) for name in names if fnmatch(name, "*.swift"))
    return {file: file.read_text(encoding="utf-8") for file in sorted(files) if file.is_file()}


def request(page, source):
    screen = page["id"]
    slots = set(re.findall(r"^\s*state\s+(\w+)", source, re.M))
    if screen == "invite.links":
        slots.discard("adminId")
    slots.update(page.get("requires", []))
    if screen == "poll.results":
        chat = MESSAGE_LAB
    elif screen.startswith(GROUPS) or screen in GROUP_PAGES:
        chat = GROUP
    elif screen.startswith(CHANNELS) or screen in CHANNEL_PAGES:
        chat = CHANNEL
    else:
        chat = USER
    given = {name: chat if peer is None else peer for name, peer in PEERS.items() if name in slots or name in ("peerId", "fromPeerId", "recipient")}
    if screen == "poll.results":
        given["messageId"] = 11
    if screen == "chat.switcher":
        given["ids"] = [str(USER), str(GROUP), str(CHANNEL)]
    if screen == "statistics.message":
        given["postId"] = f"message:{chat}:0:2"
    if screen == "monetization.revenue":
        given["revenuePeerId"] = str(chat)
    if screen == "location.preview":
        given["venue"] = {"latitude": 50, "longitude": 14.4, "title": "Lab Building", "address": "1 Sample Street"}
    if screen == "translate.modal":
        given.update(text="Good morning", toLang="es")
    if screen == "entertainment.stickers":
        given["mode"] = "common"
    if screen == "share.modal":
        given["link"] = "https://example.org/album"
    if screen == "invite.qr":
        given.update(link="https://t.me/+Chan", isChannel=True)
    if screen == "invite.privacyLimited":
        given["ids"] = [USER]
    if chat == GROUP and "memberId" in given:
        given["memberId"] = GROUP_MEMBER
    if screen == "peerinfo.prehistory":
        given["group"] = True
    if "peer" in slots and re.search(r'^\s*state\s+peer\s*=\s*""\s*$', source, re.M):
        given["peer"] = str(chat)
    sample = {"id": screen, "state": given}
    if screen == "settings.selectcolor.parent":
        sample["peer"] = ACCOUNT_PEER
    elif "peer" in slots or screen in NATIVE_PEER_PAGES:
        sample["peer"] = chat
    return sample


def clean(line):
    line = re.sub(r"\x1b\[[0-9;]*m", "", line).strip()
    line = re.sub(r"^\d{4}-\d\d-\d\d[ T][\d:.+Z-]+\s*", "", line)
    line = re.sub(r"^\S+\[\d+(?::[0-9a-fx]+)?\]:?\s*", "", line)
    root = str(ROOT)
    if " " in root:
        for prefix in (root, ROOT.as_posix()):
            if line.startswith(prefix):
                relative = re.match(r"^[/\\](?:(?!\.{1,2}[/\\])[\w.+()-]+[/\\])*([\w.+()-]+\.swift:\d+(?::\d+)?)(?=:|$)", line[len(prefix):])
                if relative:
                    line = relative[1] + line[len(prefix) + relative.end():]
                    break
    line = re.sub(r"0x[0-9a-fA-F]+", "0x…", line)
    if "/" not in line and "\\" not in line:
        return line[:300]
    links = []

    def keep(match):
        links.append(match[0])
        return f"\0{len(links) - 1}\0"

    line = LINK.sub(keep, line)
    line = re.sub(r"(?:[A-Za-z]:)?[\w./\\-]*[/\\]([\w+-]+\.\w+)|[\w./\\-]+(?!:)", lambda match: match[1] or match[0], line)
    return re.sub(r"\0(\d+)\0", lambda match: links[int(match[1])], line)[:300]


class PageLog:
    limit = 4

    def __init__(self, lines=()):
        self.fatal = self.binding = self.error = None
        self.errors = set()
        for line in lines:
            self.add(line)

    def add(self, line):
        if self.fatal is None and re.search(r"Fatal error|Assertion failed|Precondition failed", line):
            self.fatal = line
        if self.binding is None and "is bound to" in line:
            self.binding = line
        if NOISE.search(line):
            return
        if self.error is None and re.search(r"\b(error|failed|failure|exception)\b", line, re.I):
            self.error = line
        if "is bound to" not in line and not re.search(r"Fatal error|\*\*\* ", line):
            self.errors.add(line)
            if len(self.errors) > self.limit:
                self.errors.remove(max(self.errors))


@contextmanager
def output_lines(stream):
    lines = queue.Queue(maxsize=256)
    drain = threading.Event()

    def read():
        for line in chain(stream, (None,)):
            while not drain.is_set():
                try:
                    lines.put(line, timeout=0.05)
                    break
                except queue.Full:
                    pass

    threading.Thread(target=read, daemon=True).start()
    try:
        yield lines
    finally:
        drain.set()


def merge_facts(facts, incoming):
    for key, values in incoming.items():
        facts[key] = sorted(set(facts.get(key, ())).union(values))


class Program:
    def __init__(self, path, theme, pages, limit, interrupted=None):
        self.path, self.theme, self.pages, self.limit = path, theme, pages, limit
        self.results, self.facts, self.folder = {}, {}, ""
        self.click_failures = {}
        self.interrupted = interrupted or threading.Event()

    def run(self):
        seeded = os.environ.get("TG_OFFLINE_SEED_MESSAGES") == "1"
        for _, group in groupby(self.pages, key=lambda page: seeded or page["id"] == "poll.results"):
            pages = list(group)
            index = 0
            while index < len(pages):
                batch = pages[index:index + PRESSES] if "click" in pages[index] else pages[index:]
                done = self.start(batch)
                if done == 0:
                    sys.exit(f"The program made no page progress before {pages[index]['id']}.")
                index += done
        return self

    def start(self, pages):
        with tempfile.TemporaryDirectory(prefix="telegram-pages-", ignore_cleanup_errors=True) as folder:
            self.folder, folder = folder, Path(folder)
            (folder / "sample").mkdir()
            (folder / "pages").write_text("".join(json.dumps(page) + "\n" for page in pages), encoding="utf-8", newline="\n")
            command = [self.path, "--root", folder / "root", "--sample", folder / "sample", "--pages", folder / "pages", f"--{self.theme}", "--shot", folder / "shot.png"]
            command += ["--press-pages"] if "click" in pages[0] else ["--wait", "1000000"]
            environment = {"SWIFT_BACKTRACE": "enable=no"} | {name: str(folder) for name in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME")}
            if any(page["id"] == "poll.results" for page in pages):
                environment["TG_OFFLINE_SEED_MESSAGES"] = "1"
            try:
                process = subprocess.Popen([str(part) for part in command], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, env=os.environ | environment, encoding="utf-8", errors="replace")
            except OSError as error:
                sys.exit(f"The program didn't start: {error}. Pass --program with the path printed by build.py.")
            try:
                with output_lines(process.stderr) as lines:
                    opened = self.follow(process, lines, pages)
                if opened and self.end_deadline is not None:
                    try:
                        status = process.wait(timeout=max(0, self.end_deadline - time.monotonic()))
                    except subprocess.TimeoutExpired:
                        sys.exit("The program didn't exit after page-end.")
                    if status != 0:
                        sys.exit(f"The program ended with {status} after page-end.")
                return opened
            finally:
                if process.poll() is None:
                    process.kill()
                process.wait()

    def resume(self, what, page, opened, early, *, failed=True):
        if failed:
            self.interrupted.set()
        print("\n".join([f"The program {what} after {page['id']} had closed, the next one goes on from there:", *early]), file=sys.stderr, flush=True)
        return opened

    def follow(self, process, lines, pages):
        opened, page, early = 0, None, deque(maxlen=20)
        startup = set()
        self.end_deadline = None
        deadline = time.monotonic() + STARTUP
        while True:
            try:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise queue.Empty
                line = lines.get(timeout=remaining)
            except queue.Empty:
                if page:
                    page["end"] = "hangs"
                    self.interrupted.set()
                    return opened
                if 0 < opened < len(pages):
                    return self.resume("stopped answering", pages[opened - 1], opened, early)
                expected = "page-end" if opened else "the first page"
                sys.exit(f"The program didn't get to {expected}:\n" + "\n".join(early))
            if line is None:
                if page:
                    page["end"] = "crashes"
                    self.interrupted.set()
                    return opened
                try:
                    status = process.wait(timeout=max(0, deadline - time.monotonic()))
                except subprocess.TimeoutExpired:
                    if 0 < opened < len(pages):
                        return self.resume("closed its output without exiting", pages[opened - 1], opened, early)
                    sys.exit("The program closed its output without exiting:\n" + "\n".join(early))
                if 0 < opened < len(pages):
                    return self.resume(f"ended with {status}", pages[opened - 1], opened, early, failed=status != 0)
                sys.exit(f"The program ended with {status} between two pages:\n" + "\n".join(early))
            mark = MARK.match(line.strip())
            if mark and not line.endswith("\n"):
                continue
            if not mark:
                message = clean(line.replace(self.folder or "\0", "…"))
                if page:
                    page["log"].add(message)
                else:
                    early.append(message)
                    if startup is not None and not NOISE.search(message):
                        startup.add(message)
            elif mark[1] == "ready":
                merge_facts(self.facts, json.loads(mark[2]) | {"start": startup or ()})
                startup = None
            elif mark[1] == "opens":
                if pages and opened >= len(pages):
                    sys.exit(f"The program opened unexpected page {mark[2]} after the last request.")
                if pages and mark[2] != pages[opened]["id"]:
                    sys.exit(f"The program opened the wrong page: expected page {pages[opened]['id']}, got {mark[2]}.")
                deadline = time.monotonic() + self.limit
                key = (mark[2], *pages[opened]["click"]) if pages and "click" in pages[opened] else mark[2]
                if isinstance(key, tuple) and self.results.get(key, {}).get("end") in ("crashes", "hangs"):
                    self.click_failures.setdefault(key, self.results[key]["end"])
                page = self.results[key] = {"end": "opened", "log": PageLog(), "actions": set()}
                opened += 1
            elif mark[1] in ("refused", "closed"):
                if mark[1] == "refused":
                    page["end"] = "refused"
                page = None
                deadline = time.monotonic() + self.limit
            elif mark[1] == "press" and page:
                page["actions"].clear()
                page["log"] = PageLog()
                page.pop("effect", None)
            elif mark[1] == "effect" and page:
                page["effect"] = mark[2]
            elif mark[1] == "shown":
                page.update(json.loads(mark[2]))
            elif mark[1] == "action" and page:
                page["actions"].add(mark[2])
            elif mark[1] == "end":
                self.end_deadline = deadline
                return opened


def reason(page, header, source, code, needed=None):
    if "registry" in page:
        return "no: " + page["registry"]
    log = page["log"]
    if page["end"] == "hangs":
        return "hangs"
    if page["end"] == "crashes":
        fatal = log.fatal or "no message"
        return "crashes: " + re.sub(r"^.*?(Fatal error|Assertion failed|Precondition failed)", r"\1", fatal)
    if page["end"] == "refused":
        bound = log.binding
        if bound:
            return "no: `" + bound.split("is bound to ")[1].split(",")[0] + "` is not in the program"
        sample = request({"id": ""} | header, source)
        absent = [name for name in header.get("requires", []) if name != "account" and name not in sample["state"]]
        missing = absent or (needed() if needed else code.natives(header, source))
        return "no: needs " + names(missing) + " from its caller" if missing else "no: its library refuses the sample account"
    if header.get("id") == "peerinfo.root" and "kinds" in page and page.get("profileController") is False:
        return "no: needs profile controller from its caller"
    return "yes" if "kinds" in page else "incomplete: missing page-shown"


def shows(page):
    if "kinds" not in page:
        return ""
    kinds, texts = page["kinds"], page["count"]
    if texts:
        return f"{texts} texts" if texts > 1 else f"one text: “{page['texts'][0][:60]}”"
    silent, answered = ([name for name in page[key] if name.split(".")[0] not in SURROUNDINGS] for key in ("silent", "answered"))
    waits = f", nothing from {names(silent)}" if silent else ""
    if any(kinds.get(kind) for kind in ("spinner", "infiniteProgress")):
        return "only a spinner" + waits
    if set(kinds) - {"text", "vstack", "hstack", "zstack", "spacer", "scroll", "list", "conditional", "forEach", "group", "bind", "fits", "wrap", "hscroll", "hlist", "grid"}:
        return "no text"
    if waits:
        return "**empty**" + waits
    return f"**empty**, though {names(answered)} answered" if answered else "empty without its caller"


def differs(day, night):
    if day["end"] != "opened" or night["end"] != "opened":
        return False
    fields = ("kinds", "count", "missing", "silent", "actions")
    return any(day.get(key) != night.get(key) for key in fields) or shows(day) != shows(night)


def diagnostics(page):
    if "diagnostics" in page:
        return page["diagnostics"]
    return page["actions"], page["log"].errors if page["end"] != "crashes" else set()


def missing_functions(page):
    return page.get("previous_missing", set()).union(page.get("missing", ()))


def mac_texts(page):
    return page.get("previous_mac", set()).union(text for text in page.get("texts", ()) if MAC.search(text))


def merge_results(results, incoming):
    for name, page in incoming.items():
        if name in results:
            previous = results[name]
            page["previous_missing"] = missing_functions(previous)
            page["previous_mac"] = mac_texts(previous)
            actions, errors = diagnostics(previous)
            current_actions, current_errors = diagnostics(page)
            page["diagnostics"] = actions | current_actions, set(sorted(errors | current_errors)[:PageLog.limit])
        results[name] = page


def row(page, header, source, code, locate=None, needed=None):
    actions, errors = diagnostics(page)
    places = {name: (locate or code.place)(name)[0] for name in missing_functions(page)}
    given = sorted(name for name, place in places.items() if place == "caller")
    return reason(page, header, source, code, needed), shows(page), sorted(set(places) - set(given)), given, sorted(actions), sorted(errors)


def cell(text):
    escaped = str(text).replace("\\", "\\\\").replace("|", "\\|")
    return re.sub(r"\r\n?|\n", " ", escaped)


def names(items):
    return ", ".join(f"`{item}`" for item in items)


def some(items):
    return f"{len(items)}: {names(sorted(items)[:8])}{' …' if len(items) > 8 else ''}"


def table(pages, sources, runs, facts, code):
    missing_names = {name for results in runs.values() for page in pages for name in missing_functions(results[page])}
    libraries = Counter(name.partition(".")[0] for name in missing_names)
    candidates = {}

    @cache
    def locate(function):
        return code.place(function, candidates if libraries[function.partition(".")[0]] > 1 else None)

    lines, counts, functions, absent = [], {theme: Counter() for theme in runs}, defaultdict(set), defaultdict(set)
    separate, mac = False, defaultdict(set)
    for name, header in pages.items():
        source = sources.get(name, "")
        needed = cache(lambda header=header, source=source: code.natives(header, source))
        rows = {theme: row(results[name], header, source, code, locate, needed) for theme, results in runs.items()}
        for text in {text for results in runs.values() for text in mac_texts(results[name])}:
            mac[text].add(name)
        same = len({repr(value) for value in rows.values()}) == 1
        separate |= not same
        for index, (theme, (opened, shown, missing, given, actions, errors)) in enumerate(rows.items()):
            if not same or index == 0:
                lines.append(f"| `{name}`{'' if same else ' (' + theme + ')'} | {cell(opened)} | {cell(shown)} | {names(missing)} | {names(given)} | {names(actions)} | {cell('; '.join(errors))} |")
            count = counts[theme]
            count[opened.split(":")[0]] += 1
            if opened == "yes":
                count["empty"] += shown.startswith("**empty**")
                count["part"] += shown == "empty without its caller"
                count["missing"] += bool(missing)
            for function in missing:
                functions[function].add(name)
            if opened.startswith("no: `") and opened.endswith("` is not in the program"):
                absent[opened.split("`")[1]].add(name)
    outside, empty, idle, actions = code.unset()
    where = {"mac": "only in the Mac app: `{}`", "package": "`{}`, which this program doesn't link", "nowhere": "nowhere"}
    summaries = counts.items() if separate else [(" and ".join(runs), next(iter(counts.values())))]
    head = []
    for theme, count in summaries:
        incomplete = f", {count['incomplete']} incomplete" if count['incomplete'] else ""
        head += [f"{len(pages)} pages, by {theme}: {count['yes']} opened, {count['no']} not opened, {count['crashes']} crashed, {count['hangs']} hung{incomplete}. "
                 f"Of the opened ones {count['missing']} call functions that are not available, {count['empty']} are empty although they ask for data, and {count['part']} are parts that show nothing without their caller.", ""]
    head += ["| Library that is not in the program | Its pages |", "|---|---|"]
    head += [f"| `{library}` | {some(used)} |" for library, used in sorted(absent.items(), key=lambda item: (-len(item[1]), item[0]))]
    head += ["", "| Function that is not available | Where it is | Pages |", "|---|---|---|"]
    for function, used in sorted(functions.items(), key=lambda item: (-len(item[1]), item[0])):
        place, file = locate(function)
        head.append(f"| `{function}` | {where[place].format(file)} | {some(used)} |")
    if sys.platform != "darwin":
        head += ["", "| Text that speaks of the Mac | Its pages |", "|---|---|"]
        head += [f"| {cell(text)} | {some(used)} |" for text, used in sorted(mac.items())]
    head += ["", "| The program as a whole | |", "|---|---|",
             f"| Said at the start | {cell('; '.join(facts.get('start', [])))} |",
             f"| Actions of `navigate.*` that only show a message | {names(sorted(facts.get('unavailable', [])))} |",
             f"| Hooks and direct assignments found only in the Mac app | {names(outside)} |",
             f"| Hooks set to an empty placeholder | {names(empty)} |",
             f"| Account hooks that nobody sets | {names(idle)} |",
             f"| App actions that nobody registers | {names(sorted(actions - set(facts.get('actions', []))))} |", ""]
    return "\n".join(head + ["| Page | Opened | Shows | Not available | Its caller gives | Asked for in vain | Errors in the log |", "|---|---|---|---|---|---|---|"] + lines) + "\n"


def save(path, text):
    try:
        path.write_text(text, encoding="utf-8", newline="\n")
    except OSError as error:
        sys.exit(f"Cannot write the report to {path}: {error.strerror or error}")


def answer(result, *, discovery=False):
    if result["end"] != "opened":
        return result["end"]
    if result["actions"]:
        return "unanswered " + ", ".join(sorted(result["actions"]))
    if result["log"].error:
        return "error " + result["log"].error
    if discovery and result.get("controls"):
        return None
    response = result.get("answer", "incomplete")
    return result["effect"] if "effect" in result and response in ("nothing", "already selected", "already focused", "changed", "focus changed") else response


def clicks(program, pages, jobs, limit, interrupted=None, conflicts=None):
    wanted = {theme: [page | {"click": []} for page in pages] for theme in ("day", "night")}
    answers = defaultdict(dict)
    failures, retried = set(), set()
    for screen, conflict in (conflicts or {}).items():
        answers[(screen,)] = dict.fromkeys(wanted, "unavailable: " + conflict)
    with ThreadPoolExecutor(jobs) as pool:
        while wanted:
            parts = [pool.submit(Program(program, theme, batch[i::jobs], limit, interrupted).run)
                     for theme, batch in wanted.items() for i in range(min(jobs, len(batch)))]
            wanted = defaultdict(list)
            for part in parts:
                run = part.result()
                for page in run.pages:
                    path = page["click"]
                    key = (page["id"], *path)
                    result = run.results[key]
                    controls = result.get("controls", [])
                    failure = run.click_failures.get(key)
                    if result["end"] in ("crashes", "hangs"):
                        failure = failure or result["end"]
                    response = failure or answer(result, discovery=not path)
                    visit = (key, run.theme)
                    if (response == "unavailable" or not path and response == "no controls") and visit not in retried:
                        retried.add(visit)
                        wanted[run.theme].append(page)
                        continue
                    if response is not None and visit not in failures:
                        answers[key][run.theme] = response
                        if failure:
                            failures.add(visit)
                    if controls and len(path) < 2:
                        wanted[run.theme].extend(page | {"click": path + [name]} for name in controls)

    rows = []
    for (page, *path), results in sorted(answers.items()):
        control = " > ".join(path) or "-"
        if results.get("day") == results.get("night"):
            rows.append((page, control, results["day"]))
        else:
            rows.extend((f"{page} ({theme})", control, value) for theme, value in sorted(results.items()))
    return "Page\tControl\tAnswer\n" + "".join("\t".join(" ".join(field.split()) for field in row) + "\n" for row in rows)


def default_program():
    folder = PACKAGE / ".build"
    if platform.system() != "Windows":
        return folder / "debug/Telegram"
    program = folder / "debug/Telegram.exe"
    if program.is_file():
        return program
    architectures = {"amd64": "x86_64", "x86_64": "x86_64", "arm64": "aarch64", "aarch64": "aarch64"}
    machine = architectures.get(platform.machine().lower())
    candidates = [(file, file.parents[1].name.split("-")[0])
                  for file in folder.glob("*-windows-msvc/debug/Telegram.exe") if file.is_file()]
    candidates += [(file, file.parent.name.removeprefix("Debug-windows-"))
                   for file in folder.glob("out/Products/Debug-windows-*/Telegram.exe") if file.is_file()]
    if len(candidates) == 1 and machine and architectures.get(candidates[0][1].lower()) == machine:
        return candidates[0][0]
    sys.exit(f"No unique Debug Telegram.exe for this Windows architecture in {folder}. Pass --program with the path printed by build.py.")


def main():
    parser = argparse.ArgumentParser(description="Opens every page of Telegram for Linux or Windows with the sample account and writes a table of what doesn't answer.")
    parser.add_argument("--program", type=Path, help="the Debug program that build.py made")
    parser.add_argument("--output", type=Path, help="the file for the table (default: the terminal)")
    parser.add_argument("--limit", type=float, default=30, help="seconds until a page counts as hanging")
    parser.add_argument("--jobs", type=int, default=4, help="concurrent programs per appearance, or in total with --click")
    parser.add_argument("--only", nargs="+", metavar="PAGE", help="open only these pages")
    parser.add_argument("--click", action="store_true", help="press visible controls and first-level menu items by day and night in the sample account")
    parser.add_argument("--fail-on-crash-or-hang", action="store_true", help="exit with status 1 after the report if a page or a worker between pages crashed or hung")
    options = parser.parse_args()
    if options.jobs < 1:
        parser.error("--jobs must be positive")
    if not 0 < options.limit <= threading.TIMEOUT_MAX:
        parser.error(f"--limit must be positive and at most {threading.TIMEOUT_MAX} seconds")
    if options.output:
        try:
            output = options.output.resolve()
            if not output.parent.is_dir():
                sys.exit(f"There is no folder for the output file: {output.parent}.")
            if output.is_dir():
                sys.exit(f"The output path is a folder: {output}.")
            writable = (os.access(output, os.W_OK) if output.exists() else
                        os.access(output.parent, os.W_OK | os.X_OK))
            if not writable:
                sys.exit(f"Cannot write the report to {output}.")
        except (OSError, RuntimeError) as error:
            sys.exit(f"Cannot check the output path {options.output}: {error}")
    program = (options.program or default_program()).resolve()
    if not program.parent.is_dir():
        sys.exit(f"There is no folder beside the program: {program.parent}. Pass --program with the path printed by build.py.")
    pages, conflicts = registry(program.parent)
    if options.only:
        selected = set(options.only)
        unknown = sorted(selected - pages.keys())
        if unknown:
            parser.error(f"unknown page: {', '.join(unknown)}")
        pages = {name: page for name, page in pages.items() if name in selected}
    if not pages:
        sys.exit("There are no pages beside the program")
    conflicts = {name: conflicts[name] for name in pages if name in conflicts}
    for name, conflict in conflicts.items():
        print(f"{name}: {conflict}. Rebuild in a clean folder and pass --program.", file=sys.stderr)
    sources = {name: file.read_text(encoding="utf-8") for name, file in documents().items() if name in pages and name not in conflicts}
    wanted = [request(page, sources.get(name, "")) for name, page in pages.items() if name not in conflicts]
    if not wanted:
        sys.exit(1)
    interrupted = threading.Event()
    if options.click:
        text = clicks(program, wanted, options.jobs, options.limit, interrupted, conflicts)
    else:
        runs = {theme: {name: {"end": "refused", "registry": conflict, "log": PageLog(), "actions": set()} for name, conflict in conflicts.items()}
                for theme in ("day", "night")}
        facts = {}
        for _ in range(3):
            jobs = min(options.jobs, len(wanted))
            with ThreadPoolExecutor(jobs * len(runs)) as pool:
                started = {theme: [pool.submit(Program(program, theme, wanted[part::jobs], options.limit, interrupted).run) for part in range(jobs)] for theme in runs}
            for theme, parts in started.items():
                for part in parts:
                    run = part.result()
                    merge_results(runs[theme], run.results)
                    merge_facts(facts, run.facts)
            wanted = [page for page in wanted if differs(*(results[page["id"]] for results in runs.values()))]
            if not wanted:
                break
        text = table(pages, sources, runs, facts, Code())
    if options.output:
        save(options.output, text)
    else:
        sys.stdout.reconfigure(encoding="utf-8")
        print(text, end="")
    if conflicts or (options.fail_on_crash_or_hang and interrupted.is_set()):
        sys.exit(1)


if __name__ == "__main__":
    main()
