---
id: youtube
name: YouTube
summary: Searches YouTube, reads video details and pulls transcripts to summarize videos, no key needed.
commands:
  yt: Using the youtube command, {args}. For a video link, summarize it from its transcript with timestamps.
---

# YouTube
Uses yt-dlp (installed with the Toolbox). JSON output:

    youtube search "m4 macbook review" 10
    youtube info https://youtu.be/VIDEO
    youtube transcript https://youtu.be/VIDEO en
    youtube channel https://www.youtube.com/@name 10

transcript prints timed lines from the video's subtitles or auto-captions (language code optional; the
video's own language when left out). Summarize from it with timestamps and link them as
https://youtu.be/VIDEO?t=SECONDS. To download a video or its audio, use yt-dlp directly.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/youtube" <<'HARNESS_PLUGIN_HELPER'
#!/usr/bin/env python3
import os
def load_secrets():
    path = os.path.expanduser("~/.harness/secrets.env")
    if os.path.exists(path):
        for line in open(path):
            line = line.strip()
            if line.startswith("export "):
                line = line[7:]
            if "=" in line and not line.startswith("#"):
                key, value = line.split("=", 1)
                value = value.strip()
                if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
                    value = value[1:-1]
                os.environ.setdefault(key.strip(), value)
load_secrets()
import glob, json, re, subprocess, sys, tempfile
def run(arguments):
    result = subprocess.run(["yt-dlp", "--no-warnings"] + arguments, capture_output=True, text=True, timeout=240)
    if result.returncode != 0:
        sys.exit("youtube: " + (result.stderr.strip().splitlines() or ["yt-dlp failed"])[-1])
    return result.stdout
def brief(entry):
    return {"title": entry.get("title"), "channel": entry.get("channel") or entry.get("uploader"), "duration": entry.get("duration"), "views": entry.get("view_count"),
            "date": entry.get("upload_date"), "url": entry.get("webpage_url") or entry.get("url")}
args = sys.argv[1:]
usage = "usage: youtube search QUERY [N] | info URL | transcript URL [LANG] | channel URL [N]"
if not args:
    sys.exit(usage)
command, rest = args[0], args[1:]
if command == "search" and rest:
    limit = int(rest[1]) if len(rest) > 1 else 10
    lines = run(["--flat-playlist", "-j", "ytsearch%d:%s" % (min(limit, 30), rest[0])]).splitlines()
    print(json.dumps([brief(json.loads(line)) for line in lines if line.strip()], ensure_ascii=False, indent=1))
elif command == "channel" and rest:
    limit = int(rest[1]) if len(rest) > 1 else 10
    url = rest[0].rstrip("/") + ("" if rest[0].rstrip("/").endswith("/videos") else "/videos")
    lines = run(["--flat-playlist", "-j", "--playlist-end", str(min(limit, 50)), url]).splitlines()
    print(json.dumps([brief(json.loads(line)) for line in lines if line.strip()], ensure_ascii=False, indent=1))
elif command == "info" and rest:
    entry = json.loads(run(["-j", "--skip-download", rest[0]]))
    info = brief(entry)
    info.update({"description": (entry.get("description") or "")[:2000], "chapters": [{"start": c.get("start_time"), "title": c.get("title")} for c in entry.get("chapters") or []], "likes": entry.get("like_count")})
    print(json.dumps(info, ensure_ascii=False, indent=1))
elif command == "transcript" and rest:
    with tempfile.TemporaryDirectory() as folder:
        languages = rest[1] + ".*" if len(rest) > 1 else "en.*,ru.*,.*-orig"
        run(["--skip-download", "--write-subs", "--write-auto-subs", "--sub-langs", languages, "--sub-format", "vtt", "-o", folder + "/video", rest[0]])
        files = sorted(glob.glob(folder + "/*.vtt"), key=lambda name: ("orig" not in name, len(name)))
        if not files:
            sys.exit("youtube: this video has no subtitles or captions in that language")
        seen, out = set(), []
        for block in open(files[0], encoding="utf-8").read().split("\n\n"):
            lines = block.strip().splitlines()
            stamp = next((line for line in lines if "-->" in line), None)
            if not stamp:
                continue
            text = re.sub(r"<[^>]+>", "", " ".join(line for line in lines if "-->" not in line)).strip()
            if text and text not in seen:
                seen.add(text)
                h, m, s = stamp.split("-->")[0].strip().split(":")
                out.append("[%d] %s" % (int(h) * 3600 + int(m) * 60 + int(float(s)), text))
        print("\n".join(out))
else:
    sys.exit(usage)
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/youtube"
```
