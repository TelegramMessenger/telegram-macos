# Dictator

`Dictator.app` (the command line tool is `agent-harness`) is a Mac app that runs [Hermes Agent](https://github.com/NousResearch/hermes-agent) inside an
isolated Linux VM (Virtualization.framework) and connects it to both sides of your Mac:

- **Telegram for macOS.** Press Connect in Agent Harness and Telegram asks for permission. The model provider and API
  key (OpenRouter, OpenAI, Anthropic, xAI, a ChatGPT plan or a local model) are set in Dictator. After that an **AI Assistant** chat is
  pinned at the top of the chat list. It is a local chat: messages go to the agent over a socket on this Mac, never to
  Telegram's servers. Its header shows the connection status, and Settings → AI Assistant changes the provider or key.
  The agent can use Telegram actions (list chats, unread count, drafts, reading and sending with consent) through a
  policy you set in the app.
- **The Mac.** The agent can run a short list of approved AppleScripts: a notification, the volume, a reminder, a note,
  today's calendar and opening a link. macOS script permission belongs to Agent Harness, not to Terminal or Telegram.

The model key never enters the VM: the app's proxy adds it.

## Getting started

1. Open Dictator. It starts preparing the agent's computer (its private Linux VM) in the background right away. The
   first time takes about 5–8 minutes on a good connection, and Home shows each step with the time left.
2. Press **Connect** in the Set up your agent card. Telegram comes to the front and asks you to allow Dictator.
3. Press **Choose** and sign in with your ChatGPT plan (the recommended, key-free option), or add an API key or a model
   that runs on this Mac.
4. When the computer is ready the agent starts on its own, and Home tells you where to find it: **AI Assistant** at the
   top of Telegram's chat list.
5. Press **Got It** when you've found it. Home then suggests plugins picked for the apps on this Mac (Xcode, Blender,
   a browser, your files); none are needed to start chatting.

If setup stops (no network, GitHub blocked, not enough disk space), Home says why. It tries again on its own a few
times, and **Try Again** starts it at once.

## Set up Dictator with an AI agent

Ask Claude Code, Claude Desktop, ChatGPT or Codex to "set up Dictator". They do everything that doesn't need you
and tell you exactly what does, through `dictator`, a small command line tool inside the app at
`Dictator.app/Contents/Helpers/dictator`:

```
dictator guide            # the playbook the agent follows: order of steps, what needs you, what it must never do
dictator doctor [--json]  # every setup step: done, in progress, or what is missing and who has to do it
dictator setup provision  # set up the agent's computer, retry a failed setup, or start the agent
dictator setup provider --provider anthropic --api-key-stdin   # a key you gave the agent, read from stdin
dictator setup chatgpt    # opens the ChatGPT sign-in; you sign in
dictator setup connect    # Telegram asks to connect; you click Allow
dictator setup open microphone|accessibility|speech|dictation|...
dictator setup preferences --launch-at-login on --auto-update-agent on --auto-install-updates on
dictator setup plugins install whisper
dictator launch           # open Dictator and wait until it answers
```

`dictator mcp` serves the same steps as MCP tools (`dictator_doctor`, `dictator_start_setup`,
`dictator_set_provider`, `dictator_start_chatgpt_sign_in`, `dictator_request_pairing`, `dictator_open`,
`dictator_install_plugin`, `dictator_set_preferences`, plus `dictator_status`, `dictator_launch` and
`dictator_guide`; the guide is also a prompt and a resource). Home shows these commands with the real path of
your copy of Dictator and a Copy button. To register it:

```
claude mcp add dictator /Applications/Dictator.app/Contents/Helpers/dictator mcp
```

Claude Desktop (`~/Library/Application Support/Claude/claude_desktop_config.json`) and other clients that read an
`mcpServers` block:

```json
{"mcpServers": {"dictator": {"command": "/Applications/Dictator.app/Contents/Helpers/dictator", "args": ["mcp"]}}}
```

Codex CLI (`~/.codex/config.toml`): `[mcp_servers.dictator]`, `command = "/Applications/Dictator.app/Contents/Helpers/dictator"`,
`args = ["mcp"]`. ChatGPT's desktop app connects to MCP servers that its own settings allow; point it at the same
command where it offers local servers.

