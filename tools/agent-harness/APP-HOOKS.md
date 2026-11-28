# App hooks

Agents can already act on Telegram (266 actions, see [TELEGRAM-COVERAGE.md](TELEGRAM-COVERAGE.md)) and run on a
timer (watches and schedules). App hooks go the other way: the user does something in Telegram, and a custom agent
gets the event at that moment and can rewrite it, stop it or react to it.

There is no settings screen for this. The user tells the assistant what they want ("fix the grammar of everything I
send"), and the assistant creates the hook with `create_hook`. `list_hooks`, `pause_hook` and `remove_hook` manage
hooks the same way, and the `/hooks` chat command lists, pauses, resumes and removes them without the model. The app's UI stays as it is. The only visible sign is the assistant glow (the blue gradient and
outline the floating assistant already draws) around the part the agent is working on.

## What has been tested

- Harness: every hook endpoint and tool has unit tests (`AppHooksTests`; 458 harness tests pass). `before_send` also
  ran against the real model through `agent.sock`. English and Russian fixes came back in 2–4 s, formatting tags stayed
  on the same words, and a chat the hook didn't cover was left alone. Rewrites try the on-device model first; it isn't
  available on the test Mac, so the main model answered.
- Telegram's side of the wire: `LocalAgentLiveHooksTests` (opt in with `LOCAL_AGENT_LIVE_HOOKS=1`, with Dictator
  running) drives the app's own `LocalAgentClient`, including the app's signing requirement for the server, against a
  live Dictator. It creates a grammar hook, lists it, gets the fix back in about 2.5 s, and checks that other chats,
  edits and a paused hook are left alone. A second test runs `AIAssistantService`, the layer the send gate calls. A new
  hook reaches it within one status poll, and only that hook's event and chat are gated. The rewrite comes back
  through the service, and a removed hook stops gating. Both tests remove their hooks afterwards, and both passed on
  2026-11-02.
- Telegram's UI pieces: ChatUI tests check that the glow attaches above its host, spins and removes itself after
  `finish`. An opt-in render (`AGENT_GLOW_SNAPSHOT`) shows it around a composer and a bubble. The model's tagged answer
  decodes back into the input state with bold and italic on the same words, and a changed custom emoji is refused.
  220 ChatUI tests and 278 LocalAgent tests pass, and the Debug app builds.
- In the running app (2026-11-02, Debug build, the user's account, Saved Messages only, with the user's OK; every test
  message was deleted afterwards). A temporary grammar hook was limited to Saved Messages. Text went into the composer
  with `draft_message`, Return was sent through lldb, and the window was captured from inside the app.
  - Three sends ran end to end in about 3 to 5 s each, through the send gate, the installer glue, `AIAssistantService`
    and the model. The composer glowed with the typed text kept. The input was replaced with the fix and sent: "i has
    a apple…" went out as "I have an apple and we go home tomorrow.".
  - The landing glow was missing in the first two runs. An lldb trace showed the flight landing and the guard
    returning early: in Saved Messages the server's copy of a sent message carries the `Incoming` flag. Fixed in
    e5ccde352, after which the third run's trace shows the glow created and shown on the landed bubble.
  - A fourth run took its screenshots when the landing glow's `show()` breakpoint hit. "we has two cat and they likes
    milk" landed as "We have two cats, and they like milk." with the blue gradient outline around the bubble, seen in
    all three frames.
  - Later: the outline is a rounded rectangle, so it doesn't follow the bubble's tail at the bottom corner.
  - The same flag made `read_messages` and `list_chats` report the user's own Saved Messages as someone else's. After
    the fix, the third run's message read back as from "me".
