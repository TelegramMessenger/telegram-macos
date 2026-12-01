---
id: fly
name: Fly.io
summary: Deploys apps and Docker images to Fly.io machines close to users, with Postgres and volumes.
secrets:
  FLY_API_TOKEN: A Fly.io token: fly.io/dashboard → Account → Access Tokens, or `fly tokens create deploy`.
---

# Fly.io
From the project folder (a Dockerfile, or a Rails/Node/Python/Go app fly can detect):

    fly launch --name my-app --region ams --no-deploy --yes   # writes fly.toml
    fly deploy --remote-only                                   # builds on Fly's builders, no Docker needed here
    fly status
    fly logs --no-tail
    fly secrets set KEY=value
    fly apps list
    fly apps destroy my-app --yes

The app is served at https://my-app.fly.dev. Fly bills by usage: say what a machine, volume or Postgres cluster will cost and ask before creating one, keep `auto_stop_machines` on, and destroy test apps when done.

## Setup

```bash setup
mkdir -p "$HOME/.harness/plugins/fly"
curl -fsSL https://fly.io/install.sh | FLYCTL_INSTALL="$HOME/.harness/plugins/fly" sh
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/fly" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
[ -f "$HOME/.harness/secrets.env" ] && . "$HOME/.harness/secrets.env"
[ -n "$FLY_API_TOKEN" ] || { echo "FLY_API_TOKEN is not set; ask the user with request_secret" >&2; exit 1; }
export FLY_API_TOKEN FLY_NO_UPDATE_CHECK=1
exec "$HOME/.harness/plugins/fly/bin/flyctl" "$@"
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/fly"
"$HOME/.harness/plugins/fly/bin/flyctl" version
```
