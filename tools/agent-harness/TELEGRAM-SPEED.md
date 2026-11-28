# Telegram requests: speed

How fast Dictator answers questions about the user's Telegram, what makes it slow, what changed, and what is not
covered yet.

## Where it stands (2026-11-09)

Live on the real account, warm (a kept ChatGPT WebSocket), replies discarded:

| Request | How it's answered | Time |
|---|---|---|
| English or Russian plain read ("last 100 messages from Work", "what did I miss", "how many unread", "my chats") | patterns, straight from Telegram, no model | 6–234 ms |
| A short unread question in 22 languages ("ungelesene Nachrichten", "mensajes no leídos", "kaç okunmamış mesaj var", "有多少未读消息", "कितने अपठित संदेश"), the common whole questions in Japanese, Korean, Arabic, Vietnamese and Thai ("未読メッセージを見せて", "안 읽은 메시지 몇 개", "الرسائل غير المقروءة"), "what did I miss?" as the whole message in 28 languages, "my chats" in about 27, and Hebrew and Persian unread questions | per-language word lists, or an exact phrase for those five; straight from Telegram, no model | 2–150 ms in Telegram, 0.07–0.15 s end to end warm (was 1.4–2 s through the router); other phrasings in those five languages go through the router |
| Any language naming a chat or using a Telegram word, plain read or filter (unread in a chat, a day, a sender, photos/links), or "what did I miss" across chats | router beside the agent, then Telegram; the agent is stopped | 1.1–1.6 s warm, 1.9 s after an hour of quiet, 2.3–2.7 s for the first message after a restart (was 4.4 s) |
| Anything for the agent (summarize, reply, send, questions, other tools) | agent; the router runs beside it and never delays it | default eval median 4.1–5.8 s (was 7.8 s), tools eval 4.5–5.3 s (was 6.4 s), all passing; a run right after a relaunch can take 7 s while the model answers its first token in 4–5 s on cached prompts, a summary of 10 messages 5.8–7.4 s (was about 9.5 s) |

Same build, same hour, fresh temporary chats, median of two runs each (2026-11-09 01:35 UTC). "Before" turns off both
direct paths and the WebSocket (`telegramFastPath off`, `chatGPTWebSocket off`); tonight's other fixes, such as the
memory wait, apply to both columns.

| Request | Before | After |
|---|---|---|
| "give me the last 20 messages from Saved Messages" | 21.1 s | 0.1 s |
| "покажи последние 10 сообщений из Saved Messages" | 8.8 s | 0.1 s |
| "zeig mir die letzten 10 Nachrichten aus Saved Messages" | 10.2 s | 1.9 s |
| "Saved Messagesの最新メッセージを5件見せて" | 8.1 s | 1.7 s |
| "messages non lus" | 9.9 s | 2.0 s |
| "summarize the last 10 messages in Saved Messages in two lines" (agent) | 6.6 s | 6.4 s |
| "what is 37 * 43 + 128?" (agent) | 2.3 s | 2.0 s |

`scripts/speed-report.py [hours]` summarizes real use from the journal (turn and model call times, how many went over
the WebSocket, direct answers, the router's decisions and WebSocket notices), with timings and counts only.

Holding the agent's output while the router decides doesn't delay it: first text came at a median 3.9 s for agent
turns with the router beside them (7) and 3.7 s without (23), the routed ones mostly summaries that read first.

Router accuracy: `scripts/telegram-route-eval.py`, 115 cases in about 33 languages: reads 54/54, 0 shown when they
shouldn't be. Per model call: HTTP 1.9–2.2 s for a small request and about 3.2 s median for an agent-sized one; over the
kept WebSocket 1.2–1.6 s and about 1.6 s. Switches: `config set telegramFastPath off` (both direct paths),
`config set chatGPTWebSocket off` (HTTP only).

## Before (measured 2026-11-08 from the journal, 2026-11-04 to 2026-11-08)

Times come from journal timestamps only (`[client] chat …: message` → `[agent] chat …: N chars in Xs`, and
`[actions] <name> → app` → `← ok`); no message content was read.

**User turns in the AI Assistant chat that read Telegram** (4 turns; most of the 308 reads in the period came from
app hooks, goals and background tasks):

| | Median | Range |
|---|---|---|
| End to end | 73.5 s | 50.0–180.5 s |
| Model calls per turn | 7.5 | 6–19 |
| Turns that only used `read_messages` | 115.2 s, 12.5 model calls | 2 turns |

**The Telegram actions themselves** (Dictator → Telegram → back):

| Action | Calls | Median | p90 |
|---|---|---|---|
| `read_messages` | 308 | 11 ms | 25 ms |
| `get_messages` | 8 | 8 ms | 9 ms |
| `message_context` | 10 | 12 ms | 15 ms |
| `chat_info` | 1 | 7 ms | 7 ms |
| `list_chats` | 1 | 100 ms | 100 ms |
| `search_messages` (network) | 15 | 275 ms | 345 ms |

So the Telegram side costs milliseconds and the model costs everything else: each model call is 3–8 s (115 KB
requests, about 25K tokens of instructions and tool schemas, 1.5–2.7 s to the first byte).

## Why a Telegram question is slow

| Cause | Where |
|---|---|
| At least two model calls per read (pick the tool, then answer), a third when the tool is found through `tool_search` (303 Telegram tools, 168 KB catalog, listing cap 12,000 tokens) | GuestScripts.swift, GuestFiles.swift SOUL text |
| `read_messages` advertises `limit` up to 100 but Telegram silently clamps it to `maxMessages` (default 30) with no cursor, so "last 100" costs a model turn per page | LocalAgent MessagesActions.swift, LocalAgentDispatcher+Params.swift |
| Telegram tool calls run one at a time (`ToolService.parallel` is false for telegram); fixed for reads in 74afa2540 | Tools/ToolKit.swift, Tools/TelegramTools.swift |
| Memory lookup before the first token: up to 3 s for the embedding index plus 1.5 s for deep memory; capped at 0.25 s on the fast lane in 7e29da81b | UserMemory.swift, DeepMemory.swift |
| The fast lane uses the same model at low effort unless `fastModel` is set | HarnessConfig.swift |

## After: answering straight from Telegram

`TelegramFastPath` (Sources/HarnessCore/TelegramFastPath.swift), called from `ClientServer` `/v1/message`, recognizes
plain Telegram reads with a strict English and Russian matcher and answers them from Telegram directly, with no model
call. It reads from the account the chat belongs to, under the user's Telegram permission rules (Telegram still asks
when a rule says confirm, and blocked chats stay blocked). It streams progress for long reads, marks the reply as read
straight from Telegram, and leaves the agent a note of what the user was shown, so "summarize them" next still works. It
also works while the agent's VM is down. `config set telegramFastPath off` turns it off.

