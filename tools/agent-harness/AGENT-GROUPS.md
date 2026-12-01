# Agent groups, profiles and routines

This document is the contract between Dictator (HarnessCore) and the Telegram app (LocalAgent, AIAssistantUI, ChatUI, ChatListUI) for:

- agent profiles: a modal with the avatar, name, role, routines, settings and groups;
- routines: the automations and app hooks an agent owns, listed in its profile and editable there and from the agent's chat;
- agent groups: an AI chat with several agents that all answer the user's message at once;
- per-agent avatars;
- showing AI chats, agents and groups in the Telegram chat list.

Both sides implement against this file. When a decision changes, change it here first.

## Decisions

| Topic | Decision | Why |
|---|---|---|
| Who owns groups | Dictator, in `groups.json`; each account has its own AI conversation per group (`AIAssistantConversation.group`) | Agents are already harness-wide and conversations link to them by id. The model can create groups from a chat and the CLI and evals can drive them. |
| Member session key | `<agent.chatKey>-in-<chat>`, for example `agent-3-1730000000-in-12345-7` | One Hermes session per member per group chat. The key names its chat, so files, widgets, tasks and Telegram actions from a member land in the group conversation. The group path never calls `noteConversation`, so the agent's 1:1 chat binding stays. |
| How members answer | Everyone at once, by default | The user asked for this. A member that has nothing to add answers `NO_REPLY` and no bubble appears. `@Name`, `@all`, `to` and replying to an agent's message narrow the addressees. Off by default per group because of cost: `discuss` (a second round in which members see the first answers) and `summary` (the lead combines the answers). |
| Concurrency | At most 4 members run at the same time, started 150 ms apart; the rest queue | How well Hermes runs sessions in parallel hasn't been measured here. |
| Access in a group | The narrowest access of the members, unless the harness names the calling member (`_agent`) and that agent is in the group | Fails closed. Without this a read-only member would act with the General (full) policy, because a group chat key has no single agent. |
| Routines | The automations (`watch`, `schedule`) and app hooks whose `agent` is the agent | They already have an `agent` field. A routine created from an agent's chat gets that agent by default. |
| Removing an agent | Also removes its routines and takes it out of every group; a group left with no members is removed | Routines live inside the agent, as in Grok. The app's confirmation names the counts. |
| Avatars | `{emoji, palette, shape}` stored by the harness, with a default derived from the id; drawn by the app in a circle | Every client sees the same avatar, and the model gets one with `create_agent`. |
| New tools | `create_group`, `list_groups`, `update_group`, `remove_group`, `update_automation`, `update_hook`, in one release | Every tool name change bumps `ToolCatalog.generation`, which resets every Hermes session once. |

## Dictator model

All new persisted fields are Optional. `StateFile.load` moves an undecodable file aside and starts empty, so a required field would wipe `agents.json` or `groups.json`.

```swift
public struct AgentAvatar: Codable, Equatable {
    public var emoji: String
    public var palette: Int
    public var shape: Int
}

public struct CustomAgent {
    public var avatar: AgentAvatar? = nil
}

public struct AgentGroup: Codable, Equatable {
    public let id: Int
    public var name: String
    public var members: [Int]
    public let created: Date
    public var discuss: Bool? = nil
    public var summary: Bool? = nil
    public var avatar: AgentAvatar? = nil
}
```

- `AgentAvatar.default(for id: Int, group: Bool)` is deterministic: `emoji = animals[(id * 7) % animals.count]`, `palette = id % AgentAvatar.palettes`, `shape = (id / 3) % AgentAvatar.shapes`.
  - Animals (agents): 🦊 🐼 🐨 🐯 🦁 🐸 🐵 🐧 🦉 🐙 🦄 🐝 🐢 🦋 🐳 🦖 🐰 🐻 🦝 🐶 🐱 🦜 🦒 🦔.
  - Groups use 🫧 🪐 🌈 🎪 🧩 🚀 🌋 🎡.
  - `palettes = 12`, `shapes = 6`.
  - JSON always carries an avatar: the stored one or the default.
