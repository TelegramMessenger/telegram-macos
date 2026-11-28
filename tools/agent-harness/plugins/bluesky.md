---
id: bluesky
name: Bluesky
summary: Reads the user's Bluesky timeline, searches posts and posts with an app password.
secrets:
  BLUESKY_HANDLE: The user's Bluesky handle, e.g. name.bsky.social.
  BLUESKY_APP_PASSWORD: An app password from bsky.app/settings/app-passwords (not the account password).
commands:
  bsky: Using the bluesky command, {args}. If nothing is asked, summarize my Bluesky timeline.
---

# Bluesky
JSON output:

    bluesky timeline 30
    bluesky search "swift 6" 20
    bluesky feed someone.bsky.social 20
    bluesky profile someone.bsky.social
    bluesky notifications 20
    bluesky post "Text up to 300 characters"

Link posts as https://bsky.app/profile/<handle>/post/<id>. Never post, reply or like without the user
confirming the exact text first (show it with show_review).

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/bluesky" <<'HARNESS_PLUGIN_HELPER'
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
import json, sys, urllib.parse, urllib.request
from datetime import datetime, timezone
HANDLE, PASSWORD = os.environ.get("BLUESKY_HANDLE"), os.environ.get("BLUESKY_APP_PASSWORD")
if not HANDLE or not PASSWORD:
    sys.exit("BLUESKY_HANDLE and BLUESKY_APP_PASSWORD are not set; ask the user with request_secret")
def call(method, params=None, body=None, token=None):
    url = "https://bsky.social/xrpc/" + method + ("?" + urllib.parse.urlencode(params, doseq=True) if params else "")
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(url, data=json.dumps(body).encode() if body is not None else None, headers=headers)
    try:
        return json.load(urllib.request.urlopen(request, timeout=30))
    except urllib.error.HTTPError as error:
        sys.exit("bluesky: %s %s" % (error.code, error.read().decode(errors="ignore")[:300]))
session = call("com.atproto.server.createSession", body={"identifier": HANDLE, "password": PASSWORD})
token = session["accessJwt"]
def post_view(post):
    record = post.get("record", {})
    author = post.get("author", {})
    return {"author": author.get("handle"), "name": author.get("displayName"), "text": record.get("text"), "at": record.get("createdAt"),
            "likes": post.get("likeCount"), "reposts": post.get("repostCount"), "replies": post.get("replyCount"),
            "url": "https://bsky.app/profile/%s/post/%s" % (author.get("handle"), post.get("uri", "").rsplit("/", 1)[-1])}
args = sys.argv[1:]
usage = "usage: bluesky timeline [N] | search QUERY [N] | feed HANDLE [N] | profile HANDLE | notifications [N] | post TEXT"
if not args:
    sys.exit(usage)
command, rest = args[0], args[1:]
def count(index, default=20):
    return min(int(rest[index]), 100) if len(rest) > index else default
if command == "timeline":
    print(json.dumps([post_view(item["post"]) for item in call("app.bsky.feed.getTimeline", {"limit": count(0)}, token=token)["feed"]], ensure_ascii=False, indent=1))
elif command == "search" and rest:
    print(json.dumps([post_view(post) for post in call("app.bsky.feed.searchPosts", {"q": rest[0], "limit": count(1)}, token=token)["posts"]], ensure_ascii=False, indent=1))
elif command == "feed" and rest:
    print(json.dumps([post_view(item["post"]) for item in call("app.bsky.feed.getAuthorFeed", {"actor": rest[0], "limit": count(1)}, token=token)["feed"]], ensure_ascii=False, indent=1))
elif command == "profile" and rest:
    profile = call("app.bsky.actor.getProfile", {"actor": rest[0]}, token=token)
    print(json.dumps({key: profile.get(key) for key in ("handle", "displayName", "description", "followersCount", "followsCount", "postsCount")}, ensure_ascii=False, indent=1))
elif command == "notifications":
    items = call("app.bsky.notification.listNotifications", {"limit": count(0)}, token=token)["notifications"]
    print(json.dumps([{"reason": n.get("reason"), "from": n.get("author", {}).get("handle"), "text": n.get("record", {}).get("text"), "at": n.get("indexedAt")} for n in items], ensure_ascii=False, indent=1))
elif command == "post" and rest:
    text = " ".join(rest)
    record = {"$type": "app.bsky.feed.post", "text": text, "createdAt": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")}
    result = call("com.atproto.repo.createRecord", body={"repo": session["did"], "collection": "app.bsky.feed.post", "record": record}, token=token)
    print(json.dumps({"ok": True, "url": "https://bsky.app/profile/%s/post/%s" % (session["handle"], result["uri"].rsplit("/", 1)[-1])}))
else:
    sys.exit(usage)
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/bluesky"
```
