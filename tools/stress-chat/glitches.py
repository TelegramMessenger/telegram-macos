import json
import re
import shutil
import statistics
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
from dataclasses import dataclass, field
from pathlib import Path
from typing import Optional

import launcher
import measure


@dataclass
class Row:
    id: int
    kind: str
    y: float
    height: float
    patch: bytes
    video: bool = False
    x: float = 0
    width: float = 0
    style: Optional[str] = None


@dataclass
class Frame:
    time: float
    image: str
    rows: dict
    pins: dict
    height: float
    tiles: dict = field(default_factory=dict)
    paced: bool = True
    pixels: bytes = b""
    bounds: tuple = ()
    gesture: str = ""
    offset: Optional[float] = None


def difference(a, b):
    if not a or not b or len(a) != len(b):
        return 0
    return sum(abs(x - y) for x, y in zip(a, b)) / len(a)


@dataclass
class RowGap:
    row: Row
    top_from_bottom: float
    before: str
    during: str
    time: float
    gesture: str

    def empty_in(self, frame):
        top = frame.height + frame.offset - self.top_from_bottom
        bottom = top + self.row.height
        if not 0 < top < bottom < frame.height:
            return False
        return all(min(bottom, row.y + row.height) - max(top, row.y) < 1 for row in frame.rows.values())

    def restored_in(self, frame):
        row = frame.rows[self.row.id]
        return (0 < row.y < frame.height - row.height
                and abs(frame.height + frame.offset - row.y - self.top_from_bottom) < 4
                and abs(row.height - self.row.height) < 1)


def bubble_follows(a, b, n, pin_motion, anchor_motion):
    row = a.rows.get(n)
    if not row or not row.width or not a.pixels or not b.pixels or a.bounds != b.bounds:
        return False
    left, top, _, height, win_w, win_h = a.bounds
    sx, sy = WIDTH / win_w, HEIGHT / win_h
    dx = round((left + row.x + 5) * sx)
    end = round((left + row.x + row.width - 5) * sx)
    pin, anchor = round(pin_motion * sy), round(anchor_motion * sy)
    low = max(0, round((top + 36) * sy)) - min(0, pin, anchor)
    high = min(HEIGHT, round((top + height - 36) * sy)) - max(0, pin, anchor)
    start = max(low, round((top + row.y - 8) * sy))
    stop = min(high, round((top + row.y + row.height + 8) * sy))
    if dx < 0 or end > WIDTH or end - dx < 10 or stop - start < 10:
        return False
    def crop(pixels, shift):
        return b"".join(pixels[y * WIDTH + dx:y * WIDTH + end:2] for y in range(start + shift, stop + shift, 2))
    old = crop(a.pixels, 0)
    return difference(old, crop(b.pixels, pin)) + 1 < 0.8 * difference(old, crop(b.pixels, anchor))