- An emoji must be one grapheme of at most 16 UTF-8 bytes. `palette` and `shape` are clamped into range.
  - Stored avatars decode tolerantly: a missing or wrongly typed field takes its default, and an avatar whose emoji is not valid is shown as the default avatar. A partial avatar never makes `agents.json` or `groups.json` unreadable.
- Group limits:
  - `AgentGroups.maximum = 20`;
  - `maximumMembers = 8`;
  - names are cleaned like agent names, at most 60 characters, unique without regard to case;
  - members must be existing non-scratch agents, without duplicates, in display order. The first member is the lead.
- `groups.json` is `{"next": N, "groups": [...]}`. Group ids come from `next` and are never reused, even after the newest group is removed. Every field is Optional, and an entry that can't be read is skipped instead of making the whole file unreadable.

## Routes

Every request and response is JSON. Errors are `{"error": str}` with the status shown.

| Route | Body | Answer |
|---|---|---|
| `GET /v1/status` | | Adds `"features": ["groups", "profiles", "routines"]`. The app enables the UI only when the feature is listed. |
| `GET /v1/agents` | | Each agent json adds `avatar`, `role` (`CustomAgent.role(instructions)`) and `routines` (count). |
| `POST /v1/agents` | adds optional `avatar` | unchanged |
| `POST /v1/agents/remove` | `{id}` | `{"ok": true, "removed": {"automations": n, "hooks": n, "left": [id], "removed": [id], "groups": [id]}}`: `left` lists the groups the agent was taken out of that remain, `removed` the groups deleted because they became empty, and `groups` repeats `removed` for older clients |
| `POST /v1/agents/profile` | `{id}` | `{"agent": json, "routines": [routine], "groups": [group]}`; 404 if the agent doesn't exist |
| `GET /v1/groups` | | `{"groups": [group]}` |
| `POST /v1/groups` | `{name, members, discuss?, summary?, avatar?}`; with `id` it updates only the fields present | `{"ok": true, "group": json}`; 422 on bad input |
| `POST /v1/groups/remove` | `{id}` | `{"ok": true}`; 404 if missing |
| `POST /v1/groups/message` | see below | NDJSON stream |
| `POST /v1/groups/cancel` | `{chat, group?, agent?}` | `{"stopped": n}` for one member or every member running in that chat. It doesn't look the group up, so it also stops a turn whose group was removed mid-turn, and only turns running at that moment are stopped |
| `POST /v1/groups/reset` | `{chat, group?}` | `{"ok": true, "reset": n}`; resets every member session of that chat (every `-in-<chat>` key) and drops their pending notes, without looking the group up, so it also works after the group was removed |
| `POST /v1/groups/compact` | `{chat, group, history}` | `{"summary": str}`; the lead summarizes, naming who said what, then every member session of that chat resets |
| `POST /v1/automations/update` | `{id, title?, instructions?, every_minutes?, at?, chat?}` | `{"ok": true, "automation": json}`; 404 or 422 |
| `GET /v1/hooks?all=1` | | `{"hooks": [hook], "version": n}` with every hook, paused ones too, as full hook json (`event`, `title`, `instructions`, `agent`, `chats`, `paused`, `runs`, `last_run`). Without `all=1` the route keeps answering only the active hooks for the app's hook runtime. |
| `POST /v1/hooks/pause` | `{id, paused}` | `{"ok": true}`; 404 |
| `POST /v1/hooks/remove` | `{id}` | `{"ok": true}`; 404 |
| `POST /v1/hooks/update` | `{id, title?, instructions?, chats?}` (`chats: null` = every chat) | `{"ok": true, "hook": json}`; 404 or 422 |

Group json: `{"id", "name", "members": [id], "discuss": bool, "summary": bool, "avatar": {...}, "created": iso8601}`.

Routine json: the automation's or hook's own json plus `"type": "watch" | "schedule" | "hook"`. Hooks also carry `event`, `chats`, `paused` and `runs`. The app builds the schedule line ("Every day around 7:00 PM", "When a message arrives in Design Team") from those raw fields.

