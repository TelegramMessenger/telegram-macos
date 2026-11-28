---
id: notion
name: Notion
summary: Searches, reads and writes the user's Notion pages and databases.
secrets:
  NOTION_TOKEN: An internal integration secret: notion.so/profile/integrations → New integration, then share the pages with it (••• → Connections).
---

# Notion
REST API (JSON):

    notion-api POST /v1/search '{"query":"Roadmap"}'
    notion-api GET /v1/blocks/PAGE_ID/children
    notion-api POST /v1/databases/DATABASE_ID/query '{"page_size":20}'
    notion-api POST /v1/pages '{"parent":{"page_id":"PAGE_ID"},"properties":{"title":{"title":[{"text":{"content":"Notes"}}]}}}'
    notion-api PATCH /v1/blocks/PAGE_ID/children '{"children":[{"paragraph":{"rich_text":[{"text":{"content":"Hello"}}]}}]}'

The integration sees only pages shared with it; if search is empty, tell the user to share the page with the integration.
Ask before changing or deleting anything.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/notion-api" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
[ -f "$HOME/.harness/secrets.env" ] && . "$HOME/.harness/secrets.env"
[ -n "$NOTION_TOKEN" ] || { echo "NOTION_TOKEN is not set; ask the user with request_secret" >&2; exit 1; }
method="$1"; path="$2"; body="$3"
if [ -n "$body" ]; then
  exec curl -fsS -X "$method" -H "Authorization: Bearer $NOTION_TOKEN" -H "Notion-Version: 2022-06-28" -H "Content-Type: application/json" --data "$body" "https://api.notion.com$path"
fi
exec curl -fsS -X "$method" -H "Authorization: Bearer $NOTION_TOKEN" -H "Notion-Version: 2022-06-28" "https://api.notion.com$path"
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/notion-api"
```