- Second round in the running app (2026-11-02, same rules, after rebuilding Dictator with the new events):
  - The read-only smoke run passed 62 of 62, now including `app_icon` (16 icons, Premium ones flagged). `app_version`
    reported the updater's state as `ready` for 13.1.0, matching the Update Telegram button in the chat list.
  - `show_folder` with `archive` opened Archived Chats with its back arrow. A second call didn't stack another
    Archive, and `all` brought All Chats back.
  - `before_poll_send`, a hook limited to Saved Messages, with the checklist window driven through its accessibility
    actions (attach menu, Checklist, fields, Send):
    - "shoping" with the task "by milk" went out as "shopping" / "buy milk". The title field showed the blue glow
      while the window waited, and the window closed when it was sent.
    - Pressing Send again during the glow sent "grocerys" / "by eggs" as typed, once. The model's answer came back
      later and was ignored.
    - Closing the window during the glow sent nothing, although the model's answer came back 4.9 s later.
    - Over the harness alone, the real model fixed the JSON in 2.9–4.9 s. The first call after the restart timed out
      after 8 s; in the app that sends the checklist as typed.
  - Not tried yet: a poll, which needs a group or bot chat the user picks; `close_mini_app`, since `open_in_app` only
    opens t.me links, and a `t.me/iv` link went to the default browser instead of Telegram; `member_tag`, which
    changes what a group sees; and the `reaction_received`, `story_posted`, `member_joined` and `download_finished`
    events, which need other people or a download.
  - Found on the way: the close button of the checklist window has no accessibility label, so VoiceOver can't name it
    (fixed for every modal in 99113bbf1).
- Third round in the running app (2026-11-02, same rules, Dictator rebuilt with every new action):
  - Smoke run: 62 of 64 in one parallel pass. `privacy_settings` and `archive_settings` timed out together and passed
    alone in 0.5 s; `privacy_settings` now reports `messages` and `gifts`. `usernames` and `news_interests` listed.
  - `communities action requests` answered for both communities (nothing waiting).
  - `search_stories` with `chat` and `story_id` of a story with a location sticker found 937 public stories posted at
    the same place; `read_stories` marked that story with its place.
  - `send_custom_emoji` to Saved Messages showed the "Send custom emoji?" confirmation with the exact text. The first
    try waited past the CLI's timeout and came back declined, with nothing sent; the second, confirmed at once, sent
    "agent test ✨" with the set's emoji. Deleted afterwards.
  - `select_messages` put two Saved Messages into Telegram's selection mode ("2 messages selected", delete and
    forward). Escape sent to a window that isn't key didn't leave it; the Done button did.
  - `export_chat_html` of Saved Messages, text only, one day: the app wrote "ChatExport_Saved Messages"
    (messages.html, css, js, avatars) to Downloads. The folder was moved to the Trash afterwards.
  - `set_app_appearance` `night_from` 22 and `night_to` 7 switched the mode to scheduled; mode night restored it, with
    the same accent and look. `app_icon` switched to Aqua and back to Default.
  - `open_profile` with tab files: the profile change in 4877d7ff9 selected Files, but its list stayed empty for 6 s,
    while a real click on Files showed the list at once. Reverted in a4db996ae; APP-INVENTORY has it as a doubt.
  - Found on the way: in the bottom tab bar, the News item's accessibility label is "Chats", the same as the Chats item
    (fixed in 99113bbf1).
- Fourth round (2026-11-02, after the layer 234 merge, same rules):
  - The read-only smoke run passed 64 of 64 on layer 234.
  - `download_finished`: a hook limited to Saved Messages was created through the assistant (chat 1, so it reported
    there). `start_download` of a .docx in Saved Messages finished about 14 s later; the hook ran once (`runs` 1) and
    its report reached the assistant chat (`assistant_message`). Removed afterwards.
  - Profile Files tab: a third fix (prepare the list before the first apply) still left Files empty; dropped, see
    APP-INVENTORY.