## A group turn: `POST /v1/groups/message`

Request:

```json
{"chat": "12345-7", "group": 2, "text": "plan a weekend in Lisbon",
 "history": [{"role": "user", "text": "…"}, {"role": "assistant", "text": "…", "agent": 3, "name": "Kai"}, {"role": "summary", "text": "…"}],
 "to": [3], "reply_to": 3, "files": [...], "audio": "base64", "languages": ["en"], "title": "Lisbon"}
```

- `to`, `reply_to`, `files`, `audio`, `languages` and `title` are optional.
- It always streams. Validation fails before the stream starts:
  - 400 for bad json;
  - 404 for an unknown group, with the error `This group was removed.`;
  - 422 for an empty text;
  - 503 when the agent isn't running.
- Audio and files are handled like `/v1/message`: a `{"transcript"}` line, then uploads that become notes. Files and audio go to every addressee.

Who answers, first match wins:
1. `to`: the listed members that are in the group.
2. `@Name` mentions of members in the text, matched case-insensitively and allowing spaces in names. A mention is the whole name, with no letter, digit or `_` right before the `@` or right after the name, so emails and @usernames that merely start with a member's name don't narrow the addressees. `@all` and `@everyone` mean everyone.
3. `reply_to` when it names a member.
4. Everyone.

Every addressee then gets its own turn:
- `link.message(chat: memberKey, text: prompt, remember: false, record: false, history: memberHistory, lane: hooks.lane(text, agent))`;
- at most 4 at once, 150 ms apart;
- each member has its own cancel key, which `memberKey` gives for free.

The member prompt is `CustomAgent.groupPrompt`:

```
You are "<name>" in a Telegram group chat with the user and these AI agents: <Name (role)>; <Name (role)>.
<one of>
  The user's message goes to everyone at once, and everyone answers at the same time without seeing the others' answers. Answer only from your own role and keep it short; leave what belongs to another agent to them. If you have nothing useful to add, reply NO_REPLY and nothing else.
  The user wrote this to you by name, so answer it.
Your work folder is <folder>. Your role and instructions:
<instructions>
The user writes to the group:
<text>
```

`memberHistory` is the app's history seen by that member:
- its own records → `assistant`;
- the user → `user`;
- other agents → a `ChatTurn` with `name`.

`ChatTurn` gets an optional `name`, and `AgentLink.seed` writes `<name>: text` lines for named turns.

After a member answers, every other member of that chat gets a note: `link.addNote("<Name> answered in the group: <reply>", for: theirKey)`. Their next turn therefore knows the answer, even though the turns ran in parallel. Notes are in memory only; after a restart the seed history covers them.
- A member that enters the discussion round, and the lead writing the summary, don't get those notes again: the notes the round's prompt already contains are dropped.
- When a member session is started from the app's history, its pending group notes are dropped, since the history already holds those answers.
- Pending notes are capped per session key: at most 20, and at most 24,000 characters together; the oldest go first.

Rounds:
- `discuss == true` and at least 2 answers: each member that answered gets one more turn ("Here is what the others answered: …; if you disagree or have something important to add, answer briefly, otherwise reply NO_REPLY") with `round: 2`.
- `summary == true` and at least 2 answers: the lead gets "The user wrote: <text>" and "Combine these answers for the user in one short reply: …". Its line carries `"summary": true`.
- In the discussion and summary prompts each listed answer is capped at 1,500 characters and the whole list at 8,000.

NDJSON lines, in order per member:

```
{"transcript": "…"}
{"agent": 3, "start": true, "round": 1}
{"agent": 3, "delta": "…"}
{"agent": 3, "progress": {...}}
{"agent": 3, "reply": "…", "round": 1}
{"agent": 5, "silent": true, "round": 1}
{"agent": 7, "error": "…"}
{"agent": 7, "stopped": true}
{"round": 2}
{"agent": 3, "start": true, "summary": true}
{"agent": 3, "reply": "…", "summary": true}
{"done": true, "answered": [3], "silent": [5]}
{"done": true, "answered": [3], "silent": [], "stopped": true}
```