class Detector:
    animated = {"videos", "round", "gifs", "stickers", "custom"}
    pictures = animated | {"photos", "albums", "paid", "stories", "games"}

    def __init__(self):
        self.frames = []
        self.motion = {}
        self.findings = []
        self.reported = {}
        self.direction = 0
        self.empty = set()
        self.gaps = {}

    def check_gaps(self, a, b, c, flag):
        if None in (a.offset, b.offset, c.offset):
            self.gaps.clear()
            for n in sorted((a.rows.keys() & c.rows.keys()) - b.rows.keys()):
                before, after = a.rows[n], c.rows[n]
                if (min(before.y, after.y) > 0 and max(before.y, after.y) + before.height < b.height
                        and abs(before.y - after.y) < 4):
                    flag("blank row", before)
            return
        for n in sorted(a.rows.keys() - b.rows.keys()):
            row = a.rows[n]
            if 0 < row.y < a.height - row.height:
                top = a.height + a.offset - row.y
                self.gaps[n] = RowGap(row, top, a.image, b.image, b.time, b.gesture)
        for n, gap in list(self.gaps.items()):
            if not gap.empty_in(b):
                del self.gaps[n]
            elif n in c.rows:
                if gap.restored_in(c):
                    flag("blank row", gap.row, gap)
                del self.gaps[n]

    def add(self, frame, *, evidence_only=False):
        self.frames.append(frame)
        if len(self.frames) < 3:
            return
        a, b, c = self.frames
        self.frames.pop(0)
        if not b.rows and not a.rows:
            return
        central = min((b.rows or a.rows).values(), key=lambda row: abs(row.y + row.height / 2 - b.height / 2))

        def flag(name, row=central, gap=None):
            key = (name, row.id)
            time = gap.time if gap else b.time
            if time - self.reported.get(key, -10) < 0.3:
                return
            self.reported[key] = time
            self.findings.append(dict(fault=name, time=round(time, 4), id=row.id, kind=row.kind,
                                      gesture=gap.gesture if gap else b.gesture,
                                      images=[gap.before, gap.during, c.image] if gap else [a.image, b.image, c.image]))

        if not b.rows:
            flag("blank history")
            self.motion.clear()
            self.gaps.clear()
            return
        if b.paced and b.time - a.time > 0.025:
            flag("late frame")
        if not evidence_only:
            self.check_gaps(a, b, c, flag)
        common = sorted(a.rows.keys() & b.rows.keys())
        shifts = {}
        growth = 0
        for n in sorted(common, key=lambda n: a.rows[n].y):
            before, during = a.rows[n], b.rows[n]
            change = during.height - before.height
            if abs(change) < 1:
                shifts[n] = during.y - before.y - growth
            growth += change
        if len(shifts) >= 2:
            middle = statistics.median(shifts.values())
            if len(shifts) >= 3:
                for n, dy in shifts.items():
                    if abs(dy - middle) > 6:
                        flag("row jump", b.rows[n])
            intentional_turn = not evidence_only and b.gesture != c.gesture
            if a.gesture != b.gesture or intentional_turn:
                self.direction = 0
            elif abs(middle) > 2:
                if self.direction * middle < -4:
                    flag("reverse")
                self.direction = 1 if middle > 0 else -1
        else:
            self.direction = 0
        for key in sorted(a.pins.keys() & b.pins.keys()):
            n, y, anchor = b.pins[key]
            _, old, previous = a.pins[key]
            if min(y, old) < 36 or max(y, old) > b.height - 36:
                continue
            photo = key.startswith("photo:")
            if not photo and min(anchor, previous) < 0:
                continue
            travel, movement = anchor - previous, y - old
            if photo and max(y, old) > b.height * 0.78 and movement * travel >= 0 and abs(movement) <= abs(travel):
                continue
            if abs(movement - travel) > 6 and not bubble_follows(a, b, n, movement, travel):
                nearest = min(b.rows.values(), key=lambda row: abs(row.y - anchor))
                flag("avatar drift" if key.startswith("photo:") else "date drift", b.rows.get(n, nearest))
        self.empty.intersection_update(b.tiles)
        old_items, items = a.rows | a.tiles, b.rows | b.tiles
        next_items = {} if evidence_only else c.rows | c.tiles
        pairs = common + sorted(a.tiles.keys() & b.tiles.keys())
        self.motion = {n: state for n, state in self.motion.items() if n in pairs}
        for n in pairs:
            row = items[n]
            old, now = old_items[n].patch, row.patch
            if not now or not old:
                self.motion.pop(n, None)
                continue
            later = next_items.get(n)
            if max(now) - min(now) < 9:
                persistent = (n in b.tiles and later and later.patch and max(later.patch) - min(later.patch) < 9)
                if n not in self.empty and (max(old) - min(old) > 28 or persistent):
                    what = "picture" if row.kind in self.pictures else "row"
                    flag(("black " if max(now) < 16 else "blank ") + what, row)
                    self.empty.add(n)
                continue
            self.empty.discard(n)
            change = difference(old, now)
            if later and later.patch and change > 42 and difference(now, later.patch) > 42 and difference(old, later.patch) < 8:
                flag("flash", row)
            static_sticker = row.kind == "stickers" and row.style == "static"
            if static_sticker or (not row.video and row.kind not in self.animated) or abs(row.y - old_items[n].y) > 0.5:
                self.motion.pop(n, None)
                continue
            start, initial, last, changes, stopped = self.motion.get(n, (a.time, old, a.time, 0, False))
            if change > 1.8:
                if changes >= 5 and 0.10 < b.time - start < 1.4 and change > 18 and difference(initial, now) < 1.2:
                    flag("animation restarted", row)
                last, changes, stopped = b.time, changes + 1, False
            elif changes >= 5 and not stopped and b.time - last > 0.4:
                flag("animation stopped", row)
                stopped = True
            self.motion[n] = (start, initial, last, changes, stopped)


WIDTH, HEIGHT = 384, 288


def patch(pixels, bounds, row, tile=False):
    left, top, width, height, win_w, win_h = bounds
    _, y, h, bx, by, bw, bh = row[:7]
    if bw < 36 or bh < 36:
        bx, by, bw, bh = width * 0.20, 0, width * 0.48, h
    y += by
    if y < 0 or y + bh > height:
        return b""
    xs = [int((left + bx + bw * (i + 2) / 27) * WIDTH / win_w) for i in range(24)]
    ys = [int((top + y + bh * (i + 2) / 19) * HEIGHT / win_h) for i in range(16)]
    if min(xs) < 0 or min(ys) < 0 or max(xs) >= WIDTH or max(ys) >= HEIGHT:
        return b""
    if tile:
        return bytes(pixels[y * WIDTH + x] for y in ys[4:-3] for x in xs[:6] + xs[-6:])
    return bytes(pixels[y * WIDTH + x] for y in ys for x in xs)


