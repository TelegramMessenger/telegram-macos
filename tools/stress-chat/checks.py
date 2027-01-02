import json
import platform
import subprocess
import tempfile
import time
from pathlib import Path

import launcher
import live
from live import Failure, require


COUNT = 131
LAST = f"Probe {COUNT}"


def history():
    rows = [dict(kind="text", text=f"Probe {i}", author=0, reactions=1) for i in range(1, COUNT + 1)]
    for number, kind in [(125, "stickers"), (127, "videos"), (129, "photos")]:
        rows[number - 1].update(kind=kind)
    rows[124].update(style="animated", text="")
    for i in (122, 123, 124):
        rows[i - 1].update(kind="plain", author=1 - i % 2)
    return rows


LAB = "f8597704992"
CHANNEL = "cp8597704993.8597704993.-1"
SAVED = "cp7770001.7770001.-1"


def row(p, text):
    found = p.messages(text)
    require(len(found) == 1, f"{text!r} in {len(found)} rows")
    return found[0]


def continuous(p):
    require(p.rows, "empty history")
    for a, b in zip(p.rows, p.rows[1:]):
        require(abs(b.frame[1] - a.bottom) <= 1, f"gap or overlap at {a.id} / {b.id}")
    for r in p.rows:
        if r.bottom <= 16:
            continue
        require(any(e.text or e.kind in ("image", "media") for e in p.children(r)), f"blank row {r.id}")


def settled(p):
    field = p.find("composer.bounds")
    return field and p.rows and -1 <= field.frame[1] - p.rows[-1].bottom <= 16 and abs(p.meta.get("offset", 0)) < 2


def bottom(p):
    continuous(p)
    field = p.need("composer.bounds")
    gap = field.frame[1] - p.rows[-1].bottom
    require(-1 <= gap <= 16, f"history to field gap {gap:g} pt")
    offset = p.meta.get("offset", 0)
    require(abs(offset) < 2, f"offset {offset} pt")


def opened(d):
    p = d.page
    require(p.need("title|title").text == "Stress Lab", "wrong chat")
    require(row(p, LAST) == p.rows[-1], "last probe is not at the end")
    require(p.rows[0].frame[1] < 85, "blank space at top")
    bottom(p)
    p.need("editable-content")


def scroll(d):
    first = min(d.page.markers())
    oldest = first
    for i in range(5):
        d.scroll(2100)
        p = d.expect(lambda p: p.markers() and min(p.markers()) < oldest, f"stalled above Probe {oldest}", 4 if i == 0 else 2)
        continuous(p)
        oldest = min(p.markers())
        if i >= 2 and first - oldest >= 60:
            break
    require(first - oldest >= 60, f"only {first - oldest} older messages loaded")
    d.scroll(-14000)
    p = d.read(lambda p: settled(p) and p.messages(LAST) == [p.rows[-1]], 3)
    require(p.rows and p.messages(LAST) == [p.rows[-1]], "wrong last row on return")
    bottom(p)


def station_one_label(p, sender):
    return next((e for e in p.children(sender) if e.id.startswith("senderName-") and e.text == "Station 1"), None)


def hosted(d):
    p = d.page
    field = p.need("chat.input.text")
    editor = p.need("editable-content")
    require(editor.page != field.page and editor.bottom <= field.bottom + 1, "editor is outside its host")
    tabs = p.need("tabs")
    children = p.children(tabs)
    require(sum(e.id.startswith("tabs.item.") for e in children) >= 4 and sum(e.kind == "media" for e in children) >= 4,
            "missing tab items or hosted tab icons")
    d.scroll(610)
    p = d.expect(lambda p: 124 in p.markers(), "sticker and sender did not scroll into view", 4)
    lo, hi = row(p, "Probe 124"), row(p, "Probe 126")
    stickers = [r for r in p.rows if lo.bottom <= r.frame[1] < hi.frame[1]]
    require(any(e.kind == "media" and e.frame[2] >= 80 for r in stickers for e in p.children(r)), "sticker host missing")
    sender = row(p, "Probe 123")
    name = station_one_label(p, sender)
    require(name, "sender name missing")
    x, y, w, _ = name.frame
    require(any(e.kind == "media" and 10 <= e.frame[2] <= 28 and abs(e.frame[0] - x - w) < 8
                and abs(e.frame[1] - y) < 6 for e in p.children(sender)), "sender status emoji missing")