Lines of different members interleave. The lead's summary lines (`start`, `silent`, `reply`) carry `"summary": true` and no `round`. The app keeps one bubble per `(agent, round, summary)`, with `round` nil for the summary. A `start` without a later `reply` gives no bubble. `done` carries `"stopped": true` only when a cancel halted the turn, and the app then ends it as stopped. A stream that ends without `done` is an error in the app, not a finished turn. If Telegram leaves the stream, the finished replies are posted to the chat through `hooks.postReply` with the agent's name prefixed. That's a v1 compromise: the bubble then carries no agent attribution. The same goes for the reply a member gives when a job it delegated wakes it: it is posted to the group chat as `**<Name>:** <reply>`.

## Tool calls from group members

- `CustomAgents.conversation(forSession:)` resolves a key containing `-in-` to the part after it, before the `owns(session:)` prefix rule. So `tasks.conversation`, widgets, files and the broker's `account` all land in the group chat.
- `CustomAgents.agent(forSession:)` keeps returning the member agent.
- The harness resolves the calling session once per Telegram action and derives `_account`, `_hook` and `_agent` from that one key:
  - every running key is first mapped to the chat its output lands in, so the members of one group chat count as one chat and `_account` is that group chat;
  - when the caller can't be pinned down and a member key is among the running candidates, the harness never falls back to the last main chat: one remaining chat is used, two or more different chats fail the action;
  - the same resolution gives the chat for widgets, files, timers and routines; a routine a member creates reports to the group chat and belongs to that member.
- `ActionBroker` adds `_agent: <id>` only when the calling key is a member key, its group chat equals `_account`, and no other member of the same chat is running a turn. A tool call can reach the harness before the progress event that names it, so a member in a tool call can't always be told apart from one that is only writing. Otherwise it leaves `_agent` out, and the action runs with the group chat's account and the narrowest member policy, never the main chat's.
- The app's access rule for a group chat key:
  1. `_agent` names a member of that group: that member's policy.
  2. `_agent` names an agent missing from the members the app published (a stale list): the narrowest policy of the members and that agent.
  3. No `_agent`: the narrowest member policy. `writeCap` is the strictest: `deny`, then `confirm`, then none. `allowedChats` is the intersection of the members that have a folder scope; nil means no limit. A group published with `[]` (members not fetched yet) is read-only with no chats.
  4. `_agent` on a chat key the app hasn't published as a group: that agent's policy, since the harness stamps `_agent` only for member session keys. If the key is another agent's 1:1 chat, the narrower of the two.
  5. Never the General policy.
- The harness strips `_agent` from params arriving from a guest, like `_account` and `_hook`.

## Routines from an agent's chat

- In an agent's own session (its 1:1 key, `-side` or `-in-`), `schedule_task`, `watch_chat` and `create_hook` without `agent` get that agent.
- `update_automation` changes title, prompt or instructions, every_minutes, at, and the watched chat.
- `update_hook` changes title, instructions and chats.
- The tools that list, change, pause or remove automations and hooks only reach items whose report chat belongs to the caller's account, as `list_automations` always filtered. A hook without a report chat (the `before_*` rewrites) belongs to every account.
- `pause_automation` / `pause_hook` / `remove_automation` / `remove_hook` stay as they are.
- `list_automations` and `list_hooks` show each item's `agent`.

## The app

LocalAgent:
- `AIAssistantConversation` adds three fields; each goes into `CodingKeys` and `init(from:)`:
  - `group: Int?`;
  - `chatList: Bool?`: shown in the Telegram chat list;
  - `preview: String?`: the last message for chat-list rows, at most 120 characters.
  - `groupCreated: Int32?`: the bound group's `created`, in Unix seconds. The harness gives a new group `max + 1`, so a removed group's id can come back for another group. `groupConversation(group:created:title:)` reuses a conversation only when the id and `created` both match; otherwise it unbinds the old conversation and makes a new one, so the old history never reaches the new group's members.
