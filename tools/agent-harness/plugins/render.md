---
id: render
name: Render
summary: Creates and redeploys Render web services, static sites and Postgres (free tier).
secrets:
  RENDER_API_KEY: A Render API key: dashboard.render.com → Account Settings → API Keys.
---

# Render
Render builds from a Git repository, so push the project to GitHub first (github plugin).

    render-api GET /owners                     # find ownerId
    render-api GET /services
    render-api POST /services -d '{"type":"web_service","name":"my-app","ownerId":"OWNER","repo":"https://github.com/USER/REPO","branch":"main","serviceDetails":{"plan":"free","runtime":"node","envSpecificDetails":{"buildCommand":"npm install","startCommand":"npm start"}}}'
    render-api POST /services/SERVICE_ID/deploys
    render-api GET /services/SERVICE_ID/deploys?limit=1

Use "runtime":"ruby" with buildCommand "bundle install; bundle exec rake assets:precompile; bundle exec rake db:migrate" and startCommand "bundle exec puma -C config/puma.rb" for Rails. Free Postgres: POST /postgres with "plan":"free". Ask before creating paid resources.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/render-api" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
[ -f "$HOME/.harness/secrets.env" ] && . "$HOME/.harness/secrets.env"
[ -n "$RENDER_API_KEY" ] || { echo "RENDER_API_KEY is not set; ask the user with request_secret" >&2; exit 1; }
method="$1"; path="$2"; shift 2
exec curl -fsS -X "$method" -H "Authorization: Bearer $RENDER_API_KEY" -H "Accept: application/json" -H "Content-Type: application/json" "https://api.render.com/v1$path" "$@"
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/render-api"
```