def over_row(p, target):
    return target and (target.data.get("hovered") or any(e.data.get("hovered") for e in p.children(target)))


def context(d, text, action):
    p = d.page
    target = next(e for e in p.children(row(p, text)) if e.text == text)
    d.press(target, "menu")
    return d.expect(lambda p: p.label(action), f"no {action} menu item on {text}").label(action)


def menu(d):
    item = context(d, LAST, "Reply")
    d.press(item, "hover")
    d.expect(lambda p: any(e.data.get("hovered") and e.text == "Reply" for e in p.shown), "Reply did not highlight")
    d.key("escape")
    d.expect(lambda p: not p.label("Reply") and p.messages(LAST), "menu remained over history")


def grow(d):
    field = "editable-content"
    initial = d.page.need(field).frame[3]
    d.press(field)
    d.type("Wrap the draft " * 16)
    p = d.expect(lambda p: p.find(field) and p.find(field).frame[3] > initial + 10, "field did not grow", 4)
    bottom(p)
    d.clear()
    p = d.expect(lambda p: p.find(field) and p.find(field).frame[3] == initial and not p.find("k7.send.tap"), "field did not shrink")
    bottom(p)


def compose(d, text):
    d.type(text)
    d.expect(lambda p: p.find("k7.send.tap"), f"no send button after typing {text}", 3)
    d.submit()


def landed(d, matches, description):
    p = d.expect(matches, f"no outgoing {description} row", 3)
    rows = matches(p)
    require(len(rows) == 1 and rows[0] == p.rows[-1], f"{description} did not appear once at the end")
    key = rows[0].id[1:]
    rise = p.meta.get("flights", {}).get(key, [])
    d.wait(0.75)
    p = d.read(settled)
    rows = matches(p)
    require(len(rows) == 1 and rows[0] == p.rows[-1], f"{description} missing or duplicated after landing")
    bottom(p)
    if description == "photo":
        require(not p.messages("photo.jpg"), "photo.jpg landed as a file instead of a photo")
    d.lab_tail = matches
    if d.native:
        require(len(rise) > 2 and rise[0] > 1 and abs(rise[-1]) < 1 and min(rise) < rise[0] / 2,
                f"{description} landed once, no field-to-row flight for m{key}")
    return rows[0]


def send_text(d):
    compose(d, "plain")
    landed(d, lambda p: p.messages("plain"), "text")


def reply(d):
    if d.native:
        d.press(row(d.page, LAST), "double")
    else:
        item = context(d, LAST, "Reply")
        d.press(item, "hover")

        def ready(p):
            target = p.find(item.id)
            return (target and target.text == "Reply" and target.data.get("role") == "menuItem"
                    and target.data.get("tappable") and over_row(p, target))

        d.expect(ready, "pointer did not reach the Reply menu item")
        d.press(item.id)
    d.expect(lambda p: p.find("accessory.panel") and LAST in p.find("accessory.panel").text,
             "reply accessory did not show the selected message")
    compose(d, "response")
    r = landed(d, lambda p: p.messages("response"), "reply")
    require(any(LAST in e.text for e in d.page.children(r)), "sent row lacks the quoted message")


def media_rows(p, kind):
    def media(r):
        for e in p.children(r):
            w, h = e.frame[2:]
            if kind == "sticker" and e.kind == "media" and w >= 80 and abs(w - h) <= 1:
                return True
            if kind == "photo" and e.kind == "image" and w >= 120 and h >= 90 and w / h > 1.45:
                return True
    last_seed = max((i for i, r in enumerate(p.rows) if any(e.text.startswith("Probe ") for e in p.children(r))), default=-1)
    return [r for r in p.rows[last_seed + 1:] if media(r)]


