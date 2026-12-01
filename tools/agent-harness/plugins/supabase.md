---
id: supabase
name: Supabase
summary: Postgres database, auth, storage and edge functions on Supabase (free tier).
secrets:
  SUPABASE_ACCESS_TOKEN: A Supabase personal access token: supabase.com/dashboard/account/tokens.
---

# Supabase
    supabase projects list
    supabase projects create my-app --org-id ORG --region us-east-1 --db-password "$(openssl rand -hex 16)"
    supabase init && supabase link --project-ref REF
    supabase migration new create_items && supabase db push
    supabase functions deploy NAME
    supabase projects api-keys --project-ref REF

Give apps the project URL (https://REF.supabase.co) and the anon key. Keep the service_role key and database password out of client code and chats; store them with request_secret if an app needs them. The free plan allows two projects.

## Setup

```bash setup
export PATH="$HOME/.harness/node/bin:$PATH"
if ! command -v npm >/dev/null; then
  case "$(uname -m)" in aarch64|arm64) arch=arm64 ;; *) arch=x64 ;; esac
  mkdir -p "$HOME/.harness/node"
  curl -fsSL "https://nodejs.org/dist/v22.11.0/node-v22.11.0-linux-$arch.tar.gz" | tar -xz -C "$HOME/.harness/node" --strip-components=1
fi
mkdir -p "$HOME/.harness/plugins/supabase"
dirname "$(command -v node)" > "$HOME/.harness/plugins/supabase/node-bin"
npm install --silent --no-fund --no-audit --prefix "$HOME/.harness/plugins/supabase" supabase
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/supabase" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
export PATH="$(cat "$HOME/.harness/plugins/supabase/node-bin" 2>/dev/null || echo "$HOME/.harness/node/bin"):$PATH"
[ -f "$HOME/.harness/secrets.env" ] && . "$HOME/.harness/secrets.env"
[ -n "$SUPABASE_ACCESS_TOKEN" ] || { echo "SUPABASE_ACCESS_TOKEN is not set; ask the user with request_secret" >&2; exit 1; }
export SUPABASE_ACCESS_TOKEN
exec "$HOME/.harness/plugins/supabase/node_modules/.bin/supabase" "$@"
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/supabase"
```
