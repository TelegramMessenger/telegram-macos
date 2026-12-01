---
id: x
name: X (Twitter)
summary: Searches recent posts, reads timelines and posts on X with the user's developer keys (needs a paid X API plan to read).
secrets:
  X_API_KEY: The API key (consumer key) of an app at developer.x.com/en/portal/dashboard.
  X_API_SECRET: That app's API key secret.
  X_ACCESS_TOKEN: The app's access token for the user's account (Read and write), from the same Keys and tokens page.
  X_ACCESS_SECRET: That access token's secret.
---

# X (Twitter)
JSON output:

    x search "apple event" 20
    x user tim_cook 10
    x me
    x post "Text up to 280 characters"

Search covers the last 7 days. Reading needs the user's paid X API plan; on 402 or 403 say so instead of
retrying. When X rate-limits, the helper waits up to a minute and tries once more; if it still says rate limited,
tell the user when the limit resets instead of retrying, and run several searches one after another, not at once.
Link posts as https://x.com/<user>/status/<id>. Never post without the user confirming the exact text first (show
it with show_review).

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/x" <<'HARNESS_PLUGIN_HELPER'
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
import base64, hashlib, hmac, json, secrets as random, sys, time, urllib.parse, urllib.request
KEYS = [os.environ.get(name) for name in ("X_API_KEY", "X_API_SECRET", "X_ACCESS_TOKEN", "X_ACCESS_SECRET")]
if not all(KEYS):
    sys.exit("X_API_KEY, X_API_SECRET, X_ACCESS_TOKEN and X_ACCESS_SECRET are not all set; ask the user with request_secret")
KEY, SECRET, TOKEN, TOKEN_SECRET = KEYS
quote = lambda value: urllib.parse.quote(str(value), safe="~")
def call(method, url, params=None, body=None, retry=True):
    params = params or {}
    oauth = {"oauth_consumer_key": KEY, "oauth_nonce": random.token_hex(16), "oauth_signature_method": "HMAC-SHA1", "oauth_timestamp": str(int(time.time())), "oauth_token": TOKEN, "oauth_version": "1.0"}
    base = "&".join([method, quote(url), quote("&".join("%s=%s" % (quote(k), quote(v)) for k, v in sorted({**params, **oauth}.items())))])
    oauth["oauth_signature"] = base64.b64encode(hmac.new((quote(SECRET) + "&" + quote(TOKEN_SECRET)).encode(), base.encode(), hashlib.sha1).digest()).decode()
    headers = {"Authorization": "OAuth " + ", ".join('%s="%s"' % (quote(k), quote(v)) for k, v in sorted(oauth.items())), "Content-Type": "application/json"}
    request = urllib.request.Request(url + ("?" + urllib.parse.urlencode(params) if params else ""), data=json.dumps(body).encode() if body is not None else None, headers=headers, method=method)
    try:
        return json.load(urllib.request.urlopen(request, timeout=30))
    except urllib.error.HTTPError as error:
        if error.code == 429:
            reset = int(error.headers.get("x-rate-limit-reset") or 0)
            wait = reset - time.time()
            if retry and 0 < wait <= 60:
                time.sleep(wait + 1)
                return call(method, url, params, body, retry=False)
            when = time.strftime("%H:%M UTC", time.gmtime(reset)) if reset else "in about 15 minutes"
            sys.exit("x: rate limited by X until %s. Don't retry before then; tell the user, and space later requests out." % when)
        sys.exit("x: %s %s" % (error.code, error.read().decode(errors="ignore")[:300]))
FIELDS = {"tweet.fields": "created_at,public_metrics,author_id", "expansions": "author_id", "user.fields": "username,name"}
def posts(result):
    users = {u["id"]: u["username"] for u in result.get("includes", {}).get("users", [])}
    return [{"author": users.get(t.get("author_id")), "text": t.get("text"), "at": t.get("created_at"), "metrics": t.get("public_metrics"),
             "url": "https://x.com/%s/status/%s" % (users.get(t.get("author_id"), "i"), t["id"])} for t in result.get("data", [])]
args = sys.argv[1:]
usage = "usage: x search QUERY [N] | user USERNAME [N] | me | post TEXT"
if not args:
    sys.exit(usage)
command, rest = args[0], args[1:]
if command == "search" and rest:
    limit = max(10, min(int(rest[1]), 100)) if len(rest) > 1 else 20
    print(json.dumps(posts(call("GET", "https://api.x.com/2/tweets/search/recent", {"query": rest[0], "max_results": limit, **FIELDS})), ensure_ascii=False, indent=1))
elif command == "user" and rest:
    user = call("GET", "https://api.x.com/2/users/by/username/" + rest[0].lstrip("@"))["data"]
    limit = max(5, min(int(rest[1]), 100)) if len(rest) > 1 else 10
    print(json.dumps(posts(call("GET", "https://api.x.com/2/users/%s/tweets" % user["id"], {"max_results": limit, **FIELDS})), ensure_ascii=False, indent=1))
elif command == "me":
    print(json.dumps(call("GET", "https://api.x.com/2/users/me", {"user.fields": "public_metrics,description"})["data"], ensure_ascii=False, indent=1))
elif command == "post" and rest:
    result = call("POST", "https://api.x.com/2/tweets", body={"text": " ".join(rest)})
    print(json.dumps({"ok": True, "url": "https://x.com/i/status/" + result["data"]["id"]}))
else:
    sys.exit(usage)
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/x"
```