def send_photo(d):
    d.photo()
    p = d.expect(lambda p: p.find("sendButton") or media_rows(p, "photo"), "no photo preview or sent photo", 4)
    if p.find("sendButton"):
        d.press("sendButton")
    landed(d, lambda p: media_rows(p, "photo") or p.messages("photo.jpg"), "photo")


def picker(p):
    return next((e for e in p.shown if e.id == "tabs" and e.kind == "segments"), None)


def send_sticker(d):
    chat = d.page.need("history")
    right = chat.frame[0] + chat.frame[2]
    cell = "cell.saved.8810001"

    def ready(p):
        tabs = p.find(cell) or picker(p)
        return tabs and tabs.frame[0] + tabs.frame[2] <= right

    d.press("k3.tap.entertainments")
    p = d.expect(ready, "no sticker picker", 6)
    if not p.find(cell):
        d.press(picker(p))
        d.expect(lambda p: p.find(cell), "saved sticker missing", 4)
    d.wait(.5)
    d.expect(lambda p: p.find(cell), "saved sticker disappeared")
    d.press(cell)
    landed(d, lambda p: media_rows(p, "sticker"), "sticker")


def gallery(p):
    return any(s.get("screen", "").startswith("gallery.") for s in p.meta["loom"]) or any(
        e.id in ("captionBox", "gallery", "galleryControls", "galleryItem", "galleryPager") for e in p.shown)


def view_media(d, kind, number):
    p = d.page
    target = row(p, f"Probe {number}")
    items = [e for e in p.children(target) if e.kind in ("media", "image") and e.frame[2] > 100 and 1.7 < e.frame[2] / e.frame[3] < 1.85]
    require(items, f"no {kind} attachment")
    before = p.markers()
    d.press(items[-1])
    d.wait(.9)
    until = time.monotonic() + 3
    while True:
        view = d.viewer()
        if view and not d.native and view.find("navigation") and not view.find("captionScroll"):
            if bar := view.find("background"):
                d.press(bar, "hover")
        if view and gallery(view):
            caption = view.find("captionScroll")
            correct = caption and any(e.text == f"Probe {number}" for e in view.children(caption))
            if correct or time.monotonic() >= until:
                break
        else:
            require(time.monotonic() < until, f"no {kind} gallery")
        d.wait(.15)
    d.close_viewer()
    until = time.monotonic() + 3
    while True:
        view = d.viewer()
        if not view or not gallery(view):
            break
        require(time.monotonic() < until, f"{kind} gallery stayed open")
        d.wait(.15)
    require(correct, f"{kind} gallery did not show Probe {number}")
    p = d.expect(lambda p: p.markers() == before, f"{kind} did not return to the same messages")
    bottom(p)


def select(d, targets):
    if d.native:
        d.dev("open", "select")
        d.press(row(d.page, targets[0]))
    else:
        d.press(context(d, targets[0], "Select"))
    for i, text in enumerate(targets, 1):
        if i > 1:
            d.press(row(d.page, text))
        d.expect(lambda p: p.label(f"{i} messages? selected"), f"selection count did not reach {i}")


def selection_action(p, name):
    button = next((e for e in p.shown if e.id.endswith("." + name.lower()) and e.text == name), None)
    require(button, f"selection has no {name} action")
    return button


def forward(d):
    select(d, [LAST])
    d.press(selection_action(d.page, "Forward"))
    d.expect(lambda p: p.find("peer:7770001"), "Saved Messages missing from share sheet")
    d.press("peer:7770001")
    d.expect(lambda p: p.find(SAVED) and not p.find("peer:7770001"), "forward did not reach Saved Messages", 5)
    d.press(SAVED)

    def forwarded(p):
        title = p.find("title|title")
        return (title and title.text == "Saved Messages" and p.markers() == [COUNT]
                and p.messages(LAST) == [p.rows[-1]] and station_one_label(p, p.rows[-1]))

    d.expect(forwarded, f"missing forward of {LAST} from Station 1 in Saved Messages")


