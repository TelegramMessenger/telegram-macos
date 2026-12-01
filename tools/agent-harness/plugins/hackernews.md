---
id: hackernews
name: Hacker News
summary: Top, new and best stories, search and comment threads from Hacker News, no key needed.
commands:
  hn: Using the hackernews command, {args}. If nothing is asked, give me today's top stories.
---

# Hacker News
JSON output:

    hackernews top 15
    hackernews best 15
    hackernews search "local llm" 15
    hackernews thread 41234567

Link each story to its discussion, https://news.ycombinator.com/item?id=ID, and to the article.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/hackernews" <<'HARNESS_PLUGIN_HELPER'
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
import html, json, re, sys, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
def get(url):
    return json.load(urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "teleharness"}), timeout=30))
def item(identifier):
    return get("https://hacker-news.firebaseio.com/v0/item/%s.json" % identifier) or {}
def story(data):
    return {"title": data.get("title"), "score": data.get("score") or data.get("points"), "comments": data.get("descendants", data.get("num_comments")),
            "link": data.get("url"), "url": "https://news.ycombinator.com/item?id=%s" % (data.get("id") or data.get("objectID"))}
def plain(text):
    return html.unescape(re.sub(r"<[^>]+>", " ", re.sub(r"<p>", "\n", text or ""))).strip()
args = sys.argv[1:]
usage = "usage: hackernews top|new|best [N] | search QUERY [N] | thread ID"
if not args:
    sys.exit(usage)
command, rest = args[0], args[1:]
if command in ("top", "new", "best"):
    ids = get("https://hacker-news.firebaseio.com/v0/%sstories.json" % command)[:min(int(rest[0]) if rest else 15, 50)]
    with ThreadPoolExecutor(10) as pool:
        print(json.dumps([story(data) for data in pool.map(item, ids)], ensure_ascii=False, indent=1))
elif command == "search" and rest:
    limit = min(int(rest[1]), 50) if len(rest) > 1 else 15
    hits = get("https://hn.algolia.com/api/v1/search?" + urllib.parse.urlencode({"query": rest[0], "tags": "story", "hitsPerPage": limit}))["hits"]
    print(json.dumps([story(hit) for hit in hits], ensure_ascii=False, indent=1))
elif command == "thread" and rest:
    data = get("https://hn.algolia.com/api/v1/items/%s" % rest[0])
    out = []
    def walk(children, depth):
        for child in children:
            if len(out) >= 60:
                return
            if child.get("text"):
                out.append({"depth": depth, "author": child.get("author"), "text": plain(child["text"])[:800]})
            if depth < 2:
                walk(child.get("children", []), depth + 1)
    walk(data.get("children", []), 0)
    print(json.dumps({"story": {"title": data.get("title"), "link": data.get("url"), "text": plain(data.get("text"))}, "comments": out}, ensure_ascii=False, indent=1))
else:
    sys.exit(usage)
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/hackernews"
```