What an outside agent can't do, by design: `dictator` is signed as `org.telegram.agent-harness.setup` and Dictator
gives that signature the setup scope only (see [PROTOCOL.md](PROTOCOL.md#setup-scope)). It can't send or read
messages, act in Telegram, turn Lockdown off, approve the Telegram connection, loosen Telegram or Mac rules, change a
provider once one was set up, add a custom model endpoint, turn updates off, or install anything but built-in plugins.
A local model or a plugin install asks you on the Mac first, and repeated Connect requests or permission prompts slow
down. Telegram's Allow sheet (it never takes focus, and Return doesn't accept it), macOS permission prompts, the
ChatGPT sign-in and Lockdown stay with you. Editing Dictator's files doesn't get around this either: pairing, the
Telegram and Mac rules, Lockdown, internet, auto-approval, the daily limit and whether a provider was set up are kept
in the Keychain, and an edit that would loosen them is ignored and shown on Home (see
[PROTOCOL.md](PROTOCOL.md#sealed-settings)). Environment overrides of Dictator's folders and Keychain work only in
Debug builds.

```
 Telegram for macOS                 Agent Harness.app (menu bar)                     Linux VM (Debian 13, no NIC)
 ┌──────────────────────┐  unix    ┌───────────────────────────────────┐  vsock   ┌───────────────────────────────┐
 │ pinned AI Assistant  │  socket  │ agent.sock (0600, signed server)  │  :8642   │ Hermes API server             │
 │ chat (local, text +  │─────────▶│  pairing, provider key, status    │─────────▶│  memory, skills, todo, tools  │
 │ voice)               │◀─────────│  session per chat, memory scope   │  :8643   │  opencode in ~/work           │
 │ pairing sheet        │          │  voice → Whisper plugin ─────────────────────▶│  faster-whisper (plugin)      │
 │                      │          │ action queue + Telegram policy    │◀─────────│ mcp__telegram__* (harness_mcp)│
 │ action service       │◀─ poll ──│                                   │  vsock   │ mcp__mac__*      (harness_mcp)│
 │  fixed rules enforced│          │ approved Mac scripts → osascript  │  :8080   │                               │
 └──────────────────────┘          │ proxy /llm/v1/* → OpenRouter      │◀─────────│ model.base_url = …:8080/llm/v1│
                                   │  Keychain key, limits, journal    │          │ api_key = vm-placeholder      │
                                   └───────────────────────────────────┘          └───────────────────────────────┘
```

## Pieces

To add a plugin, a tool, a chat control or a Telegram action, see [CONTRIBUTING.md](CONTRIBUTING.md). What the agent can do in Telegram today is in [TELEGRAM-COVERAGE.md](TELEGRAM-COVERAGE.md).


- `tools/agent-harness` (this package):
  - `HarnessCore` is the VM, proxy, sockets, action queue, policies and Mac scripts.
  - `AgentHarnessApp` is the app (a window plus a menu bar item): Connect to Telegram, start and stop, VM setup,
    plugins, the model provider and key, Telegram and Mac permissions, approval alerts for Mac scripts, and the
    activity log. `HarnessController` holds the app state; its plugin and MCP, secret and memory actions are in
    `HarnessController+Plugins.swift`, `+Secrets.swift` and `+Memory.swift`. Every view only calls the controller,
    and the controller only calls `HarnessCore`, so the same work stays reachable from chat.
  - `agent-harness` is the same core as a command line tool, for scripting and tests.
  - `third-party/agent-desktop` is a submodule: [agent-desktop](https://github.com/vercel-labs/agent-desktop) by Vercel
    Labs (Apache-2.0). `build.sh` builds it and ships it inside the app with its license, and the built-in Mac apps
    plugin runs it to see and operate apps on the Mac.
- `packages/LocalAgent` is the Telegram transport:
  - `LocalAgentClient` talks to the socket (status, providers, pairing, credentials, messages, voice) and refuses any
    socket that isn't served by a binary signed as `org.telegram.agent-harness` by team `6N38VWS5BX`.
  - `LocalAgentActionService` runs the agent's Telegram actions.
- `packages/AIAssistantUI` is the Telegram UI:
  - `AIAssistantService` polls `/v1/status` every 2 seconds. When the harness asks to pair, Telegram shows
    `AIAssistantConnectController` (the permission sheet).
  - `AIAssistantChatContents` is the pinned chat (`ChatCustomContentsKind.aiAssistant`). History is stored in the
    account folder (`ai-assistant/history.json`). Voice messages are sent as audio and transcribed by the Whisper
    plugin in the VM. `/new` or `/reset` starts a fresh conversation.
  - `AIAssistantSettingsController` is Settings → AI Assistant: status, model, provider and key, clear history and
    disconnect.
- Telegram actions follow the policy in the app (Settings → Telegram). Each action is set to Allow, Ask or Never;
  out of the box reading and searching are allowed and everything that writes (sending, reacting, pinning, deleting)
  asks first. Full access is off by default. Turned on, what the user asks for runs without asking, sending included
  (replies, silent, scheduled, files, forwards), while deleting, editing, blocking, leaving chats, privacy and admin
  changes and starting a live location share still ask, and so does anything a hook or an automation writes. An "on"
  stored before the permissions file had `"version": 2` is not carried over, because Full Access used to be the
  default and still asked before sending. The app sends the policy with every action,
  and Telegram applies it with rules no setting can change:
  - secret chats and service notifications (777000) are never available;
  - blocked chats are refused.
- Widgets: ask for weather, a chart or a tracker and the agent builds an interactive widget that appears right in the
  AI Assistant chat. Widgets can call back into the VM for live data (a refresh button, or a refresh when they
  appear), and the agent keeps each widget's generator and handler in the VM to reuse or redesign later.
- Background tasks: ask the agent to do something in the background and keep chatting. It runs in its own session
  and the report appears in the AI Assistant chat when it's done.
- Secrets (Settings → Secrets): the agent asks for keys by name, you paste them in Agent Harness, and they reach the VM
  as environment variables, never through the chat. The proxy strips them from model requests.
- Terminal commands in the VM run without Hermes approval prompts (Settings → Model → Run commands without asking).

  See [PROTOCOL.md](PROTOCOL.md).
- Remote control bot (Settings → Telegram, at the top; off by default): reach Dictator from your phone through a
  Telegram bot of your own. Create one with @BotFather (`/newbot`), paste its token (kept in the Keychain as
  `telegram-bot-token`, never in `config.json` or the journal), turn the switch on, press **Pair** and send the bot
  `/pair <code>` from your account within 10 minutes. Dictator long-polls the Bot API from the Mac (never from the VM),
  checks the token with `getMe` first, and runs one poller at a time (`TelegramBotRunner`, see STATE-MACHINES.md).
  - Only the paired account, in its own private chat with the bot, is heard. Groups, channels, edits, other bots and
    other people are ignored without any reply (no message, button answer, inline result or typing), and nothing they
    send is downloaded, read or logged beyond their user id once in 10 minutes. Forwarded and via-bot
    messages from the owner are not run either, nor are messages a Business chatbot or an away message sent for the
    owner's account. A code works once; wrong codes get no reply, only arguments that could be a code count, they are
    limited per sender and 20 of them burn the code (Settings says so). Unpair, a new token or Remove forget the owner,
    stop a running bot answer and close its open questions. If another program polls the same token, Settings keeps
    saying so for 3 hours.
  - The owner's text goes through the same `/v1/message` stream as the AI Assistant chat (in process, chat
    `-268268`, titled "Telegram bot"), so it gets the same rules, goal and plan commands and journal lines, and is
    untrusted input like any typed message. The answer streams back while "typing…" shows: one message, sent
    after 0.6 s or 40 characters and edited at most every 1.2 s, continued in a new message at a paragraph, line or
    word break before 4096 characters; the final answer replaces what streamed. Telegram's rich thinking
    block (a draft showing the agent's latest tool steps) shows until the first text. Markdown arrives formatted (bold, italic, code blocks
    with their language, links, quotes, lists, tables as monospaced blocks); a table or a long structured answer goes
    as one Telegram rich message. `/stop` stops it and ends the message with a note. Background reports and late answers for that chat go to the bot, not to Telegram.
  - Everything else the owner sends goes the same way as in the AI Assistant chat: a voice note is transcribed
    (`audio`, needs the Whisper plugin; Whisper chooses among the Mac's languages and keyboards plus the owner's
    Telegram language, and is forced to one only when the Mac has just one); photos (largest size), files, videos, round videos, GIFs, stickers and audio
    files are downloaded with `getFile` (up to 20 MB each, 40 MB and 10 files per message, kept in memory) and sent as
    `files`; captions are the owner's own words; locations, places, contacts (with the vCard), polls and dice become
    short text notes. An album is one message: its parts are collected until 0.8 s pass without a new one or another
    message arrives. A file over the limit gets a clear reply; the rest of the message still runs.
  - What the agent sends to that chat comes to the bot too: `send_file` as a photo, voice note, audio, video, GIF or
    document (multipart upload; a photo Telegram refuses goes as a document; a caption over 1024 characters follows
    as text), widgets as a short note that only Telegram on the Mac can show them, and timers, automations and app
    hooks for that chat as text.
  - While a bot turn runs, a confirmation that may be answered remotely also comes to the bot with ✅/✖️ buttons;
    the first answer, on the Mac or in the bot, counts and the other side shows the outcome. Remote kinds: sending a
    Telegram message, file or edit as you (`POST /v1/confirm` from Telegram), a Gmail send and giving the agent a
    file from the Mac. Everything else (deleting, money, Lockdown asks, auto-approve, VM internet, Claude Code, MCP
    tools, Blender, scripts) and every "Always" answer is given only on the Mac; for those the bot just says one
    is waiting there.
  - Every Mac confirmation except the Accessibility prompt and a combined guard card has an **Always** checkbox. Allow
    with it ticked answers yes from then on, Don't Allow answers no (`RememberedAnswers`, `remembered-answers.json`;
    MCP tools and Claude Code keep their own allow rule). The answer is keyed by the confirmation's kind and title, or by
    the host or exact address for guard web and network asks, and it is applied before any card goes to Telegram, the
    bot or the Mac. In Lockdown Mode a remembered allow is set aside and Dictator asks. Settings → Mac lists the
    remembered answers with Forget.
- Mac scripts (Settings → Mac Scripts) are fixed AppleScripts in `MacScripts.swift`. The agent only supplies values,
  which are validated (lengths, ranges, https links only) and passed as `osascript` arguments, never as code. Each
  script is Allow, Ask me or Never. Ask me shows an alert from Agent Harness with the exact values.
- Tool learning: the harness watches every turn's tool calls through the proxy.
  - **Shortcuts.** Calls that worked are kept as shortcuts (`recipes.json`), and a similar request gets them up front, so it skips searching for and describing tools.
  - **Lessons.** A failed call becomes a lesson (`tool-learning.json`): a fix lesson when a later, similar call to the same tool got past the error, and a pitfall lesson once the same error repeats. Lessons are keyed by tool and error, and a new sighting updates the entry instead of rewriting it. Hermes's `<untrusted_tool_result>` wrapper is removed before a result is judged.
  - **What isn't learned.** Errors about the user or the app (declined, not connected, switching accounts, read-only evaluation chats, permissions) never become lessons. Transient errors (try again, timeouts) only teach that retrying the same call worked.
  - **Which lessons a request gets.** A request gets at most 4, and only for the tools it is likely to use. A tool is predicted when the request's words mostly point to it: for each word, the share of past requests containing that word that used the tool. Words every request shares (like the evaluation preamble) count for little, and new words count against a match. Calls to sending tools keep only argument names.
  - **Credit and retirement.** After a turn that got a lesson, the lesson is credited if the tool worked and blamed if the same error came back. It is dropped once blamed twice and more often than it helped, and the same tool and error aren't learned again for 90 days or until the tool's schema changes. A shortcut whose calls keep failing is dropped the same way.
  - **Schema changes.** When a tool's schema changes, its lessons and shortcuts are dropped.
  - **Scope.** User chats and evaluation chats learn; internal turns (background tasks, other agents) don't.
  - **Commands.** `/tools learned` shows the lessons and each tool's call count, failure rate and average time. `/tools learned off` stops sending lessons and shortcuts while learning continues; `/tools learned on` turns them back on, and `/tools learned reset` erases what was learned.
  - **Measuring it.** `agent-harness eval --suite tools` and `--suite tools-again` run the same read-only tool tasks with different values. They are built from errors the agent really hit: bare `python`, `get_messages` without `message_ids`, `batch` calls missing `name`, a missing mission, and a busy web search. The table counts tool errors per case and marks with `*` the requests that got lessons or a shortcut. To compare, run `tools` to train, then `tools-again` with `/tools learned off` and with it on.
- App Intents in Telegram (Shortcuts and Siri) cover ask, open chat, draft and unread count. Telegram no longer has an
  AppleScript dictionary.

## What isolates the agent

- Internet access is on by default: the VM gets a NAT network device so the agent can browse and download. Turn it off
  in Agent Harness → Model → Internet access, or with `agent-harness config set internet off`; the VM then has no
  network device at all. Changing it restarts the VM.
- Either way, the host's channels are vsock ports only: the proxy (8080) for model calls, logs, tools and actions, and
  the agent API (8642) that only the host can open. The real model key never enters the VM, even with internet on.
- The VM holds a placeholder model key. The host adds the real OpenRouter key from the Keychain.
- The proxy allows only `chat/completions`, `models`, `generation` and `key`. It rewrites any model outside
  `model` + `allowedModels` to `model`, caps `max_tokens` and enforces a daily request limit.
- The Hermes API server needs a key that is random on every boot and known only to the host.
- `agent.sock` has mode 0600, and Telegram checks the code signature of the process serving it. A team-signed
  Dictator checks the other side too: it answers only Telegram (build 283390 or newer) and its own apps signed by
  the Telegram team, and a Developer ID build must also carry the hardened runtime and no `get-task-allow`, so an old
  or unhardened copy can't be used to carry someone else's code to the socket. The journal names the rule a refused
  process broke.
- A Dictator update is installed only when its archive carries the DSA signature from the appcast and the app
  inside is the announced build signed by the Telegram team. Once `Resources/keys/ed25519_pub.txt` is in the tree,
  builds made from it also ask for an Ed25519 signature (`sparkle:edSignature`) and never offer an item without one.
  `swift buildbox/ed25519-sign.swift generate <private key file>` makes the pair and prints the public key; CI signs
  with `ed25519_priv.txt` beside the DSA key and refuses to publish an update it can't sign.
- The VM can ask for a Telegram action or a Mac script, but it can't change the policies: they live on the Mac, in
  files only your user can edit, behind the app's settings.
- Every request is written to `~/Library/Application Support/AgentHarness/journal.log` (Settings → Activity).
- If a run doesn't stop cleanly, the next one starts from the clean snapshot instead of reusing a possibly damaged
  disk.

As a second layer, create a dedicated OpenRouter key with a spend limit.

## Install

Needs an Apple silicon Mac on macOS 14 or later. Building requires Xcode 26 or later to compile the Icon Composer app icon.

```sh
git clone git@gitlab.com:overtake/teleharness.git
cd teleharness
./build.sh                  # builds bin/Dictator.app and bin/agent-harness
cp -R bin/Dictator.app /Applications/
open /Applications/Dictator.app
```

`build.sh` signs with the first Apple Development identity in your keychain, or ad hoc when there is none. Set
`CODESIGN_IDENTITY` to pick another one. Virtualization.framework needs the app to be signed with its entitlements,
so always build with `build.sh` rather than `swift build` alone. Inside the Telegram for macOS repo the same package
lives in `tools/agent-harness`, and `build.sh` takes the Telegram tool catalog, the widget docs and agent-desktop from
there; this repo ships copies of all three in `Resources/`. agent-desktop is built from its submodule with rustup, which
installs the pinned Rust toolchain the first time.

Telegram only talks to a harness signed as `org.telegram.agent-harness` by team `6N38VWS5BX`
(`LocalAgentClient.serverRequirement`), so a build signed with another identity, or ad hoc, runs but can't pair with
Telegram. Use a build signed by that team, or a Telegram Debug build with the requirement changed to your own team.

## Run it

1. Run Telegram for macOS (Debug) and press **Connect to Telegram** in Agent Harness.
2. Telegram shows the permission sheet. Press Connect.
3. Dictator opens its Model page. Sign in with ChatGPT, paste an API key or pick a model on this Mac. Dictator
   checks the key with the provider, stores it in the Keychain, sets up the VM (about 7 minutes the first time) and
   starts the agent. The pinned AI Assistant chat shows the progress in its header.
4. For voice messages, install Whisper in Agent Harness → Plugins. Plugins install in a maintenance boot with NAT,
   even when internet access is off.
5. The first time an Ask me script runs, macOS asks whether Agent Harness may control that app (Reminders, Notes,
   Calendar).

The app starts the agent automatically at launch once it is paired and set up.

The sandboxed Release build of Telegram can only reach a socket inside its app group container. The app tries to
serve one there (`agent-harness.sock`), but macOS allows it only when Agent Harness is signed with a provisioning
profile for the `6N38VWS5BX.ru.keepcoder.Telegram` app group. A local Apple Development signature isn't enough, so
for now Release builds can't reach the agent.

## Chat commands

Everything the Agent Harness window does can also be done from the assistant chat in Telegram, without the AI model.
Telegram sends messages starting with `/` to `POST /v1/command`, and `/commands` lists them. The commands cover:
- status, the model, the VM and `/restart`;
- plugins and `.md` plugin files;
- MCP servers on the Mac;
- tasks, automations and custom agents (`/ask`);
- memory (`/memory`, `/remember`, `/recall`, `/forget`, `/memory review`, `/memory clear confirm`);
- Telegram permissions, Full Access (`/permissions full on|off`) and blocked chats;
- approvals for the agent's commands in its VM (`/approvals ask|auto`);
- Mac scripts, secrets (`/secrets add NAME` asks for the value on the Mac), the daily limit and the journal;
- any harness tool, through `/tool <service>/<tool> {json}`.

A change that loosens security (a looser rule, Full Access, auto-approval,
unblocking a chat, a higher limit, a new MCP server, turning internet on) still has to be approved on the Mac. Secret values are typed on the Mac, never in chat.

## Command line

`dictator` (above) is the setup tool for end users and their AI agents. `agent-harness` is the developer tool;
it isn't shipped in the app.

| Command | Effect |
|---|---|
| `agent-harness run [--fresh]` | run without the app (Ctrl-C stops). Mac scripts that ask are declined, since there's no UI |
| `agent-harness status` | provisioning, key, config, socket path |
| `agent-harness ask <chat> <text>` | talk to the agent through the same socket the client uses |
| `agent-harness reset` | wipe the agent disk and chat sessions |
| `agent-harness memory list` / `memory forget <id>` | the shared memory about the user, as on the Memory page |
| `agent-harness provision [--force]` | build or rebuild the image; the old snapshot is kept until the new one succeeds |
| `agent-harness secret set llm` | read the model key from stdin into the Keychain |
| `agent-harness config show` / `config set <key> <value>` | settings |
| `agent-harness permissions` | Telegram policy: `full-access on\|off`, `set <action> allow\|confirm\|deny`, `block @chat`, `disable` |
| `agent-harness secret env` | Secrets for the agent: `list`, `set NAME` (value from stdin), `remove NAME` |
| `agent-harness mac` | Mac scripts: `set <script> allow\|confirm\|deny`, `disable` |
| `agent-harness eval [--suite default\|quick\|team\|work\|cases] [--case id] [--json]` | live checks against the running agent in throwaway evaluation chats (read-only Telegram, temporary agents); `cases` replays the jobs from [GROK-CASES.md](GROK-CASES.md) |

Settings: `model` (default `anthropic/claude-sonnet-5.5`), `allowedModels`, `dailyRequestLimit` (default 0, no limit), `maxTokens`,
`toolsets` (Hermes tools for the API server; default `terminal, file, skills, todo, cronjob`, which run inside
the VM; Hermes' own `memory` is always left out because the shared memory service replaces it), `llmBaseURL` (any OpenAI-compatible endpoint), `cpus`, `memoryMB`, `diskGB`, `hermesChannel`, `embeddingModel`,
`autoSpeed` and `fastModel` (quick messages and agents set to fast), `effort`, and for the ChatGPT plan
`serviceTier priority` (faster steps that use the plan's limits faster; it turns itself off if the plan refuses it)
and `verbosity`.

## Agents working together

Custom agents are named specialists with their own memory. Any agent can ask another (`ask_agent`), ask several in
parallel (`ask_agents`), or hand one a whole job in the background (`delegate_to_agent`); the delegating agent gets a
turn with the result. Missions keep long jobs with other people (hotel quotes, bookings, staff tasks) on record with
contacts, offers and follow-ups that wake the agent, and every message to a contact waits for the user's approval
unless they allow otherwise. See CONTRIBUTING.md for how these fit together and how to extend them.

The shared memory is searched by meaning as well as words. Saved facts and past conversations from every chat are
embedded with the provider's embeddings endpoint and kept on the Mac in `memory-vectors.json`. `embeddingModel`
picks the model: the default is `nvidia/nemotron-3.5-embed-8b:free` on OpenRouter (it works without credits),
`text-embedding-3-small` on OpenAI and `nomic-embed-text` on Ollama, and `off` turns it off. Each message gets the
facts and the conversations from other chats that closely match it. Recall falls back to words when the endpoint
fails or is slow. `/recall <question>` searches from chat.

Deep Memory is a default plugin that runs [Hindsight](https://github.com/vectorize-io/hindsight) (MIT), an
open-source agent memory engine, inside the VM: PostgreSQL with pgvector, multilingual ONNX embeddings
(`multilingual-e5-small`) and a FlashRank reranker, all local. Extraction calls go through the proxy on the fast lane
(`harness-fast`). Conversations are sent in batches (4 turns, or after 10 minutes), saved facts mirror one document
each, and with "Learn from how I use Telegram" on, a daily digest of which chats and features were opened (names and
times, never message text) is added too. Hindsight turns them into dated facts, entities and observations. Every
message gets up to 6 matching ones within 1.5 seconds, `recall` returns them as `learned`, and `reflect_memory`
reasons across all of them. The Mac stays the source of truth (`deep-memory.json` tracks what was sent): if the VM disk
is reset, the bank is rebuilt from `memory.json`. The Memory page turns it off and on, shows what it learned and
answers questions about it.

Files live in `~/Library/Application Support/AgentHarness` (`AGENT_HARNESS_HOME` overrides it for the tools and the
client):

- `vm/base.raw`: the clean snapshot (an APFS clone);
- `vm/disk.raw`: the agent's disk with its memory;
- `vm/console.log`: the guest console;
- `sessions.json`: maps chats to Hermes sessions;
- `telegram-permissions.json` and `mac-permissions.json`: the policies.

The app starts provisioning in the background when it opens without a VM, so it runs while the user connects
Telegram and chooses a model. Removing the VM turns that off until the user sets one up again.

1. Downloads `debian-13-genericcloud-arm64.tar.xz` and checks it against Debian's `SHA512SUMS`.
2. Builds a cloud-init `NoCloud` seed ISO with `hdiutil` (`GuestScripts.userData`).
3. Boots over EFI with NAT networking (up to 6 CPUs and 6 GB, `HarnessResources.setup`), while cloud-init:
   - installs `socat`, the vsock services, Hermes (`--non-interactive --skip-browser --skip-computer-use`) and,
     at the same time, opencode and the default plugins (`HarnessPlugins.setupScript`, served as
     `/harness/maintenance.sh`); each plugin's `aptFirst` step runs before the jobs fork;
   - runs Hermes and opencode once while the network is up, so their dependencies are cached;
   - then powers off. Plugins that reported `installed` are recorded, so the first start needs no maintenance boot.

   apt is forced to IPv4 with timeouts, skips source indexes, and dpkg skips fsync until the end. If the guest
   reports nothing for 10 minutes, the harness restarts provisioning (3 attempts). `SetupProgress` turns the guest's
   `provision:` and `plugin <id>:` lines into the steps the Overview shows.
4. The disk is saved as `base.raw`. Later runs attach a NAT device only when `internet` is on; the boot-time
   maintenance hook then turns on DHCP.

On every boot `hermes-gateway.service` fetches `/harness/bootstrap.sh` from the proxy. It sets the model, the proxy
endpoint, the placeholder key, the per-boot API key, the toolsets and the two MCP servers (`telegram` and `mac`, both
`harness_mcp.py`, which loads its tool list from the proxy). Config changes don't need a new image.

## VM storage

Computer → Virtual machine → Storage shows where the VM lives and lets you move it to a folder on another drive
(Change…) or back to this Mac (Use This Mac). Only the big files move: the VM disks, console logs and the image
cache, into a `Dictator VM` folder there; settings, the journal, keys and memory stay in Application Support.
`config.json`'s `vmLocation` holds the path (empty for this Mac).

- Moving asks first, stops the agent, copies with clones or sparse copies (a sparse disk stays small on APFS),
  checks every file before switching and removes the old copy only after that. It refuses folders inside
  Dictator's own data, read-only drives and drives without the room plus 1 GB, and warns on exFAT and other
  filesystems without sparse files.
- Ejecting the drive stops the agent first. While it's unplugged Dictator says so and never sets up a new VM
  in its place; plugging it back in starts the agent again.
- Running the agent on another machine over SSH is planned in [REMOTE-VM.md](REMOTE-VM.md).

## Diagnostics for bug reports

Activity → **Share Diagnostics…** (also in the menu bar menu) makes one `Dictator-diagnostics-<date>.zip` and offers
to share it (AirDrop, Mail, Messages, Telegram) or show it in Finder. It holds the activity journal and its rotated copy,
the VM console logs, the ten newest Dictator, AgentHarness and Telegram crash, hang and diag reports from the last two
weeks, `config.json` and `dictation.json` with keys, tokens and passwords removed, and a `summary.json` (version, Mac,
chip, RAM, free disk, status, provider and model, VM settings, plugins, incidents, dictation status). Queued messages and
background task results are only counted; nothing comes from the Keychain. Chat titles and agent activity in the journal
are included. `POST /v1/diagnostics/bundle` on the agent socket makes the same archive and returns its path.

## Crash reports

Dictator crashes go through the same route as Telegram's. After a crash, Telegram's chat list shows "Dictator quit
unexpectedly"; sending opens @macos_stable_updater_bot with the macOS `.ips` report and a "Crash report from Dictator
<version> (<build>, harness)" caption. Telegram finds the reports in `~/Library/Logs/DiagnosticReports` by the
`org.telegram.agent-harness` bundle identifier, wherever the app is installed, and offers each one once. The Overview
page in Dictator shows the same notice with **Open Telegram**. The harness CI job posts `Dictator.app.dSYM` (and
the harness Telegram.app dSYMs) to the dSYM channel as `#harness` through `buildbox/harness-dsyms.sh`, so the crash
service symbolicates these reports like other builds; `dry_run=1` prints the file name and caption without uploading.

## Tests

```sh
swift test                                   # this package: HTTP, policies, proxy, sockets, MCP, Mac scripts (real osascript)
cd ../../packages/LocalAgent && swift test   # client, signature check, permissions, dispatcher, action service

# end-to-end against the real VM and model, with a fake Telegram account.
# The agent must be running (app or CLI). Quit Telegram first so it doesn't pick up the test's actions.
LOCAL_AGENT_E2E=1 swift test --filter LocalAgentEndToEndTests

# live evaluation against your signed-in Telegram: real requests on test conversations, checked against the replies
# and the journal (profile, a batched multi-step lookup, call history, harness and plugin control, a custom .md plugin
# created, installed, used and removed, a widget, a widget tap answered by its handler, an automation, memory across chats)
scripts/live-eval.py --account <your Telegram user id>

# live checks without touching your chats: basic skills, agents working together (parallel questions, delegation,
# a simulated hotel negotiation, a staff mission) and longer read-only jobs
agent-harness eval --suite team
```

The end-to-end suite has 13 scenarios: plain chat with session memory, unread count, the chat list without
protected chats, reading with consent, a declined read, the service chat being refused, a draft that isn't sent, a
declined send, a prompt injection inside chat messages, an opencode coding task, the app being disconnected, a Mac
notification, and a Mac script the user doesn't allow.

`build.sh` signs with your Apple Development identity and a fixed identifier, so the Keychain allows the app and the
command line tool without asking again after rebuilds. It replaces binaries atomically, so a running agent isn't
killed by a rebuild.
