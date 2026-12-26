# Loom Developer CLI and MCP

Turn on **Allow AI Tools** in **Settings → General → Connect AI Tools** in a Debug or direct-download Release build of Telegram for macOS. From then on, while Telegram runs, paired local tools can change Telegram's own screens, edit folder projects, start a development run, check diagnostics and inspect a preview, whether or not the Loom Developer window is open. With the setting off nothing listens. The bridge is an app-level service (`LoomDeveloperTools` in SettingsUI): it starts at launch or when the setting turns on, and stops when the setting turns off, the account logs out or Telegram quits. It runs a headless Loom Developer workspace (projects, runner, pairings) that the window attaches to when it opens. The setting is kept per Telegram profile (`TG_ISOLATED_PROFILE`). The App Store build has no bridge.

## Check a project offline

Use the [screen driver build](dev-inspector.md#screen-driver) and start a local stdio server with `tools/loom/loom drive --mcp /path/to/project` or `tools/tgdev/tgdev drive --mcp /path/to/project`. On Windows use `python -I -B tools/loom/drive.py --mcp C:\path\to\project`. Choose your own project directory. This server exposes two tools and has no connection to a running account.

Call `loom_drive` with `{"screen":"main.loom","steps":[{"press":"save"}],"motion":true}` to run a fixture, or `loom_survey` with `{"screens":["main.loom"],"cases":["small","night","rtl"]}`. A skin or add-on needs a runnable preview document. Use [the project MCP guide](../../../packages/Loom/Devkit/desktop/README.md#project-mcp) for the prelude, file limits and optional frames. Use the paired bridge below for work in the running app.

## Debug a screen

Start with `loom_why({"screen":"input.text","element":"text","question":"why here"})` to trace the Create Skin field to its source and see which insets set its width. The [debugging guide](agent-debugging.md) includes headless examples for each tool.

| Goal | Tools |
|---|---|
| Find an element or caller | `loom_tree`, `loom_query`, `loom_graph` |
| Compare versions or candidates | `loom_diff`, `loom_previews`, `loom_goto` |
| Check a layout, contract or budget | `loom_design_review`, `loom_contract_test`, `loom_budget` |
| Inspect a recorded frame | `loom_record_start`, `loom_record_stop`, `loom_replay`, `loom_step` |
| Try a change with `dry_run:true` | `loom_ast`, `loom_edit_screen`, `loom_task` |
| Find what a user would notice, and repair it | `loom_check` ([below](#check-a-project)) |
| Restore a private skin draft | `loom_skin_history`, `loom_skin_undo`, `loom_skin_redo`, `loom_skin_goto` |

Recordings default to mock data. Live recording requires separate Debug opt-in. Read the [privacy and export limits](agent-debugging.md#local-time-travel) before using it.

## Connect from the installed app

No checkout is needed. Telegram's own executable is the MCP server: an AI app launches `/Applications/Telegram.app/Contents/MacOS/Telegram --loom-mcp`, which serves MCP over stdio and exits when the client closes it. Open **Settings → General → Connect AI Tools** (or the link icon, **AI Tools**, in Loom Developer's toolbar) and turn on **Allow AI Tools**. Then there is one row per client:

- **Claude: Add.** Adds a `telegram` entry to `~/Library/Application Support/Claude/claude_desktop_config.json` and keeps the other servers. If another server already uses that name, the entry is `telegram-loom`. Quit and reopen Claude afterwards.
- **Claude Code: Copy Command.** Copies `claude mcp add telegram -- '/Applications/Telegram.app/Contents/MacOS/Telegram' --loom-mcp`.
- **Codex: Copy Command.** Copies `codex mcp add telegram -- '/Applications/Telegram.app/Contents/MacOS/Telegram' --loom-mcp`.
- **Other MCP apps: Copy JSON.** Copies an `mcpServers` entry with the same command and argument.

The copied path is the running app's own executable, so a copy of Telegram in another folder works too. Loom Developer doesn't need to be open. The first tool call asks in Telegram, over the main window: **Allow**, **Always Allow** or **Don't Allow**.

## From the checkout

The checkout's `tools/loom/loom` builds and launches the existing Release `loomc-telegram` executable, which also has the `loom dev` commands. Run the following once before configuring an MCP client so the first build finishes outside the client's startup deadline.

```sh
export PATH="$PWD/tools/loom:$PATH"
loom dev --help
```

## Pairing

For the CLI, run `loom dev pair --name Codex`. Telegram shows the request as a modal over its main window, or over Loom Developer when that is the key window, and bounces its Dock icon when Telegram isn't active. Read the tool name and choose **Allow** (the tool works until Telegram quits, logs out or Allow AI Tools turns off), **Always Allow** (until you remove it) or **Don't Allow**; closing the prompt counts as Don't Allow. A successful pairing returns the name to the terminal. The CLI stores the credential in `~/Library/Application Support/Loom Developer CLI/token` (on Linux `$XDG_DATA_HOME/Loom Developer CLI/token`, by default under `~/.local/share`), a mode-0600 file keyed by profile and client name. Subsequent CLI commands use the last paired name, or the name supplied with `--name`.

MCP discovery works with Telegram closed. The first valid tool call without a saved token prompts in Telegram and waits up to two minutes. The name comes from the MCP client's initialization message. Use `loom mcp --name "Claude Code"` to choose an explicit display name. **Connect AI Tools** in Settings, and the link icon (**AI Tools**) in the workspace toolbar, list the paired tools with their pairing date (or *Until Telegram quits* for **Allow**) and remove them. Removal invalidates its credential. To reconnect, pair again with the same name. When a credential is no longer valid (an **Allow** pairing ended, or the tool was removed), the MCP server asks for pairing again on its next call; the CLI asks you to run `loom dev pair`. Approving a replacement pairing revokes the old token and its folder access. **Allow** and **Always Allow** become available after one second. Denying a request pauses all pairing prompts for one minute. After three denials, open Loom Developer or turn Allow AI Tools off and on to enable pairing again. After a denial or timeout, the MCP process asks you to run `loom dev pair --name NAME` in a terminal. While Telegram is locked with a passcode, every call except `hello` fails with `locked`, and a pending prompt is withdrawn.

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

## Change Telegram's own screens

Almost every Telegram screen is a Loom document, and a paired tool can change it the way Dictator does: the same actions, the same results, the same signed overrides. These tools are what an AI should reach for when the user asks to change how Telegram looks or works. Pairing is the only consent: once the user selects **Allow** for the tool, a change installs at once, with no further prompt. Each change is a signed override that the running app shows live and keeps across app and Loom updates.

| CLI after `loom dev` | MCP tool | Arguments and result |
|---|---|---|
| `screens` | `loom_list_screens` | `{screens: [{id, origin}]}`. `origin` is `bundled` or `override`. |
| `screen current` | `loom_current_screen` | `{id, title, locked, overridden}` for the screen in the key window (or the window under the floating assistant). |
| `screen read ID` | `loom_read_screen` | `id`. `{id, source, contract}`: the current source (the user's version, else the original) and its `state` slots. |
| `screen edit ID EDITS.json [REQUEST]` | `loom_edit_screen` | `id`, `edits` (`[{"old", "new"}]`, each `old` exactly once, at most 64), optional `request` and `dry_run`. Installs at once and returns `{diff, version, versions, canUndo, canRedo}`, or `{errors, installed: false}` with line numbers. `--dry-run` only checks. |
| `screen write ID FILE [REQUEST]` | `loom_write_screen` | `id`, `source`, optional `request`. The whole source; returns what an edit returns. |
| `screen revert ID` | `loom_revert_screen` | `id`. Goes to version 0, the original. The history is kept, so `loom_redo` brings the change back. |
| `screen history ID` | `loom_history` | `id` (or `components`). `{current, versions: [{version, request, date, summary}]}`; version 0 is the original, and the last 50 versions are kept. |
| `screen undo ID [STEPS]` / `screen redo ID [STEPS]` | `loom_undo` / `loom_redo` | `id`, optional `steps` (default 1). Installs that version live. A new change after an undo drops the versions ahead of it. |
| `screen goto ID VERSION` | `loom_goto` | `id`, `version`. Installs one version from the history. |
| `components` | `loom_read_components` | `{source, constants}`: the user component library and the prelude's shared constants (`pageInset`, `rowInset`, `headerInset`, `sectionGap`, `listRowHeight`, `cardCornerRadius`), with `user` when the library overrides one. |
| `screen review ID [OUT-FOLDER]` | `loom_design_review` | `id` of a screen `loom_list_screens` lists. Renders the screen offline, with declaration-only libraries and no account data, in Day and Night at 380 and 720 pt, and runs the design self-review rules: per-row `.animation` in a list loop, a stretched masked icon, hex or RGB colours, a list fed by a source with no loading or empty state, scale keyframes on a counter, a nested card, motion over 0.35 s, spacing off the scale or a literal where `pageInset`, `rowInset` or `SectionGap()` fits, and untranslated text. Sources start from the default scenario of the screen's `<id>.mock.json` or `.mock.loom` when the build ships one (Debug builds); otherwise they keep their initial values. Returns `{id, findings: [{rule, severity, line, code, problem, fix, guide}], counts, rendered, checked, notChecked, data}`, plus `blankRenders` and `blankNote` when a picture is one flat colour, which usually means the screen waits for data that only a mock scenario can give it offline; MCP adds the four PNGs as image content (scale 2, or 1 when they would pass 3 MiB) and the CLI writes them to `OUT-FOLDER`. `guide` is a section id for `loom_docs`. |
| `components write FILE [REQUEST]` | `loom_write_components` | `source`, optional `request` and `dry_run`. `let pageInset = 24` there restyles every screen that isn't locked or sensitive; it is the way to change spacing across the app. Its history id is `components`. |

Pass `request`, the user's words. The history shows it, and when a Telegram update changes the screen, Telegram redoes the change from it.

**What can't be changed.** Sign-in, passcode, proxy, recovery, privacy, security, sessions, two-step, app update, payments, Stars purchase and wallet screens are locked: they are not listed, and every change to them is refused. A screen marked `sensitive` is listed and readable, but refuses changes. A screen that arrived in a Loom update without its source refuses changes until the next Telegram update. If that screen is open in the Loom Developer editor with unsaved edits, a tool change fails with `unsaved_changes`; otherwise the editor follows the installed version.

**Undo.** `loom_undo` steps back one version, `loom_revert_screen` (or `loom_goto` with version 0) goes back to the original, and `loom_history` lists every version with the user's request. The same history drives Dictator's Undo, Redo and Original buttons.

**Docs.** `loom_docs` reads the Loom language docs: `start`, `state`, `layout`, `lists` and the other topics, a view or function name, `agents` for these tools, `skins` and `telegram-skins` for skins, `prelude` for Telegram's components and shared constants, `design` for the design guide, `components` for every prelude component with its signature, `telegram` for the `telegram.*` reads and writes add-ons use, or any words to search all of them with the screen libraries. A search names section ids such as `design/5.5-a-number-bounces-when-it-changes` or `library/navigate.chat`; pass one to read it. People get the same search in Loom Developer's **Docs** navigator.

**Lookups.** Three read-only tools answer "which component or function fits" and "show me a real screen that does this", from data that ships in the app:

| CLI after `loom dev` | MCP tool | Arguments and result |
|---|---|---|
| `component NAME` | `loom_component` | `name`, such as `EmptyState` or `Card`. `{name, signature, parameters: [{name, required, default}], takesContent, minimalExample, definition, summary, designGuide, designSnippet, usages: [{screen, line, code}], usedByScreens}`. An unknown name returns `didYouMean`. |
| `api QUERY [LIMIT]` | `loom_api` | `query`: English words (`open a chat`, `read unread count`) or a name (`navigate.chat`, `telegram.messages.recent`); optional `limit`, 8 by default. `{functions: [{name, kind, library, import, signature, summary, access, permission, call, usedIn}]}` for screen libraries, ranked by match and by how many screens use the function; `telegram.*` entries come as add-on cards with their permission. |
| `examples QUERY [LIMIT]` | `loom_examples` | `query`: a component (`EmptyState`), a modifier (`.counter()`, `glass(`), a library function (`navigate.chat`), a handler (`on appear`), or a modifier with a literal (`transition("softGrow`); optional `limit`, 12 by default. `{matched, screens, examples: [{screen, package, line, code}], alsoUsedIn, didYouMean}`: one short excerpt per package, the shortest first. |

The examples come from `screen-examples.json`, which `loom-screens` writes next to each package's compiled screens at build time: excerpts of at most 110 characters, never whole sources, so Release builds that strip `.loom` sources keep them. Every lookup reads only shipped docs and declarations; none returns chat data.

### Example: hide the Contacts tab

`main.tabbar` draws the main tab bar. The host sends every tab to `on tabs(items, …)` as a record with `key` and `id` (`contacts`, `calls`, `chats`, `news` or `settings`), and the document selects, moves and hovers tabs by `key` through `mainTabBar.selectKey`. A copy can drop or reorder tabs by changing one function, `shownTabs`:

```json
{"name": "loom_edit_screen", "arguments": {
  "id": "main.tabbar",
  "edits": [{"old": "func shownTabs(items) = items",
             "new": "func shownTabs(items) = filter(items, tab => tab.id != \"contacts\")"}],
  "request": "Hide the Contacts tab"}}
```

The tab bar loses the tab at once, and the result is `{"diff": …, "version": 1, "versions": 2, "canUndo": true, "canRedo": false}`. Clicking the other tabs opens their pages, and reordering them by drag keeps the order. Contacts stays reachable from menus and shortcuts; while it is open, no tab icon is highlighted. `loom_undo {"id": "main.tabbar"}` brings the tab back. From a shell:

```sh
cat > hide-contacts.json <<'JSON'
[{"old": "func shownTabs(items) = items", "new": "func shownTabs(items) = filter(items, tab => tab.id != \"contacts\")"}]
JSON
loom dev screen edit main.tabbar hide-contacts.json "Hide the Contacts tab"
loom dev screen history main.tabbar
loom dev screen undo main.tabbar
```

## Skins

A skin restyles every unlocked screen at once (spacing, colours, bubble shapes, modal and alert layouts, a platform look) without touching any screen's logic. Use it instead of editing screens one by one when the user asks for a design. The model is `loom_docs skins`; Telegram's fields are `loom_docs telegram-skins`; the step-by-step guide is [skins/authoring.md](../skins/authoring.md).

The fourteen `loom_skin_*` tools use the same Allow AI Tools switch, pairing and passcode checks as the other tools. LoomCompilerXPC compiles user skins with the probe on. It refuses protected contracts and keeps locked and sensitive screens protected.

To work on a local project, open **Settings → Appearance → Skin** and choose **Connect via MCP** to pair your agent. Choose **Create** to start from the selected skin (Desktop Base for Built-in), or right-click a user skin and choose **Edit in Developer**. Use the `project` id from `loom_skin_list` as the `skin` argument to `loom_skin_set_tokens`, `loom_skin_override` or `loom_skin_add_screen`. A valid edit saves to the local source folder and refreshes the selected skin. An invalid edit leaves the files unchanged. Save pending editor changes before asking the agent to edit. Switching projects or closing Loom Developer ends write access. Right-click the skin in Appearance to export a validated `.tgskin`.

For experiments, each pairing has space for 16 private drafts of 2 MiB each. Removing or replacing the pairing deletes its drafts, and temporary pairings lose them when the session ends. Previewing a draft keeps the user's saved choice.

| MCP tool | Arguments | Result |
|---|---|---|
| `loom_skin_create` | `template` (`empty`, `desktop-base`, `tdesktop`) and/or `brief`; optional `skin`, `title` | `{skin, valid, failures, problems, extends, source}`. A template draft extends that official skin by reference: every component and token of the parent applies until overridden |
| `loom_skin_list` | none | `{selected, active, previewing, installed, official, drafts, project}`. `project` is the open skin id or null, `selected` is the user's own choice, `active` what is shown, `previewing` the draft under live preview |
| `loom_skin_contracts` | optional `query` (words), `skin` | `{count, contracts: [{name, family, version, signature, events, ids, roles, protected, summary, implementedBy}]}`, up to 40; `implementedBy` is the draft, a parent or `builtin` |
| `loom_skin_read` | `skin`, optional `screen` | The packed `.tgskin` source; with `screen`, that host screen's contract |
| `loom_skin_set_tokens` | `skin`, `style` and/or `theme` | Merges keys (`null` removes one); returns what an edit returns |
| `loom_skin_override` | `skin`, `component`, `source` (empty removes) | Writes a component and records its contract version |
| `loom_skin_add_screen` | `skin`, `screen`, `source`, optional `slot` | An added screen such as a drawer |
| `loom_skin_validate` | `skin` | `{valid, failures, problems: [{key, kind, name, message, line, column, excerpt}]}` |
| `loom_skin_preview` | `skin` | Applies the draft live in every window: `{preview, temporary, follows}` |
| `loom_skin_screenshot` | `skin`, `screens` (1 to 4 ids) | Day and night PNGs rendered offline with sample data, as image content |
| `loom_skin_reset` | none | Ends the preview and returns to the user's choice: `{selected}` |
| `loom_skin_export` | `skin` | `{folder, files}` of a valid draft; write each entry of `files` verbatim to `<folder>/<path>` |
| `loom_skin_import` | `files` or `source` | A new draft with an unused id from a folder (files by relative path, as `loom_skin_export` returns them) or `.tgskin` source |
| `loom_skin_delete` | `skin` | Deletes a draft (never an installed or official skin) and ends its preview |

Every edit (`create`, `set_tokens`, `override`, `add_screen`, `import`) returns `{skin, valid, failures, problems, live}`. While the edited draft is the live preview and the edit is valid, Telegram applies it again at once and `live` is true: the affected screens recompile in the background and the open windows reload in place, keeping their state, within seconds. An invalid edit keeps the last good preview. Press **⌘⌥⇧R** in Telegram to restore Built-in without any tool.

### Make a skin with an agent

Ask: “Make Telegram look like a desktop app with violet accents and square message bubbles.” The agent:

1. Starts from the desktop base: `loom_skin_create {"skin": "square-desk", "template": "desktop-base"}`.
2. Finds the bubble contract: `loom_skin_contracts {"query": "bubble", "skin": "square-desk"}` returns `BubbleFrame(b, m, flip = true, torn = false, fly = nil)`, implemented by `builtin`. `loom_component {"name": "BubbleFrame"}` prints the default.
3. Sets the accent: `loom_skin_set_tokens {"skin": "square-desk", "style": {"palette": {"day": {"accent": "#7347BE"}, "night": {"accent": "#C3A4FF"}}}}`.
4. Writes the shape: `loom_skin_override` with `BubbleFrame` drawing the host's fill in a 4-point rounded rectangle instead of the tail mask. If it doesn't compose, `problems` names the line and column; the agent fixes it and writes again.
5. Applies it: `loom_skin_preview {"skin": "square-desk"}`. Every window re-renders; later valid edits re-apply on their own. Colours change at once everywhere; the message history takes a new bubble component when a chat opens.
6. Checks it: `loom_skin_screenshot {"skin": "square-desk", "screens": ["settings.root", "chatlist.list"]}` returns day and night PNGs; the user looks at the live app.
7. Finishes: `loom_skin_reset {}` to go back, `loom_skin_export` to keep the folder (import it in Settings → Appearance → More → Skin), `loom_skin_delete` to drop the draft.

The full source of this example is the "Square bubbles" recipe in `loom_examples skins`. `skins/mcp-session.py` drives the same session against a Debug build from a script (section below).

### From a script

`python3 -I skins/mcp-session.py <Telegram executable> <output folder>` launches the app with an isolated profile (`--profile`, `skin-mcp` by default; never the owner's profile) and an offline lab account, pairs a client, and drives the tools through `Telegram --loom-mcp`: create and delete a scratch draft, create `square-desk` from `desktop-base`, find `BubbleFrame` with `loom_skin_contracts`, a compile error with its line and column, the fix, the accent and bubble colours, live preview, a live re-apply, day and night screenshots of `chatlist.list` and `settings.root`, export, import, and reset. The PNGs, the exported `.tgskin` and the app's window capture land in the output folder. Skins compile only in the sandboxed LoomCompileService, so the app must be signed: an ad hoc or unsigned build can't start the service, and every skin tool then fails with "Skin too large or compiler unavailable". `SkinToolFlowTests` in SettingsUI runs the same flow headless with an in-process compile session.

## Project operations

Use the exact `project` string returned by create, open or list. Quote it in shell commands. Every CLI subcommand accepts `--json`. Success prints `{"ok":true,"result":...}`. An error prints `{"ok":false,"error":"..."}` and exits nonzero.

| CLI after `loom dev` | MCP tool | Arguments and result |
|---|---|---|
| `projects` | `loom_list_projects` | Lists the projects created or explicitly opened with this credential, with their keys, names, plugin IDs and linked status. |
| `new plugin NAME` or `new screen NAME` | `loom_create_project` | `kind` and `name`. Creates an empty add-on or a standalone page add-on. |
| `open FOLDER` | `loom_open_folder` | Absolute `path`. Select that folder in Telegram's folder picker to link it: a panel over Loom Developer when it is open, else over the main window. It must contain `plugin.json`. Tools use separate project roots. If one registered project contains another, unlink one in the workspace to enable tool access. |
| `files PROJECT` | `loom_list_files` | Returns allowed project-relative paths. |
| `read PROJECT PATH` | `loom_read_file` | Returns UTF-8 `text` or `base64`, plus byte count. |
| `write PROJECT PATH INPUT-FILE` | `loom_write_file` | Supply `project`, `path` and exactly one of `text` or `base64`. Creates or atomically replaces a file. Answers with the `findings` of that file. |
| `delete PROJECT PATH` | `loom_delete_file` | Removes one file. A project must keep its manifest. |
| `run PROJECT` | `loom_run` | Starts the workspace runner at user trust and returns the immediate phase. Installation and any permission review continue in Telegram, with or without the Loom Developer window; Telegram loads its add-on service first when no add-on is installed yet. |
| `stop` | `loom_stop` | Stops a tool-managed run in a folder approved for this credential and invalidates its pending installation. Stop before switching the plugin ID of a running project. |
| `errors PROJECT` | `loom_diagnostics` | Returns severity, file, line, column and message. Locations use the file reported by the compiler, or the entry document when it supplies no file. Zero indicates a diagnostic without a source position. |
| `check PROJECT` | `loom_check` | Checks every document of the project. `--fix` repairs, `--fix --dry-run` shows the difference ([below](#check-a-project)). |
| `logs PROJECT [SINCE]` | `loom_logs` | Returns this project's entries from the workspace run console. Optional `since` is an exclusive Unix timestamp in seconds. |
| `shot PROJECT OUT.png` | `loom_screenshot` | Captures the first visual entry in an offline preview using fixture data. The CLI writes a PNG and MCP returns image content. A background-only add-on has no view to capture. |
| `tree PROJECT` | `loom_tree` | Returns up to 400 preview elements with kind, ID, frame in points, text and depth. |
| `docs QUERY` | `loom_docs` | `query`: a topic, a name, `prelude`, `design`, `components`, `telegram`, `skins`, `telegram-skins`, or words. Prints that topic or entry, else runs the same ranked search as `loom docs search`. `component`, `api` and `examples` are described under [Lookups](#change-telegrams-own-screens). |

## Check a project

`loom_check` compiles a project and looks for things its users would notice: a list that gets slow as it grows, a view that flashes when an animation ends, a clock that keeps the app awake. Call it when a change is complete, and again before you show, install or publish it. You needn't call it after an edit: `loom_write_file`, `loom_edit_screen`, `loom_write_screen` and `loom_write_app` answer with the `findings` of what they changed.

| Kind | CLI after `loom dev` | MCP argument |
|---|---|---|
| Add-on or game | `check PROJECT` | `project` |
| Telegram's own screen | `check screen ID` | `screen` |
| Loom app | `check app APP` | `app` |
| Skin (contracts, tokens, icons, contrast) | `check skin SKIN` | `skin`; the answer is that of `loom_skin_validate` and has no repairs |

A finding has `file`, `line`, `column`, `severity`, `message` (what is wrong and the better way to write it) and `repairable`. An error stops an installation or a publication, a warning doesn't.

- `fix: true` (`--fix`) writes the certain repairs and returns `repaired`, the `diff` and what is left. A repair that brings an error or removes no finding isn't written. It needs the same access as any other edit, and it can be undone: in the project's history, or with `loom_undo` for a screen.
- What goes wrong only while a page runs (rows that jump, pictures that flash, drawing for nothing) needs LoomDesktop and isn't part of the MCP answer: run `loom drive <screen-id> --check` in a checkout ([screen check](../../../packages/Loom/docs/screen-check.md)).
- `dry_run: true` with `fix` (`--fix --dry-run`) returns the same answer and writes nothing.

## Loom apps

A Loom app is one Loom document that runs as its own app next to Telegram ([apps.md](../apps.md)). These are MCP tools only; the CLI has no subcommands for them yet.

| MCP tool | Arguments and result |
|---|---|
| `loom_list_apps` | `{apps: [{app, title, permissions, approved, running}]}`. |
| `loom_create_app` | `app` (3 to 48 of `a-z`, `0-9`, `.`, `-`), `title`, optional comma-separated `permissions` and a base64 PNG `icon`. Creates the app with a starter document, or updates the manifest and icon. |
| `loom_read_app` | The manifest and `source`. |
| `loom_write_app` | `app`, `source`. Compiles first: `{installed: false, errors}` installs nothing; `{installed: true, running, findings}` reloads a running app at once. |
| `loom_run_app` | Starts the app, or reloads it. The first run asks for the user's consent in Telegram. |
| `loom_stop_app` | Quits the app. |
| `loom_inspect_app` | The running app's element tree, subscriptions, last compile error and log. |

## Worked example

With Allow AI Tools on, run the following in a shell with `jq` installed; Loom Developer can stay closed. The project ID can also be copied from the output of `loom dev projects`.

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

`loom dev errors` prints an empty array when the check found no errors or warnings. If the run requests a new permission, review it in Telegram. The screenshot shows the project rendered with fixtures even when a real run is waiting for consent.

## Wire protocol

The client opens a Unix stream socket per operation. It sends one UTF-8 JSON object followed by LF and reads one response followed by LF. Version 1 uses string request IDs and string parameter values, including the wire representation of `since`. Every authenticated operation includes the token. For example, the unauthenticated version handshake is

```json
{"v":1,"id":"1","method":"hello","params":{}}
{"v":1,"id":"1","ok":true,"result":{"version":1,"name":"Loom Developer","requestLimit":8388608,"fileLimit":4194304}}
```

A `pair` request carries `{"name":"Codex"}` in `params`. Approval returns `{"token":"<base64>"}` in `result`. Remove the `loom_` prefix from the MCP tool name to get the wire method. Screen methods take at most four parameters; `edits` travels as a JSON string, `steps`, `version` and `limit` as decimal strings and `dry_run` as `true` or `false`.

```json
{"v":1,"id":"2","method":"list_files","token":"<base64>","params":{"project":"<project key>"}}
{"v":1,"id":"2","ok":true,"result":["documents/main.loom","plugin.json","tests/main.test.loom"]}
{"v":1,"id":"3","ok":false,"error":{"code":"unauthorized","message":"Pair this tool with Telegram first."}}
```

A request that fails before its ID can be decoded may receive a null ID. Frames are limited to 8 MiB excluding LF. Files and PNGs have a 4 MiB wire ceiling. The editor also enforces its existing project limits of 64 KiB per text file, 512 KiB per image, 96 files and 1 MiB total. The MCP subprocess uses newline-delimited JSON-RPC 2.0 on stdin and stdout. [MCP stdio transport](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports) · [MCP tools](https://modelcontextprotocol.io/specification/2025-11-25/server/tools)

## Security review

- **When it listens.** Only while **Allow AI Tools** is on and an account is open: nothing listens with the setting off, after logout or once Telegram quits, and each of those ends the **Allow** pairings (they live only in memory; **Always Allow** pairings are saved). The socket is a local Unix socket; there is no network listener and no new entitlement.
- **Another local process.** The socket lives in `~/Library/Application Support/Telegram/LoomDev` (with a suffix for isolated profiles). Its directory has mode 0700 and the socket has mode 0600. Both ends check the effective peer UID. Only `hello` and `pair` work without a token. Approval issues 32 random bytes. Telegram persists the SHA-256 hash, tool name and pairing date. The displayed name is supplied by the client. Peer UID checks identify the operating-system user. Malware running as that user can impersonate an endpoint or read the CLI credential and act as a paired client. Removing the pairing revokes that token.
- **A malicious project folder.** Tools address known workspace folders and a fixed set of manifest, document, localization, test and image paths. Linking a folder requires selection in Telegram. Alternate spellings reuse the registered directory, and overlapping project roots are excluded from tool access so each edit has one permission policy. File operations walk component by component from directory descriptors with no-follow flags. Absolute file names, traversal, symlinks, hard-linked files and special files are rejected. Writes use a temporary regular file and atomic rename. Project assets and source compilation use the app's isolated services.
- **A hostile paired client.** The method and parameter allowlists, four-peer limit, read and approval deadlines, and byte budgets bound the interface. Creating a project or approving a folder in Telegram grants that credential access to its files, including edits and deletion. The first tool edit or run stops an existing manual run of that project and switches it to user trust. **Return to manual** in the access menu stops its tool run and clears folder access for all tools. Edited copies of installed plugins are excluded. A tool-managed project runs at user trust. The runner refuses installation over another plugin identity and sends permission requests through Telegram's existing consent review.
- **Changes to Telegram's own screens.** A paired credential can change every screen that isn't locked or sensitive, through the same code path as Dictator. The app checks, compiles and signs each override itself; overrides compile at override trust with the sensitive libraries refused, so a changed screen gets no reads its original lacked. Locked screens (sign-in, passcode, privacy, security, payments, wallet and the rest) are not listed and refuse changes. Every change is a version in the history: Original or `loom_revert_screen` undoes all of them, and removing the pairing stops further changes.
- **Lookups and design reviews.** `loom_docs`, `loom_component`, `loom_api` and `loom_examples` read the docs, the prelude, the library declarations and the build-time examples index, and change nothing. `loom_design_review` renders only a screen `loom_list_screens` lists (never a locked one), compiled against declaration-only libraries, so its sources return nothing and the pictures show the screen's synthetic mock scenario or its loading and empty states, never account data. It writes nothing.
- **A prompt-injected AI client.** Instructions in source, diagnostics or displayed text can influence the client's next call. The bridge exposes no shell, arbitrary window inspector, interaction driver, Telegram account query, or permission approval operation. Its screenshot and tree come from an offline renderer with fixture data and networking disabled. Logs contain project runner messages. A plugin running in the real app can exercise permissions the person grants it there. Those grants and results are separate from the tool's credential and inspection responses.

### Processes running as your macOS user

Pairing identifies a credential held by a local process. Tool names are self-reported. Code running as your user can read the CLI token file, request pairing under any name, connect to or impersonate the socket, edit project files directly, read add-on storage and operate the UI.

Both pairing and add-on permission review assume a human clicks Allow. A tool with Accessibility or UI automation, including the Debug dev inspector, agent-desktop, Dictator or computer use, can press Allow on either prompt.

Read an add-on’s code before granting chat access. The permission sheet identifies the tool that requested the run. An add-on can store what it reads, and another process running as your user can read that storage. Later edits to a tool-managed add-on can retain approved permissions without another review. If its installed version has a read grant such as `messages.read`, `contacts.read` or `profile.read`, a changed package requires a fresh review before it can use those grants.

A project you run yourself with **Full access** hot-reloads changes written directly to its folder. An AI tool with filesystem access can make such changes outside the bridge. Those writes bypass the conversion to a tool-managed project and its permission review.