- `AIAssistantRecord` adds `agent: Int?`, `agentName: String?`, `round: Int?` and `summary: Bool?`.
  - The existing `speaker` (call transcripts) stays as it is. Speaker records are dropped from `turns()` and `needsCompaction`, and agent records must not be.
  - Group history sent to the harness carries `agent` and `name`.
- Conversation ids stay at most 2047. `messageIdBase` is `id << 20` in Int32. `create` takes the lowest free id once `max + 1` passes 2047, and refuses when all are used. A new conversation's history folder is removed first, so a reused id never inherits a deleted chat's files.
- Lifecycle:
  - `freshChat`, `pruneEmptyChats`, `recents`, `inProject` and `unreadPeers` treat conversations with `group != nil` or `chatList == true` as kept. `AIAssistantConversation.isDisposable` (not General, no `agent`, `peer` or `group`, and `chatList != true`) is the check for the cleanup code.
  - Groups get their own sidebar section and are not in Recents.
- `LocalAgentCustomAgent` parses `speed`, `created`, `avatar`, `role` and `routines`.
- `LocalAgentAutomation` parses `agent`. A new `LocalAgentHook` parses hook json, and `LocalAgentGroup` parses group json.
- `LocalAgentClient` methods:
  - groups: `groups()`, `saveGroup`, `removeGroup`, `streamGroup(chatKey:group:text:history:to:replyTo:files:onEvent:)`, `cancelGroup`, `resetGroup`, `compactGroup`;
  - agents: `agentProfile(id:)`, and `saveAgent` with `avatar` and `speed`;
  - routines: `updateAutomation`, `hooks()`, `updateHook`, `pauseHook`, `removeHook`;
  - `LocalAgentStatus.features`.
- `LocalAgentActionService.setConversationGroups([chatKey: [memberIds]], account:)` applies the access rule above. The app publishes the key of every group conversation, with `[]` until the members are fetched, so an unknown group fails closed instead of falling back to General. `AIAssistantConversations.conversationGroups(account:groups:)` builds that map: the members of the group whose id and `created` match the conversation, otherwise `[]`.

UI, kept in AIAssistantUI except for the ChatUI and ChatListUI changes:
- Synthetic peer ids:
  - agents `9_992_000_000 + id`;
  - groups `9_993_000_000 + conversationId`;
  - call speakers keep `9_990_800_000…9_991_799_999`.
- Avatars:
  - a static PNG through the media box, a `LocalFileMediaResource` whose id is versioned by `(id, created, emoji, palette, shape)`;
  - the animated emoji plays once, never in a loop (the user's choice, 2026-11-02): when the profile modal opens, and on hover in the sidebar.
- ChatUI gets one batched change to `ChatCustomContentsProtocol`, with defaults so other contents are untouched:
  - `showsAuthor(_ message:) -> Bool`: per message, gating `.Full` rendering for incoming AI rows (today `ChatRowItem` forces `.Short`);
  - `openAuthor(_ peerId:) -> Bool`: the name and avatar open the agent profile instead of `openInfo` (no PeerInfo push for fake peers);
  - `ChatHeaderBubblesView` repaints avatars for custom contents on `updatePresentation`.
- ChatListUI gets a hook that lists the conversations with `chatList == true` as rows: peer, title, preview, date and unread. Opening a row opens the AI chat.

## Known limits in v1

- A tool call is attributed to the member whose open step matches it (`activeCaller`, see "Tool step" in STATE-MACHINES.md). When no step matches within the wait (a call made from a script, a step event that never came), `_agent` is left out: the action keeps the group chat's account and gets the narrowest member policy.
- There are no `@mention` suggestions in the input; `@Name` is parsed from the text.
- There is no per-agent voice state, so the profile has no Voice section. That is a doubt for later.
- When Telegram disconnects mid-turn, replies posted afterwards lose their agent attribution.