Live, on the real account (2026-11-08, `agent-harness ask` from the Mac, replies discarded): the Dictator time is
from the journal line "answered from Telegram directly (…ms)"; end to end includes starting the CLI process.

| Request (English or Russian) | Telegram calls | Before (median, real turns) | After, live: Dictator / end to end |
|---|---|---|---|
| "give me the last 100 messages from Saved Messages" / "покажи последние 100 сообщений из Работа" | 4 × `read_messages` (30 each, paged with `before`) | 115 s, 12.5 model calls (only-`read_messages` turns) | **166 ms / 225 ms**, 0 model calls |
| "what did I miss" / "unread" / "что я пропустил" | 1 × `unread_chats` (15 chats, 3 latest each) | 73.5 s median for Telegram reads | **234 ms / 295 ms** |
| "list my chats" / "мои чаты" | 1 × `list_chats` (30) | | **103 ms / 159 ms** |
| "how many unread" / "сколько у меня непрочитанных" | 1 × `unread_count` | | **6 ms / 60 ms** |
| "last message from Anna" / "последнее сообщение от Анна" | 1 × `read_messages` | — | one Telegram call (≈11 ms) |
| find "invoice" in Work / search in Work for invoice / search my messages for X | 1 × `search_messages` (20) | | one Telegram call (≈275 ms, network) |

What the patterns don't catch (other languages, other wordings) goes to the next step below when it names one of the
user's chats; the rest stays with the agent. What stays with the agent (unchanged): anything with a second step ("…and summarize", "reply", "translate", "send",
"delete", a comma or "then"), more than 200 messages, no chat named, a chat Telegram can't find or whose title doesn't
match the name asked for the way Telegram matches names (a name that only matched a public username), "from me", a bare
number as the chat, a search with a question in it or more than five words unless quoted (a quote with more quotes
after it counts as unquoted), "search my messages for X in Y" and "в чате …" (a chat scope the global search can't
take), a search that finds nothing (the agent can try other words), "open …" (that opens the chat in Telegram), custom
agents, plan mode, /goal, attachments, evaluation chats, any message while the agent is working or queued in that
chat, and a bare "unread", "how many unread" or "my chats" right after the agent ended its reply with a question (it
may be the answer).

Replies use only the marks the AI chat renders (`AIAssistantMarkdown`: `**bold**`, `__italic__`, code, links); `**`,
`__`, `~~`, `||`, ` `` `, `](` and `$$` inside a message get an invisible word joiner (U+2060) so a message can't turn
into formatting, a code block or a hidden link; a bare http(s) link with such marks is put in backticks instead, which
the app shows as a plain, working link. The joiner is invisible but is copied along with the text. A read that stops early (Telegram stopped
answering, or the page limit) says "N of the M asked", and only a chat that ran out of messages says "that's all there
is". A declined Telegram confirmation is the answer ("Not read: you declined it"); it isn't handed to the agent to ask
again. With a read rule set to Ask, Telegram asks once per 30 messages read, on this path and the agent's alike.

## After: any language, one small model call

`TelegramRouter` and `TelegramChatNames` (Sources/HarnessCore), called from `ClientServer` `/v1/message` when the
patterns found nothing. Dictator keeps the names of each account's 100 recent chats and up to 500 contacts (fetched on
demand while Telegram is connected, cached 30 minutes; a list that takes over 1.5 s, which is what a confirmation dialog
looks like, stops loading for 24 hours, and a declined one until Dictator restarts). A message of one line and at most
200 characters that names one of them goes to the model with no tools and no history: only the instructions, the names
it mentioned and the message. The model answers "messages" (chat, count), "search" (chat, words) or "none". Dictator
then checks the answer: the chat must be one of the names it gave, the count 1–200 and written in the message as digits
(any script) unless it's one, and the search words (three letters or more) must appear in the message as written. Chat
names reach the model without brackets, quotes or line breaks, with an instruction to treat them only as names. Only then does it read Telegram, through the same path, checks and permissions as the patterns.
Anything else, an answer that doesn't check out, no answer within 6 s in total, a busy chat, or a message right after the
agent asked a question goes to the agent as before. A message sent while an earlier one in the same chat is being sorted
waits for it, so it can't overtake it.

