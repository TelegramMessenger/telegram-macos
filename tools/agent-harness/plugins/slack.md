---
id: slack
name: Slack
summary: Reads channels and posts messages with a Slack bot token.
secrets:
  SLACK_BOT_TOKEN: A Slack bot token (xoxb-…) from api.slack.com/apps with channels:read, channels:history and chat:write.
---

# Slack
    slack channels
    slack history C0123456 20
    slack post C0123456 "Message text"

The bot only sees channels it was invited to. Ask the user before posting.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/slack" <<'HARNESS_PLUGIN_HELPER'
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
token = os.environ.get("SLACK_BOT_TOKEN")
if not token:
    sys.exit("SLACK_BOT_TOKEN is not set; ask the user with request_secret")
def call(method, **params):
    request = urllib.request.Request("https://slack.com/api/" + method, data=urllib.parse.urlencode(params).encode(), headers={"Authorization": "Bearer " + token})
    result = json.load(urllib.request.urlopen(request, timeout=30))
    if not result.get("ok"):
        sys.exit("slack: " + str(result.get("error")))
    return result
args = sys.argv[1:]
if not args or args[0] not in ("channels", "history", "post"):
    sys.exit("usage: slack channels | slack history CHANNEL_ID [LIMIT] | slack post CHANNEL_ID TEXT")
if args[0] == "channels":
    print(json.dumps([{"id": c["id"], "name": c["name"]} for c in call("conversations.list", limit=200, exclude_archived="true")["channels"]], indent=1))
elif args[0] == "history":
    messages = call("conversations.history", channel=args[1], limit=int(args[2]) if len(args) > 2 else 20)["messages"]
    print(json.dumps([{"user": m.get("user"), "text": m.get("text"), "ts": m.get("ts")} for m in messages], ensure_ascii=False, indent=1))
else:
    print(json.dumps({"ok": True, "ts": call("chat.postMessage", channel=args[1], text=" ".join(args[2:]))["ts"]}))
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/slack"
```
