---
id: reddit
name: Reddit
summary: Reads subreddits, searches Reddit and opens threads with comments through Reddit's official API.
secrets:
  REDDIT_CLIENT_ID: The client id of a free "script" app made at reddit.com/prefs/apps (shown under the app name).
  REDDIT_CLIENT_SECRET: That app's secret.
commands:
  reddit: Using the reddit command, {args}
---

# Reddit
Read-only, public posts. JSON output:

    reddit top programming week 15
    reddit new macapps 15
    reddit search "best mechanical keyboard" 15
    reddit search "launch" swift 15
    reddit thread https://www.reddit.com/r/.../comments/abc123/...

Times are day, week, month, year or all. Link every post. On 429 wait a minute and try once more, then
tell the user.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/reddit" <<'HARNESS_PLUGIN_HELPER'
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
import json, sys, time, urllib.parse, urllib.request
import base64
AGENT = "linux:teleharness-reddit:1.0 (personal assistant)"
CLIENT, SECRET = os.environ.get("REDDIT_CLIENT_ID"), os.environ.get("REDDIT_CLIENT_SECRET")
if not CLIENT or not SECRET:
    sys.exit("REDDIT_CLIENT_ID and REDDIT_CLIENT_SECRET are not set; ask the user with request_secret")
def token():
    request = urllib.request.Request("https://www.reddit.com/api/v1/access_token", data=b"grant_type=client_credentials",
                                     headers={"User-Agent": AGENT, "Authorization": "Basic " + base64.b64encode((CLIENT + ":" + SECRET).encode()).decode()})
    try:
        return json.load(urllib.request.urlopen(request, timeout=30))["access_token"]
    except (urllib.error.HTTPError, KeyError) as error:
        sys.exit("reddit: couldn't sign in with the app key (%s)" % error)
TOKEN = token()
def get(url, params=None):
    url = url.replace("https://www.reddit.com", "https://oauth.reddit.com") + ("?" + urllib.parse.urlencode(params) if params else "")
    request = urllib.request.Request(url, headers={"User-Agent": AGENT, "Authorization": "Bearer " + TOKEN})
    try:
        return json.load(urllib.request.urlopen(request, timeout=30))
    except urllib.error.HTTPError as error:
        sys.exit("reddit: %s %s" % (error.code, error.read().decode(errors="ignore")[:200]))
def post(child):
    data = child["data"]
    return {"title": data.get("title"), "subreddit": data.get("subreddit"), "author": data.get("author"), "score": data.get("score"), "comments": data.get("num_comments"),
            "at": time.strftime("%Y-%m-%d %H:%M", time.gmtime(data.get("created_utc", 0))), "text": (data.get("selftext") or "")[:600], "link": data.get("url"), "url": "https://www.reddit.com" + data.get("permalink", "")}
def comments(children, depth=0, out=None):
    out = [] if out is None else out
    for child in children:
        if child.get("kind") != "t1" or len(out) >= 60:
            continue
        data = child["data"]
        out.append({"depth": depth, "author": data.get("author"), "score": data.get("score"), "text": (data.get("body") or "")[:800]})
        if depth < 2 and isinstance(data.get("replies"), dict):
            comments(data["replies"]["data"]["children"], depth + 1, out)
    return out
args = sys.argv[1:]
usage = "usage: reddit top SUB [day|week|month|year|all] [N] | new SUB [N] | search QUERY [SUB] [N] | thread URL"
if not args:
    sys.exit(usage)
command, rest = args[0], args[1:]
if command == "top" and rest:
    period = rest[1] if len(rest) > 1 and not rest[1].isdigit() else "day"
    limit = int(rest[-1]) if rest[-1].isdigit() else 15
    print(json.dumps([post(c) for c in get("https://www.reddit.com/r/%s/top" % rest[0], {"t": period, "limit": min(limit, 50)})["data"]["children"]], ensure_ascii=False, indent=1))
elif command == "new" and rest:
    limit = int(rest[1]) if len(rest) > 1 else 15
    print(json.dumps([post(c) for c in get("https://www.reddit.com/r/%s/new" % rest[0], {"limit": min(limit, 50)})["data"]["children"]], ensure_ascii=False, indent=1))
elif command == "search" and rest:
    limit = int(rest[-1]) if len(rest) > 1 and rest[-1].isdigit() else 15
    subreddit = rest[1] if len(rest) > 1 and not rest[1].isdigit() else None
    url = "https://www.reddit.com/r/%s/search" % subreddit if subreddit else "https://www.reddit.com/search"
    params = {"q": rest[0], "limit": min(limit, 50), "sort": "relevance"}
    if subreddit:
        params["restrict_sr"] = "1"
    print(json.dumps([post(c) for c in get(url, params)["data"]["children"]], ensure_ascii=False, indent=1))
elif command == "thread" and rest:
    path = urllib.parse.urlparse(rest[0]).path.rstrip("/")
    listing = get("https://www.reddit.com" + path, {"limit": 100, "depth": 3})
    print(json.dumps({"post": post(listing[0]["data"]["children"][0]), "comments": comments(listing[1]["data"]["children"])}, ensure_ascii=False, indent=1))
else:
    sys.exit(usage)
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/reddit"
```