The cost: a message that names a chat but isn't a plain read ("write Ben that I'm late") reaches the agent after the
decision, about 2 s later (at most 6.6 s); the journal line "the main model sorted a message naming N chats in X ms:
none" counts how often that happens.

How names are found, in any script: a word must be in the same script as the name; Russian forms match when they differ
only by a case ending ("Работы" → "Работа", "Жени" → "Женя", but "надо" is not "Надя"); a capitalized first name
matches a person (a contact or a private chat) when only one has it ("Ben" → "Ben Miller", two Annas → neither), while
groups, channels and Saved Messages need their whole name ("the weather" is not "The Verge", "messages" is not "Saved
Messages"); Latin words must match exactly or with a plural "s" ("word" is not "Work"); names inside Japanese or Chinese
text are found where the script changes, and names written in those scripts inside words.

Measured with `scripts/telegram-route-eval.py` (61 cases, 17 languages, through `agent-harness telegram route`, which
decides without reading anything), main model `gpt-6-astra` at low effort, 2026-11-08:

| | Result |
|---|---|
| Reads in de, es, fr, it, pt, nl, tr, uk, ru, pl, ja, zh, ko, ar, hi, en (19) | 19/19 read the right chat and count, every run |
| Requests that must go to the agent (42): send, reply, forward, delete, pin, mute, export, mark read, summarize, translate, questions about the messages, statements, reminders, a sender inside a group, two chats, unread only, a day, photos only, a bare name | 42/42 to the agent on the final instructions, two runs; the first instructions answered "show unread from Work" with the last 20, now fixed |
| Time to decide | median 2.0–2.3 s, slowest 4.7 s |
| Live, German, real account: "zeig mir die letzten 10 Nachrichten aus Saved Messages" | 2.3 s end to end (2.2 s deciding, 21 ms reading), against about 70 s through the agent |

Apple's on-device model (`config set telegramRouterOnDevice on`) is tried first when it's on, Apple Intelligence is
enabled and the message's language is one it supports; its answer passes the same checks, and the main model is used
when it fails. It's off by default until it passes the same 61 cases: Apple Intelligence is turned off on the Mac this
was built on, so it hasn't been measured. It doesn't support Russian, Ukrainian, Arabic or Hindi (supported: da, de,
en, es, fr, it, ja, ko, nb, nl, pt, sv, tr, vi, zh), so those always use the main model.

## After: Telegram turns that still need the model

| Change | Effect | Commit |
|---|---|---|
| Read-only Telegram tools run in parallel (14: read_messages, get_messages, message_context, search_messages, list_chats, search_chats, unread_count, unread_chats, chat_info, chat_members, read_comments, list_folders, list_topics, list_contacts); sends, edits and every other action still run one at a time, in order | reading three chats in one turn takes one trip to Telegram's time instead of three | 74afa2540 |
| A fast-lane message (one line, ≤60 characters) skips deep memory and waits at most 0.25 s for the memory index; what deep memory found too late for the previous message is still passed on | up to 4.5 s less before the first model call | 7e29da81b |
| A Telegram write that waited more than 50 s behind an earlier one (still waiting for the user's confirmation) is refused without running | with reads in parallel Hermes sends a batch at once, and its 240 s per call starts then; without this, a second send could time out for the agent and still go out later, and a retry would send it twice | this round |
| Not done: pinning the core read tools outside `tool_search` | a lookup (`tool_search`/`tool_describe`) happened in 15 of 142 tool turns (about 11%); the only lever is a separate MCP server, which renames the tools and resets every user's sessions | — |

## Round 3 (2026-11-09): where a turn's time goes, and the transport

### Where the time goes

From 21 real agent turns in the journal (2026-11-04 to 11-08; turns that overlap a background job count its model
calls too, so these are upper bounds):

| | Median | p90 |
|---|---|---|
| Whole turn | 22.7 s | 51.5 s |
| Before the first model call (memory lookup) | 1.7 s | 1.7 s |
| Model calls per turn | 4 | 6 |
| One model call | 4.8 s | 15.6 s |
| Tools and agent overhead per turn | 0.3 s | 2.1 s |

97% of a turn is model calls. The new "first output" in the `[llm] ←` line splits a call: about 1.3 s passes before the
backend acknowledges (the old "first byte"), the first real output comes at about 2.0–2.3 s even with 24.5K prompt
tokens (24.5K of them cached), and a 488-token call with 30–60 reasoning tokens is slower to first output (2.8–3.6 s).
So the fixed cost per call dominates, not prompt size.

### Changes

| Change | Measured | Commit |
|---|---|---|
| Deep memory wait: it answered within the 1.5 s window in 2 of 27 turns (median 4.2 s), but every restart forgot that and the next turns waited; recall times now persist and a message waits only when most recent recalls fit | 1.5 s less before the first call on most turns | a2d522b6b |
| Model calls over a kept-open WebSocket to the Responses API (`wss://api.openai.com/v1/responses`, like Codex), opened when a message arrives, HTTP fallback | same request: HTTP 1.9–2.2 s, warm WebSocket 1.2–1.6 s; eval `default` median 7.8 → 5.6 s (7/7 pass), `tools` 6.4 → 4.8 s (6/6), a one-call answer 5.2 → 1.7 s | 9b0636d52 |
| ChatGPT's `x-codex-turn-state` token replayed on the calls after a tool result in the same turn (HTTP) | routing only; not separately measurable | 4ee2ea14f |
| Router (any-language step) gets today's date and covers unread in one chat, one day, one sender in a group, one media type (Telegram's own filters) and, when a message names no chat but uses a Telegram word in one of about 30 languages, "what did I miss", the unread count, the chat list and a search across chats | `scripts/telegram-route-eval.py`, 84 cases: reads 39/39, read for the agent 12/12, needless reads 0/25, shown when it shouldn't be 0 | 3b5e46fb0 |
| "About" a chat (summarize, translate, who said, reply to): the router read that chat's latest 40 messages for the agent | saved one agent model call (2 → 1), but the router's own call cost more: 7.4 s vs 6.4 s over WebSocket, four runs each, fresh chats; removed in 69fffc438 | 4ee2ea14f |
| The agent starts at once and the router runs beside it: the agent's output is held until the router decides; a plain read is answered from Telegram and the agent stopped, anything else lets the agent's output through, and an agent that finishes first wins | live, German, real account, warm: direct read 1.2–1.4 s (was 2.3 s with the router first over HTTP); summary through the agent 5.8–6.8 s with no router wait (was 9.5 s) | 69fffc438 |
| Over the WebSocket with an agent-sized request (126 KB) | HTTP 2.6–5.2 s (median about 3.2 s), WebSocket 1.3–3.4 s (median about 1.6 s) per call; the router over WebSocket: median 1.94 s on 84 cases (was 2.2 s) | 9b0636d52 |

Tried and dropped: smaller router models (`gpt-6-luna`, `gpt-6.1-terra`, `gpt-5.6-luna`: same accuracy, same 2.2–2.3 s
median), `service_tier: priority` on the router call (2219 vs 2229 ms median, 20 calls each), a stable cache key for the
router (still 0 cached tokens: its fixed part is under the 1024-token minimum).

### Keeping the connection warm

`agent-harness model-probe --idle N` (2026-11-09): a WebSocket left idle for 60 s still answers; after 180 s the
server has closed it, while the socket still reports itself open (so a reused connection that fails before any answer
is retried once on a fresh one). The server doesn't answer WebSocket pings (10 of 12 failed). A `response.create` with
`generate: false` (as Codex uses to prewarm) is answered in 200–370 ms without generating anything and keeps the
connection open: after 200 s with one every 45 s the next real request took 1.55 s. Dictator now keeps one
connection that way while Telegram is connected (5ab24bd22), so the first message after a pause doesn't open a new
one (the router took 3.7 s cold vs 1.1–1.4 s warm). Measured after 200 s idle: a direct read in 1.6 s (4.4 s cold before),
a summary through the agent in 7.4 s. Two connections are kept, and a message arriving tops the pool up to three, since
the sorting call, the agent's first call and deep memory's recall all call the model at once.

### Telegram's own actions (the in-app path)

What a Telegram tool costs inside Telegram, from the journal's `[actions] → app … ←` pairs (2026-11-08, real account):

| Action | Median | Max |
|---|---|---|
| `read_messages` (54 calls) | 13 ms | 40 ms |
| `message_context`, `unread_count`, `list_folders`, `resolve_link` | 10–12 ms | 128 ms |
| `list_contacts` | 48 ms | 184 ms |
| `get_messages` | 68 ms | 78 ms |
| `list_chats` | 116 ms | 311 ms |
| `unread_chats` | 133 ms | 219 ms |
| `search_chats` | 188 ms | 215 ms |
| `search_messages` (network) | 453 ms | 884 ms |
| `ui_snapshot` (accessibility), chat list in front, 43 elements, 7.4 KB | 21–22 ms | 32 ms (first: 704 ms end to end while Telegram builds the tree) |

With the Telegram window hidden `ui_snapshot` returns no elements in 5–12 ms; with it in front a full snapshot of the
chat list takes about 21 ms inside Telegram and about 91 ms end to end from the command line. `selftest --reads`: everything passes except `search_news` (4.3 s, fails) and `inline_query`; neither is used by
the fast paths. `list_chats` is the slowest common read (it builds 300 chats to return the first ones); a Telegram-side
fix (build the asked number plus 50, cb4925dc9) takes effect with the next Telegram build.

### Languages

`scripts/telegram-route-eval.py` now has 115 cases in about 33 languages (adds sv, da, nb, fi, hu, cs, ro, el, he, fa,
id, vi, th, bn, ms): reads 53/54 then 54/54 after the fix below, read for the agent 12/12, needless 0/31, shown when it shouldn't be 0,
router median 1.2–1.4 s over a warm WebSocket. The miss was Finnish "Workista" (a case ending on a Latin name); Latin names now match with
an ending of up to four letters, which only costs a background call when it's wrong, since the router runs beside the
agent.

### Tried: a local classifier instead of the router call

Apple's NaturalLanguage contextual embeddings (NLContextualEmbedding, separate from Apple Intelligence) are available
here for Latin, Cyrillic, CJK, Arabic, Thai and Devanagari and embed a message in about 8 ms. Nearest-neighbour on the
eval's 105 texts (leave one out) can't tell "show" from "summarize": at the margin where it called only 2 of 51
non-reads reads, it found 4 of 54 reads. The router call stays.

Photos, videos, GIFs, voice messages and music go to the agent, which can show them; only links, files, polls and pinned
messages are listed directly, since a list of "[media]" lines answers nothing.

### Guards (whole-run review, cfab29e11)

- With an integration that has an inbox installed (Gmail, Slack, Discord, X, Mastodon, Bluesky, Reddit, GitHub,
  Linear, Mac apps or a custom one), an answer about all chats ("what's unread", "what did I miss", "my chats") needs
  the word Telegram in the message (about 14 scripts), on the patterns and the router alike; otherwise the agent
  answers, since it could mean the other inbox. Tunnel, YouTube and the like don't count. "Inbox" alone no longer
  wakes the router.
- The router isn't used with local model servers (they run one request at a time) or in chats with a goal.
- Warm connections rest 4 hours after the last message (measured: a direct read 1.9 s after 57 minutes of quiet with
  warm-ups running, no pauses; after more than 4 hours of quiet the first message opens a new connection, about 1 s
  more) and for 5 minutes after three failed background connections, until a
  message arrives; a reused connection that sends nothing back within 8 s of the request being sent is retried on a
  fresh one before HTTP. Sending has its own time (at least 20 KB/s, never under 20 s), and a slow send goes straight
  to HTTP, so a large request is never uploaded twice over the WebSocket.
- With `read_messages` set to Ask, the router's read beside the agent passes `_quiet`: Telegram then refuses at once
  instead of showing a second confirmation, and only the agent's own read asks (LocalAgent, takes effect with the next
  Telegram build; until then both can ask).