def deleted(p, targets):
    return (not p.find("primary") and not p.label(r"\d+ messages? selected")
            and not any(p.messages(t) for t in targets) and p.messages(LAST) and settled(p))


def delete(d, targets):
    lab_tail = getattr(d, "lab_tail", lambda p: p.messages(LAST))
    if not lab_tail(d.page):
        lab_tail = None
    for text in targets:
        d.type(text)
        d.submit()
    p = d.expect(lambda p: all(p.messages(text) for text in targets) and settled(p),
                 "outgoing rows did not settle before selection", 6)
    neighbors = set(p.markers())
    if not d.native:
        d.wait(.45)
        d.read()
    direct = not d.native and len(targets) == 1
    if not direct:
        select(d, targets)
    count = f"{len(targets)} messages? selected"
    for button in ("secondary", "primary"):
        action = context(d, targets[0], "Delete") if direct else selection_action(d.page, "Delete")
        d.press(action)
        p = d.expect(lambda p: p.find("primary") and p.find("secondary") and p.label("Cancel"), "missing deletion alert")
        require(any("Delete" in e.text for e in [p.need("primary"), *p.children(p.need("primary"))]), "unexpected alert")
        require(any(e.text == "Cancel" for e in [p.need("secondary"), *p.children(p.need("secondary"))]), "missing Cancel button")
        d.wait(.3)
        d.press(button)
        if button == "secondary":
            p = d.expect(lambda p: not p.find("primary") and (direct or p.label(count)), "Cancel lost the selection")
            for text in targets:
                row(p, text)
    p = d.expect(lambda p: deleted(p, targets), "Delete did not remove exactly the selection", 3)
    bottom(p)
    d.wait(.3)
    p = d.read()
    verify_deletion(p, targets, neighbors, lab_tail)


def verify_deletion(p, targets, neighbors, lab_tail):
    require(not any(p.messages(t) for t in targets), "deleted rows returned")
    require(neighbors.issubset(p.markers()), "Delete removed a neighboring probe")
    row(p, LAST)
    if lab_tail:
        require(lab_tail(p) == [p.rows[-1]], "Delete did not restore the previous last row")


def switch(d):
    probe = getattr(d, "channel_probe", LAST)
    lab_tail = getattr(d, "lab_tail", lambda p: p.messages(probe))

    def ready(p):
        header = p.find("title|title")
        if not header or header.text != title or not p.rows or len({r.page for r in p.rows}) != 1:
            return False
        last = p.rows[-1]
        comments = any(e.id.startswith("comments-") for e in p.children(last))
        if name == CHANNEL:
            return comments and p.label("Mute|Unmute") and p.messages(probe) == [last]
        return not comments and p.find("editable-content") and settled(p) and lab_tail(p) == [last]

    for step, (name, title) in enumerate([(CHANNEL, "Stress Channel"), (LAB, "Stress Lab")] * 2):
        if d.page.find("header-back"):
            d.press("header-back")
            if d.read(lambda p: not p.find("header-back")).find("header-back"):
                d.press("header-back")
            d.expect(lambda p: not p.find("header-back") and p.find(name), "could not return from topics")
            if d.native:
                d.wait(.3)
            else:
                d.press(name, "hover")
                d.expect(lambda p: over_row(p, p.find(name)), f"pointer did not reach {title} after closing topics")
        d.press(name)
        d.expect(ready, f"did not switch to {title} with its latest message", 3)
        if step == 1:
            d.read(lambda p: p.find("header-forum") and p.find("header-back"))
    bottom(d.expect(ready, "Stress Lab history changed after switching back"))


