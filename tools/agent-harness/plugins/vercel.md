---
id: vercel
name: Vercel
summary: Deploys websites and Next.js/Node apps to Vercel (free Hobby plan).
secrets:
  VERCEL_TOKEN: A Vercel access token: vercel.com/account/tokens.
---

# Vercel
From the project folder:

    vercel deploy --yes            # preview URL
    vercel deploy --prod --yes     # production URL
    vercel ls
    vercel env add NAME production

The token is added automatically. Static sites, Next.js, Vite and Node/Python serverless functions work on the free Hobby plan. Send the user the URL it prints. Ask before deploying to production or deleting projects.

## Setup

```bash setup
export PATH="$HOME/.harness/node/bin:$PATH"
if ! command -v npm >/dev/null; then
  case "$(uname -m)" in aarch64|arm64) arch=arm64 ;; *) arch=x64 ;; esac
  mkdir -p "$HOME/.harness/node"
  curl -fsSL "https://nodejs.org/dist/v22.11.0/node-v22.11.0-linux-$arch.tar.gz" | tar -xz -C "$HOME/.harness/node" --strip-components=1
fi
mkdir -p "$HOME/.harness/plugins/vercel"
dirname "$(command -v node)" > "$HOME/.harness/plugins/vercel/node-bin"
npm install --silent --no-fund --no-audit --prefix "$HOME/.harness/plugins/vercel" vercel
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/vercel" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
export PATH="$(cat "$HOME/.harness/plugins/vercel/node-bin" 2>/dev/null || echo "$HOME/.harness/node/bin"):$PATH"
[ -f "$HOME/.harness/secrets.env" ] && . "$HOME/.harness/secrets.env"
[ -n "$VERCEL_TOKEN" ] || { echo "VERCEL_TOKEN is not set; ask the user with request_secret" >&2; exit 1; }
set -- "$@" --token "$VERCEL_TOKEN"
exec "$HOME/.harness/plugins/vercel/node_modules/.bin/vercel" "$@"
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/vercel"
```