def decode(samples, folder, plan):
    cmd = ["ffmpeg", "-loglevel", "error", "-xerror", "-threads", "2", "-filter_threads", "1",
           "-f", "image2pipe", "-vcodec", "mjpeg", "-err_detect", "explode", "-i", "pipe:0",
           "-vf", f"scale={WIDTH}:{HEIGHT}", "-pix_fmt", "gray", "-f", "rawvideo", "pipe:1"]
    with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
        def feed():
            with proc.stdin:
                for sample in samples:
                    name = sample[8]["image"]
                    data = (folder / name).read_bytes()
                    if not data.startswith(b"\xff\xd8") or not data.endswith(b"\xff\xd9"):
                        raise ValueError(f"Incomplete JPEG frame: {name}")
                    proc.stdin.write(data)
        with ThreadPoolExecutor(max_workers=1) as pool:
            writer = pool.submit(feed)
            try:
                for sample in samples:
                    pixels = proc.stdout.read(WIDTH * HEIGHT)
                    if len(pixels) != WIDTH * HEIGHT:
                        if writer.done():
                            writer.result()
                        raise ValueError("ffmpeg did not decode every captured frame")
                    meta = sample[8]
                    rows = {}
                    for row in meta["rows"]:
                        message = row[0]
                        recipe = plan[(message - 1) % len(plan)]
                        rows[message] = Row(message, recipe["kind"], row[1], row[2], patch(pixels, meta["bounds"], row),
                                            x=row[3], width=row[5], style=recipe.get("style"))
                    pins = {key: (n, y, anchor) for key, n, y, anchor in meta.get("pins", [])}
                    tiles = {}
                    for row in meta.get("tiles", []):
                        if row[7] or min(row[5:7]) < 36:
                            continue
                        message = row[0]
                        recipe = plan[(message - 1) % len(plan)]
                        key = (message, sum(n == message for n, _ in tiles))
                        tiles[key] = Row(message, recipe["kind"], row[1] + row[4], row[6],
                                         patch(pixels, meta["bounds"], row, tile=True), recipe.get("video", False), style=recipe.get("style"))
                    yield Frame(sample[0], meta["image"], rows, pins, meta["bounds"][3], tiles, "inputTime" not in meta,
                                pixels, tuple(meta["bounds"]), offset=meta.get("offset"))
                if proc.stdout.read(1):
                    raise ValueError("ffmpeg decoded more frames than the trace contains")
                writer.result()
            except BaseException:
                # The writer can block on a pipe that nobody drains, and the pool would wait for it.
                proc.kill()
                raise
        if proc.wait() != 0:
            raise ValueError("Frame decoder failed")


def gestures():
    yield "drag", measure.fling("up", 540, finger=950, settle=250)
    yield "fling-up", measure.fling("up", 11800)
    yield "fling-down", measure.fling("down", 8900)
    turn = measure.fling("up", 13600, 270, 210, mode="stress-turn")
    def input_time(sample):
        return sample[8].get("inputTime", sample[0] - turn["start"])
    yield "turn-up", {"samples": [s for s in turn["samples"] if input_time(s) < 0.410]}
    yield "turn-down", {"samples": [s for s in turn["samples"] if input_time(s) >= 0.410]}
    yield "input", measure.fling("up", 2300, 980, 380, mode="stress-input")
    yield "resize", measure.fling("down", 3900, finger=950, mode="stress-resize")
    yield "arrival", measure.fling("up", 3600, finger=900, settle=3100)
    yield "idle", measure.fling(mode="stress-rest", settle=1500)


def check_frames(folder, name, samples, first, source=None):
    missing = f"Missing captured frames during {name}. See {folder}"
    if len(samples) < 3:
        raise ValueError(missing)
    for sample in samples:
        if len(sample) < 9 or not sample[8].get("image"):
            raise ValueError(missing)
        image = sample[8]["image"]
        if not re.fullmatch(r"[A-Za-z0-9_-]+\.jpg", image):
            raise ValueError("Invalid frame name in trace")
        headless = sample[8].get("headless")
        if (source == "window" and headless is True) or (source == "headless" and headless is False):
            raise ValueError(f"Sampler source mismatch during {name} in {image} (source={source}, headless={headless})")
        if not (folder / "frames" / image).exists():
            raise ValueError(missing)
    if first and not any(s[8]["rows"] for s in samples):
        raise ValueError(f"The history did not open before {name}. See {folder}")


def check_resize(folder, name, samples):
    if name == "resize" and len({s[8]["bounds"][4] for s in samples}) < 2:
        raise ValueError(f"Window width did not change during resize. See {folder}")