def theme(d):
    def dark(p):
        history = p.find("history")
        if history is None:
            return None
        value = p.meta.get("dark", p.meta["loom"][history.page].get("dark"))
        return value if isinstance(value, bool) else None
    initial = dark(d.page)
    require(initial is not None, "missing history theme")
    expected = not initial
    d.press(d.page.label("Settings"), "menu")
    item = "Disable Dark Mode" if initial else "Enable Dark Mode"
    p = d.expect(lambda p: p.label(item), f"{item} menu item missing")
    d.press(p.label(item))
    p = d.read(lambda p: p.find("primary") or dark(p) is expected, 3)
    if p.find("modal.title") and p.find("modal.title").text == "Night Mode" and p.label("Disable"):
        d.press(p.label("Disable"))
    p = d.expect(lambda p: p.rows and dark(p) is expected, "history did not change theme", 4)
    bottom(p)


def resize(d):
    width = d.page.need("history").frame[2]
    frames = d.resize()
    if d.native:
        resized = [f for f in frames if abs(f["bounds"][2] - width) > 10]
        require(resized and all(f.get("rows") for f in resized), "empty or missing resized history")
        p = d.read(settled)
    else:
        p = d.expect(lambda p: p.find("history") and abs(p.find("history").frame[2] - width) > 10, "history width unchanged")
    bottom(p)
    row(p, LAST)


def arrivals(d):
    d.type("stay")
    p = d.expect(lambda p: p.find("k7.send.tap"), "draft missing")
    before = set(p.markers())
    gate = d.home / "arrivals"
    gate.touch()
    try:
        d.expect(lambda p: 1 in p.markers() and 1 not in before and p.find("k7.send.tap"), "no arrival while drafting", 7)
    finally:
        gate.unlink(missing_ok=True)
    p = d.read(settled, 2)
    row(p, "Probe 1")
    d.channel_probe = f"Probe {p.markers()[-1]}"
    bottom(p)
    compose(d, "safe")
    p = d.expect(lambda p: p.messages("staysafe") and settled(p), "incoming message disrupted typing", 4)
    row(p, "staysafe")
    bottom(p)
    d.lab_tail = lambda p: p.messages("staysafe")


CASES = {
    "open": opened, "scroll": scroll, "hosted": hosted, "photo": lambda d: view_media(d, "photo", 129),
    "video": lambda d: view_media(d, "video", 127), "menu": menu, "grow": grow, "resize": resize,
    "arrivals": arrivals, "delete": lambda d: delete(d, ["erase"]), "delete-many": lambda d: delete(d, ["first", "second"]),
    "forward": forward, "reply": reply, "text": send_text, "send-photo": send_photo, "sticker": send_sticker,
    "theme": theme, "switch": switch,
}


def recover(d):
    p = d.read()
    if p.find("primary"):
        d.press("secondary")
        p = d.read(lambda p: not p.find("primary"))
    if p.find("peer:7770001") and p.find("dismiss"):
        d.press("dismiss")
        p = d.read(lambda p: not p.find("peer:7770001"))
    if gallery(p) or any(e.data.get("hovered") and e.data.get("role") == "menuItem" for e in p.shown):
        d.key("escape")
        p = d.read()
    if p.find("accessory.dismiss"):
        d.press("accessory.dismiss")
        p = d.read(lambda p: not p.find("accessory.box"))
    if p.label(r"\d+ messages? selected"):
        if p.label("Done"):
            d.press(p.label("Done"))
        else:
            d.key("escape")
        p = d.read(lambda p: not p.label(r"\d+ messages? selected"))
    if picker(p) and p.find("k3.tap.entertainments"):
        d.press("k3.tap.entertainments")
        p = d.read(lambda p: not picker(p), 3)
    if not p.find("title|title") or p.find("title|title").text != "Stress Lab":
        if p.find("header-back"):
            d.press("header-back")
            p = d.read()
        d.press(LAB)
        p = d.read(lambda p: p.find("editable-content") and p.rows, 4)
    if p.find("header-back"):
        d.press("header-back")
        p = d.read(lambda p: not p.find("header-back"))
    if p.find("sendButton") and p.find("closeButton"):
        d.press("closeButton")
        p = d.read(lambda p: not p.find("sendButton"))
    if p.find("history") and not p.messages(LAST) and p.find("nav.scroller"):
        d.scroll(-14000)
        p = d.read(lambda p: p.messages(LAST) and settled(p), 3)
    if p.find("k7.send.tap"):
        d.clear()
        d.read(lambda p: not p.find("k7.send.tap"))
    if d.name in ("arrivals", "delete", "delete-many", "text") and d.page.find("editable-content"):
        d.press("editable-content")