### Next

- Sending only the new items over the WebSocket (`previous_response_id`, as Codex does) doesn't work on this account
  with `store: false`: the server answers "Previous response not found". Instructions and tools are most of a request
  anyway.
- Tool lookups: the journal now names what `skill_view` and `tool_call` were used for (`tool_call(a+b)`), to decide which
  skill to preload (Hermes `skills.auto_load`) and which Telegram tools to keep outside tool search.
- The router now runs beside the agent, so it only sets the floor for direct reads (about 1.2–1.4 s warm).

## Round 4 (2026-11-09): instant unread in any language, and what a stop leaves running

**Unread without a model call.** A message of at most 6 words and 60 characters is answered with `unread_chats` or
`unread_count` at once when it is a plain unread question in one of 22 languages (`TelegramVocabulary.instantLanguages`:
en, de, fr, es, pt, it, nl, tr, pl, uk, ru, cs, sv, da, no, fi, hu, ro, el, id, hi, zh). Each language has its own
lists: unread words ("ungelesen", "okunmamış", "未读", "no leídos"), plural message and chat words, show words ("zeig",
"muestra", "显示"), count words ("wie viele", "cuántos", "多少条") and a few glue words ("mir", "hay", "的"). The unread
word picks the language, and every other word must come from that language's lists or be the word Telegram; anything
else, a mail word, a `/command` or a chat with an active goal goes to the router and the agent as before. Unread
phrases that are also sentences ("belum dibaca") need a message, show or count word, Chinese needs "未读" before the
message word and Indonesian after it, and singular message words are left out ("meine Nachricht ungelesen" says
something about one message).

