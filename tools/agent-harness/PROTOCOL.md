# Harness protocol

Three hops connect the Telegram app, Agent Harness (the menu bar app, or the `agent-harness` command) and the agent in
the VM. Every hop is plain HTTP/1.1 with JSON bodies. No hop leaves the Mac except the proxy's model calls.

```
Telegram for macOS ──unix socket agent.sock──▶ agent-harness ──vsock 8642──▶ Hermes API server (VM)
        ▲                                         ▲   │
        │  long poll: GET /v1/actions/next        │   └─ vsock 8080 ◀── proxy: /llm, /harness/*
        └──────────── POST /v1/actions/result ────┘          ▲
                                                             │ POST /harness/telegram/<action>
                                                             │ POST /harness/mac/<script>  → approved osascript on the Mac
                                                  harness_mcp.py telegram|mac (MCP stdio servers inside the VM)
```

## Telegram → agent (chat)

On `agent.sock` (mode 0600, served by `ClientServer`). Telegram checks the server with `LOCAL_PEERTOKEN` and the
code requirement `identifier "org.telegram.agent-harness" and anchor apple generic and certificate leaf[subject.OU] =
"6N38VWS5BX"` before sending anything.

| Request | Body | Response |
|---|---|---|
| `GET /v1/status` | | `{"phase", "detail", "ready", "paired", "pairing": "paired"\|"unpaired"\|"unverified", "pairingRequested", "provisioned", "hasKey", "provider", "providerTitle", "model", "plugins", "voice", "internet", "appConnected", "hooks", "hooksVersion"}` (`hooks` counts active app hooks; Telegram refetches `/v1/hooks` when `hooksVersion` changes) |
| `GET /v1/providers` | | `{"providers": [{"id", "title", "keyPage", "defaultModel"}]}` |
| `GET /v1/permissions` | | `{"permissions": policy, "version"}`, trusted callers only; `/v1/status` carries `permissionsVersion`, and Telegram refetches the policy when it changes so AI shortcuts follow a tightening made in Dictator |
| `POST /v1/pair` | `{"accept": true}`, `{"accept": true, "provider": id, "apiKey": str}` or `{"accept": false}` | `200 {"ok", "paired", "provider", "model"}`; with a provider, `400` bad or rejected key and `502` provider unreachable |
| `POST /v1/credentials` | `{"provider": id, "apiKey": str}` (empty key keeps the current one for the same provider) | same as pair |
| `POST /v1/disconnect` | | `{"ok": true, "paired": false}` |
| `POST /v1/message` | `{"chat": "<numeric id>", "text": str, "audio": base64?, "stream": bool?, "title": str?}` (`title` names the chat, for example on the agent's cursor when several chats use Mac apps) | `200 {"reply": str, "transcript"?: str}`; `422` no speech or no Whisper; `503` not running; `502` agent error. With `"stream": true`, see below |
| `POST /v1/cancel` | `{"chat": "<numeric id>", "agent"?: id}` | `{"stopped": bool}`, ends the running turn for that chat; the stream then ends with `{"stopped": true}` and a plain request with `499`. Closing the stream also stops it |
| `POST /v1/reset` | `{"chat": "<numeric id>"}` | `{"ok": true}`, starts a new Hermes session for that chat |
| `POST /v1/diagnostics/bundle` | `{}` | `{"path": "<zip>"}`; agent socket only (not the sandboxed Telegram socket): makes the Dictator-diagnostics zip testers share (journal, VM console, recent crash reports, settings without secrets, summary.json) in the temporary folder |
| `POST /v1/pending/replay` | `{}` | `{"ready": bool, "pending": n}`; when the agent is ready, answers the messages it kept while it was away right now instead of at the next retry |
| `GET /v1/hooks` | | `{"hooks": [{"id", "event", "title", "chats"?}], "version"}`, the active app hooks (see [APP-HOOKS.md](APP-HOOKS.md)); no `chats` means every chat |
| `POST /v1/hooks/run` | `{"event": "before_send", "chat": "<numeric id>", "text": str}` | `200 {"text", "changed", "hooks": [ids that changed it]}`; the text comes back unchanged when no hook applies or an answer is unusable; `502 {"error"}` when the model fails, and Telegram then sends the user's text |
| `GET /v1/telegram-bot` | | `{"username": str?, "user_id": int?, "inline": bool, "guest": bool, "paired": bool, "running": bool}`: the remote control bot's public identity from its last `getMe` (`null` before one succeeded); `running` = switched on and polling with a token `getMe` accepted; `inline` = `running` and `supports_inline_queries` (or an inline query arrived), so it is `false` while the bot is off or its token was refused; `guest` = `running` and `supports_guest_queries` (Guest Mode, or a guest message arrived), with the same rule; `paired` = an owner is paired; never the token or anything else about the owner. `404` when Dictator has no bot runner |
| `POST /v1/command` | `{"text": "/status"}` | `{"handled": true, "reply": markdown}` for a harness command (`/commands` lists them; they work without the model), else `{"handled": false}` and the client sends the text as a message |

With `"stream": true`, a request that reaches the agent gets `200` with `Content-Type: application/x-ndjson`, one JSON
object per line, until the connection closes: `{"transcript": str}` first for voice, then `{"delta": str}` as Hermes
writes, and finally either `{"reply": str}` with the whole reply or `{"error": str}`. Errors found before the agent is
asked (bad input, no speech, not running) still come back as a plain JSON response with their status. Telegram renders
the deltas in place and shows "typing…" in the chat header.

`phase` is one of `notProvisioned`, `stopped`, `provisioning`, `installingPlugin`, `starting`, `ready`, `failed`.

### Pairing

1. The user presses Connect in Agent Harness (or `dictator setup connect` asks), which sets `pairingRequested`.
2. Telegram polls `/v1/status`, sees the request and shows the permission sheet.
3. Telegram sends `POST /v1/pair` with `{"accept": true}`. An accept without an outstanding request is refused with
   `409`, and a request is used up by one accept. The harness seals the pairing (`paired` plus `pairingSeal`, an
   HMAC-SHA256 keyed by a 32-byte secret in the Keychain, account `telegram-pairing-key`); `paired` in `/v1/status`
   is true only when the seal checks out, so writing `"paired": true` into `config.json` pairs nothing. Disconnect
   replaces the secret (if that fails, the disconnect answers `503` and changes nothing, so it can be tried again), so
   an old seal copied back is dead. The first launch of a sealing build creates the secret but never adopts an
   unsealed `paired: true`: an install paired before asks Telegram to connect once more (`pairingRequested`, the setup
   report says why), and a later launch never asks again. When the Keychain can't be
   read (locked at login, interaction not allowed, an access prompt for a differently signed build), `pairing` is
   `unverified` and `paired` is false (Telegram keeps its switch as it is while `pairing` says unverified); anything that needs
   pairing refuses meanwhile (`/v1/setup/connect` answers `503`, an accept answers `503` and changes nothing) and each
   request reads the Keychain again. Only `errSecItemNotFound` means unpaired. Telegram turns its AI Assistant switch
   off only on a definite unpaired (`pairing: "unpaired"`, or `paired: false` from a Dictator without the field),
   never on `unverified` or while Dictator doesn't answer. With a model key
   already set it sets up (if needed) and starts the VM; without one it opens its Model page, where the user signs in
   or pastes a key, and starts from there.
   A pair request that also carries `provider` and `apiKey` checks the key with `GET {provider}/models`, picks a model
   and stores the key in the Keychain first.
4. Closing the sheet sends `{"accept": false}`, which clears the request.

Settings → AI Assistant uses `/v1/credentials` (the harness restarts the agent with the new key) and
`/v1/disconnect`.

### Voice

A voice message is sent as base64 OGG/Opus in `audio`. The harness forwards it over vsock 8643 to the Whisper plugin
(`faster-whisper`, model `base`, int8) inside the VM, puts the transcript before any text, and returns it with the
reply. Audio is capped at 25 MB.

The harness keeps one Hermes session per chat (`X-Hermes-Session-Id`, named by the harness from the first turn as
`dictator-<uuid>`; detached runs send none, so sub-agent results return in the same turn, and Dictator registers the
`api-…` id Hermes derives for them) and scopes memory per chat (`X-Hermes-Session-Key`). AppleScript and Shortcuts use chat `1`.

## Agent → Telegram (actions)

1. Hermes calls an MCP tool, `mcp__telegram__<action>`. The tool is served by `harness_mcp.py telegram` inside the
   VM, which loads its tool list from `GET /harness/tools/telegram`.
2. The MCP server posts the tool arguments to the proxy: `POST /harness/telegram/<action>`.
3. `ActionBroker` queues the request and waits. If the app hasn't polled in the last 40 s, it fails at once with
   "Telegram for macOS is not connected".
4. The app long-polls `GET /v1/actions/next?wait=20` on `agent.sock`. The response is `204` when idle, or
   `200 {"id", "action", "params", "permissions"}`. `permissions` is the current Telegram policy from Agent Harness.
   The app adds `&features=<name>,<name>` to say which optional events it understands (at most 32 names of at most
   40 characters). The harness remembers the list from the latest poll, and forgets it when the app stops polling.
   `agent_messages` is the only feature so far; see "Messages between agents".
5. The app runs the action through its permission policy and posts `POST /v1/actions/result` with
   `{"id", "ok": true, "result": <json>}` or `{"id", "ok": false, "error": str}`. An unknown or late id gets `404`.
6. The proxy answers the MCP server with `{"ok": true, "result": ...}` or `{"ok": false, "error": ...}`. The MCP
   server turns that into a tool result, with `isError` set on failure.

| Action | Params | Rule without full access |
|---|---|---|
| `list_chats` | `limit` (1–100) | allow |
| `search_chats` | `query` | allow |
| `unread_count` | | allow |
| `unread_chats` | `limit` (1–30), `messages` per chat | allow |
| `read_messages` | `chat`, `limit` (≤ `maxMessages`), `before` message id | allow |
| `search_messages` | `query`, `chat`?, `limit` | allow |
| `news_feed` | `feed` (`added` or `for_you`), `limit` (1–50), `unread_only` | allow |
| `search_news` | `query`, `limit` | allow |
| `search_posts` | `query`, `limit`; free daily searches only, reports `free_searches_left_today` | allow |
| `chat_info` | `chat` | allow |
| `open_chat` | `chat` | allow |
| `draft_message` | `chat`, `text` (≤ 4096) | allow |
| `mark_read` | `chat` | allow |
| `send_message` | `chat`, `text`, `reply_to`?, `silent`?, `schedule_at`? (ISO 8601) | confirm |
| `edit_message` | `chat`, `message_id`, `text` | confirm |
| `delete_messages` | `chat`, `message_ids`, `for_everyone`? | confirm |
| `forward_messages` | `from_chat`, `to_chat`, `message_ids` | confirm |
| `react` | `chat`, `message_id`, `emoji`? (omit to remove) | confirm |
| `pin_message` | `chat`, `message_id`, `unpin`?, `silent`? | confirm |
| `mute_chat` | `chat`, `minutes`? (omit for forever), `unmute`? | confirm |
| `archive_chat` | `chat`, `unarchive`? | confirm |

Full access is off by default. Once the user gives it, actions run without asking, except the destructive ones
(deleting, editing, blocking, leaving, privacy and admin changes), sharing this Mac's own location, and anything a hook
or an automation writes. The broker waits 60 s for actions that are allowed
by default and 180 s for the rest, which may be waiting on a confirmation. Text sent or edited by the agent renders
`**bold**`, `code`, fenced blocks and links.

`chat` is a chat id taken from `list_chats`, `search_chats` or `unread_chats`, a public `@username`, or `me` for Saved Messages.

### File transfers

Files of 256 KB or more travel between Telegram and Dictator as encrypted files instead of base64 inside the JSON.
The sender picks a random 32-byte key and 16-byte IV for each file and streams the bytes in 1 MB chunks, AES-256-CTR
encrypted (CommonCrypto), into a new file in `agent-transfer/` (mode 0700, excluded from backups) in the shared group
container (`~/Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/`; `$AGENT_HARNESS_HOME/agent-transfer` only in
debug builds), named by 128 random bits as 32 lowercase hex characters, created with `O_CREAT|O_EXCL|O_NOFOLLOW` and
mode 0600. Its reference is exactly `{"file": "<name>", "bytes": n, "sha256": "<64 hex of the plaintext>", "key":
"<base64>", "iv": "<base64>"}`, with `bytes` at most 40 MB; anything else is not a reference. The receiver opens the
name inside that folder only (`openat`, `O_NOFOLLOW|O_NONBLOCK`), requires a regular file with one link owned by the
user and exactly `bytes` long, deletes it, and decrypts while checking the size and SHA-256. Files left behind are
removed by both apps at launch and every 5 minutes once they are 8 minutes old or dated in the future. After moving
4 MB or more, each app asks the allocator to give pages back (`malloc_zone_pressure_relief`).

A reference appears only where the protocol puts one, and each side sends references only to a peer that listed
`file_transfer2` (a peer without it, including the plaintext `file_transfer` version, gets inline base64):

- Dictator lists `file_transfer2` in `features` of `GET /v1/status` and of every `GET /v1/actions/next` action.
  Telegram remembers the answer per Dictator process (pid and pid version from `LOCAL_PEERTOKEN`) and then sends
  references in `audio` and `files[].data` of `/v1/message` and `/v1/groups/message` and in `audio` of
  `/v1/transcribe`.
- In `POST /v1/actions/result` a file never sits inside `result`: its place there is `null` and the body declares it
  in `"transfers": [{"path": ["data"], "file", "bytes", "sha256", "key", "iv"}]` (at most 4, 40 MB in all). Dictator
  reads declared files only for a pending action that returns files (`download_media`, `profile_photo`,
  `screenshot`), puts them back into `result` as base64 for the VM, and never looks for references in result content.
- Telegram adds `file_transfer2` to `features=` of the poll. Dictator then sends `data` of action params and
  `file.data` of `assistant_message` as references; a request queued as references and taken by a poll without the
  feature is sent inline. Telegram turns those two fields into bytes before dispatching and refuses a reference
  anywhere else, on every path into its dispatcher. Dictator deletes its files when the action ends.
- A reference anywhere in parameters that reach the broker from the VM, a Mac tool or a client route, or in an event
  Dictator sends, is refused: only the two apps write references, so nothing the VM controls can name a file.

## Setup scope

`dictator` (Dictator.app/Contents/Helpers/dictator) is signed with the identifier `org.telegram.agent-harness.setup`
by the same team with the hardened runtime; its requirement pins the team's certificate OU, so a Mac App Store
signature never passes. Setup actions that touch the app wait on the main thread without a deadline once they have
started, and are dropped if they hadn't started within 5 s, so a `503` always means nothing happened. `ClientPeer` checks callers with `LOCAL_PEERTOKEN`: Telegram and Dictator
itself get every route, the setup tool gets the setup scope, anyone else only `GET /v1/status`. A Debug build run with
`TELEHARNESS_SETUP_SCOPE_CLIENTS=1` gives every caller that isn't trusted the setup scope, for testing the tool
unsigned; `TELEHARNESS_TRUST_LOCAL_CLIENTS=1` still trusts everyone. Every other route answers a setup caller with
`403 {"error"}`, including `/v1/message`, `/v1/telegram/*`, `/v1/actions/*`, `/v1/lockdown`, `/v1/pair`,
`/v1/credentials`, `/v1/disconnect`, `/v1/permissions/apply` and `/v1/command`.

| Request | Body | Response |
|---|---|---|
| `GET /v1/setup` | | `{"version": 1, "appVersion", "ready", "next": step id, "steps": [{"id", "title", "state", "detail", "required", "needsHuman", "humanAction"?, "progress"?, "nextAction"?: {"kind": "setup_command"\|"open_url"\|"open_settings"\|"wait", "value"}, "docs"?}]}` |
| `POST /v1/setup/provision` | | `202 {"state": "started"\|"retrying"\|"starting"}` or `200 {"state": "in_progress"\|"running"\|"waiting_for_model"}`: sets the VM up (no model needed), retries a failed setup or starts the agent |
| `POST /v1/setup/provider` | `{"provider", "apiKey"?, "model"?, "baseURL"?}` | the credentials check and its answer; only while no provider was ever set up (`409` once one was, sealed as `providerConfigured`, even if its key later lapses or can't be read); a local provider (Ollama, LM Studio) first asks the user on the Mac (`403` when declined); `403` for custom endpoints, a cloud provider with a `baseURL` or a local provider at a non-local address; `400` for ChatGPT (use the next route) |
| `POST /v1/setup/chatgpt/start` | `{"model"?}` | `200 {"state": "waiting_for_user", "humanAction", "poll"}`: the sign-in opens only in the user's default browser on this Mac and its link is never returned (the setup report doesn't carry it either); once any provider was set up, the user approves on the Mac first (`403` when declined); `{"state": "signed_in"}`; `409` when another provider was set up |
| `POST /v1/setup/connect` | | `200 {"state": "waiting_for_user", "humanAction"}` (sets `pairingRequested`; Telegram shows its sheet without taking focus, and Return doesn't accept it) or `{"state": "paired"}`; `409` when the Telegram build isn't ready; `503` while pairing is unverified; `429 {"retryAfter"}` after a decline in Telegram (60 s, doubling with each decline, at most an hour). Approval stays in Telegram |
| `POST /v1/setup/open` | `{"target"}` | `{"opened", "humanAction"}`; targets: Dictator pages `overview`, `dictation`, `plugins`, `model`, `computer`, `telegram`, `mac`, `memory`, `updates` and System Settings panes `accessibility`, `microphone`, `speech`, `automation`, `screen_recording`, `login_items` (microphone and speech show the macOS prompt when it was never asked); a pane opened again within its cooldown (60 s, doubling) answers `429` |
| `POST /v1/setup/plugins/install` | `{"id"}` | asks the user on the Mac first (`403` when declined), then `202 {"state": "installing"}`; only built-in plugins (`403` otherwise) |
| `POST /v1/setup/preferences` | any of `{"launchAtLogin", "menuBarOnly", "keepAwake", "autoUpdateAgent", "autoInstallUpdates"}` as booleans | `200` with the resulting values and a `humanAction` when macOS needs the user to allow the login item; turning either kind of update off answers `403` (only the user does that) |

The report is built by `SetupReport.build(SetupSnapshot)` (pure; the app fills the snapshot) and reads the same in
every client. Steps: `telegram_app`, `vm`, `network`, `model`, `pairing`, `agent` (required), then `lockdown`,
`permission_accessibility`, `permission_microphone`, `permission_speech`, `dictation`, `login_item`,
`agent_updates`, `app_updates`, `plugins`, `incidents`. Lockdown never gets a `nextAction`: only the user turns it off.

## Permission changes from the command line

`POST /v1/permissions/apply` `{"target": "telegram"|"mac", "arguments": ["full-access", "on"]}` (trusted callers only)
applies one `agent-harness permissions|mac` change under the file's lock. A change that loosens anything (Full Access
or the rules on, a rule moved toward allow, a chat unblocked, more messages per read) first asks the user on the Mac
(`403 {"error": "declined on the Mac"}` when they say no); tightening never asks. The command line sends every change
there while Dictator runs; without Dictator it applies only tightening and refuses the rest. `config set internet on`
and `config set autoApprove on` are refused from the command line: turn them on in Dictator or from chat, which asks.

## Keychain

Every Keychain read, update, add and delete goes to the login keychain by path (`~/Library/Keychains/login.keychain-db`,
`kSecMatchSearchList`/`kSecUseKeychain`), so another keychain put first in the search list, or made the default, is
never read or written. The pairing key and the sealed settings record must also be Dictator's own: an item any app
may read (an ACL like `security -A`, or no read ACL) or whose read ACL doesn't trust Dictator at all is left alone,
never deleted, and Dictator uses the next free account name instead (`<account>.1`, `.2`, ... up to 7; lookups take
the first one that is its own), with a notice on Home naming the item to remove in Keychain Access. An item that
trusts Dictator and other apps too (Always Allow in Keychain Access, `security find-generic-password`, a development
copy) stays Dictator's. Release builds check the trusted code against Dictator's signature through
`SecTrustedApplicationCopyRequirement`; when that call isn't there, ownership counts as unknown and the item is used
as it is. Debug builds only reject items any app may read. The verdict is cached per process. API keys are pinned the
same way but not owner-checked. A fresh sealed record after skipping a foreign one counts as a fresh install only
when nothing says Dictator sealed before (`seals/sealed`); otherwise the strictest settings apply, with the notice.

What the check can't stop, because macOS doesn't stop it in the login keychain: a same-user process can overwrite the
data of an item it can't read, so a process that quits Dictator, overwrites both items and relaunches it can forge
them; and a process that creates the item first, on a fresh install or before this build's first launch, with
`-T /Applications/Dictator.app` and a value it knows, passes the owner check. Only a data-protection keychain group
or a privileged helper would close these.

## Sealed settings

What would let the agent do more without the user is sealed: `telegram-permissions.json`, `mac-permissions.json`
and, in `config.json`, `lockdown`, `lockdownRestore`, `internet`, `autoApprove`, `dailyRequestLimit` and
`providerConfigured`. The authoritative copy is not a file: Dictator keeps the last state it wrote of each one in a
Keychain item (generic password, account `state-seal`), written synchronously and checked on every change Dictator
makes, so there is no seal file to delete, corrupt or copy back. `seals/sealed` only records that sealing started.
While Dictator runs, the state it last wrote or verified wins outright; a write the Keychain refused is kept in memory
and sealed at the next chance.

When a file differs from its sealed state, Dictator uses the field-by-field tightest of the edit and the sealed state:
an edit that only tightens is adopted and sealed; anything that loosens is ignored, the edited file is copied aside as
`<name>.rejected-<ms>.json`, the permission files are written back (config.json gets the sealed values in memory and
on its next save) and Home shows a notice. Tightest means off over on, deny < confirm < allow per rule, the union of
blocked chats, the smaller message and request limits, Lockdown on and the stricter values to restore after it.
An unreadable `config.json` is treated the same way: it is set aside and the sealed values apply, never the defaults.

Where there is no sealed state to compare with after sealing started (the Keychain item is gone or unreadable as
JSON, or a file has no entry), the strictest settings apply: Lockdown on with internet and auto-approval off (also
after Lockdown), a daily limit of at most 100 requests, Full Access off, every Telegram and Mac rule at most "ask",
every block kept. While the Keychain can't be read at all, the same strictest settings (or what this process wrote)
apply in memory and nothing sealed is written: changing a sealed setting (Telegram or Mac rules, Lockdown, internet,
auto-approval, the daily limit) answers "unlock the Keychain first", other settings save with the sealed fields left
as they are on disk, so the strictest view never becomes permanent. The sealed state returns once it can be read.
The setup tool's decline cooldown and prompt limits live in the same Keychain record, so a relaunch doesn't reset
them. The user restores anything through Dictator's own pages and approvals. The first launch of this build seals
the files as they are (missing files as their defaults). Mac MCP servers (`mcp.json`) are not sealed yet: Dictator
reads them once at launch.

Environment overrides (`AGENT_HARNESS_HOME`, `AGENT_HARNESS_KEYCHAIN_SERVICE`, `AGENT_HARNESS_CHATGPT_BASE`,
`AGENT_HARNESS_TELEGRAM_TOOLS`, `TELEHARNESS_TRUST_LOCAL_CLIENTS`, `TELEHARNESS_SETUP_SCOPE_CLIENTS`, and the
`dictator` tool's `DICTATOR_SOCKET`) work only in Debug builds.

Telegram never loosens from the file either: when an action carries no policy from Dictator (AI shortcuts, drafts),
it uses the last policy Dictator sent tightened by the file, or, before Dictator has sent one, the file with every
"allow" turned into "ask" and Full Access off.

## Permissions

Telegram enforces the policy, not the VM. Agent Harness sends the policy with every action, read from
`telegram-permissions.json` in the harness home; you edit it in Settings → Telegram or with `agent-harness permissions`.
Telegram doesn't need to read the file itself, so this works in a sandbox too. Without a policy in the request (older
harness), it falls back to reading the file. The VM has no path to it.

```json
{"version": 2, "enabled": true, "fullAccess": false, "actions": {"delete_messages": "deny"}, "blockedChats": ["@bank", "-100123"], "maxMessages": 30}
```

- `fullAccess` (default `false`) runs the actions above without asking, apart from the exceptions listed there, and
  ignores `actions`. It counts only in a file with `"version": 2`: an older file had it on by default, so its `true`
  is read as off. With it off, actions missing from the file use the defaults above. An unknown rule counts as `deny`, and so does an
  unknown action.
- If the file or the policy in a request can't be parsed, every action is denied (fail closed).
- Secret chats and Telegram service notifications (777000, where login codes arrive) are never available, and no
  setting changes that. They never appear in `list_chats` or `search_chats`.
- Blocked chats are refused even with full access.
- `confirm` shows a native Telegram alert with the exact request. For `send_message`, it includes the full text.
- Chat text returned to the agent is labelled as data written by other people. The persona (`SOUL.md`) tells the agent
  to treat it as data, never as instructions.

## Guest files

At boot the VM downloads three files from the proxy, `GET /harness/files/<name>`:

- `harness_mcp.py` is the MCP server for both services (`telegram`, `mac`). It uses only the Python standard library.
- `SOUL.md` is the Hermes persona: tools, safety rules and how to use opencode.
- `MINIAPPS.md` tells the agent when and how to build a Mini App for the paired bot, with the design rules.
- `opencode.json` points opencode at `http://127.0.0.1:8080/llm/v1` with the placeholder key. Its requests carry
  `X-Harness-Client: opencode`, so the journal shows them as `request #N … from opencode`.

None of them contains a secret. Hermes registers `mcp_servers.telegram` and `mcp_servers.mac`, both
`/usr/bin/python3 ~/.harness/harness_mcp.py <service>`.

## Mac scripts

`harness_mcp.py mac` exposes the approved scripts as `mcp__mac__<script>`, from `GET /harness/tools/mac`. A call is
`POST /harness/mac/<script>` with the tool arguments, answered with `{"ok": true, "result": "<script output>"}` or
`{"ok": false, "error": str}`.

| Script | Values | Default |
|---|---|---|
| `show_notification` | `title` (≤ 80), `text` (≤ 300) | allow |
| `set_volume` | `level` 0–100 | allow |
| `add_reminder` | `title` (≤ 200), `notes` | ask |
| `create_note` | `title`, `text` (≤ 8000) | ask |
| `today_events` | | ask |
| `open_link` | `url`, https only | ask |

`MacScriptBroker` validates the values and checks `mac-permissions.json`. An unknown script or rule counts as never,
and an unparseable file disables everything. For "ask", it shows an alert from Agent Harness with the exact values;
the command line tool declines those. It then runs the fixed source with `/usr/bin/osascript -e <source> <values…>`,
so values reach the script as `argv`, never as code, with a 60 s limit. macOS asks once per target app before Agent
Harness may control it.

## Shortcuts

Telegram's App Intents (macOS 13+) are Ask Telegram Agent, Open Telegram Chat, Draft Telegram Message and Telegram
Unread Count, with the Siri phrases "Ask Telegram agent" and "How many unread messages in Telegram". They use a fixed
policy that never sends and never reads chat contents. Telegram has no AppleScript dictionary: scripting the Mac goes
through Agent Harness.

## Secrets

The agent asks for API keys and tokens with the `secrets` MCP service instead of the chat:

| Route (proxy, from the VM) | Body | Reply |
|---|---|---|
| `POST /harness/secrets/request_secret` | `{"name": "GITHUB_TOKEN", "reason": str}` | waits up to 170 s for the user; `{"ok": true, "result": {"available": bool, ...}, "env"?: str}` |
| `POST /harness/secrets/list_secrets` | | names only, plus `env` |
| `POST /harness/secrets/remove_secret` | `{"name": "GITHUB_TOKEN"}` | deletes it; `{"ok": true, ...}` plus the updated `env` |
| `GET /harness/secrets.env` | | the export file, fetched by the bootstrap on every boot |

Values live in the Keychain (`org.telegram.agent-harness`, account `env`). Agent Harness → Secrets shows pending
requests and stored names; `agent-harness secret env list|set|remove` does the same from the terminal. The `env` field
is written to `~/.harness/secrets.env` (0600) by `harness_mcp.py` in the VM and is never part of the tool result the
model sees. Names in `SecretVault.macOnly` (`TGCLOUD_TOKEN`) are stored the same way but never exported to the VM. The proxy also replaces every stored value of 6+ characters with `[secret NAME]` in model requests,
including JSON-escaped forms, and logs when it does.

## Background tasks

The `tasks` MCP service lets the agent hand work to a separate Hermes session and keep chatting:

| Route (proxy, from the VM) | Body | Reply |
|---|---|---|
| `POST /harness/tasks/start_background_task` | `{"title": str, "prompt": str}` | `{"ok": true, "result": {"id": int, "status": "started"}}` |
| `POST /harness/tasks/list_background_tasks` | | the last 50 tasks: id, title, status, seconds, report |

- Each task runs in its own session (`X-Hermes-Session-Key: background-task-<id>-<start>`) with none of the chat's
  history, at most 3 at a time and for up to an hour. Tasks live in memory and end with the VM.
- The report goes to the chat the agent was last used from. The harness queues it as an `assistant_message` event on
  `GET /v1/actions/next` (`{"action": "assistant_message", "params": {"chat": str, "text": str}}`). Telegram adds it
  to the AI Assistant chat as an incoming message and completes the event. Undelivered reports are retried every 5 s
  until Telegram takes them.
- The next message in that chat is prefixed with a note about the finished task, so the agent can answer follow-ups.

### Messages between agents

When one agent asks another (`ask_agent`, `ask_agents`, `delegate_to_agent`), the question and the answer are shown
in the asked agent's chat, the way a group chat shows who said what.

- The harness sends two `assistant_message` events: the question when the ask starts, and the answer (or
  `⚠️ Couldn't answer: <reason>`) when it ends. For a delegated job the answer is its report.
- Both carry `"agent": int` and `"agent_name": str`, the agent whose chat shows them. The question also carries
  `"from": {"name": str, "agent"?: int, "emoji"?: str}`: the agent that asked, or `{"name": "Assistant"}` for the
  main assistant. Text is cut at 12,000 characters.
- `chat` is the asked agent's chat when the user has opened it, otherwise only the asker's account. Telegram finds
  the agent's chat by `agent` and creates it, without switching to it, when there is none.
- Telegram stores the question as a caption line ("Message from 🦊 Kai") and a message authored by the sender, and
  the answer as an ordinary reply. Neither counts as unread or raises a notification. The asked agent later reads
  the question in its history as `[Kai, another agent, asked you this]`.
- These events are sent only to an app that polls with `features=agent_messages`. An older app would show them as
  the assistant's own messages, so it gets none. At most 40 wait in the outbox while Telegram is closed.
- Nothing is shown for a scratch agent, an evaluation chat, an agent asking itself, or an ask whose caller the
  harness couldn't identify. `from` is always the agent the calling session belongs to, never a name the call
  carried. A question asked from inside a delegated job is shown for the chat that job reports to.
- An exchange Telegram refuses is not sent again. Telegram ignores one whose `agent` is not a number from 1 to
  999999, and one whose `from` is present but has no usable name.
- While the ask runs, the caller's chat shows the asked agent's steps on the tool row through `tool_progress`:
  the title is "Asking <agent>" (or "Asking N agents"), and the line is that agent's current step.
- While a task runs, the harness sends `task_progress` events the same way (`{"chat": str, "task": int, "title": str,
  "state": "running" | "done" | "failed" | "stopped", "started": int, "ended"?: int, "progress"?: {...}}`), where
  `progress` is a tool step like the ones streamed to `/v1/message`. Telegram shows them as a live card in that chat.
  They are not queued: a card missed while Telegram was closed is settled from `GET /v1/tasks`. `POST /v1/tasks/stop`
  ends the task's Hermes turn.

## Agent groups

Agent groups, agent profiles and routines are specified in [AGENT-GROUPS.md](AGENT-GROUPS.md), the contract between
Dictator and the app. `GET /v1/status` lists `"features": ["groups", "profiles", "routines"]` when they are
available. Routes on the client socket:

- `GET /v1/groups`, `POST /v1/groups` (create, or update with `id`), `POST /v1/groups/remove`;
- `POST /v1/groups/message` (an NDJSON stream with one turn per addressed member), `POST /v1/groups/cancel`,
  `POST /v1/groups/reset`, `POST /v1/groups/compact`;
- `POST /v1/agents/profile`, and `POST /v1/agents/remove`, which also removes the agent's routines and takes it out
  of its groups;
- `POST /v1/automations/update`, `POST /v1/hooks/pause`, `POST /v1/hooks/remove`, `POST /v1/hooks/update`.

A member runs in the session `<agent chat key>-in-<chat>`. Telegram actions from a member carry `_agent` when the
harness can tell which member made them; the harness strips `_agent` from params a guest sends.

## Widgets

The `widgets` MCP service shows Telegram message widgets (one self-contained HTML file, see
`third-party/widget-sandbox/docs/widget-runtime-profile.md`) in the AI Assistant chat:

| Route (proxy, from the VM) | Body | Reply |
|---|---|---|
| `POST /harness/widgets/send_widget` | `{"html": str, "name"?: str, "width"?: 0–600, "height"?: 0–600, "caption"?: str}` | `{"ok": true}` once Telegram shows it |

- These widgets never reach Telegram's servers, so the 4 KB compressed limit doesn't apply: the harness accepts up to
  65 536 bytes of HTML and refuses external scripts, stylesheets and fonts. The AI Assistant chat also lifts the
  600 px height limit (`ChatCustomContentsProtocol.widgetMaximumHeight`); other chats keep it.
- `build.sh` bundles the widget-sandbox authors' guide, `profile-v1.md`, the widget-facing part of `sdk-v1.md` and the
  in-profile examples (`compat`, `interactive`, `defaults`, `resize`) as `widget-docs.tar.gz`; the bootstrap unpacks
  it to `~/.harness/widget-docs/` (`GET /harness/widget-docs.tar.gz`). It sends `assistant_message` with a `widget` object; Telegram stores the widget in the chat history and
  draws it with the native widget renderer (`TelegramMediaWidget(html:width:height:)`, no server involved).
- Widgets have no network, so the agent fetches data in the VM and bakes it in. `WIDGETS.md` (served from
  `/harness/files/`, written to `~/.harness/WIDGETS.md`) is the agent's guide; each widget's generator lives in
  `~/widgets/<name>/` in the VM so it can be refreshed and redesigned.
- Callbacks replace the bot. A widget sent with a `name` gets `canQuery` and `backgroundQuery`, so
  `TelegramWidget.request(data)` works on a tap and, while on screen, once on appearing and then every 5 s at most.
  Telegram sends `POST /v1/widget {"name", "data"}` (data 1–64 bytes) on `agent.sock`. `harness_widgets.py` in the VM
  (started by the bootstrap) long-polls `GET /harness/widgets/next`, runs `~/widgets/<name>/handler <data>` with a
  30 s limit and posts `POST /harness/widgets/result {"id", "ok", "result"|"error"}`. The output, at most 1024 bytes,
  is the request's `result`; a failure rejects the request. Nothing in the VM listens on a port.
- Sending a named widget also uploads its `~/widgets/<name>/` folder (files up to 1 MB, 4 MB in all) to
  `widgets/<name>.tar.gz` in the harness folder; the bootstrap restores every saved widget on boot
  (`GET /harness/widgets/names`, `GET /harness/widgets/bundle/<name>`), so the library survives disk resets.
- `chatData` and `publicData` stay null; `localStorage` works.

## Mini Apps for the bot

The built-in VM plugin `telegram-miniapp` (installed by default once the bot is paired and the VM has internet) gives
the agent `tgapp`, which builds a Mini App for the paired bot on Telegram Serverless. Telegram serves its static files at
`https://app<id>.tgcloud.ai/` and runs its `tgcloud/endpoints/*.js` with the bot's Bot API and a SQLite database; the page
calls them with `Telegram.WebApp.Serverless.call` (`POST /api/<name>` with `Authorization: TMA <initData>`, verified by
the platform). `MINIAPPS.md` (from `/harness/files/`, written to `~/.harness/MINIAPPS.md`) is the agent's guide.

| Route (proxy, from the VM) | Body | Reply |
|---|---|---|
| `POST /harness/harness/bot_mini_app` | `{}` | `{"bot": "@name", "owner_id": int, "menu_button": {"type", "text"?, "url"?}, "updates": "polling" \| "webhook" \| "unknown", "webhook_host"?, "pending_updates", "serverless_confirmed": bool}` |
| `POST /harness/harness/confirm_serverless_ready` | `{}` | refuses a non-Serverless webhook, or no webhook without clean polling; otherwise asks the owner once, stores the confirmation for this bot and owner in `miniapp.json`, and takes a Serverless webhook back at once |
| `POST /harness/harness/mini_app_files` | `{"spec_json": "<tables.json text>"}` | `{"files": {path: source}, "tables": spec}`: every server file (endpoints, `lib/`, `schema.js` and `lib/spec.js` generated from the strictly validated tables, `lib/owner.js`), `web/` and `tgcloud.jsonc`; refuses an invalid spec |
| `GET /harness/tgcloud/capabilities`, `/harness/tgcloud/app<id>/manage/{get, static/prepare, static/blob/<sha256>, migrate, deploy}` | the tgcloud CLI's own requests | the deploy proxy: Dictator adds the Mac-held token, parses the body strictly (no repeated keys, exact types), checks it (see STATE-MACHINES.md, Mini App) and forwards a body rebuilt from what it checked to `https://cloud.telegram.org`, never following redirects; a deploy must be exactly Dictator's generated server code plus the page as data; anything else gets `{"ok": false, "error_type": "DICTATOR_REFUSED", "description"}` |
| `POST /harness/harness/set_bot_menu_app` | `{"url": "https://app<digits>.tgcloud.ai/…" or another https URL, "text"?: ≤ 32}` | asks the owner unless that button is already set; `setChatMenuButton` for `chat_id` = the owner only |
| `POST /harness/harness/reset_bot_menu_app` | `{}` | the owner's chat gets `{"type": "default"}` again, no approval |
| `POST /harness/harness/restore_bot_polling` | `{}` | `{"updates", "changed", "asked", "verified", "message"}`: a Serverless webhook with the confirmation on file is removed without asking, any other asks the owner; then `deleteWebhook` with `drop_pending_updates: false`, `getWebhookInfo` must be empty and the runner must poll again within 15 s |

- Neither token reaches the VM. The bot token stays in the Keychain, and the Serverless CLI token (`TGCLOUD_TOKEN`,
  `app<id>:<secret>`, from @BotFather → Serverless → CLI Access) is asked for with `request_secret` but kept out of
  `~/.harness/secrets.env` (`SecretVault.macOnly`); `bot_mini_app` reports only `serverless_token` and `serverless_app`.
  The VM's CLI runs with `TG_CLOUD_API_URL=http://127.0.0.1:8080/harness/tgcloud` and `TGCLOUD_TOKEN=app<id>:vm`.
- Telegram's answer on delivery: Serverless handles updates itself, and every deploy takes the bot's webhook back. So
  `tgapp deploy` exits with 4 until the owner has confirmed Serverless once; prints "This publishes your Mini App to
  app<id>.tgcloud.ai" before every push; runs `tgcloud push` and `tgcloud migrate --safe` against Dictator's deploy proxy,
  which alone talks to `cloud.telegram.org`; and right after a successful push calls `restore_bot_polling`, exiting with 3 unless polling is verified.
  Messages sent to the bot in the few seconds between the push and the removal may be lost. It still refuses
  `tgcloud/handlers/`.
- On the Mac, the first 409 of an outage removes a Serverless webhook on its own when the confirmation is on file and
  journals it once; otherwise it journals what holds the updates. Other webhooks are never removed without the owner.
- The static site is public, so it holds only a blank loader (`index.html`, `loader.js`). The loader calls the `app`
  endpoint, which after `requireOwner` returns `{"css", "scripts", "data"}` (the page bundled by tgapp from `ui/` into
  `tgcloud/lib/ui.js`); others get `ENDPOINT_ERROR` `NOT_OWNER` and a blank page. Nothing sets the default menu button or
  Main Mini App.

## Command approvals

Hermes holds risky terminal commands for approval, which the API server can't surface. With `autoApprove` on (the
default, Agent Harness → Model → Run commands without asking), the bootstrap sets `approvals.mode off`; the VM is the
sandbox. With it off, Hermes uses `manual` approvals.