def analyze(folder, trace):
    if not trace["groups"]:
        raise ValueError(f"No gestures in trace. See {folder}")
    for index, (name, samples) in enumerate(trace["groups"]):
        if not re.fullmatch("[a-z-]+", name) or not samples:
            raise ValueError("Invalid gesture in trace")
        check_frames(folder, name, samples, index == 0, trace["source"])
        check_resize(folder, name, samples)
        if index and name == "turn-down" and trace["source"] == "window":
            previous_name, previous_samples = trace["groups"][index - 1]
            if previous_name == "turn-up" and samples[0][0] < previous_samples[-1][0]:
                raise ValueError(f"Frame time went backwards from turn-up to turn-down in {samples[0][8]['image']}")
    findings = []
    total = 0
    detector = Detector()
    for name, samples in trace["groups"]:
        pending = None
        if detector.frames:
            previous = detector.frames[-1]
            if previous.gesture != "turn-up" or name != "turn-down":
                pending = detector
                detector = Detector()
                if not samples[0][8]["rows"]:
                    detector.add(previous)
        for frame in decode(samples, folder / "frames", trace["plan"]):
            total += 1
            frame.gesture = name
            if pending is not None:
                pending.add(frame, evidence_only=True)
                findings.extend(pending.findings)
                pending = None
            detector.add(frame)
        findings.extend(detector.findings)
        detector.findings.clear()
    report = {"frames": total, "source": trace["source"], "findings": findings,
              "gestures": {name: len(items) for name, items in trace["groups"]}}
    with tempfile.TemporaryDirectory(dir=folder) as path:
        staged = Path(path)
        for index, hit in enumerate(findings, 1):
            item = staged / f"{index:04}-{hit['gesture']}-{hit['id']}"
            item.mkdir()
            for label, image in zip(("before", "during", "after"), hit["images"]):
                shutil.copyfile(folder / "frames" / image, item / f"{label}.jpg")
            hit["folder"] = item.name
            (item / "finding.json").write_text(json.dumps(hit, indent=2) + "\n")
        (staged / "report.json").write_text(json.dumps(report, indent=2) + "\n")
        publish(folder, staged, findings)
    print(f"{len(findings)} candidates in {total} frames · {folder / 'report.json'}")


def publish(folder, staged, findings):
    backups = Path(tempfile.mkdtemp(dir=folder))

    def finish_rollback():
        if any(backups.iterdir()):
            raise OSError(f"Could not restore all previous evidence. See {backups}")
        backups.rmdir()

    with ExitStack() as rollback:
        rollback.callback(finish_rollback)
        for hit in findings:
            item = folder / hit["folder"]
            if not item.exists():
                item.mkdir()
                rollback.callback(item.rmdir)
            for source in (staged / item.name).iterdir():
                target = item / source.name
                if target.is_dir():
                    raise IsADirectoryError(target)
                if target.exists() or target.is_symlink():
                    previous = backups / f"{item.name}-{source.name}"
                    target.replace(previous)
                    rollback.callback(previous.replace, target)
                else:
                    rollback.callback(target.unlink, missing_ok=True)
                source.replace(target)
        (staged / "report.json").replace(folder / "report.json")
        rollback.pop_all()
    shutil.rmtree(backups)


def run(args):
    if not shutil.which("ffmpeg"):
        raise ValueError("Install ffmpeg to decode captured frames")
    if args.replay:
        analyze(args.replay, json.loads((args.replay / "trace.json").read_text()))
        return
    if not launcher.MAC or "gpui" in launcher.application(args.app, sampling=True).name.lower():
        raise ValueError("This build has no live tgdev frame capture. Analyze a copied capture with glitches --replay FOLDER")
    if {"selfdestruct", "purchased"}.intersection(args.only):
        raise ValueError("Protected pictures cannot be recorded. Inspect these cases with open")
    if args.channel:
        raise ValueError("The input-growth gesture requires a writable chat. Run glitches without --channel")
    parent = args.output or launcher.CACHE / "glitches"
    parent.mkdir(parents=True, exist_ok=True)
    folder = Path(tempfile.mkdtemp(prefix="run-", dir=parent)).resolve()
    frames = folder / "frames"
    frames.mkdir()
    args.frames = frames
    trace = {"groups": [], "count": args.count, "hard": args.hard, "night": args.night, "rate": launcher.rates(args, [10])[0]}
    with launcher.session(args, trace["rate"]):
        trace["plan"] = json.loads((launcher.SEED / "stress.json").read_text())["rows"]
        time.sleep(2)
        for name, result in gestures():
            samples = result.get("samples", [])
            check_frames(folder, name, samples, not trace["groups"])
            trace["source"] = "headless" if samples[0][8].get("headless") else "window"
            print(f"{name} · {len(samples)} frames", flush=True)
            trace["groups"].append((name, samples))
            (folder / "trace.json").write_text(json.dumps(trace))
            check_resize(folder, name, samples)
    analyze(folder, trace)