Three reviews shaped it, each with a few hundred adversarial inputs. The first version shared one word list across
languages and let any one- or two-letter word through: it took Arabic "مقروءة" (read) for unread and answered
"непрочитанные в ВК", "unread on IG", "tl;dr unread" and "no hay mensajes sin leer". The second found what a shared
list still allowed: a chat named like a glue word in another language ("mensajes no leídos de Ada", "unread messages
Hien"), Turkish "ile" (with) read as Polish "ile" (how many), "条件" (condition) vanishing as two measure words, and
copulas turning "我的消息是未读吗" (is my message unread?) into a request. The third found that five languages can't be
checked word by word with these lists: Arabic attaches "كم" and "ال" to names ("رسائل كمال" is Kamal's messages),
Vietnamese loses its tones in folding (the name Nhung becomes "những"), Japanese one-kana particles vanish from names
("ははの" is mother's), Korean endings turn the message word into a statement ("메시지였어") and Thai has no spaces between
"my message" and "unread". Those five stay with the router (1.2–1.5 s, 0 wrong answers in its eval) instead of another
round of patches; single words it found (Turkish "mı", Hindi "है", Dutch "zijn", German "noch" and "alle") are gone.
Every input from the three reviews is a test (`TelegramVocabularyTests`: 44 requests that must be answered, 130 that
must not, and the five languages left to the router). In the router eval (2026-11-09 03:40 UTC, 105 messages): reads
53/53, reads for the agent 12/12, 0 shown wrongly, 0 needless, median 1.24 s, and the instant path answers its French,
Italian and Chinese unread questions.

Live, real account, 2026-11-09 03:20 UTC (the 27-language build; the 22 kept behave the same): "messages non lus"
0.13 s, "mensajes no leídos" 0.13 s, "有多少未读消息" 0.07 s, "kaç okunmamış mesaj var" 0.07 s (Telegram 3–68 ms);
"no hay mensajes sin leer" and "mensajes no leídos de Ada" went to the agent. It no longer checks chat names: every word must be on the list anyway,
and contacts whose names merely resemble "non" or "messages" sent "messages non lus" to the 1.6 s router.

**A stopped agent keeps running (corrected in round 5).** When the router answers directly, Dictator stops the agent
by shutting down its connection to Hermes. The first measurement here saw one more model call and concluded that Hermes
notices the closed connection at its next write. A longer test in round 5 shows the stop never reaches Hermes at all.
Asked "zeig mir die letzten 10 Nachrichten aus Saved Messages", the stopped agent went on for 13 s: it read the messages
itself, streamed a 357-token answer, tried a widget and made one more 4.9 s model call. Hermes wrote hundreds of text
chunks to the "closed" connection without one failed write. Nobody sees that reply, but it costs tokens and model time,
and the Stop button has the same gap: a stopped turn runs to the end, tool calls included.

**A wasted round trip from one argument.** The agent called `unread_chats` with `messages: true` five times tonight;
Hermes rejects it before the call ("True is not of type 'integer'") and the model has to try again. Saying in the catalog
that it is a number (0dafdad23) wasn't enough: in five unread summaries afterwards it still happened once, and a
`batch` call left out an action's `name` once. Dictator now serves `messages` as integer or boolean and turns true
into the default count (false already reads as none), and lets `batch` calls name the action with `tool` or `tool_name`
(renamed to `name` before Telegram sees them; never `action`, which is an argument of eleven Telegram actions)
(fc5a22113 and the review fix after it). Five more unread summaries: 0 rejected calls, turns 8.9–20.9 s (were
9.1–25.1 s). Schemas aren't part of the session generation, so no chat lost its session.

## Round 5 (2026-11-09, 04:00–04:30 UTC): exact phrases, and what the remaining time goes to

**Exact phrases for the five languages.** Japanese, Korean, Arabic, Vietnamese and Thai can't be checked word by word
(round 4), so their common whole questions are matched as whole messages instead (`TelegramVocabulary.exactUnread`,
about 60 phrases, including the review's common misses in Chinese, French, Spanish, Portuguese, Italian, Turkish and
English). The message without punctuation and spaces must equal a listed question; tones and accents are kept and only
Arabic vowel marks are dropped, so "ははの未読メッセージ" (mother's), "tin nhắn Nhung chưa đọc" or "رسائل كمال" can't match.
Live: "未読メッセージを見せて" 0.58 s (first after a relaunch), "안 읽은 메시지 몇 개" 0.07 s, "الرسائل غير المقروءة" 0.15 s,
"có bao nhiêu tin nhắn chưa đọc" 0.07 s, "ข้อความที่ยังไม่ได้อ่าน" 0.15 s, "有没有未读消息？" 0.14 s (Telegram 2–150 ms).

**"What did I miss?" in 28 languages.** English and Russian already answered it with the unread list; the same question
as the whole message in 26 more ("Was habe ich verpasst?", "¿Qué me perdí?", "我错过了什么？", "ماذا فاتني؟") is an exact
phrase now, while "was habe ich in der Besprechung verpasst" still goes to the agent. With another inbox connected, the
word Telegram is still needed. The router eval on the final build: reads 53/53, reads for the agent 12/12, 0 shown
wrongly, 0 needless, median 1.35 s.

**"My chats" in about 27 languages.** The same way, "Meine Chats", "mes discussions", "チャット一覧", "我的聊天" or
"محادثاتي" as the whole message lists the chats at once (English and Russian already did). French "mes chats" (my cats),
Indonesian "chat saya" (message me) and Turkish "konuşmalarım" (my speeches) are left out.

**Telegram's accessibility tree is not a bottleneck.** `ui_snapshot` takes 21–38 ms in Telegram (about 60 ms through the
CLI) at the default 150 nodes and at 400.

**Neither is running tools.** Over 372 agent tool calls, the Telegram action starts a median 47 ms after the model's
answer ends (p90 about 1 s). Most tools add 0.1–0.9 s between model calls (web_search 0.87 s median). What's left of an
agent turn is the model: about 1.2–2 s to the first token, then about 40 tokens a second.

**Answering the agent's first model call from the router's decision would gain nothing.** When the router says a
message is about one chat (half of its decisions), the agent's first step is `read_messages` for that chat (6 of 7), but
it reaches Telegram a median 1.24 s after the message, before the router decides (1.39 s).

**Stopping the agent works now.** Measured inside the VM while a stopped turn was still working (`ss` and `ps`, run by a
second agent): the stopped turn's `socat` relay had exited and its connection to Hermes was gone, and Hermes logged
"SSE client disconnected; interrupted agent task" 2.4 s after the stop, yet the agent went on. Hermes v0.22.5 runs API
turns through its session authority, which keeps a turn alive past a closed request on purpose ("Shielding keeps the
canonical turn alive past a cancelled request"); `run_api_turn` never fills in the agent reference the disconnect
handler interrupts. What does stop it is `POST /v1/runs/{completion_id}/stop`: a streamed chat completion registers its
`chatcmpl-…` id as an alias of its session admission, and in authority mode the stop calls `authority.interrupt` on
that admission. AgentLink now remembers each streamed turn's `chatcmpl` id and asks Hermes to stop the run before it
hangs up, for the Stop button and for a turn the router answered. Live: "asked Hermes to stop the run (200)", then
Hermes "⚡ Interrupted during API call" 0.8 s later and the model call cut off; nothing after it (before: 13 s more, a
read, a 357-token answer, a widget and another model call). A 1 s keepalive tried on the way there changed nothing and
was reverted, with the VM's Hermes put back to 10 s.

## Round 6 (2026-11-09, 08:46–11:46 UTC): smarter agent turns

Three read-only audits (the message path, memory, and what the agent is told against what `tool-learning.json` says it
gets wrong), then fixes with a reviewer pass after every batch. Real use before this round: 23 agent turns in 72 hours,
median 20.8 s and 4 model calls; 7 of the 10 turns with 5 or more calls loaded a skill first.

**Waits before the first model call.**
- Deep memory's per-message recall was asked with the whole message as Telegram sent it (often 800–2200 characters
  with quote wrappers): 4–6 s, only 2 of 29 inside the 1.5 s window, while the agent's own recall tool with short
  queries took 1.3–1.8 s. It now gets the user's own words, at most 240 characters. One slow recall is enough to stop
  waiting (was three), the agent's quick tool recalls no longer bring the wait back, and the timings survive a bank
  reset. A recall that comes too late joins only a related or short follow-up within 10 minutes (was: any next message
  for 30 minutes).
- Hermes forgets the model list after 300 s and fetched `/models` from ChatGPT before the first call after a quiet
  spell (0.33 s median between its probe and the call, on 18% of turns). The proxy keeps the list for a day and
  refreshes it in the background. Live after the change: 0.07 s from the probe to the model call.

**Fewer detours.**
- "What did I miss" no longer matches the follow-ups and sender-triage skills (catch-up turns that loaded one took
  21–25 s, direct ones 9–12 s), and the follow-ups skill itself batches its reads into two rounds.
- A photo whose Mac Vision line already has the asked-for text, number or code is answered from it: the image-text
  eval went from 4 calls and 13.2 s to 1 call and 3.4 s, insurance-card from 10.8 s to 4.2–4.9 s.
- Plain reminders go to `set_timer`, waits poll every 5–15 minutes only for what the user is waiting on today, the two
  memory instructions are one, `list_chats` says pinned chats come first (the agent fetched the list twice to find the
  newest), and `update_group` says its members are strings.
- Related memories go once per session instead of with about half of all messages (about 1.5–2 KB each), and items
  the session got on its memory card aren't repeated.
- Tool lessons and shortcuts: a call whose target doesn't exist teaches nothing without a fix, the MCP circuit breaker
  is neither a mistake nor a fix, shortcuts need two meaningful shared words and look only at the user's own words,
  and a call redone with a bigger limit is kept once.

**Stops and failures.**
- A stop that came before Hermes named the run only closed the socket, which Hermes ignores; it now waits up to 1 s for
  the run id (sent with Hermes's first chunk) and posts `/v1/runs/{id}/stop`.
- When the agent fails at once (restarting, connection refused), a read the router can answer still goes straight to
  Telegram instead of "answered when the agent is back".
- Model answers stuck in a loop: twice an answer generated for 347 s and 493 s before the 128 KB output cap ended it,
  and three more happened during this round's evals (the arguments of `skill_view`, and an answer right after opening an
  attachment). The stream now checks every 2 KB whether its last 4 KB is mostly the same 16-byte pieces or its last 1 KB
  already appeared word for word, and three hits in a row end the answer like the cap does; Hermes asks again at once.
  When the same conversation comes back after a cut, that answer runs without the check, so repetition the user asked
  for still gets through. Live: a loop was cut at 29 s and the retry answered. Five of the loops were in the arguments
  of `skill_view` (one still ran 116 s before the repetition check caught it), so `skill_view`, `skills_list`,
  `tool_search` and `tool_describe`, which take a name or a short query, are cut as soon as their arguments pass 2 KB.

**Evals fixed.** Evaluation chats refused every `batch`, so tg-batch passed without testing it; a batch of reads is
allowed now. Reply checks read typographic apostrophes, so "don’t share card details" no longer failed card-in-chat.

| Eval (same day, live) | Before (08:53) | After (09:21) | 10:11 build | Final build (10:57) |
|---|---|---|---|---|
| default | 7/7, median 5.6 s, 1 tool error | 7/7, 5.2 s, 0 tool errors | 7/7, 6.2 s | 7/7, 4.6 s, 0 tool errors |
| tools | 6/6, median 7.6 s, 3 tool errors | 6/6, 5.5 s, 2 tool errors | 6/6, 6.5 s | 6/6, 7.2 s, 2 tool errors (both ask for missing items on purpose) |
| cases | 13/14 (checker bug), 11.1 s | 14/14, 11.1 s (13.7 s with a 380 s loop) | 13/14, 10.8 s (check widened) | 14/14, 13.4 s (scam-check 143 s: a 116 s skill_view loop) |
| router | reads 53/53, 0 wrong | reads 53/53, 0 wrong, 1.5 s | — | — |

The model's first token came at a median 1.5 s at 09:21 and 2.0–2.1 s in the later runs (upstream), which explains
most of the swings between columns; steps and requests per case stayed the same or dropped (telegram-read 3 → 2
requests, image-text 4 → 1, card-in-chat 3 → 1).

Also: a reply read straight from Telegram is posted to the chat if Telegram left before it arrived (the agent path
already did this); one-step jobs (a single web lookup or fact check) skip skills, since a fact check loaded
grounded-citations first; Mac Vision marks cut text with [cut] so an ellipsis in a screenshot isn't taken for a cut.

Not done: replayed messages still carry plan and plugin wrappers into memory; the notes of a stopped turn are
re-added even if Hermes kept them (unverified whether Hermes keeps an interrupted turn's message, so they stay); the
loops are intermittent (about 1 in 5 runs of some prompts) and their cause inside the model is unknown, the guard only
bounds them. The skill_view loops are the model writing on past a valid skill name (the translator already trims
such names for complete calls); ending the stream with the trimmed call instead of cutting it would save Hermes's
retry. The record that lets the next identical request run unguarded is written after the cut answer reaches Hermes,
and Hermes asks again within about 20 ms, so about half of the retries still run with the guard on; recording when
the cut happens would make it reliable. The same quirk also shows up short: a soak run called skill_view with
"grounded-citations_foo", which the name trimming keeps (underscores are allowed) and Hermes refuses; matching an
unknown skill name to the closest installed one would turn that into a hit.

## Round 7 (2026-11-11): tool calls that waited for nothing, and agents asking agents

Measured in the test suites on this Mac (debug builds; simulated latencies are named). Nothing here needs the model.

| What | Before | After | How it was measured |
|---|---|---|---|
| An asked agent using a `tasks` tool while its asker waits (`ask_agent` → the agent calls `list_agents` or asks a third agent) | waited behind the asker's open call until the bridge gave up, 320 s | answered at once | `TaskBridgeTests`, the real `harness_mcp.py` against the proxy |
| Five Telegram tool calls in a row while Telegram is closed | 5 × 90 s = 450 s of waiting for a reconnect | 90 s + 4 × 5 s = 110 s; 5 s each when Telegram has been gone for more than 5 minutes | `ActionBrokerTests` with the waits scaled down (1.2 s / 0.1 s) |
| Calls that arrive while one already waits for Telegram | each waited its own 90 s | they end with the first one's deadline | `testCallsThatArriveWhileOneWaitsShareItsDeadline` |
| Gmail `search` with 12 results, 100 ms per request | 1.30 s (one message after another) | 0.34 s (six at a time, same order) | `GmailTests`, a fake Gmail that sleeps 100 ms per message |
| Several Gmail `search`/`read` calls in one step | one after another in the bridge | beside each other; `draft`, `send`, `modify` keep their order | `testGmailReadsRunBesideEachOtherAndChangesKeepTheirOrder` |
| ChatGPT WebSocket after one failed connect | HTTP for 10 minutes (each call about 40% slower, Round 3) | HTTP for 30 s, then 2 minutes, then 10; a connect that works resets it | `ChatGPTSocketTests` |
| Markdown of a 10.4 KB reply (Telegram, per streamed update) | 6.5 ms | 2.1 ms | `AIAssistantMarkdownTests.testBenchmark` |
| The 152 parses of that reply while it streams | 392 ms | 87 ms | same |
| One update of the agent chat while a reply streams (20 a second), in a chat with 250 activity cards | every card's JSON parsed again for the pinned bar, and the shown cards three times each: 2.25 ms | the facts of a finished card are parsed once and remembered (a running card is never kept, 1024 cards at most): 0.22 ms | `AIAssistantActivityFactsTests.testBenchmarkOnePublishOfALongChat`, debug build |
| A question nobody answers | ended when the bridge timed out at 320 s, with no reason | stopped at 300 s with "didn't answer in 5 minutes", and its own questions with it | `AgentAskStopTests` |
| A search whose results need the talk around them ("what did Anna say about the invoice, and what was it about?") | `search_messages`, then one `message_context` per result in a second model turn | one call with `context: N`: the first results carry up to five messages each way, read four at a time (four reads of 0.4 s: 1.63 s one after another, 0.41 s together), never holding the results for more than 20 s, within the user's message cap, and only when `message_context` is allowed without asking | `LocalAgentDispatcherTests.testSearchContextIsReadForSeveralResultsAtOnceAndNeverHoldsTheSearchForLong` and the four tests beside it, a fake Telegram that sleeps 0.4 s per read; the saved model turn is not measured live |
| `unread_chats` with the latest messages of each chat ("what did I miss?") | the chats were read one after another, and a chat whose messages didn't load came back with an empty list, which reads as "nothing new" | four chats are read at a time (eight reads of 0.3 s: 2.48 s one after another, about 0.6 s together), the whole call never waits more than 20 s for messages, and a chat that didn't load says `messages_not_loaded` | `LocalAgentDispatcherTests.testUnreadChatsAreReadSeveralAtOnceAndASlowReadNeverHoldsTheAnswerForLong` |

Looked at and left alone: building the tool catalog on every call costs 0.9 ms in a debug build and clipping a 90 KB
result 0.4 ms, both far below one tool call; the cap of four WebSocket connections can't be raised without knowing
ChatGPT's own limit; a peer-signature check per request to Telegram is 0.85 ms, so its result is not cached.

## Not covered yet

| Request or feature | Why it's slow or missing | Needs |
|---|---|---|
| Agent turns that read more than 30 messages | `read_messages` clamped `limit` to `maxMessages` without saying so and had no cursor for paging back | done in LocalAgent (`next_before` on a full page, `limited_to` when the limit was capped, described in the catalog); takes effect with the next Telegram build |
| Russian inflected chat names in the patterns ("последние сообщения от Анны") | the patterns pass the name as written; the model step above now reads these in about 2 s | done through the model step |
| Unread in one chat, messages from a day, from one person in a group, only photos | the direct path can only show the last N or search words, so these go to the agent | Telegram (filters on read_messages) + harness |
| Messages that name no chat in another language | a Telegram word sends them to the router beside the agent (about 1.5 s); short unread questions are instant in 22 languages, common whole unread and "what did I miss?" questions in 28 by exact phrase; "what did I miss" phrasing still needs the router | harness (on-device model, once measured, could take every short message for free) |
| "Messages from Anna in Work", "messages today/yesterday in Work" | no sender filter on `read_messages`; `date` exists but the fast path doesn't parse dates yet | harness (fast-path grammar) + Telegram (sender filter) |
| "Summarize unread", "what did I miss and who needs an answer" | needs the model; the fast path can't summarize | harness: show the unread list at once, then let the agent summarize in the background |
| Chat names: every call scans 400 recent + 100 archived chats; no contacts search | uncached title resolution | Telegram (cache, contacts lookup) |
| "Messages since my last visit across chats" | no tool | Telegram (new action) |
| Export a chat | `export_chat` is confirm and writes a file the agent must read back | Telegram |
| Benchmarks of reads | the eval harness can't read messages (`EvalChats.readActions` excludes them) | harness (a read-only eval chat with synthetic content) |
