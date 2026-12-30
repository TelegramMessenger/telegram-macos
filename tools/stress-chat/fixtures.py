import gzip
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path


CONTENT = json.loads(Path(__file__).with_name("content.json").read_text(encoding="utf-8"))
RECIPES = json.loads(Path(__file__).with_name("history.json").read_text(encoding="utf-8"))
KINDS = sorted({row["kind"] for row in RECIPES})


def text_entities(row):
    text = row.get("text")
    if not text or row["kind"] in ("polls", "todo"):
        return []

    def offset(index):
        return len(text[:index].encode("utf-16-le")) // 2

    entities = [dict(entity, start=offset(match.start()), end=offset(match.end()))
                for part, entity in CONTENT["entities"].items()
                for match in re.finditer(re.escape(part), text)]
    if row["kind"] in CONTENT["blocks"]:
        entities.append(dict(CONTENT["blocks"][row["kind"]], start=0, end=offset(len(text))))
    return sorted(entities, key=lambda entity: entity["start"])


def history(count, only=(), without=(), hard=False):
    unknown = (set(only) | set(without)) - set(KINDS)
    if unknown:
        raise ValueError("Unknown kinds " + ", ".join(sorted(unknown)))
    chosen = [row for row in RECIPES if (row["kind"] in only if only else not row.get("protected"))
              and row["kind"] not in without]
    if hard:
        if count < 2:
            raise ValueError("Hard mode needs at least two messages for an album")
        chosen = [row for row in chosen if row["kind"] == "albums"]
    if not chosen:
        raise ValueError("No message kinds left")
    rows = []
    index = album = 0
    while len(rows) < count:
        row = chosen[index % len(chosen)]
        if row["kind"] == "albums" and count - len(rows) == 1:
            row = next((item for item in chosen if item["kind"] != "albums"), row)
        width = 1
        if row["kind"] == "albums":
            remaining = count - len(rows)
            width = min(remaining, 10 if hard else 2 + album % 9)
            if remaining == width + 1:
                width += 1 if width < 10 else -1
            album += 1
        for tile in range(width):
            entry = dict(row, author=index // (2 if hard else 4) % 12, reactions=20 if hard else 1 + index * 13 % 20)
            if row["kind"] == "albums":
                entry.update(video=hard or tile % 2 == 1, hard=hard)
                if width > 1:
                    entry.update(album=album)
                if hard:
                    entry.update(spoiler=tile == 1, text=CONTENT["text"]["caption"])
                if tile:
                    entry.pop("text", None)
            entities = text_entities(entry)
            if entities:
                entry["entities"] = entities
            rows.append(entry)
        index += 1
    return rows


def animation():
    def point(value):
        return {"a": 0, "k": value}
    spin = {"a": 1, "k": [{"t": 0, "s": [0], "e": [360], "o": {"x": [0.33], "y": [0.33]}, "i": {"x": [0.67], "y": [0.67]}}, {"t": 60, "s": [360]}]}
    layers = []
    for i, (position, radius, color) in enumerate([([0, -184], 56, [1, 0.49, 0.21]), ([0, 0], 125, [0.12, 0.71, 0.94]), ([-40, -35], 36, [1, 1, 1])]):
        layers.insert(0, {"ty": 4, "ind": i + 1, "ip": 0, "op": 60, "st": 0, "sr": 1,
                          "ks": {"o": point(100), "r": spin, "p": point([256, 256, 0]), "a": point([0, 0, 0]), "s": point([100, 100, 100])},
                          "shapes": [{"ty": "el", "p": point(position), "s": point([radius * 2] * 2)},
                                     {"ty": "fl", "c": point(color + [1]), "o": point(100)}]})
    return gzip.compress(json.dumps(dict(v="5.5.2", fr=30, ip=0, op=60, w=512, h=512, layers=layers)).encode(), mtime=0)


MEDIA_ASSETS = ("photo.jpg", "photo.png", *(f"face{n}.jpg" for n in range(12)),
                "video.mp4", "animation.mp4", "round.mp4", "sticker.webm", "sticker.webp",
                "voice.ogg", "audio.m4a", "sticker.tgs", "readings.csv")


def media(folder):
    folder.mkdir(parents=True, exist_ok=True)
    manifest = folder / "stress-v2"
    try:
        expected = json.loads(manifest.read_bytes())
    except (FileNotFoundError, ValueError):
        expected = None
    if isinstance(expected, dict) and all(
        type(expected.get(item)) is int and expected[item] > 0 and
        (folder / item).is_file() and (folder / item).stat().st_size == expected[item]
        for item in MEDIA_ASSETS
    ):
        return
    if not shutil.which("ffmpeg"):
        raise ValueError("Install ffmpeg with H.264, VP9, WebP and Opus encoders and add it to PATH")

    def render(name, source, *args):
        cmd = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-filter_threads", "1",
               "-f", "lavfi", "-i", source, *args, "-threads", "2", str(folder / name)]
        try:
            subprocess.run(cmd, check=True)
        except subprocess.CalledProcessError as error:
            raise ValueError(f"ffmpeg could not make {name}. Install ffmpeg with libx264, libvpx-vp9, libopus and either libwebp or cwebp") from error

    source = "testsrc2=size=1920x1080:rate=24,noise=alls=55:all_seed=142"
    for i, name in enumerate(["photo.jpg", "photo.png"] + [f"face{n}.jpg" for n in range(12)]):
        base = source if i < 2 else "testsrc2=size=160x160"
        render(name, f"{base},hue=h={i * 29}", "-frames:v", "1", *(["-q:v", "1"] if i == 0 else []))
    for name, size in [("video.mp4", "640x360"), ("animation.mp4", "400x400"), ("round.mp4", "384x384")]:
        bitrate = {"video.mp4": "12M", "animation.mp4": "4M", "round.mp4": "3M"}[name]
        render(name, f"testsrc2=size={size}:rate=24", "-f", "lavfi", "-i", "sine=frequency=360:sample_rate=44100",
               "-t", "6", "-af", "volume=0.05", "-c:a", "aac", "-c:v", "libx264", "-preset", "veryfast",
               "-b:v", bitrate, "-minrate", bitrate, "-maxrate", bitrate, "-bufsize", bitrate, "-x264-params", "nal-hrd=cbr", "-movflags", "+faststart")
    render("sticker.webm", "testsrc2=size=512x512:rate=24", "-t", "3", "-c:v", "libvpx-vp9", "-deadline", "realtime")
    if shutil.which("cwebp"):
        subprocess.run(["cwebp", "-quiet", "-resize", "512", "512", str(folder / "photo.png"), "-o", str(folder / "sticker.webp")], check=True)
    else:
        render("sticker.webp", "testsrc2=size=512x512", "-frames:v", "1", "-c:v", "libwebp")
    for name, codec in [("voice.ogg", "libopus"), ("audio.m4a", "aac")]:
        render(name, "sine=frequency=440:duration=12,volume=0.09,tremolo=f=3", "-c:a", codec)
    (folder / "sticker.tgs").write_bytes(animation())
    with (folder / "readings.csv").open("w", newline="") as readings:
        readings.write("sample,reading\n")
        readings.writelines(f"{n},{n * 41 % 997}\n" for n in range(230000))
    sizes = {name: (folder / name).stat().st_size for name in MEDIA_ASSETS}
    if any(size <= 0 for size in sizes.values()):
        raise ValueError("Stress-chat media generation produced an empty asset")
    with tempfile.TemporaryDirectory(dir=folder) as temp:
        pending = Path(temp) / manifest.name
        pending.write_text(json.dumps(sizes))
        pending.replace(manifest)