def run(args):
    chosen = args.only or list(CASES)
    unknown = set(chosen).difference(CASES)
    if unknown:
        raise ValueError(f"Unknown check: {', '.join(sorted(unknown))}. Choose from {', '.join(CASES)}")
    if args.channel or args.without or args.hard or args.rate is not None:
        raise ValueError("check uses its own two histories and starts incoming updates during arrivals")
    args.count = COUNT
    app = launcher.application(args.app)
    native = launcher.MAC and app.suffix == ".app" and "gpui" not in app.name.lower()
    out = (args.output or launcher.CACHE / "checks" / time.strftime("%Y%m%d-%H%M%S")).resolve()
    out.mkdir(parents=True, exist_ok=True)
    d = (live.Mac if native else live.Desktop)(args, out)
    started = time.monotonic()
    end = started + 175
    results = []
    startup_error = None
    print(f"Live checks · {out}", flush=True)
    try:
        try:
            d.deadline = min(end, started + 100)
            d.start(1 if "arrivals" in chosen else 0, history())
            def ready(p):
                return (p.messages(LAST) and p.find("editable-content") and p.find("tabs")
                        and not p.find("qr-airplane") and settled(p))
            d.expect(ready, "startup not ready: missing settled history or chat controls", 18)
            d.wait(1)
            d.expect(ready, "startup not ready after settling: history or chat controls changed", 3)
        except (Failure, ValueError, OSError, subprocess.SubprocessError) as error:
            startup_error = " ".join(str(error).split())[:320] or type(error).__name__
            raise
        print(f"Ready in {time.monotonic() - started:.1f}s", flush=True)
        reset = False
        for name, check in CASES.items():
            if name not in chosen:
                continue
            now = time.monotonic()
            d.name = name
            d.deadline = min(end, now + 17)
            result = dict(name=name, error="", picture="")
            d.action = "inspect"
            try:
                d.remaining()
                if reset:
                    recover(d)
                reset = name in ("hosted", "forward", "sticker")
                check(d)
            except (Failure, ValueError, OSError, subprocess.SubprocessError) as error:
                reset = True
                message = "scenario deadline reached" if isinstance(error, subprocess.TimeoutExpired) else str(error).strip()
                if not message:
                    message = f"{type(error).__name__} during {d.action}"
                result["error"] = " ".join(message.split())[:320]
                result["lastAction"] = d.action
                d.deadline = min(end, now + 19)
                try:
                    d.remaining()
                    with tempfile.TemporaryDirectory(dir=out) as folder:
                        path = Path(folder) / (name + ".png")
                        d.evidence(path)
                        if path.is_file() and path.stat().st_size:
                            path.replace(out / path.name)
                            result["picture"] = path.name
                except (Failure, ValueError, OSError, subprocess.SubprocessError) as capture:
                    result["capture"] = str(capture)[:120]
            result["seconds"] = round(time.monotonic() - now, 2)
            result["page"] = d.page.summary()
            results.append(result)
            print(f"{name} {result['seconds']:.2f}s {result['error'] or 'PASS'} · {result['page']}", flush=True)
    finally:
        d.stop()
        elapsed = round(time.monotonic() - started, 2)
        report = dict(system=platform.system(), elapsed=elapsed, checks=results)
        if startup_error is not None:
            report["startupError"] = startup_error
        (out / "checks.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    passed = sum(not r["error"] for r in results)
    print(f"{passed}/{len(results)} passed in {elapsed}s")
    return int(passed != len(results))