- Fifth round (2026-11-02, the user's OK for four items):
  - `news_feedback`: a like and then a dislike on one For you post were accepted by the server.
  - `download_control`: a 133 MB file started; pause kept it at 0 % over two checks, resume took it to 3 %, and cancel
    took it off in_progress. The few MB already fetched may stay in the cache.
  - `close_mini_app`: the BotFather mini app opened from its t.me link, and `close_mini_app` closed it.
  - Profile Files tab: an lldb trace showed `toggle(with: file)` running with `self.mode` already `.file`, so the list
    was never attached. Fixed by also applying when nothing is attached yet. Files and Links now open with their
    lists on two groups, a default open still shows Members, and a click from Files to Media still switches.
- Sixth round (2026-11-02, the user's OK): `message_received` with a hook limited to the @BotFather chat. /start went
  out after the app's send confirmation, BotFather's reply arrived, the hook ran once and its report reached the
  assistant chat (`assistant_message`). Removed afterwards; the /start and BotFather's reply stay in that chat.
- What has never run in the app, and why:
  - As of 2026-11-02 each item below is either the user's decision or an outside blocker, not an oversight. The user
    chose to leave the events that need another person and the actions that change what others see untested. Call
    controls need a call in progress, and the Shortcuts intents need a shortcut built in Shortcuts.app. The layer-234
    chat-list raise only happens when the server sends `updateChannelTooLong` with the new fields, so watch the first
    one after the beta ships. The onramp field isn't in any published schema; layers 234 to 245 were checked.
  - Needs another person or another account's activity: `reaction_received`, `story_posted`, `member_joined`,
    `mention_received`, `voice_received` and `gift_received` (`message_received` ran with a bot's reply in round 6). The
    user chose to leave these to the unit and harness tests.
  - Needs a chat the user picks, because it posts or changes what others see: a poll (polls aren't offered in Saved
    Messages), `member_tag`, `set_privacy` messages and gifts, `usernames` show/hide/reorder, `news_feedback`.
  - Needs a set-up the tests can't create: call and voice chat controls (a call in progress) and the two new Shortcuts
    intents (Shortcuts.app).

## Verify in the app

About 10 minutes, with the Debug build on the user's own account and only Saved Messages written to.

1. Dictator starts by itself now (be881aad3). If macOS asks whether it may access data from other apps, click
   Allow. Only the socket for the sandboxed App Store build waits for that answer.
2. Start Telegram from Xcode. `hooks.json` has no hooks now, so create one first. Either:
   - tell the assistant "fix the grammar of everything I send in Saved Messages";
   - or send `/tool tasks/create_hook {"event":"before_send","instructions":"Fix grammar and spelling; change nothing
     else.","chats":["<id>"]}` to `/v1/command`, where `<id>` is the numeric id `chat_info` returns for `me`.
     `chats` only matches numeric ids, so `"me"` would never match.
3. In Saved Messages send "i has a apple". Expect:
   - the blue glow around the composer;
   - the fixed text in the input, then sent;
   - the glow on the bubble when it lands.
4. Repeat with bold on one word: the bold should stay on the same word.
5. While a send glows, press Escape: it should cancel. Press Send again instead: it should send the text as typed.
6. Edit the message and caption a photo: `before_edit` and `before_caption` should glow the same way.
7. Ask the assistant:
   - "where do I set a passcode" (`search_settings`, then `open_setting` opens Privacy and Security);
   - "turn on send with Cmd+Enter" (confirm; General shows it after reopening).
8. Start a large download, then ask "pause my download" (`downloads` lists it in `in_progress`, then `download_control`).
9. During a call or a voice chat, ask "mute me" (`call_control` or `voice_chat_control`).
10. Add a `before_poll_send` hook ("fix grammar and spelling") for Saved Messages and send a checklist there
    titled "shoping" with the task "by milk": the title field glows, then "Shopping" / "Buy milk" is sent. Pressing
    Send again while it glows sends it as typed; closing the window cancels it. Polls are not offered in Saved
    Messages or one-to-one chats, so trying a poll needs a group or bot chat the user picks.
11. Remove the hooks with `/hooks remove <id>`.

## Rules for every hook

- No hooks: every path behaves exactly as it does today, with no extra round trip.
- A hook never blocks the user for long. A rewrite or check gives up after the event's deadline, and the original
  action goes ahead unchanged. The same happens when the harness is not running, the model fails, or the agent's
  answer is not usable (empty, wrapped in prose, or far longer or shorter than the input).
- Hooks never run for the assistant's own chats, secret chats or Telegram service notifications (777000), and
  never see blocked chats.
- A hook runs as a fast model call with the agent's instructions and no tools, so it costs one short request. Hooks
  that react to incoming events are rate limited per chat.
- Every run goes to the harness journal (Settings → Activity).

## Result kinds

| Kind | The agent returns | The app |
|---|---|---|
| transform | the new text | uses it instead of the user's text |
| gate | allow, or block with a reason | goes ahead, or stops and shows the reason |
| observe | nothing, or a note for the assistant chat | carries on; the note is posted to the hook's report chat |

## Composer and sending

| Event | Payload | Kind | UI | Status |
|---|---|---|---|---|
| `before_send` | chat, text | transform | the message box glows while the agent works | done: harness `AppHooks` + `/v1/hooks/run`, Telegram `ChatAgentHooks.beforeSend` in `ChatController.beginAgentSend`; when the text changed, the sent bubble glows for 1.2 s as the send flight lands (no glow when the flight does not run: scrolled up, scheduled, reduced motion) |
| `before_edit` | chat, new text | transform | message box glows | done: same path as `before_send`; no bubble glow after saving (no send flight for edits) |
| `before_caption` | chat, caption | transform | the caption box in the send preview glows | done: `PreviewSenderController.beginAgentCaption`, same rules as `before_send` |
| `before_poll_send` | chat, JSON with kind (poll, quiz or checklist), question, options and their length limits | transform | the question field of the poll or checklist window glows; the window stays open until the agent answers | done: `NewPollController` and `NewTodoController` (new checklists) through `PollResultsHooks.agentRewrite`; the harness and the app each check the answer (same option count and order, limits, no empty or multi-line options, no new duplicates) and otherwise send the poll as typed; skipped when the question or an option has formatting or custom emoji |
| `before_schedule` | chat, text, date | transform | composer glows | covered by `before_send`: a scheduled send goes through the same gate and the resend keeps its date |
| `before_send_check` | chat, text | gate | composer glows; a block keeps the text and shows the reason | later |
| `message_sent` | chat, text | observe | none | done: posted as the text send is enqueued |
| `before_forward` | source chats, target chat, message count | gate | none until blocked | later |
| `before_voice_send` | chat, transcript | gate | none | doubt: the voice is already recorded; blocking it loses it |

## Incoming messages

| Event | Payload | Kind | UI | Status |
|---|---|---|---|---|
| `message_received` | chat, kind, title, message (id, from, text) | observe | none | done: Telegram `LocalAgentMessageHooks` posts to `/v1/hooks/event`; the harness batches 12 s per chat, runs in the hook's own session, reports to the chat the hook was made in unless NOTHING. Without chats it covers one-to-one chats only |
| `mention_received` | chat, sender, text | observe | none | done: mentions and replies to the user in groups (any group unless chats are listed), same batching and limits as `message_received` |
| `voice_received` | chat, message (id, from, seconds) | observe | none | done: voice messages and round videos from `LocalAgentMessageHooks`, one-to-one chats unless chats are listed, same batching and per-chat limit as `message_received`; the prompt points the agent at `transcribe_voice` (Telegram's transcription), with `download_media` and `transcribe_audio` as the fallback |
| `gift_received` | chat, message (id, from, gift) | observe | none | done: incoming Star gifts, unique gifts, gifted Premium and gifted Stars, in any chat unless chats are listed |
| `member_joined` | chat, who joined and how | observe | none | done: join service messages in groups (added, joined by link, joined after a request), same batching and per-chat limit as `message_received`. Like every message event it sees only chats whose messages notify, so a muted group needs its notifications on |
| `download_finished` | chat, message id, file name and size | observe | none | done: `LocalAgentMessageHooks` watches the Downloads list and posts files that newly appear there (not the ones already downloaded at launch) |
| `reaction_received` | chat, who reacted, the reaction, the message it is on | observe | none | done: `LocalAgentMessageHooks` follows TelegramCore's `reactionNotifications` (reactions to the user's own messages, the same stream the app's reaction notifications use), batched per chat for 2 s like mentions; muted chats included |
| `story_posted` | chat, who posted, how many stories are unseen | observe | none | done: `LocalAgentMessageHooks` diffs `storySubscriptions(isHidden: false)` like the app's story alerts (unseen, posted in the last minute, newer than before; not the user's own, not hidden peers); the view only runs while a `story_posted` hook exists |
| `join_request_received` | chat, who asked, what they wrote | observe | none | doubt: TelegramCore keeps `updatePendingJoinRequests` as a count in cached chat data with no event; needs a telegram-ios hub signal or a watch over every admined chat |
| `notification` | chat, sender, preview | gate (show or stay quiet) | none | doubt: must answer within the notification delay or it is shown |

## Chats and chat list

| Event | Payload | Kind | UI | Status |
|---|---|---|---|---|
| `chat_opened` | chat, title | observe | none | done: `ChatController.viewDidAppear`, once per opened chat |
| `chat_joined` | chat, invite source | observe | none | later |
| `before_join` | chat or link | gate | none until blocked | later |
| `link_opened` | url | observe | none | done: the app's link funnel (`ChatHistoryUIHooksInstall.executeLink`) for external links; the chat is not known there, so it reports as \"Telegram\" |
| `before_open_link` | url, chat it came from | gate | none until blocked | later |

## Calls, stories, profile, payments

| Event | Payload | Kind | UI | Status |
|---|---|---|---|---|
| `call_ended` | peer, direction, minutes, answered | observe | none | done: posted from the call observers in `LocalAgentHooksInstall` for one-to-one and group calls; call notes with transcripts stay a separate feature |
| `before_story_post` | caption | transform | none: the post screen closes as usual and the upload waits for the agent (at most 9 s) | done: `StoryPrivacyModalController` |
| `before_bio_change` | new bio | transform | none | doubt: rare; the agent can already set the bio itself |
| `before_payment` | target, amount, currency | gate | none until blocked | doubt: payment flows have their own confirmations; a second gate must not confuse them |

## Decided against

- Sending the message first and editing it after the rewrite. The recipient would get the uncorrected text in the
  notification, and the message would carry an "edited" label.
- Holding a sent message in Telegram's send queue. TelegramCore has no hold step: an enqueued message goes to the
  server at once. So `before_send` keeps the text in the composer until the agent answers.

## How before_send behaves

- The text stays in the message box while the agent works; the box glows (the floating assistant's blue gradient and
  outline). The agent's version replaces the text and the normal send runs, so editing, scheduling, slow mode, paid
  messages and analytics take their usual path.
- Pressing Send again while it runs sends the user's own text at once.
- Escape while it runs cancels: nothing is sent and the text stays as the user typed it.
- Editing the text while it runs cancels: nothing is sent and the user's new text stays.
- The user's text is sent unchanged when the agent fails, takes more than 9 s, the harness is not running, or the
  answer is unusable.
- Several hooks for the same chat run one after another, each on the previous one's result.

## Open questions

- Done: Telegram batches incoming messages per chat for 2 s before posting, and the harness batches them again per
  chat before a run; there is no hourly cap. Every change an agent makes during a hook run (a reply, a reaction,
  anything that writes) asks the user first, whatever the Telegram policy allows, which also keeps two auto-replying
  hooks from answering each other on their own.
- Gates need an answer in well under a second or the click feels broken. With 2–3 s model latency a gate that fails
  open lets through exactly what it is for, so gates wait for the harness's small fast model path; until then a
  `link_opened` hook with a warning note is the honest alternative.

- Done: a hook told to reply (\"answer with the Zoom link\") drafts the reply for the user to send; writes from hook
  runs always ask. Fully automatic replies would need an explicit per-hook opt-in, which is not offered.

- `message_received` listens to TelegramCore's notification stream, so a chat the user muted probably never reaches
  it (muted messages don't notify). Listing a muted chat in a hook should either warn or switch that chat to a
  history observer.
- `message_received` only runs while Telegram is open; messages that arrive while it is closed are not replayed.

- Done: formatting survives rewrites. Each formatted range goes to the model as a numbered tag (`<f0>…</f0>`) and is
  put back on the rewritten words; if a tag is lost, reordered or a custom emoji changes, the user's own text is sent.
  Overlapping (not nested) ranges and story captions with formatting are still sent unchanged.
