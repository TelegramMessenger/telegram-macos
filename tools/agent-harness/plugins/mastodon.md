---
id: mastodon
name: Mastodon
summary: Reads the user's Mastodon home timeline, searches and posts on their server.
secrets:
  MASTODON_URL: The user's server address, e.g. https://mastodon.social.
  MASTODON_TOKEN: An access token from the server's Preferences → Development → New application (read and write), e.g. mastodon.social/settings/applications.
commands:
  masto: Using the mastodon command, {args}. If nothing is asked, summarize my Mastodon timeline.
---

# Mastodon
JSON output:

    mastodon timeline 30
    mastodon search "rust" 20
    mastodon tag swift 20
    mastodon notifications 20
    mastodon post "Text"

Never post, reply or boost without the user confirming the exact text first (show it with show_review).

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/mastodon" <<'HARNESS_PLUGIN_HELPER'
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
BASE, TOKEN = (os.environ.get("MASTODON_URL") or "").rstrip("/"), os.environ.get("MASTODON_TOKEN")
if not BASE or not TOKEN:
    sys.exit("MASTODON_URL and MASTODON_TOKEN are not set; ask the user with request_secret")
if not BASE.startswith("http"):
    BASE = "https://" + BASE
def call(path, params=None, body=None):
    url = BASE + path + ("?" + urllib.parse.urlencode(params) if params else "")
    request = urllib.request.Request(url, data=urllib.parse.urlencode(body).encode() if body else None, headers={"Authorization": "Bearer " + TOKEN})
    try:
        return json.load(urllib.request.urlopen(request, timeout=30))
    except urllib.error.HTTPError as error:
        sys.exit("mastodon: %s %s" % (error.code, error.read().decode(errors="ignore")[:300]))
def plain(text):
    return html.unescape(re.sub(r"<[^>]+>", " ", re.sub(r"</p>|<br ?/?>", "\n", text or ""))).strip()
def status(item):
    item = item.get("reblog") or item
    return {"author": item["account"]["acct"], "text": plain(item.get("content")), "at": item.get("created_at"), "favourites": item.get("favourites_count"), "boosts": item.get("reblogs_count"), "url": item.get("url")}
args = sys.argv[1:]
usage = "usage: mastodon timeline [N] | search QUERY [N] | tag TAG [N] | notifications [N] | post TEXT"
if not args:
    sys.exit(usage)
command, rest = args[0], args[1:]
def count(index, default=20):
    return min(int(rest[index]), 40) if len(rest) > index else default
if command == "timeline":
    print(json.dumps([status(s) for s in call("/api/v1/timelines/home", {"limit": count(0)})], ensure_ascii=False, indent=1))
elif command == "search" and rest:
    result = call("/api/v2/search", {"q": rest[0], "limit": count(1), "resolve": "true"})
    print(json.dumps({"posts": [status(s) for s in result.get("statuses", [])], "accounts": [a["acct"] for a in result.get("accounts", [])], "tags": [t["name"] for t in result.get("hashtags", [])]}, ensure_ascii=False, indent=1))
elif command == "tag" and rest:
    print(json.dumps([status(s) for s in call("/api/v1/timelines/tag/" + urllib.parse.quote(rest[0].lstrip("#")), {"limit": count(1)})], ensure_ascii=False, indent=1))
elif command == "notifications":
    print(json.dumps([{"type": n["type"], "from": n["account"]["acct"], "post": status(n["status"]) if n.get("status") else None} for n in call("/api/v1/notifications", {"limit": count(0)})], ensure_ascii=False, indent=1))
elif command == "post" and rest:
    print(json.dumps({"ok": True, "url": call("/api/v1/statuses", body={"status": " ".join(rest)}).get("url")}))
else:
    sys.exit(usage)
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/mastodon"
```
