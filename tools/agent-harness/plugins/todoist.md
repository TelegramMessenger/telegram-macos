---
id: todoist
name: Todoist
summary: Reads, adds and completes the user's Todoist tasks.
secrets:
  TODOIST_TOKEN: A Todoist API token: app.todoist.com/app/settings/integrations/developer.
---

# Todoist
REST API v1 (JSON):

    todoist-api GET "/tasks/filter?query=today%20%7C%20overdue"
    todoist-api GET /projects
    todoist-api POST /tasks '{"content":"Call Anna","due_string":"tomorrow 10am"}'
    todoist-api POST /tasks/TASK_ID/close

Adding a task the user asked for is fine; ask before completing or deleting tasks they didn't name.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/todoist-api" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
[ -f "$HOME/.harness/secrets.env" ] && . "$HOME/.harness/secrets.env"
[ -n "$TODOIST_TOKEN" ] || { echo "TODOIST_TOKEN is not set; ask the user with request_secret" >&2; exit 1; }
method="$1"; path="$2"; body="$3"
if [ -n "$body" ]; then
  exec curl -fsS -X "$method" -H "Authorization: Bearer $TODOIST_TOKEN" -H "Content-Type: application/json" --data "$body" "https://api.todoist.com/api/v1$path"
fi
exec curl -fsS -X "$method" -H "Authorization: Bearer $TODOIST_TOKEN" "https://api.todoist.com/api/v1$path"
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/todoist-api"
```
