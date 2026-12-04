# Loom Developer CLI and MCP

Open **Settings → Developer → Loom Developer** in a Debug or direct-download Release build of Telegram for macOS. While that window is open, local tools can edit folder projects, start a development run, check diagnostics and inspect a preview. Closing the window disconnects them. The App Store build does not start the bridge.

## Connect from the installed app

No checkout is needed. Telegram's own executable is the MCP server: an AI app launches `/Applications/Telegram.app/Contents/MacOS/Telegram --loom-mcp`, which serves MCP over stdio and exits when the client closes it. Open Loom Developer and click the link icon (**AI Tools**) in the toolbar. The **Connect an AI Tool** section has one row per client:

- **Claude: Add.** Adds a `telegram` entry to `~/Library/Application Support/Claude/claude_desktop_config.json` and keeps the other servers. Quit and reopen Claude afterwards.
- **Claude Code: Copy Command.** Copies `claude mcp add telegram -- '/Applications/Telegram.app/Contents/MacOS/Telegram' --loom-mcp`.
- **Codex: Copy Command.** Copies `codex mcp add telegram -- '/Applications/Telegram.app/Contents/MacOS/Telegram' --loom-mcp`.
- **Other MCP apps: Copy JSON.** Copies an `mcpServers` entry with the same command and argument.

The copied path is the running app's own executable, so a copy of Telegram in another folder works too. Keep Loom Developer open while the tool works. The first tool call asks for **Allow** in the window.

## From the checkout

The checkout's `tools/loom/loom` builds and launches the existing Release `loomc-telegram` executable, which also has the `loom dev` commands. Run the following once before configuring an MCP client so the first build finishes outside the client's startup deadline.

```sh
export PATH="$PWD/tools/loom:$PATH"
loom dev --help
```

## Pairing

For the CLI, run `loom dev pair --name Codex`. In the Loom Developer window, read the tool name and select **Allow** or **Deny**. A successful pairing returns the name to the terminal. The CLI stores the credential in `~/Library/Application Support/Loom Developer CLI/token`, a mode-0600 file keyed by profile and client name. Subsequent CLI commands use the last paired name, or the name supplied with `--name`.

MCP discovery works with Telegram closed. The first valid tool call without a saved token prompts in Telegram and waits up to two minutes. The name comes from the MCP client's initialization message. Use `loom mcp --name "Claude Code"` to choose an explicit display name. Click the link icon (**AI Tools**) in the workspace toolbar to see pairing dates and remove a tool. Removal invalidates its credential. To reconnect, pair again with the same name. Approving a replacement pairing revokes the old token and its folder access. Allow becomes available after one second. Denying a request pauses all pairing prompts for one minute. After three denials, reopen Loom Developer to enable pairing again. After a denial or timeout, the MCP process asks you to run `loom dev pair --name NAME` in a terminal.

For an isolated Telegram instance, set the same `TG_ISOLATED_PROFILE` in Telegram and in the CLI or MCP server environment.

## Claude Code

Run this from the Telegram checkout. The expanded command is `claude mcp add loom -- <path>/loom mcp`, where `<path>` is the absolute directory containing the launcher.

```sh
claude mcp add loom -- "$PWD/tools/loom/loom" mcp
```

## Codex

Add this entry to `~/.codex/config.toml`. Replace the example checkout path with the absolute path on your Mac. The tool timeout leaves time for pairing and the requested operation.

```toml
[mcp_servers.loom]
command = "/absolute/path/to/telegrammacos/tools/loom/loom"
args = ["mcp", "--name", "Codex"]
tool_timeout_sec = 190
```

## Project operations

Use the exact `project` string returned by create, open or list. Quote it in shell commands. Every CLI subcommand accepts `--json`. Success prints `{"ok":true,"result":...}`. An error prints `{"ok":false,"error":"..."}` and exits nonzero.

| CLI after `loom dev` | MCP tool | Arguments and result |
|---|---|---|
| `projects` | `loom_list_projects` | Lists the projects created or explicitly opened with this credential, with their keys, names, plugin IDs and linked status. |
| `new plugin NAME` or `new screen NAME` | `loom_create_project` | `kind` and `name`. Creates an empty add-on or a standalone page add-on. |
| `open FOLDER` | `loom_open_folder` | Absolute `path`. Select that folder in Telegram's folder picker to link it. It must contain `plugin.json`. Tools use separate project roots. If one registered project contains another, unlink one in the workspace to enable tool access. |
| `files PROJECT` | `loom_list_files` | Returns allowed project-relative paths. |
| `read PROJECT PATH` | `loom_read_file` | Returns UTF-8 `text` or `base64`, plus byte count. |
| `write PROJECT PATH INPUT-FILE` | `loom_write_file` | Supply `project`, `path` and exactly one of `text` or `base64`. Creates or atomically replaces a file. |
| `delete PROJECT PATH` | `loom_delete_file` | Removes one file. A project must keep its manifest. |
| `run PROJECT` | `loom_run` | Starts the workspace runner at user trust and returns the immediate phase. Installation and any permission review continue in Telegram. |
| `stop` | `loom_stop` | Stops a tool-managed run in a folder approved for this credential and invalidates its pending installation. Stop before switching the plugin ID of a running project. |
| `errors PROJECT` | `loom_diagnostics` | Returns severity, file, line, column and message. Locations use the file reported by the compiler, or the entry document when it supplies no file. Zero indicates a diagnostic without a source position. |
| `logs PROJECT [SINCE]` | `loom_logs` | Returns this project's entries from the workspace run console. Optional `since` is an exclusive Unix timestamp in seconds. |
| `shot PROJECT OUT.png` | `loom_screenshot` | Captures the first visual entry in an offline preview using fixture data. The CLI writes a PNG and MCP returns image content. A background-only add-on has no view to capture. |
| `tree PROJECT` | `loom_tree` | Returns up to 400 preview elements with kind, ID, frame in points, text and depth. |
| `docs QUERY` | `loom_docs` | Runs the same ranked search as `loom docs search` against the available Loom documentation. |