MAX_PHOTO_POOL = 512
PHOTO_POOL = "photo-pool-v1"


def photo_assets(folder, count):
    if type(count) is not int or not 1 <= count <= MAX_PHOTO_POOL:
        raise ValueError(f"Photo pool must contain 1-{MAX_PHOTO_POOL} images")
    pool = folder / PHOTO_POOL
    pool.mkdir(exist_ok=True)
    names = [f"{i}.jpg" for i in range(count)]
    index = pool / "sha256.json"

    def hashes(root):
        result = []
        for name in names:
            data = (root / name).read_bytes()
            if not data.startswith(b"\xff\xd8") or not data.endswith(b"\xff\xd9"):
                raise ValueError(f"Incomplete stress photo: {name}")
            result.append(hashlib.sha256(data).hexdigest())
        return result

    try:
        cached = json.loads(index.read_bytes())
        if isinstance(cached, list) and cached[:count] == hashes(pool) and len(set(cached[:count])) == count:
            return
    except (FileNotFoundError, ValueError):
        pass
    with tempfile.TemporaryDirectory(dir=pool) as directory:
        temp = Path(directory)
        subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-filter_threads", "1",
                        "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=1,hue=h=n*137.5077", "-frames:v", str(count),
                        "-c:v", "mjpeg", "-q:v", "4", "-threads", "1", "-flags:v", "+bitexact",
                        "-start_number", "0", str(temp / "%d.jpg")], check=True)
        digests = hashes(temp)
        if len(set(digests)) != count:
            raise ValueError("ffmpeg produced duplicate stress photos")
        for name in names:
            (temp / name).replace(pool / name)
        (temp / index.name).write_text(json.dumps(digests))
        (temp / index.name).replace(index)


def prepare(folder, rows, photo_pool=0):
    media(folder)
    inputs = (folder / name for name in (*MEDIA_ASSETS, "stress-v2"))
    sizes = {item.name: item.stat().st_size for item in inputs if item.is_file()}
    plan = {"rows": rows, "sizes": sizes, "content": CONTENT}
    if photo_pool:
        photo_assets(folder, photo_pool)
        plan["photoPool"] = photo_pool
        for i in range(photo_pool):
            name = f"{PHOTO_POOL}/{i}.jpg"
            sizes[name] = (folder / name).stat().st_size
    with tempfile.TemporaryDirectory(dir=folder) as temp:
        with tempfile.NamedTemporaryFile(mode="w", dir=temp, delete=False) as file:
            json.dump(plan, file)
        os.replace(file.name, folder / "stress.json")
