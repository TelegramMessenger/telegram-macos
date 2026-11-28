---
id: linear
name: Linear
summary: Reads and updates the user's Linear issues, projects and cycles.
secrets:
  LINEAR_API_KEY: A Linear personal API key: linear.app/settings/account/security → Personal API keys.
---

# Linear
GraphQL API (JSON):

    linear '{ viewer { assignedIssues(first: 20, filter: {state: {type: {nin: ["completed","canceled"]}}}) { nodes { identifier title state { name } url } } } }'
    linear '{ teams { nodes { id key name } } }'
    linear 'mutation($input: IssueCreateInput!) { issueCreate(input: $input) { issue { identifier url } } }' '{"input":{"teamId":"TEAM_ID","title":"Bug","description":"..."}}'
    linear '{ issueSearch(query: "login", first: 10) { nodes { identifier title url } } }'

Ask before creating, changing or closing issues.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/linear" <<'HARNESS_PLUGIN_HELPER'
#!/usr/bin/env python3
import json, os, sys, urllib.request
path = os.path.expanduser("~/.harness/secrets.env")
if os.path.exists(path):
    for line in open(path):
        line = line.strip().removeprefix("export ")
        if "=" in line and not line.startswith("#"):
            key, value = line.split("=", 1)
            os.environ.setdefault(key.strip(), value.strip().strip("'\""))
token = os.environ.get("LINEAR_API_KEY")
if not token:
    sys.exit("LINEAR_API_KEY is not set; ask the user with request_secret")
if len(sys.argv) < 2:
    sys.exit("usage: linear 'GRAPHQL' ['VARIABLES JSON']")
payload = {"query": sys.argv[1], "variables": json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}}
request = urllib.request.Request("https://api.linear.app/graphql", data=json.dumps(payload).encode(), headers={"Authorization": token, "Content-Type": "application/json"})
try:
    print(json.dumps(json.load(urllib.request.urlopen(request, timeout=30)), ensure_ascii=False, indent=1))
except urllib.error.HTTPError as error:
    sys.exit(error.read().decode()[:2000])
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/linear"
```