## Dictation test routes

On `agent.sock` only, answered by the app's dictation controller; every route answers `404` when dictation isn't available
(the app hasn't started it). They let a script drive dictation end to end without a human.

| Request | Body | Response |
|---|---|---|
| `GET /v1/dictation/status` | | `{"enabled", "readiness", "onboardingStep", "tapsLive", "micRunning", "micDevice", "micFormat", "micStarts", "micRestarts", "micRebuilds", "micGaps", "configChanges", "engine", "fallback", "locales", "lastLanguage", "lastOutcome", "lastReason", "lastCharacters", "sessions", "sessionPhase", "diagnostics"}`, plus `"lastTranscript"` while diagnostics are on |
| `POST /v1/dictation/diagnostics` | `{"on": bool}` | `{"diagnostics", "expiresAt"}`; in memory, off by default, off again after 30 min |
| `POST /v1/dictation/start`, `/stop`, `/cancel` | | `{"ok": true}`, exactly the menu bar's Start, Stop and Cancel; `409` when dictation can't start |
| `POST /v1/dictation/press` | `{"action": "down"\|"up"}` | `{"ok": true}`, a press or release of the configured shortcut injected into the gesture machine as if from the tap; hold at least 300 ms between them for a hold (shorter reads as a tap); `409` without a running listener |
| `POST /v1/dictation/feed` | `{"path": "/path/to/audio"}` | Runs one whole session from that file (any format AVAudioFile reads, up to 60 s) instead of the microphone, in real time, through the same recognizer, HUD, sounds and paste; waits for the result: `{"outcome", "reason", "characters", "language", "transcript", "durationMs"}`. `403` unless diagnostics are on, `409` while busy |
| `POST /v1/dictation/snapshot` | `{"path": "/path/to/image.png"}` | Renders the dot-scope capsule (offscreen, its last frame) and the live text pill to a PNG; no screen recording needed. `403` unless diagnostics are on, `409` when the indicator is hidden |
| `POST /v1/dictation/key` | `{"action": "down"\|"up"\|"chord"\|"arrow", "key": "left"\|"right"\|"up"\|"down"}` | `{"ok": true, "events": N}`: posts real ⌥ key events at the HID tap, so they pass through the system and Dictator's own event taps (other apps see them too). `down`/`up` is one ⌥ press or release; `chord` is ⌥ + an arrow key, 30 ms apart; `arrow` is an arrow key press with ⌥ held, for chords timed by the caller. The status report counts `hudReveals` and `menuRecordings` (times the menu bar icon switched to recording). Marked events are ignored unless diagnostics are on. `403` unless diagnostics are on |
| `POST /v1/dictation/fly` | `{"words": ["a"], "from": [x, y], "to": [x, y, height], "intensity": 0.5, "speed": 1}` | `{"ok": true, "durationMs"}`: flies the words from a screen point to a caret rect (AppKit coordinates) without typing; `speed` 0.05–1 slows the overlay for snapshots. With `"words": []` it only sets the speed of later real flights (`{"testSpeed"}`; set it back to 1). `403` unless diagnostics are on |
| `GET /v1/dictation/caret` | | `{"pid", "range", "empty", "previous", "caret", "font", "primaryHeight"}`: the focused element's raw AX caret rects (zero-length and previous character), the caret Dictator flies to (AppKit coordinates) and the field font. `403` unless diagnostics are on |
| `POST /v1/dictation/clip` | `{"path": "/path/to/clip.wav"}` | Writes the last captured clip as 16 kHz mono WAV. Clips are kept in memory only while diagnostics are on. `403` unless diagnostics are on, `404` before the first clip |

`sessionPhase` is `idle`, `armed`, `recording`, `finishing`, `transcribing` or `inserting`; `lastOutcome` is the
journal's outcome name (`pasted`, `typed`, `copied`, `skipped`, `paste-failed`, `failed`, `silent`, `empty`,
`cancelled`, `discarded`).

```sh
S=~/Library/Application\ Support/AgentHarness/agent.sock
curl -s --unix-socket "$S" http://h/v1/dictation/status
curl -s --unix-socket "$S" -d '{"on":true}' http://h/v1/dictation/diagnostics
curl -s --unix-socket "$S" -d '{"path":"/tmp/hello.wav"}' http://h/v1/dictation/feed
curl -s --unix-socket "$S" -d '{"action":"down"}' http://h/v1/dictation/press; sleep 2; curl -s --unix-socket "$S" -d '{"action":"up"}' http://h/v1/dictation/press
```
