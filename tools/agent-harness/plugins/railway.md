---
id: railway
name: Railway
summary: Deploys apps (Rails, Node, Python, Docker) and databases to Railway.
secrets:
  RAILWAY_TOKEN: A Railway token: railway.com/account/tokens (account token) or a project token.
---

# Railway
From the project folder:

    railway init --name my-app      # new project
    railway up --detach             # build and deploy this folder
    railway add --database postgres
    railway domain                  # public URL
    railway logs

Rails, Node, Python and Dockerfiles are detected automatically. Railway's trial and Hobby credit cover small projects; ask the user before adding paid services.

## Setup

```bash setup
export PATH="$HOME/.harness/node/bin:$PATH"
if ! command -v npm >/dev/null; then
  case "$(uname -m)" in aarch64|arm64) arch=arm64 ;; *) arch=x64 ;; esac
  mkdir -p "$HOME/.harness/node"
  curl -fsSL "https://nodejs.org/dist/v22.11.0/node-v22.11.0-linux-$arch.tar.gz" | tar -xz -C "$HOME/.harness/node" --strip-components=1
fi
mkdir -p "$HOME/.harness/plugins/railway"
dirname "$(command -v node)" > "$HOME/.harness/plugins/railway/node-bin"
npm install --silent --no-fund --no-audit --prefix "$HOME/.harness/plugins/railway" @railway/cli
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/railway" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
export PATH="$(cat "$HOME/.harness/plugins/railway/node-bin" 2>/dev/null || echo "$HOME/.harness/node/bin"):$PATH"
[ -f "$HOME/.harness/secrets.env" ] && . "$HOME/.harness/secrets.env"
[ -n "$RAILWAY_TOKEN" ] || [ -n "$RAILWAY_API_TOKEN" ] || grep -q '"accessToken"' "$HOME/.railway/config.json" 2>/dev/null || { echo "Railway isn't signed in; ask the user to sign in with the browser in Dictator → Plugins, or for RAILWAY_TOKEN with request_secret" >&2; exit 1; }
[ -n "${RAILWAY_API_TOKEN:-$RAILWAY_TOKEN}" ] && export RAILWAY_API_TOKEN="${RAILWAY_API_TOKEN:-$RAILWAY_TOKEN}"
exec "$HOME/.harness/plugins/railway/node_modules/.bin/railway" "$@"
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/railway"
```