## Worked example

With the workspace open, run the following in a shell with `jq` installed. The project ID can also be copied from the output of `loom dev projects`.

```sh
loom dev pair --name Codex
project=$(loom dev new plugin "Hello Loom" --json | jq -er '.result.project')
example=$(mktemp -d)
cat > "$example/main.loom" <<'LOOM'
Screen {
    SectionGap()
    Header(text: "Hello from Loom").id("title")
}
LOOM
loom dev write "$project" documents/main.loom "$example/main.loom"
loom dev run "$project"
loom dev errors "$project" --json
loom dev logs "$project"
loom dev tree "$project" --json
loom dev shot "$project" "$example/hello.png"
loom dev stop
```

An empty diagnostics array means the check found no errors or warnings. If the run requests a new permission, review it in Telegram. The screenshot shows the project rendered with fixtures even when a real run is waiting for consent.

## Wire protocol

The client opens a Unix stream socket per operation. It sends one UTF-8 JSON object followed by LF and reads one response followed by LF. Version 1 uses string request IDs and string parameter values, including the wire representation of `since`. Every authenticated operation includes the token. For example, the unauthenticated version handshake is

```json
{"v":1,"id":"1","method":"hello","params":{}}
{"v":1,"id":"1","ok":true,"result":{"version":1,"name":"Loom Developer","requestLimit":8388608,"fileLimit":4194304}}
```

A `pair` request carries `{"name":"Codex"}` in `params`. Approval returns `{"token":"<base64>"}` in `result`. For project operations, remove the `loom_` prefix from the MCP tool name to get the wire method.

```json
{"v":1,"id":"2","method":"list_files","token":"<base64>","params":{"project":"<project key>"}}
{"v":1,"id":"2","ok":true,"result":["documents/main.loom","plugin.json","tests/main.test.loom"]}
{"v":1,"id":"3","ok":false,"error":{"code":"unauthorized","message":"Pair this tool in Loom Developer."}}
```

A request that fails before its ID can be decoded may receive a null ID. Frames are limited to 8 MiB excluding LF. Files and PNGs have a 4 MiB wire ceiling. The editor also enforces its existing project limits of 64 KiB per text file, 512 KiB per image, 96 files and 1 MiB total. The MCP subprocess uses newline-delimited JSON-RPC 2.0 on stdin and stdout. [MCP stdio transport](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports) · [MCP tools](https://modelcontextprotocol.io/specification/2025-11-25/server/tools)

## Security review

- **Another local process.** The socket lives in `~/Library/Application Support/Telegram/LoomDev` (with a suffix for isolated profiles). Its directory has mode 0700 and the socket has mode 0600. Both ends check the effective peer UID. Only `hello` and `pair` work without a token. Approval issues 32 random bytes. Telegram persists the SHA-256 hash, tool name and pairing date. The displayed name is supplied by the client. Peer UID checks identify the operating-system user. Malware running as that user can impersonate an endpoint or read the CLI credential and act as a paired client. Removing the pairing revokes that token.
- **A malicious project folder.** Tools address known workspace folders and a fixed set of manifest, document, localization, test and image paths. Linking a folder requires selection in Telegram. Alternate spellings reuse the registered directory, and overlapping project roots are excluded from tool access so each edit has one permission policy. File operations walk component by component from directory descriptors with no-follow flags. Absolute file names, traversal, symlinks, hard-linked files and special files are rejected. Writes use a temporary regular file and atomic rename. Project assets and source compilation use the app's isolated services.
- **A hostile paired client.** The method and parameter allowlists, four-peer limit, read and approval deadlines, and byte budgets bound the interface. Creating a project or approving a folder in Telegram grants that credential access to its files, including edits and deletion. The first tool edit or run stops an existing manual run of that project and switches it to user trust. **Return to manual** in the access menu stops its tool run and clears folder access for all tools. Built-in Telegram screen overrides and edited copies of installed plugins are excluded. A tool-managed project runs at user trust. The runner refuses installation over another plugin identity and sends permission requests through Telegram's existing consent review.
- **A prompt-injected AI client.** Instructions in source, diagnostics or displayed text can influence the client's next call. The bridge exposes no shell, arbitrary window inspector, interaction driver, Telegram account query, or permission approval operation. Its screenshot and tree come from an offline renderer with fixture data and networking disabled. Logs contain project runner messages. A plugin running in the real app can exercise permissions the person grants it there. Those grants and results are separate from the tool's credential and inspection responses.

### Processes running as your macOS user

Pairing identifies a credential held by a local process. Tool names are self-reported. Code running as your user can read the CLI token file, request pairing under any name, connect to or impersonate the socket, edit project files directly, read add-on storage and operate the UI.

Both pairing and add-on permission review assume a human clicks Allow. A tool with Accessibility or UI automation, including the Debug dev inspector, agent-desktop, Dictator or computer use, can press Allow on either prompt.

Read an add-on’s code before granting chat access. The permission sheet identifies the tool that requested the run. An add-on can store what it reads, and another process running as your user can read that storage. Later edits to a tool-managed add-on can retain approved permissions without another review. If its installed version has a read grant such as `messages.read`, `contacts.read` or `profile.read`, a changed package requires a fresh review before it can use those grants.

A project you run yourself with **Full access** hot-reloads changes written directly to its folder. An AI tool with filesystem access can make such changes outside the bridge. Those writes bypass the conversion to a tool-managed project and its permission review.
