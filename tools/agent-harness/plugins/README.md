# Plugins

Every plugin is one Markdown file. Dictator loads the files in this folder as built-in plugins, and the
files in `~/Library/Application Support/AgentHarness/plugins/` as the user's own. The agent can also create one
from chat (`create_plugin` with `markdown`), for example from a README the user sends.

To share a plugin, share its `.md` file (`export_plugin` prints it). Someone else sends the file in the assistant
chat, or a link to it: the agent downloads a link inside its VM, so it needs the VM's internet on, and saves it
with `create_plugin`. Nothing is installed until `install_plugin` (vm) or the user's approval on the Mac (mcp); only
the built-in Mac apps plugin is on from the start, and Telegram Mini Apps installs itself once the Telegram bot is
paired and the VM has internet (removing it keeps it off).

A plugin can add its own slash commands with `commands:`. Once the plugin is installed, `/notes budget` in the
assistant chat sends the agent that prompt, with `{args}` replaced by what follows the command. If the prompt has
no `{args}`, those words are added at the end. `/commands` lists them. A plugin can't reuse a built-in command's
name.

There are two kinds:

- `vm` (the default): installed inside the agent's VM. The `bash setup` block runs as the agent's user (no
  sudo) and puts commands in `~/.local/bin`. The rest of the file is the guide the agent reads before using it.
- `mcp`: an MCP server that runs on the user's Mac, started with `command`. The body is the setup hint shown in
  the app. Each tool the server offers is gated by the user's rule (Allow, Ask, Never; Ask by default).

## Format

````markdown
---
id: notion                      # a-z 0-9 -, up to 32 characters
name: Notion
summary: Reads and edits pages in the user's Notion workspace.
kind: vm                        # vm or mcp
command: npx -y some-mcp-server # mcp only
secrets:
  NOTION_TOKEN: An internal integration token from notion.so/my-integrations.
commands:                       # optional chat commands, run by the AI model
  notes: Find my Notion pages about {args} and list them with links.
---

# Notion
Exact commands the agent should run, with examples and the rules it must follow
(for example: ask the user before changing anything).

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/notion" <<'EOF'
#!/bin/sh
[ -f "$HOME/.harness/secrets.env" ] && . "$HOME/.harness/secrets.env"
exec curl -fsS -H "Authorization: Bearer $NOTION_TOKEN" -H "Notion-Version: 2022-06-28" "https://api.notion.com/v1$1"
EOF
chmod +x "$HOME/.local/bin/notion"
```
````

## Rules

- Secrets are never written into the file. List them under `secrets`; the user stores the values in Agent
  Harness, and scripts read them from `~/.harness/secrets.env`.
- Setup must be idempotent: it runs again on every reinstall.
- Ask the user before anything that costs money, publishes, sends or deletes.
- Keep the guide short and exact; the agent follows it literally.

Run `swift test` after adding a file: every plugin here is parsed, its setup is checked with `bash -n`, and its
helper commands are written to a temporary home.
