import json
import re
import shutil
import subprocess
import time
from contextlib import ExitStack
from dataclasses import dataclass

import fixtures
import launcher


class Failure(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Failure(message)


@dataclass
class Element:
    data: dict
    page: int
    origin: tuple

    @property
    def id(self):
        return self.data.get("id", "")

    @property
    def text(self):
        return self.data.get("text", "") or self.data.get("label", "")

    @property
    def kind(self):
        return self.data.get("kind", "")

    @property
    def frame(self):
        x, y, w, h = self.data["frame"]
        return x + self.origin[0], y + self.origin[1], w, h

    @property
    def bottom(self):
        _, y, _, h = self.frame
        return y + h

    @property
    def visible(self):
        return (self.data.get("visible", True) and not self.data.get("offscreen")
                and self.frame[2] > 0 and self.frame[3] > 0)

    def inside(self, other):
        return self.page == other.page and self.data.get("path", "").startswith(other.data.get("path", "") + ".")


class Page:
    def __init__(self, raw):
        self.elements = []
        self.meta = raw if isinstance(raw, dict) else {}
        for i, screen in enumerate(raw["loom"]):
            self.add(screen["elements"], i, screen.get("origin", (0, 0)))
        self.shown = [e for e in self.elements if e.visible]
        self.rows = [e for e in self.shown if re.fullmatch(r"m[0-9]+", e.id) and e.kind != "spacer"]
        self.rows.sort(key=lambda e: e.frame[1])

    def add(self, items, page, origin):
        self.elements.extend(Element(r, page, origin) for r in items if len(r.get("frame", [])) == 4)

    def find(self, name):
        return next((e for e in reversed(self.shown) if e.id == name), None)

    def need(self, name):
        item = self.find(name)
        require(item, f"no visible #{name}")
        return item

    def label(self, pattern):
        for e in reversed(self.shown):
            if re.fullmatch(pattern, e.text, re.I):
                if e.id:
                    return e
                parents = [p for p in self.shown if p.id and e.inside(p)]
                return max(parents, key=lambda p: len(p.data["path"]), default=e)

    def children(self, row):
        return [e for e in self.shown if e.inside(row)]

    def messages(self, text):
        return [r for r in self.rows if any(e.text == text for e in self.children(r))]

    def markers(self):
        return [int(e.text.split()[-1]) for r in self.rows for e in self.children(r) if re.fullmatch(r"Probe [0-9]+", e.text)]

    def summary(self):
        return f"{len(self.rows)} visible rows, probes {self.markers()}, offset {self.meta.get('offset', '?')}"


class Driver:
    native = False

    def __init__(self, args, out):
        self.args = args
        self.out = out
        self.page = None
        self.deadline = time.monotonic() + 18
        self.name = "start"

    def remaining(self):
        left = self.deadline - time.monotonic()
        require(left > 0, "scenario deadline reached")
        return left

    def wait(self, seconds):
        time.sleep(min(seconds, self.remaining()))

    def read(self, predicate=None, seconds=1.5):
        until = time.monotonic() + seconds
        while True:
            self.page = Page(self.tree())
            if not predicate or predicate(self.page) or time.monotonic() >= until:
                return self.page
            self.wait(0.08)

    def press(self, target, gesture="press"):
        element = self.page.need(target) if isinstance(target, str) else target
        require(element and element.visible and not element.data.get("disabled"), f"unavailable {gesture} target")
        self.action = f"{gesture} {element.id or element.text or element.kind}"
        self.pointer(element, gesture)

    def key(self, key):
        self.action = f"key {key}"
        self.event("key", key)

    def expect(self, predicate, message, seconds=2):
        page = self.read(predicate, seconds)
        require(predicate(page), message)
        return page

    def resize(self):
        self.press("handle", "resize")
        return []

    def viewer(self):
        return self.read()

    def close_viewer(self):
        self.key("escape")

    def clear(self):
        self.key("ctrl-a")
        self.key("backspace")

    def submit(self):
        self.key("enter")

    def type(self, text):
        self.action = "type"
        self.event("type", text)


class Mac(Driver):
    native = True

    def start(self, rate, rows):
        self.session = ExitStack()
        self.session.enter_context(launcher.session(self.args, rate, rows))
        self.home = launcher.session_home()

    def stop(self):
        if hasattr(self, "session"):
            self.session.close()

    def dev(self, *cmd):
        return launcher.dev(*cmd, timeout=self.remaining())

    def tree(self):
        return self.dev("tree", "--limit", 1000, "--tokens", 40000)

    def pointer(self, element, gesture):
        flags = {"press": ["--drag"], "menu": ["--right", "--drag"], "hover": ["--hover"], "double": ["--drag", "--count", 2]}
        unique = element.id and sum(e.id == element.id for e in self.page.shown) == 1
        target = ["--id", element.id] if unique else ["--node", element.page, element.data["path"], element.kind, element.text]
        self.dev("click", *target, *flags[gesture])

    def event(self, *args):
        self.dev(*args)

    def scroll(self, amount):
        self.action = "scroll history"
        self.dev("scroll", "--id", "history", "--dy", amount)

    def clear(self):
        self.key("cmd+shift+up")
        self.key("backspace")

    def submit(self):
        self.key("return")

    def viewer(self):
        window = next((w for w in self.dev("windows")["windows"] if w["title"] == "Media Viewer"), None)
        if not window:
            return None
        self.window = window["id"]
        return Page(self.dev("tree", "--window", self.window))

    def close_viewer(self):
        self.dev("click", "--id", "background", "--window", self.window, "--drag")

    def resize(self):
        run = self.dev("fling", "--id", "history", "--sample", "--probe", "stress-resize", "--direction", "down",
                       "--velocity", 3900, "--finger", 950, "--settle", 180, "--hz", 120, "--decay", 0.995, "--stop", 670)
        require(not run.get("interrupted"), "resize gesture was interrupted")
        samples = run.get("samples", [])
        require(samples and all(len(v) > 8 and isinstance(v[8], dict)
                                and isinstance(v[8].get("bounds"), list) and len(v[8]["bounds"]) == 6
                                and isinstance(v[8].get("rows"), list) for v in samples),
                "resize has missing history telemetry")
        return [v[8] for v in samples]

    def photo(self):
        self.dev("open", "stress-photo")

    def evidence(self, path):
        viewer = self.name in ("photo", "video") and self.viewer()
        window = ["--window", self.window] if viewer else []
        self.dev("shot", *window, "-o", path)


class Desktop(Driver):
    process = None

    def start(self, rate, rows):
        fixtures.prepare(launcher.SEED, rows)
        profile, self.home, peer, env = launcher.isolated(self.args, rate)
        self.root = self.home / profile
        env.update(LOCALAPPDATA=str(self.home / "Local"), APPDATA=str(self.home / "Roaming"),
                   XDG_CACHE_HOME=str(self.home / "cache"), XDG_CONFIG_HOME=str(self.home / "config"),
                   XDG_DATA_HOME=str(self.home / "data"), HOME=str(self.home))
        for folder in ("Local", "Roaming", "cache", "config", "data"):
            (self.home / folder).mkdir()
        app = launcher.application(self.args.app)
        binary = app / "Contents/MacOS/Telegram" if app.suffix == ".app" else app
        command = launcher.desktop_command(binary, self.home, profile, peer, self.args.night)
        command.extend(["--size", "1040x760", "--scale", "1", "--shot", str(self.home / "end.png"), "--live-checks"])
        with (self.out / f"host-{rate}.log").open("wb") as log:
            self.process = subprocess.Popen(command, env=env, cwd=self.home, stdin=subprocess.DEVNULL,
                                            stdout=log, stderr=subprocess.STDOUT)
        self.pending = False
        while not launcher.opened(self.root, peer):
            self.tick()

    def stop(self):
        if self.process and self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=2)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        if hasattr(self, "home"):
            shutil.rmtree(self.home, ignore_errors=True)

    def tick(self):
        require(self.process.poll() is None, f"TelegramHost exited {self.process.returncode}")
        time.sleep(min(0.02, self.remaining()))

    def event(self, command, value="", target=None):
        x = y = 0
        if target:
            left, top, width, height = target.frame
            x, y = left + width / 2, top + height / 2
        step, result = self.root / "step", self.root / "result"
        if self.pending:
            while not result.exists():
                self.tick()
            result.unlink()
        temporary = self.root / "step.tmp"
        temporary.write_text(json.dumps([command, str(value), x, y]), encoding="utf-8")
        temporary.replace(step)
        self.pending = True
        while not result.exists():
            self.tick()
        data = result.read_bytes()
        result.unlink()
        self.pending = False
        return data

    def tree(self):
        return json.loads(self.event("tree"))

    def pointer(self, element, gesture):
        self.event(gesture, target=element)

    def scroll(self, amount):
        self.action = "scroll history"
        self.event("scroll", amount, self.page.need("history"))

    def photo(self):
        self.event("photo", target=self.page.need("dropzone"))

    def evidence(self, path):
        if self.page:
            page = self.page
            preferred = {"grow": "chat.input.text", "forward": "peer:7770001", "resize": "handle",
                         "sticker": "grid", "theme": "tabs", "menu": "menu.0", "send-photo": "sendButton"}
            view = page.find("primary") or page.find(preferred.get(self.name, "history")) or page.find("history")
            if not view:
                if not page.shown:
                    return
                view = page.shown[-1]
            data = self.event("shot", view.page)
            if data.startswith(b"\x89PNG"):
                path.write_bytes(data)
