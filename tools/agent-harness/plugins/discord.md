---
id: discord
name: Discord
summary: Reads channels and posts messages in the user's Discord servers with a bot token.
secrets:
  DISCORD_BOT_TOKEN: A bot token from discord.com/developers/applications (Bot → Reset Token), with the Message Content intent on; invite the bot to the server.
---

# Discord
JSON output:

    discord servers
    discord channels SERVER_ID
    discord history CHANNEL_ID 30
    discord post CHANNEL_ID "Message text"

The bot only sees servers it was invited to. Never post without the user confirming the exact text first
(show it with show_review).

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/discord" <<'HARNESS_PLUGIN_HELPER'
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
import json, sys, urllib.request
TOKEN = os.environ.get("DISCORD_BOT_TOKEN")
if not TOKEN:
    sys.exit("DISCORD_BOT_TOKEN is not set; ask the user with request_secret")
def call(path, body=None):
    request = urllib.request.Request("https://discord.com/api/v10" + path, data=json.dumps(body).encode() if body is not None else None,
                                     headers={"Authorization": "Bot " + TOKEN, "Content-Type": "application/json", "User-Agent": "DiscordBot (https://telegram.org, 1.0)"})
    try:
        return json.load(urllib.request.urlopen(request, timeout=30))
    except urllib.error.HTTPError as error:
        sys.exit("discord: %s %s" % (error.code, error.read().decode(errors="ignore")[:300]))
args = sys.argv[1:]
usage = "usage: discord servers | channels SERVER_ID | history CHANNEL_ID [N] | post CHANNEL_ID TEXT"
if not args:
    sys.exit(usage)
command, rest = args[0], args[1:]
if command == "servers":
    print(json.dumps([{"id": g["id"], "name": g["name"]} for g in call("/users/@me/guilds")], ensure_ascii=False, indent=1))
elif command == "channels" and rest:
    print(json.dumps([{"id": c["id"], "name": c["name"], "type": c["type"]} for c in call("/guilds/%s/channels" % rest[0]) if c["type"] in (0, 5, 15)], ensure_ascii=False, indent=1))
elif command == "history" and rest:
    limit = min(int(rest[1]), 100) if len(rest) > 1 else 30
    print(json.dumps([{"author": m["author"]["username"], "text": m.get("content"), "at": m.get("timestamp")} for m in call("/channels/%s/messages?limit=%d" % (rest[0], limit))], ensure_ascii=False, indent=1))
elif command == "post" and len(rest) > 1:
    print(json.dumps({"ok": True, "id": call("/channels/%s/messages" % rest[0], {"content": " ".join(rest[1:])})["id"]}))
else:
    sys.exit(usage)
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/discord"
```
