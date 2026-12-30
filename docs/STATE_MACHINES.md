# State machines

Links to retired implementations and test harnesses point to historical revisions. Use the linked checkout to reproduce those tests.

## Lockdown category decisions

`LockdownMode.effectiveRule(for:scope:)` owns category strictness and the baseline/extended decision. The [entry-point audit](LockdownEntryPoints.md) records the classification of every route against `a27cd684f` and the evidence for each category default. Missing, malformed and unsupported stored values count as the category default. OFF returns Allow. A BASELINE route uses the category rule; an EXTENDED route uses it only if it is strictly stronger than the default (`allow < ask < never`). Otherwise the route retains its original prompts, placeholders, loading and execution behavior.

| State / event | Guard | Result |
| --- | --- | --- |
| Action authorization | Scoped Allow | Continue the original action. |
| Action authorization | Scoped Ask | Present the existing drag confirmation. |
| Confirmation accepted | Current scoped rule is not Never | Continue; cancelled or newly denied requests do not execute. |
| Action authorization | Scoped Never | Explain the block; do not run the action. |
| Passive content / preload | Scoped rule restricts this surface | Use the existing placeholder or suppress automatic work; extended defaults keep base behavior. |
| Navigate to an already-open chat | Navigation-only open-chat hook matches | Continue directly; this exemption cannot authorize new secret-chat creation. |
| Start Secret Chat | Original warning accepted | Authorize the regular user before creating; recheck before pushing the new chat. |
| Administrator deletion | Community-ban warning accepted | `commit` rechecks the scoped rule before subscribing or mutating. |
| Native WebKit configuration | Baseline advanced-web rule Never | Apply the native Lockdown configuration to newly created views. |
| Native ImageIO configuration | Baseline rare-image rule Never | Apply the process-sticky allowlist and forward it to the image service. |

Default Ask applies to non-contact chats, media, risky files, links, mini apps, destructive actions and assistant access. Bots and web embeds default Allow; automatic media, web payments, advanced web features and rare image formats default Never. Destructive actions and assistant both have existing restrictions in the base. Categories defaulting Never cannot become stricter, so extended looping/preloading gates leave the base behavior intact for all supported choices.

`confirmLockdownCategory` provides the drag modal / blocked explanation and delegates to shared authorization. File, chat, widget and assistant helpers pass the entry-point scope through to the same decision. New browser back/forward/reload/history and local calendar/call/assistant-history gates have been removed. The settings use feature-owned `SegmentRow` rows of the Loom `Segments` control (`settings.lockdown.loom`) with VoiceOver actions and stacked narrow layouts.

This file maps the app's explicit state machines (an enum `state`, `status` or `phase` with switch-driven transitions) and its implicit ones (clusters of flags, optionals, timers and disposables that together encode a lifecycle). For each machine it lists the states, the invariants the code is meant to keep, and a transition table with `file:line` evidence. It also lists the invalid states and transitions the code can actually reach, including through retries, late async completions and concurrency, grouped into issues and ranked by impact.

Scope: app code under `packages/` and `Telegram-Mac/`. Code in `submodules/` (TelegramCore, Postbox, SwiftSignalKit, tgcalls) was read only for its semantics. Line numbers are as of commit `2a1f20434` and drift as the code changes; search for the quoted symbol when a line has moved.

## Agent confirmations (`LocalAgentPendingConfirmation`)

One pending-confirmation model (tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent/LocalAgentPendingConfirmation.swift): `id` (UUID), `kind` (`draft.tool`), the `LocalAgentConfirmation` payload, `expires`, and an outcome (approved, declined, expired) with its source (`mac`, or `bot` for Dictator's remote control bot chat, whose buttons show on the phone and in Telegram on the Mac). `settle` is first-wins under a lock; observers hear the outcome once, and a late observer hears it at once.

| State | Rendered as | Leaves when |
|---|---|---|
| Pending, AI Assistant chat is the context | the existing inline card (draft card for sends, confirm widget otherwise) in the conversation whose request asked, found by the request's chat key (`LocalAgentConfirmation.chatKey`, e.g. an Ask in <chat> conversation); only a request with no conversation, or one that can't be found, falls back to the answering or viewed AI chat. A card in a conversation that isn't on screen adds an unread badge and a notification. During a bot turn the bot also asks | a click on the card or the bot's buttons within the short wait (`LocalAgentApprovalWindow.shortWait`, 140 s); then a card that can wait becomes Waiting, one that can't is `expired` |
| Waiting (deferred), card or draft that can wait | the same card, still answerable, with a quiet countdown to its end (a draft gets the direct Send button and its "Do not send" menu); the approval (`AIAssistantRecord.approval`: the call, the shown title/text/action, asked, expires, the bot question's id) is stored in the conversation's history, so it survives a Telegram or Dictator relaunch | a click or a bot button any time within `LocalAgentApprovalWindow.lifetime` (12 h), then the card shows "Timed out" |
| Pending, no AI Assistant chat, the bot took the question | only the bot message's inline buttons; no Mac alert | a button, or Dictator's 170 s timeout (the message shows "No answer in time" and the request ends unanswered) |
| Pending, no AI Assistant chat, the bot did not take it (`none`, Mac-only kind, Lockdown, Dictator unreachable, the post failed) | the modal alert from `showDismissableModalAlert`, shown as soon as that is known | a click or closing the alert |
| Pending, Lockdown category Ask | the slide-to-confirm Lockdown sheet, Mac only | the slider or cancel |
| Settled | the card's result line, or the bot message's outcome line | — |

Rules:
- `LocalAgentRemoteConfirmation.prompt` (the hook's path without an AI chat) asks Dictator first and shows the Mac alert only as the fallback, so one confirmation never shows twice in the same window. It keeps the dismiss closure of exactly that alert and closes it if the bot side settles first; the alert's own click then changes nothing.
- `LocalAgentRemoteConfirmation.start` (the card's path) posts `/v1/confirm` next to the card. Only `send_message` and `send_file` drafts without a Lockdown category or hand-off are asked; Dictator decides whether to post (a bot turn is running, the bot is paired, Dictator's Lockdown is off). A Mac answer goes back as `/v1/confirm/resolve` with its outcome, and Dictator treats it as the truth: a resolve that arrives before Dictator registered the question stops the post, and one that arrives after a tap the app didn't take corrects the bot message to "on the Mac". A bot answer settles the card through `resolveConfirmation`.
- The bot never sees Always allow, deletions, money, Lockdown asks or hand-offs.
- Passcode and Lockdown checks in the hook's `answer` apply to the bot's answer exactly as to a click.
- Long-lived approvals (`LocalAgentDeferredApproval.swift`). The dispatcher puts the exact call on every card it asks for (`LocalAgentConfirmation.call`: action, parameters, chat key, calling agent, hook flag); an add-on install asked by AssistantStudio gets the `addon_*` call that is running (`LocalAgentAmbientCall`). When the short wait passes, the card's completion gets `deferred`, the tool returns `{"awaiting_approval": true, "request", "open_until", "note"}` and the agent's turn ends normally. A later Approve runs the stored call again through `LocalAgentActionService.performApproved` with a one-shot approval that matches only the shown title, text and action: permissions, Lockdown, the passcode and the add-on's own checks run again, a changed request fails with `approvalChanged` and nothing runs, and a second Approve finds nothing to settle. A deferred draft is sent with `sendDraft` as a hand-off draft is. Then the conversation asks the agent with an `[Approval update: …]` note (approved with the result, failed, or declined); a note that arrives while the agent is answering waits for that turn to end.
- What never waits: Dictator's own `harness_approve` (it belongs to an operation that is waiting right now), `call`, `batch`, every foreground/screen action (`foregroundActions`), Lockdown asks, hand-offs, a request whose parameters can't be stored (over 64 KB, or file bytes outside a draft) and confirmations shown as Mac alerts or Studio's install sheet. They keep the short wait and expire as before. A stale `send_message` draft still sends exactly the text shown, which is fine.
- The bot side: a draft that can wait posts `/v1/confirm` with `lifetime`; Dictator's desk answers `waiting` after its window instead of `expired`, keeps the bot's buttons live until the lifetime ends, and the app polls again with `resume: true`, which attaches to the same question (it is never posted twice). A tap made while nobody polls is kept for the next poll. A desk that doesn't know `lifetime` ends the bot question after 170 s but the Mac card keeps waiting. After a Dictator relaunch the bot question is gone (the bot asks only during a bot turn); the Mac card is still answerable.
- A timeout on any side (the short card wait for kinds that can't wait, the 12 h lifetime, the app's 170 s wait, the bot's 170 s, Dictator's 185 s wait for `harness_approve`) is `expired`, not a decline: the action fails with `unanswered`, `harness_approve` answers `{"approved": false, "answered": false}`, and Dictator's guard tells the agent it wasn't a refusal instead of remembering a no. What the user did (No, closing the alert, opening the draft in the chat, deleting the card) stays a decline.

## Profile gift modal return

| State | Transition and invariant |
| --- | --- |
| Opening | The existing card morph takes the tap, and the profile holds the gift only once the morph starts. |
| Held | The same gift layer stays in its native profile host, hidden. The orbit stops cruising while the tap springs and live glass continue updating. |
| Returning | A still-pinned, visible source follows the closing card as an additive translation. The orbit's geometry pauses during the return and the glass keeps its clock. |
| Released | Completion or interruption removes the translation and resumes the orbit. A removed or unavailable source uses ordinary modal dismissal. |

## Liquid-glass tab scrolling

The profile media tabs are a `Segments(fit: true)` in [`peerinfo.media.tabs`](../packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.media.tabs.loom); the engine's `SegmentsLayer` owns the wheel and the displayed scroll offset.

| State / event | Transition and invariant |
| --- | --- |
| Trackpad gesture starts over overflowing tabs | Buffer events until 4 pt of travel or the gesture ends, then choose the dominant axis once for the gesture and its momentum. |
| Horizontal gesture | Move the strip and consume the sequence through both scroll ends. |
| Vertical gesture | Replay the buffered events to the parent in order, then forward the rest; the profile page scrolls. |
| Mouse wheel (no phase) | Decide per event: horizontal (or vertical with Shift) moves the strip, anything else goes to the parent. |
| Swipe between pages | The host streams the fractional position; the pill follows it and the strip scrolls only far enough to keep the pill inside. Landing on a whole index animates the pill. |
| A selection is partly outside the viewport | The strip scrolls at once to reveal the tab, and the pill moves with the 0.4 s spring. |
| Overflowing strip under the pointer | `LoomView.ownsHorizontalSwipe` claims the horizontal swipe, so navigation swipe-back and section paging leave it to the strip. |

## On-chain gift offer preparation

| State / event | Transition and invariant |
|---|---|
| Editing / submit | Keep the amount and duration visible and lock submission while wallet access and the quote are pending. The same account, gift, amount, and duration reuse the server intent ID on retry. |
| Preparing / error | Restore submission with the same form values. A definite intent expiry replaces the ID. A transient error keeps it for retry. |
| Preparing / dismiss | Invalidate the form. A late quote never opens review, and any prepared transfer is discarded. |
| Ready / review | Dismiss the form only when a valid prepared transfer can be reviewed. Recheck the offer and transfer deadline before signing. |
| Action submitted | A successful signing and submission updates only the same active offer. Accept and withdrawal display pending progress until the server supplies the result. A confirmed seller receipt requires the accepted flag. |

## On-chain gift purchases for another user

| State / event | Transition and invariant |
|---|---|
| Purchase selected | Exclude Fragment listings from the recipient marketplace and checkout. For an eligible listing, resolve the recipient once and open one marketplace gift composer. A self purchase goes directly to Wallet preparation. |
| Composer submitted | Retain the caption and visibility for a retry. Prepare the Wallet transfer once with the selected recipient and draft. |
| Review cancelled or preparation failed | Keep the gift preview and its draft available. A new attempt uses the current listing price and requires Wallet confirmation. |
| Incoming unsaved purchase / Accept Gift | Disable the action while the profile save is pending. Update the chat card after a successful reply. Failure leaves acceptance available. |

## Wallet availability refresh

An enabled cached configuration opens the requested route immediately. From a disabled cache, the first route waits up to five seconds for one forced app-configuration refresh. Additional clicks during that refresh do not replace the pending route. The response decides availability when it arrives and the preferences observer continues to own the account cache. The route uses the current cached availability if the refresh times out.

## Loom action timers

Each runtime owns its timer handles and keyed schedules. Scheduling and callbacks run on the main thread. Delayed actions retain a snapshot of locals and read current state when they run. The callback holds the runtime weakly. The view registers its window-close observer when its first timer is admitted. [ActionTimers.swift](../packages/Loom/Sources/LoomCore/ActionTimers.swift) and [Runtime.swift](https://github.com/TelegramMessenger/Loom/blob/d62443f7798810de6e18c6cc257d88e460070392/Sources/LoomCore/Runtime.swift).

| State | Event | Transition |
| --- | --- | --- |
| Idle | Admit `after` or `every` | Store a handle and begin waiting for the delay or first tick. |
| Idle or waiting | Admit `debounce` | Replace any pending timer for the key and restart the delay. A rejected request preserves the pending timer. |
| Idle | Admit `throttle` | Run the action immediately and hold the key until the window expires or the handle is cancelled. |
| Throttled | Repeat a valid request for the key | Drop the request and keep the original expiry. |
| Waiting | Timer fires | Remove a one-shot before running its action. Keep an interval scheduled for the next tick. |
| Active | Cancel the handle, expire a throttle, or close or reload the screen | Remove the affected timers and keys. A replaced runtime also rejects new schedules. |

## Loom editor completion cache

Each editor view holds a completion session. The process shares one index for the current vocabulary. Completion queries hold the index for the duration of the query. [CompletionIndex.swift](../packages/Loom/Sources/LoomCompiler/CompletionIndex.swift)

| State | Event | Transition |
| --- | --- | --- |
| Idle | Open an editor | Start a session. Build the index when a query needs it. |
| Active with an index | Query the same vocabulary | Reuse the index. |
| Active with an index | Query a different vocabulary | Replace the index and reuse prelude entries when the prelude matches. |
| Active | Memory pressure warning or critical event | Evict the shared index. A later query can rebuild it. |
| Active | End the last session | Evict the shared index and return to idle. |
| Idle | Query completion directly | Build an index for that query and release it when the query completes. |

## Loom plugin lifecycle

The account owns the plugin registry, runtime and window hosts. The registry persists each package version and its current grants. Sessions hold that version's digest and consult the registry before every capability request. [Plugin guide](loom/plugins/README.md)

| Current state | Event | Transition |
|---|---|---|
| Absent or installed | Select a repository release or signed local archive | Authenticate the source, compile the Loom documents in XPC, and simulate the plugin with sample data. |
| Reviewing | Review completes | Show required grants on and optional grants off with publisher reasons and review findings. Reject an undeclared capability before showing consent. |
| Awaiting consent | Toggle a grant | Recompute risk from selected grants. Disable Install if any required grant is off. High and critical risk also require an exact, case-insensitive typed phrase. |
| Awaiting consent | Cancel, lock or switch account | Drop the plan. Leave the registry unchanged. |
| Awaiting consent | Accept | Recheck the previous version and required grants, then persist the package and grants. Invalidate sessions that used the previous version. |
| Enabled | Revoke, disable or make account unavailable | End affected sessions and cancel outstanding reads, awaits and timers. Revoking a required grant also disables the plugin. |
| Disabled with missing required grants | Restore a required grant | Save the grant. The plugin can be enabled once every required grant is restored. |
| Enabled | Over budget or active on an unclean exit | Disable the affected version and record a notice. |
| Installed | Remove | Hide the plugin, invalidate sessions and persist a removal marker. Clear the marker after the store, cached package and journal are removed. Retry remaining removals on restart. |
| Floating panel | Dock or undock | Reparent the same session view. Persist placement after the move. |
| Background idle | Timer or eligible new message | Admit a single invocation, then release it on completion, suspension or deadline. |
| Foreground write proposed | Interactive session and current grant allow the operation | Show the app-owned sheet with the exact action. Queue local changes proposed together into one sheet. |
| Write awaiting approval | Confirm, cancel, revoke, lock or hide a target | Apply only with approval and current authorization. Telegram writes use a single-use receipt. A quiet-hours policy supplies scope for a proposal. |
| Notification scheduled | Delivery time arrives | Consume and deliver the approved reminder when both rate limits allow it and the account is available. |
| Composer accessory mounted | Slash prefix changes, chat closes, or visibility changes | Update the current session for the same chat. Close the session when the composer leaves its window, the prefix is cleared, or access is revoked. |

## Statistics chart detail

`LoomAppDataChartStore` keeps the graph and the source revision of each chart. `chartDetail` answers a request only while its source is the current one.

| State / event | Transition |
|---|---|
| Overview / click a zoomable day | Request detail at that timestamp and replace any pending request for that chart. |
| Request completes with a chart | Publish detail for the same source revision. Keep the overview range available for Zoom Out. |
| Request fails or progress is cancelled | Clear the request and keep the overview visible. |
| Graph changes or the channel statistics source stops | Dispose its pending requests. The document drops detail for a superseded revision. |
| Detail / Zoom Out | Clear detail for the chart and restore its overview selection. |

## Assistant add-on lifecycle (AssistantStudio)

The account's studio (`assistant-studio/` beside `loom-plugins/`) owns the assistant's drafts and its ledger of applied versions. Every change to the app goes through the plugin lifecycle above; the studio adds the draft, test and undo states. [Maintainer guide](../tools/agent-harness/docs/building-ui.md)

| Current state | Event | Transition |
|---|---|---|
| No draft | `addon_new` or `addon_write` | Write the draft files (bounded paths and sizes). |
| Draft | Any write | Mark it untested. |
| Draft | `addon_test` passes (fixtures and smoke run) | Remember the digest of the draft files as tested. |
| Tested | `addon_apply` | Compile with the next version and persist an undo snapshot before showing the install sheet. Acceptance installs the package and records its digest. A declined or cancelled sheet discards the pending snapshot. A restart reconciles the pending version against the installed digest. |
| Applied | `addon_rollback` | Reinstall an earlier snapshot as the next version through the install sheet; from the first version, confirm and remove. |
| Applied | `addon_set_enabled` or `addon_remove` | Confirm in Telegram, then disable, enable or remove (history stays). |
| Removed | `addon_rollback` | Reinstall the last version through the install sheet. |

## Keeping this file current

- When you fix a bug listed here, set its status to **Fixed**, and name the regression test in the bug table.
- When a change adds a lifecycle (start/stop, request/response, retry, timer, window presentation), add its machine to the matching area, with its invariants and transition table.
- When a change alters a transition listed here, update the row and its `file:line`.

## Status legend

| Status | Meaning |
|---|---|
| **Fixed** | Fixed with a regression test, named in the bug table. |
| **Verified** | Re-traced by hand after the audit; reachable, not fixed yet. |
| **Confirmed** | The audit followed every step in code; not re-traced yet. |
| **Plausible** | The path exists, but triggering it depends on timing or the environment, or the effect was not traced to the end. |

## Semantics the findings rely on

- `Promise.set(_:)` replaces the source signal and disposes the previous one. `Promise.get()` replays the last value to new subscribers.
- `deliverOnMainQueue` runs synchronously when the caller is already on the main queue.
- Calling `drop` on a call context that is `.dropping`, `.terminated` or `.switchedToConference` does nothing (`CallSessionManager.swift:864-866`).
- Modal close is always asynchronous: `Modal.close` ([Modal.swift:514](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/InputDataUI/Sources/InputDataUI/Modal/Modal.swift)) fades the chrome out over 0.25 s or runs the morph back, so `afterDisappear` runs after the animation.
- `showModalProgress` is deleted (2026-12-16). It showed its blocking overlay only after 1 s, so a submit button stayed clickable for about a second after the first click. Writes now wait in the control that started them, which ignores further taps while it waits (`.busy`), or behind `pendingToast` when nothing on screen started them; money writes can't be dismissed while they wait.

## Issues by impact

| # | Issue | Bugs | Impact |
|---|---|---|---|
| 1 | Calls keep audio or the microphone live after the state that justified it ended | CALL-B1, CALL-B2, CALL-B3, CALL-B7 | High: audible loop, hot mic while the UI shows muted |
| 2 | Passcode lock triggers get lost or bypassed | APP-B1, APP-B2, APP-B12 | High: idle auto-lock silently stops working; links, notifications and Spotlight act on the account behind the lock screen |
| 3 | Paid actions can run twice or report the wrong outcome | PAY-B1, PAY-B2, PAY-B3, PAY-B5, PAY-B7, APP-B10 | High: double charges, paid invoices reported as cancelled |
| 4 | Composer state leaks across chats, topics and modes | CHAT-B1, CHAT-B2, CHAT-B3, CHAT-B5, CHAT-B7, CHAT-B8 | High: sending blocked by other chats, drafts overwritten, replies sent to the wrong topic |
| 5 | Media players and recorders get stuck or ignore pause | MEDIA-B1, MEDIA-B2, MEDIA-B3, MEDIA-B4, MEDIA-B5, MEDIA-B6, MEDIA-B7, MEDIA-B8 | Medium-High: music plays behind the lock screen, lost video messages |
| 6 | The call registry and call teardown lose track of ownership | CALL-B4, CALL-B5, CALL-B6, CALL-B8, CALL-B9, CALL-B10 | Medium: calls that cannot be hung up, two calls at once |
| 7 | Long-running jobs are restarted or aborted by unrelated events | APP-B4, PAY-B4, PAY-B6 | Medium: restarted update downloads, truncated exports, paused downloads resuming |
| 8 | Login steps keep stale flags and accept late completions | APP-B3, APP-B6, APP-B7, APP-B11 | Medium: login stuck until relaunch |
| 9 | Loading and selection states with no way out | APP-B5, CHAT-B4, CHAT-B6 | Medium: endless spinners, premium screen reopening |
| 10 | Conditions wired backwards | APP-B8, APP-B9 | Low |

## All bugs

| ID | Impact | Status | Summary | Regression test |
|---|---|---|---|---|
| CALL-B1 | High | Fixed | Accepting an incoming conference invite republishes `.ringing`, so the ringtone loops for the whole conference | `CallToneTests.testAcceptingConferenceInviteStopsRingtone` |
| CALL-B2 | High | Fixed | Push-to-talk on Space: releasing Space in another window or app is never seen, so the mic keeps transmitting | `PushToTalkReleaseTests` |
| CALL-B3 | Medium-High | Fixed | A push-to-talk release during a network reconnect is dropped, so the mic stays open after reconnect | `PushToTalkTransitionTests.testReleaseWhileReconnectingClosesMic` |
| CALL-B4 | Medium | Fixed | A call that ended "disconnected" cannot be hung up from code; `endCurrentCall()` never completes | `CallRemovalTests.testHangingUpADisconnectedCallMakesItRemovable` |
| CALL-B5 | Medium | Fixed | A private call becoming removable clears the group-call slot too, orphaning a live voice chat | `CallRemovalTests.testRemovingACallClearsOnlyItsOwnSlot` |
| CALL-B6 | Medium | Fixed | A failed start of a scheduled voice chat leaves it on "Connecting…" and blind to a remote start | `ScheduledCallUpdateTests` (decision only) |
| CALL-B7 | Low | Fixed | The mic level preview freezes after the input device is unplugged and plugged back | [micro-listener-lifecycle](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/micro-listener-lifecycle): `testMeterKeepsItsRenderHolderWhenTheMicComesBack` |
| CALL-B8 | Low-Medium | Fixed | A late outgoing request can displace the published call. Disposing a request before publication can leave it without an owner. | `IncomingRingingTests` and [outgoing launch fixture](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/outgoing-phone-call/OutgoingCallTests.swift) |
| CALL-B9 | Low-Medium | Fixed | A group call leaving fullscreen can clear the registry entry of the next group call | `CallRemovalTests.testGroupCallClosingLateKeepsTheNextGroupCallsSlot` |
| CALL-B10 | Low | Fixed | An accepted conference invite stays in the ringing list and is later declined as missed | `IncomingRingingTests.testAcceptedConferenceInviteIsNotDeclinedDuringTheConference` |
| MEDIA-B1 | Medium-High | Fixed | Replaying a gallery video after it ends gets stuck past the end; `SVideoController.isPaused` is inverted | `ChunkPlayerReplayAfterEndTests` |
| MEDIA-B2 | Medium | Fixed | `APController.pause()` does nothing while a track is loading, buffering, seeking or downloading | [audio-playback-session](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/audio-playback-session): `testPauseWhileBufferingStopsPendingPlayback` |
| MEDIA-B3 | Medium | Fixed | Audio buffers arriving after the recorder pauses are encoded and republish `.recording` | `AudioRecorderPausedBufferTests` |
| MEDIA-B4 | Low-Medium | Fixed | The recorder publishes `.recording` before the audio unit exists; failure paths leave it and leak the unit | `AudioRecorderStartFailureTests` |
| MEDIA-B5 | Medium | Fixed | Sending a video message right after Pause discards it or drops its last segment | `VideoMessageMachineTests.testStopWhileAPauseIsPendingKeepsTheLastSegment` |
| MEDIA-B6 | Medium-Low | Fixed | `pause()`/`stop()` while the movie recorder is preparing never calls back; the pipeline stays stuck | `VideoMessageMachineTests.testPausesAndStopsWaitForTheWriter` |
| MEDIA-B7 | Low-Medium | Fixed | Picture-in-picture is never resumed after the gallery closes; the check is inverted | `PipResumeTests` |
| MEDIA-B8 | Low | Fixed | A seek during an in-flight seek orphans the previous seek's work in the FFmpeg player | [ffmpeg-player-seek](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/ffmpeg-player-seek): `testSeekingAgainCancelsTheInFlightSeek` |
| CHAT-B1 | High | Fixed | Slow mode collects unsent messages from every chat, so any upload elsewhere blocks sending here | `ChatSlowModePendingIdsTests` |
| CHAT-B2 | High | Fixed | Switching topics in place carries the composer (draft, reply, edit) into the new topic and overwrites its draft | `ChatTopicSwitchComposerTests` |
| CHAT-B3 | Medium | Fixed | Cancelling a suggested-post edit keeps suggest mode; the next normal send goes out as a priced suggestion | `ChatSuggestPostEditExitTests` |
| CHAT-B4 | Medium | Fixed | The chat-list tab bar bypasses the folder reducer; a locked folder reopens the premium screen on every update | `ChatListFolderSelectionTests` |
| CHAT-B5 | Low-Medium | Fixed | Dismissing a forward keeps and saves "hide sender names / captions" for the next forward | `ChatForwardOptionsResetTests` |
| CHAT-B6 | Low | Fixed | A result after closing search scrolls the chat | [chat-search-integration tests](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/chat-search-integration/run.py) (`LateResult.swift`) |
| CHAT-B7 | Low | Fixed | Deleting the message being edited can leave the composer editing a deleted message | none (controller wiring) |
| CHAT-B8 | Low | Fixed | The delayed voice state missed immediate Esc, Return and mouse-up and could start a second recorder | Controller entry-point trace |
| APP-B1 | High | Fixed | Idle auto-lock stops working for the session after the first Cmd+L or macOS screen lock | `PasscodeLockTriggerTests.testIdleTriggerStillFiresAfterManualLock` |
| APP-B2 | Medium | Fixed | `passcodeLock` can latch `true` with no lock screen (logout from the lock screen, lock while logged out) | `PasscodeLockStateTests` |
| APP-B3 | Medium | Fixed | After a send-code timeout, the phone step stays `locked` until relaunch | `AuthSendCodeTimeoutTests` |
| APP-B4 | Medium | Fixed | Switching accounts restarts an in-flight update download, unarchive or install | [updater-source-change](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/updater-source-change): `testAccountSwitchDuringDownloadKeepsTheDownload` |
| APP-B5 | Medium | Fixed | A mini app whose page fails to load spins forever; the error state is never set | `WebAppPageLoadErrorTests` |
| APP-B6 | Low | Fixed | A stale "invalid code" error survives Back and shows on the next code screen | `AuthStaleCodeErrorTests` |
| APP-B7 | Low-Medium | Fixed | Untracked code-verification completions mutate the login flow after the user left the step | none (controller wiring) |
| APP-B8 | Low | Fixed | The sleep and wake observers are swapped | `AccountPresenceTests` |
| APP-B9 | Low | Fixed | `WebappRecentlyUsed.==` is inverted, so the store drops reorder updates | `WebappRecentlyUsedTests` |
| APP-B10 | Low | Confirmed | In-app purchase: `.assignFailed` can never reach the buyer; success is reported before the receipt is assigned | |
| APP-B11 | Low | Fixed | In QR login mode, every state update re-requests a login token | `AuthLoginTokenRefreshTests` |
| APP-B12 | High | Fixed | `tg://` links, notifications and Spotlight run behind the passcode lock | `PasscodeLockDeferralTests`, `ChatBotForumControlsTests` |
| APP-B13 | Medium | Fixed | An older StoreKit redelivery can complete a newer buyer of the same product | `InAppPurchaseManagerTests.testOlderPurchaseRedeliveryCannotCompleteNewBuyerOfSameProduct` |
| PAY-B1 | High | Fixed | Sending a star gift can buy it twice; a failed purchase shows nothing. Auction bids and gift transfers share the shape | `StarGiftPurchaseTests`, `StarGiftTransferTests` |
| PAY-B2 | Medium-High | Fixed | Checkout can submit the same payment twice and report a paid invoice as cancelled | `CheckoutPaymentSubmissionTests`, `StarPurchaseSessionTests` |
| PAY-B3 | Medium | Fixed | Wallet send: after a failed signing-access restore, Retry does nothing and Send stays disabled | `WalletUITests.testRetryAfterFailedSigningRestoreAllowsSendingAgain` |
| PAY-B4 | Medium | Fixed | Starting a second export silently aborts the running one and never closes the takeout session | `RunningExportTests` |
| PAY-B5 | Medium | Fixed | Wallet send offers "Discard transfer?" while the transfer is being registered; Yes may not stop it | `WalletUITests.testDismissWhileSendingCancelsInsteadOfAskingToDiscard` |
| PAY-B6 | Medium | Fixed | A paused download resumes on its own when the view that started it goes away | `FetchTopEntryTests` |
| PAY-B7 | Low | Fixed | Wallet password prompt reports "cancelled" and then the real result when 2FA was removed meanwhile | `WalletUITests.testPromptClosedForARemovedPasswordRetryDoesNotReportCancelled` |

## Open work

One finding remains open from the original audit.

- **APP-B10** (in-app purchase): needs a product decision, not a code fix. `buyProduct` reports `.purchased` as soon as StoreKit does, before `assignAppStoreTransaction` runs. The buyer's subscription completes then, so `.assignFailed` never reaches anyone. The two options:
  - Report success only after the server assigns the receipt, and fail with `.assignFailed` otherwise. This changes the success timing at every caller (Premium, Stars, gifts, giveaways). `testPurchaseSendsTheReceiptWithItsPurposeAndClearsThePendingPurchase` pins today's order, so it would change too.
  - Remove `.assignFailed` from the public errors and keep today's timing.


## November 14 beta follow-up

The fetched reference was `origin/beta` at `270c6d425696cf5cb48843bea94f45870a2aa83f`. The existing beta checkout used `e522aaa4013fb2fcb78fbaf917245cfd1daf05d4` and contained local edits. The audit reused relevant unpublished changes from `sam/state-machines` at `1cec027ec73cd77d0df432a7210733a8523e0b71` and checked the touched app paths against the fetched reference. The newer upstream encrypted-export path needs its own integration of the export fix. The build and tests cover the existing checkout and its configured shared Core pin.

This pass revisited the open call, chat, authentication, media, update, payment and export findings. The affected state is session-scoped. StoreKit transaction redelivery and passcode restoration remain described in their existing sections.

| From state | Event | Guard | To state | Effects |
|---|---|---|---|---|
| No call or registering an incoming call | Ringing emission | Same pending call, active call or active conference invite | Unchanged | Ignore the duplicate. Another call while the slot is reserved follows the busy path. [IncomingCalls](../packages/AppWiring/Sources/AppWiring/IncomingCalls.swift) |
| Downloading, unpacking or installing | Account or network settings change | Updater owns active work | Same driver with latest desired source queued | Preserve progress. Apply the latest source after completion or failure. A ready update keeps its driver for installation. [Updater](../Telegram-Mac/updater/AppUpdater.swift) |
| Checking an invoice | Close sheet or progress overlay | Payment submitted | Request remains active | The overlay may close while the request delivers its outcome. Mini Apps receive the controller result even after the sheet deallocates. [Stars checkout](../packages/StarsUI/Sources/StarsUI/Star_PurchaseInApp.swift), [card checkout](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/StarsUI/Sources/StarsUI/PaymentsUI/PaymentsCheckoutController.swift), [Mini App bridge](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/Telegram-Mac/packages-integration/hooks/BrowserHooksInstall.swift) |
| Card payment in flight | Server requests verification | Checkout still open | Waiting for verification | Keep Pay locked through the verification. A successful return reports paid. Closing verification while the checkout is open permits retry. [Card checkout](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/StarsUI/Sources/StarsUI/PaymentsUI/PaymentsCheckoutController.swift) |
| No export, preparing takeout or exporting | Export requested | Shared slot free | Preparing or exporting | Hold the first job across modal dismissal and hand over ownership on takeout success. Further requests preserve the existing job. Release after delay, failure or job completion. [Export entry points](../packages/ChatExportUI/Sources/ChatExportUI/ChatExportController.swift) |
| Video segment preparing or finishing | Pause or send | Callback belongs to current recorder | Pending stop or paused preview | Wait for preparation and segment finish, use measured duration and ignore duplicate finish callbacks. The native writer cancels an empty segment before invoking its normal finished callback. [Pipeline](../packages/MediaRecorder/Sources/MediaRecorder/VideoRecorderPipeline.swift), [movie recorder](../packages/PlatformMac/Sources/PlatformMac/MacVideoMessageMovies.swift) |
| In-chat search with outstanding request | Cancel or replace search header | Header removed | Closed | Dispose result and mention lookup subscriptions before clearing highlights and loading. [Search controller](../packages/ChatHeaderPanels/Sources/ChatHeaderPanels/ChatSearchController.swift) |
| Authorizing voice recording | Permission or paid confirmation | Same chat and normal composer, no recorder, hold still down when applicable | Recording | Publish recording state in the same main-queue turn that starts the recorder, enabling keyboard and mouse handlers immediately. [Chat controller](../packages/ChatUI/Sources/ChatUI/ChatController.swift) |

### PAY-B2 follow-up. Mini App invoice results outlived their sheet

Opening an invoice from a Mini App registers a single result callback. The app bridge used an atomic value initialized to `cancelled`, then read it from the sheet's deinit. Close before the network response and the Mini App consumes that default terminal result. The eventual payment result then updates a value with no reader. Pressing Esc on the progress overlay also disposed the underlying RPC. Card checkout released its submission guard when the RPC requested external verification, before verification actually finished.

The bridge now forwards checkout results directly and uses sheet teardown only for presentation lifetime cleanup. Both checkout RPCs are independent of their progress overlays. A failed Stars attempt can retry inside the sheet and reports one outcome on dismissal or successful retry. Card verification owns the active attempt through the verifier's completion or dismissal. Stars verification responses unsupported by this sheet exit the attempt with the existing payment-failed message. The checkouts' result gates run on the main queue.



### Verification

The normal Telegram arm64 Debug workspace build succeeded. The app (build 283506) and its embedded code passed strict deep signature verification. The full Xcode run exercised 942 cases across nine packages. Two review-only cases skipped. The two failing cases also failed with the pre-audit Stars and Wallet sources. They cover on-chain refund and fee formatting and a source assertion for Wallet address-chip geometry. The rerun excluding those two baseline cases passed 938 tests, with the same two skips.

All 26 controlled Swift checks passed across the updater, video-segment, FFmpeg seek and microphone-meter suites. Each suite reproduced failures on its original source. The existing recording-send suite passed all 41 tests. The native search replay reproduced an automatic jump after Cancel on the original source and passed on the patched source. These checks cover the recorded transitions and the package regressions. Live calls, device interaction, and server-backed purchases and exports remain outside the test environment.

Build, test, and baseline evidence is in the T-00273 task logs.

## Calls

Scope: `packages/TelegramCallsCore`, `packages/CallsUI`, `packages/PrivateCallScreen`, `packages/GroupCallScreenUI` (with `PushToTalk/`), `packages/CallVideoLayer` (nothing stateful worth a machine there), the ring rule and the hooks in `packages/AppWiring` (`IncomingCalls.swift`, `CallWiring.swift`), and call code in `Telegram-Mac/` (`account/SharedAccountContext.swift`, `packages-integration/hooks/CallsCoreHooksInstall.swift`, `app/ApplicationContext.swift`).
TelegramCore `CallSessionManager.swift` and SwiftSignalKit `Queue.swift` / `Signal_Dispatch.swift` were read only for semantics. Two of those semantics matter below:
- `deliverOnMainQueue` runs **synchronously** when the caller is already on main (`Queue.async` checks `isCurrent()`).
- `CallSessionState.switchedToConference` is terminal. Calling `drop` on a `.dropping`, `.terminated` or `.switchedToConference` context does nothing (`CallSessionManager.swift:864-866`).


### Machines

#### CALL-M1. `PCallSession`: one private (1:1) call
File: `packages/TelegramCallsCore/Sources/TelegramCallsCore/PCallSession.swift`

The decisions below that depend only on the session and the engine (what is shown, when the engine starts and stops, when a failed engine drops the call, when the window may close) are `CallStep` in [CallState.swift](../packages/TelegramCallsCore/Sources/CallRules/CallState.swift). It needs only TelegramCore, so the rules are the same on every system. Tests: [CallStepTests](../packages/TelegramCallsCore/Tests/CallRulesTests/CallStepTests.swift).

**States.** The session mirrors TelegramCore's `CallSessionState` (`ringing`, `accepting`, `requesting`, `active`, `switchedToConference`, `dropping`, `terminated`) into a presentation `CallState.State`: `waiting`, `ringing`, `requesting`, `connecting`, `active`, `reconnecting`, `terminating`, `terminated`.
Several side flags and objects also encode lifecycle:
- `ongoingContext` (the media engine), and `callContextState`, the engine's last state
- `didSetCanBeRemoved`, together with the `canBeRemovedPromise` value
- `isAcceptingIncomingConference`, `conferenceStateValue` (`nil`/`.preparing`/`.ready`), `conferenceCallDisposable != nil`, `conferenceCallImpl` (weak)
- `player`: the tone sub-machine, see CALL-M1a
- `activeTimestamp`, `callWasActive`

**Invariants (intended):**
1. `ongoingContext` is created exactly once, on the first entry into `.active`, and stopped when the call leaves `.active`.
2. Every terminal path ends with `canBeRemoved == true`. Either the session does it, or the user does it via End.
3. A `didSetCanBeRemoved` transition removes **this** session from the app registry and touches nothing else.
4. The tone player is non-nil only while the presentation state calls for a tone: incoming ringing **before accept**, ringback while requesting, connecting/reconnecting, or a one-shot end tone.
5. Once the session has handed over to a conference, it produces no more user-visible effects.

**Transition table:**

| Event | From | To / effect | Code |
|---|---|---|---|
| init, outgoing | – | presentation `.waiting`; subscribe to `callSessionManager.callState` | `PCallSession.swift:549-551, 631-644` |
| init, incoming 1:1 | – | `.ringing`; subscribe to session state | `:549-551, 631-644` |
| init, incoming conference invite | – | `conferenceInvitationStates` follows the invite message: `.ringing`, `.terminated` when it is taken back, and missed after 90 s. | `:585-629` |
| init (any) | – | Register the new session synchronously on main. | [PCallSession](../packages/TelegramCallsCore/Sources/TelegramCallsCore/PCallSession.swift) |
| `acceptCallSession` + mic granted, 1:1 | ringing | `callSessionManager.accept` → `accepting` → presentation `.connecting(nil)` | `:668-689, 691-708, 855-857` |
| `acceptCallSession` + mic granted, conference invite | ringing | dispose the message subscription, set `isAcceptingIncomingConference = true`, **republish `.ringing`**, start the conference join | `:671-684, 909-913, 924-1046` |
| mic denied | ringing | `drop(.hangUp)` | `:696-705` |
| session `.active` (first time) | requesting/accepting | create `OngoingCallContext`, subscribe to its state and reception | `:1054-1100` |
| context `initializing/connected/reconnecting` | active | `.connecting` / `.active(ts)` / `.reconnecting(ts)` | `:877-902` |
| context `.failed` | active | `drop(.disconnect)`; the session will report `.terminated(.error(.disconnected))` | `:881-883` |
| session `.dropping` | any | `.terminating`; stop the engine if it was active | `:858-859, 1106-1110` |
| session `.terminated` (first time) | any | `.terminated`; stop the engine; **if `!reason.recall`**: `didSetCanBeRemoved = true` (→ `dropCrossCall`) and `canBeRemoved` true after 1.6 s; recall reasons (`busy`, `disconnected`) stay non-removable | `:860-861, 1101-1105, 1120-1144`; `CallSessionTerminationReason.swift:9-27` |
| session `.switchedToConference(slug)` | active/dropping | no presentation update; start a conference join by link | `:864-906, 915-921, 924-1046` |
| conference fetched | preparing | create `PresentationGroupCall`; `conferenceCall.upgradedConferenceCall = self` (**strong**) | `:959-984`; `PresentationGroupCall.swift:949` |
| conference state ready or 10 s timeout | preparing | `.ready`, run completions, `presentUpgradedConferenceCall` | `:996-1031` |
| conference fetch nil/error | preparing | `.terminated(switchedToConference "")` / `.terminated(.error(.generic))` | `:933-944, 1032-1045` |
| `hangUpCurrentCall` | any | `drop(reason)`; removable **immediately only if outgoing and `callContextState == nil`** | `:1291-1306` |
| `setToRemovableState` (End button) | any | `didSetCanBeRemoved = true` (→ `dropCrossCall`), `canBeRemoved = true` | `:1308-1313` |
| `upgradeToConference` | active | `.preparing`, `createConferenceIfNecessary` | `:1427-1449` |
| deinit | any | `drop(.disconnect)` | `:1169-1172` |

##### CALL-M1a. Call tone (sub-machine of CALL-M1)
- `callTone(for:isReconnecting:previous:hasCallContext:isOutgoing:)` in `CallState.swift` is a pure function. It is driven by `updateTone` (`:1154-1165`) after every published presentation state (`:1146-1150`).
- `playTone` is a no-op when the same file is already playing (`:1384-1389`). Ring, ringback and connecting tones loop forever (`loops = -1`, `:1365-1381`).
- Tests: `packages/TelegramCallsCore/Tests/CallRulesTests/CallToneTests.swift`.
- Key rule, added in commit `e28f427d6` ("Pressing Mute while an incoming call rang stopped the ringtone"): `previous == .ringing && state == .ringing → .ringing` (`:78-82`). Before that commit this case returned `nil` and stopped the tone.

#### CALL-M2. App call registry and screen ownership
Files:
- `Telegram-Mac/account/SharedAccountContext.swift:618-628, 722-772`
- `packages/AppWiring/Sources/AppWiring/IncomingCalls.swift`
- `packages/CallsUI/Sources/CallsUI/CallScreenController.swift:170-344`
- `packages/AppWiring/Sources/AppWiring/CallWiring.swift`
- `packages/GroupCallScreenUI/Sources/GroupCallScreenUI/GroupCallWindow.swift:70-221`

**States.** `Idle` (both nil), `P2P(session)` (`crossCallSession` set), `Group(ctx)` (`crossGroupCall` set). Associated UI: `sharedContext.peerCall` (a `PeerCallScreen` whose `onCompletion != nil` means it is live and reusable), the call header in each main window, and the `GroupCallContext` window.

**Invariants:**
1. At most one of `crossCallSession` and `crossGroupCall` is set.
2. `hasActiveCall` (`:722-724`) is true iff a live call exists. `IncomingCalls` relies on this to auto-reject a second incoming call (`IncomingCalls.swift`), and `makeNewCallConfirmation` relies on it to prompt (`PCallLaunch.swift:125-139`).
3. Only the owner of a registry slot may clear it.
4. `endCurrentCall()` completes once the current call has ended.

**Transition table:**

| Event | Effect | Code |
|---|---|---|
| `PCallSession.init` | Register `crossCallSession` on main before updating call headers. | [PCallSession](../packages/TelegramCallsCore/Sources/TelegramCallsCore/PCallSession.swift), [SharedAccountContext](../Telegram-Mac/account/SharedAccountContext.swift) |
| incoming ringing state | if `hasActiveCall` is false, create a `PCallSession` and `showCallWindow`; otherwise drop the incoming call as `.missed` unless `p2pCall.internalId == state.id` | `IncomingCalls.swift` |
| `callScreen(result)` | reuse `sharedContext.peerCall` if `onCompletion != nil`; set `contextObject = session` and `onCompletion = { peerCall = nil }` | `CallScreenController.swift:309-332` |
| `PCallSession.didSetCanBeRemoved = true` | `dropCrossCall()`, which nils **both** slots | `PCallSession.swift:372-378`; `SharedAccountContext.swift:730-733` |
| `endCurrentCall()` | group: `leaveSignal()`; p2p: `swap(nil)`, then `hangUpCurrentCall() \|> filter{$0} \|> take(1)` | `SharedAccountContext.swift:735-742` |
| `showGroupCall(ctx)` | `crossGroupCall = ctx` | `:755-761` |
| `GroupCallContext.readyPresent` | `updateCurrentGroupCallValue(self)` (unconditional set) | `GroupCallWindow.swift:196-198`; `SharedAccountContext.swift:763-765` |
| `GroupCallContext.invikeClose(last: true)` | `updateCurrentGroupCallValue(nil)` (unconditional clear) | `GroupCallWindow.swift:158-161` |
| `GroupCallContext` canBeRemoved | `readyClose(last: true)`, deferred until fullscreen exit if the window is fullscreen | `GroupCallWindow.swift:105-113, 147-157` |
| conference ready | `dropCrossCall()`, `peerCall.contextObject = nil`, `peerCall.onCompletion?()`, `applyGroupCallResult` | `CallsCoreHooksInstall.swift:11-19` |
| call header hang-up | `session.hangUpCurrentCall()` | `CallNavigationHeaderView.swift:381-383` |
| call header hide | on `session.canBeRemoved == true` | `CallNavigationHeaderView.swift:417-421` |

#### CALL-M3. `GroupCallSession`: join lifecycle
File: `packages/TelegramCallsCore/Sources/CallSessions/PresentationGroupCall.swift`

**States.**
- `InternalState` is `requesting`, `active(GroupCallInfo)` (scheduled or not) or `established(info, connectionMode, …, localSsrc)` (`:570-585`).
- Terminal flags: `leaving` and `markedAsCanBeRemoved` (`:820-822`).
- Side flags: `isScheduledStarted` (`:929`), `checkCallDisposable` and `isCurrentlyConnecting` (`:911-912`), `currentLocalSsrc`, `isMutedValue` (`:779`).

**Invariants:**
- `markedAsCanBeRemoved` implies `leaving`, and both are terminal. `updateSessionState` and `requestCall` refuse to run once leaving (`:1524-1526, 3222-3224`).
- `isScheduledStarted` should imply that the server-side call has started.
- A scheduled `.active` call must move to an unscheduled `.active` as soon as the server reports `scheduleTimestamp == nil`.

**Transition table:**

| Event | From | To | Code |
|---|---|---|---|
| init → `requestCall` | – | requesting | `:1231, 3221-3287` |
| `getCurrentGroupCall` value / nil / error | requesting | `active(info)` / removed / removed | `:3264-3286` |
| `updateSessionState(.active(unscheduled))` | requesting, or active(scheduled) | `shouldJoin`: create the engine, issue the join | `:1533-1549, 1571-1797` |
| join success | active | `established` | `:1782` |
| join error | active | `markAsCanBeRemoved` | `:1784-1796` |
| rtc result while a stream player exists / non-external broadcast | active | `markAsCanBeRemoved` | `:1757-1773` |
| network `connecting` while established(rtc) | established | `startCheckingCallIfNeeded` → after 4 s, re-request if this client's ssrc is missing | `:1810-1823, 2658-2694` |
| participant update: self left with the same ssrc / ssrc mismatch | established | `markAsCanBeRemoved` | `:1110-1127` |
| participant update: may unmute while in broadcast mode | established(broadcast) | `requestCall(movingFromBroadcastToRtc: true)` | `:1128-1137` |
| call terminated update | established | `markAsCanBeRemoved` | `:1144-1147` |
| `rejoinNeeded` / stream `rejoin` | established | `requestCall` | `:1578-1583, 1597-1606` |
| scheduled participants state with `scheduleTimestamp == nil && !isScheduledStarted` | active(scheduled) | active(unscheduled) → join | `:2322, 2563-2569` |
| `startScheduled()` | active(scheduled) | `isScheduledStarted = true`, UI `scheduleTimestamp = nil`; on success `active(info)`; **error ignored** | `:3656-3676` |
| `reconnect(as:)` | any | `requestCall` | `:2731-2775` |
| `leave(terminate:)` | any | `leaving = true`; then `markAsCanBeRemoved` (synchronously, or after `stopGroupCall`) | `:2777-2817` |
| `markAsCanBeRemoved` | any | terminal: dispose everything, stop engines, `canBeRemoved = true` | `:2696-2720` |

#### CALL-M4. Push-to-talk
Files:
- `packages/GroupCallScreenUI/Sources/GroupCallScreenUI/PushToTalk/PushToTalk.swift`
- [GroupCallController.swift:973, 2136-2190, 2298](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/GroupCallScreenUI/Sources/GroupCallScreenUI/GroupCallController.swift)

**States.**
- `KeyboardGlobalHandler`: `activeCount` (pressed keys, from `currentDownStake`, `currentFlagsStake`, `currentOtherMouseDownStake`), plus `isDownSent` and `isUpSent`.
  - `Idle`: `activeCount == 0`, `!isDownSent`
  - `Down`: matched keyDown sent
  - `Up`: keyUp sent
- `PushToTalk`: `actionDisposable` holds a pending 0.15 s "waiting" timer (`:505-515`).
- `GroupCallController`: `pushToTalkIsActive` (`:2298`).
- Call `isMutedValue`: `.muted(isPushToTalkActive: true)` means the mic is transmitting while the UI still shows muted (`PresentationGroupCall.swift:2868-2879`; `PresentationGroupCallManager.swift:167-174`).

**Invariant (privacy):** `isMutedValue == .muted(isPushToTalkActive: true)` ⇒ the PTT key is physically held.

**Transition table:**

| Event | From | To | Code |
|---|---|---|---|
| keyDown/flags/otherMouseDown accepted by `process` | Idle | Down; `applyStake(true)`; matching keyDown handler → `proccess(.keyDown)` → `update(.speaking)` | `PushToTalk.swift:212-249, 359-373, 511-513` |
| `.speaking` while `networkState == .connected`, muted, `canUnmute` | muted | `setIsMuted(.muted(isPushToTalkActive: true))`, `pushToTalkIsActive = true` | `GroupCallController.swift:2160-2171` |
| keyUp accepted | Down | Up; keyUp handler → after 0.15 s `update(.waiting)` | `PushToTalk.swift:215-216, 374-387, 506-510` |
| `.waiting` while connected and `pushToTalkIsActive` | mic open | `setIsMuted(.muted(false))`, `pushToTalkIsActive = false` | `GroupCallController.swift:2173-2177` |
| any mode while `networkState == .connecting` | any | **ignored** | `GroupCallController.swift:2187-2188` |
| event from another window (`.local` mode) | any | **ignored**: returns before updating stakes | `PushToTalk.swift:206-209` |
| key events while another app is active (local monitor) | any | **never delivered** | `PushToTalk.swift:149-155` |
| settings change | any | handlers replaced | `PushToTalk.swift:462-503` |

#### CALL-M5. `MicroListenerContextObject`: mic level preview in call settings
The `calls.inputLevel` source in [CallSettingsLoomLibrary.swift](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/CallsUI/Sources/CallsUI/CallSettingsLoomLibrary.swift) owns the listener for the microphone preview. Both settings documents pass the UID of their displayed input device while visible. Changing devices replaces the listener and resets the meter. Hiding the screen or removing the meter also disposes the listener. Group call settings omit the microphone meter for streams.

**States.**
- `Stopped`: `onLevel == nil`, no device subscription, `active == nil`
- Waiting for a microphone or permission: `onLevel != nil`, device subscription active, `active == nil`
- `Listening`: `active` holds the chosen input and the microphone that `Platform.current.captureDevices.startMicrophone` opened for it

**Transition table:**

| Event | Effect | Code |
|---|---|---|
| `resume` | Keep `onLevel` and subscribe to device updates and microphone permission | `resume(onLevel:)` |
| Approved microphone UID resolves | Open that microphone on the listener queue. A device that did not open is tried again on the next emission | `listen(to:)` |
| `.lost` from the microphone, or a device emission without device or permission, or with a reconnected device | Stop the microphone, report 0 and keep the device subscription so the listener can recover | `close()` |
| `.sound` arrives | Report the peak of every 25 ms | `PlatformMicrophoneMeter` |
| `pause`, deinit | Drop `onLevel`, unsubscribe and stop the microphone | `stop()` |

Tests: `MicroListenerTests` in `CallsUITests`.

#### CALL-M6. `PeerCallScreen` presentation (no confirmed bug of its own)
Files: `packages/PrivateCallScreen/Sources/PeerCallScreen.swift`, `packages/PrivateCallScreen/Sources/PeerCallLogic.swift`

**States.**
- `Live`: `onCompletion != nil`, window shown
- `Presenting`: `presentTransition != nil`
- `Closed`: `onCompletion == nil`, window ordered out or dismissed

The screen-sleep assertion is held while `success != nil`.

**Transitions:**
- `show`: `PeerCallScreen.swift:435-490`
- `setState` (actions are rebuilt from `peerCallActionSpecs`, `PeerCallLogic.swift:12-55`): `:101-127`
- close on `externalState.canBeRemoved`: `:405-429`
- reuse by `callScreen`: `CallScreenController.swift:309-332`

**Invariant:** `sharedContext.peerCall === screen` ⇔ `screen.onCompletion != nil`. The conference hand-off breaks it harmlessly: `CallsCoreHooksInstall.swift:17-18` calls `onCompletion?()` without nil-ing it.

The recall UI (Redial + End, End enabled while `!canBeRemoved`) comes from `PeerCallLogic.swift:31-53`. Bugs CALL-B4 and CALL-B5 depend on it.


### Bugs

#### CALL-B1. Accepting an incoming conference invite leaves the ringtone looping for the whole conference
**Impact: High.** An audible loop plays throughout the conference call. **Status: FIXED** (regression from `e28f427d6`).

**Fix.** `callTone` takes `isAcceptingIncomingConference` and returns `nil` while it is set, so the accept republish of `.ringing`, and any later `setIsMuted` republish, stop the tone instead of keeping it. Regression test: `CallToneTests.testAcceptingConferenceInviteStopsRingtone`. The strong `upgradedConferenceCall` reference is unchanged.

Evidence:
1. **Before accept, the ringtone starts.** The invite PCallSession publishes `.ringing` from the message subscription (`PCallSession.swift:585-629`). The first `updateTone` has `previous == nil`, `hasCallContext == false` and incoming, so `callTone` returns `.ringing` (`:39-44`). `playTone` loads `opening.m4a` with `loops = -1` (`:1353-1354, 1377-1378`).
2. **Accept republishes `.ringing`.** `acceptCallSession` → `acceptAfterAccess` (`:691-695`). For a conference invite (`:671-684`) it disposes the message subscription (`:674`) and calls `updateSessionState` with `state: .ringing` again (`:676-684`).
3. **The tone is kept.** `updateSessionState` sets presentation `.ringing` (`:853-854`) and calls `updateTone(previous: .ringing session)` (`:1149`). `callTone(.ringing, previous: .ringing)` returns `.ringing` (`:78-82`; locked in by `CallToneTests.testRepublishingRingingKeepsRingtone`). `playTone` sees the same path and does nothing (`:1385`), so the loop keeps playing.
4. **No later transition stops it.** The conference join (`:924-1031`) never touches `updateSessionState` on success. `sessionStateDisposable` is gone (step 2), there is no engine, and the only remaining caller is `setIsMuted` (`:734-735`), which republishes `.ringing` again.
5. **The session outlives the hand-off.** `conferenceCall.upgradedConferenceCall = self` is a strong reference (`:984`; `PresentationGroupCall.swift:949`). `presentUpgradedConferenceCall` drops every other reference (`CallsCoreHooksInstall.swift:16-17`). The PCallSession, and its `player`, therefore live exactly as long as the conference; the tone stops only when its `PlatformSound` is released.
6. **Before `e28f427d6`, accept stopped the tone.** The old `updateTone` returned `nil` for `previous == .ringing` (removed lines `-} else if let previous … default: break`).

**Suggested minimal fix.** Stop the tone in the accepted-conference path. Either:
- call `stopTone()` in `acceptAfterAccess` after the republish, or
- publish `.connecting(nil)` instead of `.ringing` for an accepted invite, or
- pass `isAcceptingIncomingConference` into `callTone` and return `nil` when it is set.

Also clear `upgradedConferenceCall` once the conference is `.ready`.

**Testability:** Yes, for the tone decision. `callTone` is internal and already covered by `CallRulesTests/CallToneTests.swift`. Add an `accepted`/`isAcceptingConference` parameter and a test that `callTone(.ringing, previous: .ringing, accepted: true) == nil`. `PCallSession` itself cannot be built in XCTest (it needs `Account`, `SharedAccountContextProtocol` and installed `CallsCoreHooks`).


#### CALL-B2. Push-to-talk on Space keeps the mic open if Space is released outside the call window
**Impact: High.** Hot mic: audio keeps transmitting while the UI shows muted. **Status: FIXED.**

**Fix.** In `KeyboardGlobalHandler`:
- `.local` mode no longer filters out a key-up, other-mouse-up or flags change from another window when it releases input that is currently held (`releasesHeldInput`).
- When the handler runs on a local event monitor (the call window's Space monitor, or `.global` without Input Monitoring permission), it observes `NSApplication.didResignActiveNotification`. In `.local` mode it also observes the window's `didResignKeyNotification`. On either, `releaseHeldInput()` clears the held stakes and fires the key-up handler once.
- The `.global` event tap keeps tracking keys across apps, as it should.

Regression tests: `PushToTalkReleaseTests` (new `PushToTalkTests` target and scheme), e.g. `testReleaseInAnotherWindowClosesTheMic` and `testCallWindowLosingFocusWhileHeldClosesTheMic`.

Evidence:
1. With PTT mode on and a non-Space global key (or none), `installSpaceMonitor` installs Space down/up handlers on `spaceMonitor` (`PushToTalk.swift:438-446, 476/493/497`). `spaceMonitor` is `.local(window)` (`:430`), so it uses `NSEvent.addLocalMonitorForEvents` (`:100, 149-155`).
2. Space pressed in the call window: `process` passes the window filter (`:206-209`), `currentDownStake = [space]`, `activeCount` goes 0 → 1, `applyStake(true)` (`:217-222, 246-249`). The keyDown handler fires and `isDownSent = true` (`:361-366`), then `proccess(.keyDown)` → `update(.speaking)` (`:511-513`). `GroupCallController` calls `setIsMuted(.muted(isPushToTalkActive: true))` (`GroupCallController.swift:2164-2171`), so the mic transmits (`PresentationGroupCall.swift:2870-2879`).
3. While still holding Space, the user clicks another window: the main Telegram window, or any other app.
4. Space is released:
   - in another app, the local monitor never receives the event;
   - in another Telegram window, `event.windowNumber != window.windowNumber`, so `process` returns at `:207-209` before touching the stakes.
5. `currentDownStake` still contains Space and `activeCount` stays 1, so no `applyStake(false)`, no `.waiting`, and no re-mute. Nothing reacts to focus loss: there is no resign-key or resign-active observer in `GroupCallScreenUI` or `PushToTalk`.
6. Recovery happens only on the next Space press **inside the call window**. keyDown is a duplicate, so nothing happens. keyUp removes the key and the up handler fires because `isDownSent` is still true (`:377-381`).

The same thing happens for the global custom key when Input Monitoring permission is missing: `.global` falls back to a local monitor at `:96-97 → 148-155`, and that monitor sees nothing while another app is active.

**Suggested minimal fix.**
- In `.local` mode, do not filter keyUp, flagsChanged or otherMouseUp for keys already in the `current*` stakes.
- Observe `NSWindow.didResignKeyNotification` (for the call window) and `NSApplication.didResignActiveNotification`. On either, clear the `current*` stakes and fire the keyUp handler if `isDownSent && !isUpSent`.

**Testability:** Only after a refactor. The stake logic lives in `KeyboardGlobalHandler.process`, which is private and takes `NSEvent`s; `.local` mode also installs a real monitor. Extract the stakes plus `isDownSent`/`isUpSent` into a pure `struct PushToTalkKeyState { mutating func apply(event:) -> Edge? ; mutating func reset() -> Edge? }`, testable with synthetic events or plain key codes. The release tests live in `packages/GroupCallScreenUI/Tests/GroupCallScreenUITests/PushToTalk`.


#### CALL-B3. PTT release during a network reconnect is dropped, so the mic stays open after reconnect
**Impact: Medium–High.** Hot mic, triggered by a network flap. **Status: FIXED.**

**Fix.** The push-to-talk reducer is now `pushToTalkTransition` in `CallRules/PushToTalkTransition.swift`. A key release re-mutes and clears the active flag in any network state; a press and a toggle still act only while connected. `GroupCallController` applies its result. Regression test: `PushToTalkTransitionTests.testReleaseWhileReconnectingClosesMic`.

Evidence:
1. The PTT reducer is rebuilt on every `(state, isMuted, canBeRemoved)` emission and captures `state.networkState` (`GroupCallController.swift:2136, 2160`).
2. While connected, Space or the PTT key goes down → `.speaking` → `setIsMuted(.muted(isPushToTalkActive: true))`, `pushToTalkIsActive = true` (`:2164-2171`).
3. The network drops. `media.networkState` → `stateValue.networkState = .connecting` (`PresentationGroupCall.swift:1803-1812`), and the closure is rebuilt with `.connecting`.
4. The key is released → `.waiting` → the `case .connecting: break` branch (`GroupCallController.swift:2187-2188`). There is no re-mute, and `pushToTalkIsActive` stays true.
5. The network reconnects; the closure is rebuilt with `.connected`, but no event is replayed. `isMutedValue` remains `.muted(isPushToTalkActive: true)`: effectively unmuted (`PresentationGroupCall.swift:2870-2879`) while visually muted. Only the next PTT press and release fixes it.

**Suggested minimal fix.** Handle `.waiting` regardless of network state, because re-muting is always safe:
```swift
if mode is .waiting { if pushToTalkIsActive { setIsMuted(.muted(false)) }; pushToTalkIsActive = false }
```
Alternatively, when `networkState` returns to `.connected` with `pushToTalkIsActive` set and no key held, re-mute.

**Testability:** Only after extraction. Today it is a closure inside `GroupCallController.viewDidLoad`. Extract `func pushToTalkTransition(mode:, networkState:, isMuted:, muteState:, pttActive:) -> (action: PresentationGroupCallMuteAction?, pttActive: Bool)` into `TelegramCallsCore`, which has a test target, and test the `.waiting` + `.connecting` case.


#### CALL-B4. A "disconnected" call cannot be hung up programmatically
**Impact: Medium.** Three visible symptoms:
- the header hang-up button does nothing;
- "End call and start new one?" → Yes silently does nothing;
- `endCurrentCall()` never completes.

**Status: FIXED.** `hangUpCurrentCall` now makes the session removable at once when the call is already terminated (`hangUpMakesCallRemovable`, `CallRules/CallRemoval.swift`), and records `hangUpRequested`, so a hang-up that races a busy or disconnected termination no longer leaves the recall screen up (`terminationKeepsCallForRecall`). A recall state the user did not hang up still keeps Redial. Regression tests: `CallRemovalTests.testHangingUpADisconnectedCallMakesItRemovable`, `testRecallScreenStaysOnlyWhenTheUserDidNotHangUp`.

Evidence:
1. **Reaching the recall state.** An established call fails: engine `.failed` → `drop(.disconnect)` (`PCallSession.swift:881-883`). TelegramCore maps `.disconnect` on `.active` to `.error(.disconnected)` (`CallSessionManager.swift:849-859` maps `.disconnect` on `.active` to `.disconnect(duration)`, then `:901-902` maps it to `.error(.disconnected)`). The remote side's network failing produces the same reason.
2. **The session stays non-removable.** In `updateSessionState`, `.terminated` with `reason.recall == true` (`CallSessionTerminationReason.swift:19-24`) skips `didSetCanBeRemoved` (`PCallSession.swift:1120-1128`). The session stays in `crossCallSession`, `canBeRemovedPromise` stays `false`, and the screen shows Redial + End (`PeerCallLogic.swift:31-53`).
3. **`hangUpCurrentCall()` cannot make it removable.**
   - It computes `reason = isOutgoing ? .missed : .busy` and calls `drop(...)` (`:1291-1299`). TelegramCore ignores `drop` on a terminated context: `case .dropping, .terminated: break`, `dropData == nil` (`CallSessionManager.swift:864-866`). No new state is emitted.
   - The immediate-removable shortcut requires `callContextState == nil && isOutgoing` (`:1301-1304`). After a call that was active, `callContextState` is non-nil: it is carried forward on every update (`:642, 1081-1082`). For incoming calls `isOutgoing` is false.
   - So it returns `canBeRemovedPromise.get()`, which is `false` forever (`:1305`).
4. **Symptom A.** The header hang-up `CallNavigationHeaderView.swift:381-383` → `hangUpCurrentCall()` → nothing. The header hides only on `canBeRemoved` (`:417-421`), so it stays.
5. **Symptom B.** Starting another call or voice chat:
   - `makeNewCallConfirmation` sees `hasActiveCall` and asks (`PCallLaunch.swift:125-192`). On Yes → `endCurrentCall()` (`PCallLaunch.swift:84`, `GroupCallLaunch.swift:88/120`).
   - `endCurrentCall()` → `crossCallSession.swap(nil)` → `hangUpCurrentCall() |> filter { $0 } |> take(1)` (`SharedAccountContext.swift:738-739`) never emits. The new call or join never happens.
   - The registry slot was already cleared, so a second click proceeds without confirmation while the old screen lingers.
6. The only exit is the End button on the call window (`CallScreenController.swift:251-255` → `setToRemovableState`).

**Suggested minimal fix.** At the top of `hangUpCurrentCall`, if `sessionState?.state` is `.terminated` (or `presentationState` is `.terminated`), call `setToRemovableState()` and return `.single(true)`. More generally: become removable whenever the drop cannot cause a further state change.

**Testability:** Only after extraction. Extract `func hangUpBecomesRemovableImmediately(state: CallSessionState?, hasCallContext: Bool, isOutgoing: Bool) -> Bool` into `TelegramCallsCore` and test it next to `CallTerminationTests.swift`. Cases: terminated(disconnected) with context → true; requesting outgoing without context → true; active → false. `PCallSession` and `SharedAccountContext` are not constructible in XCTest.


#### CALL-B5. `PCallSession.didSetCanBeRemoved` → `dropCrossCall()` wipes an unrelated active voice chat from the registry
**Impact: Medium.** The orphaned group call is invisible to `hasActiveCall`. Incoming 1:1 calls then ring during the voice chat instead of being auto-rejected (`SharedWakeupManager.swift:145-148`), starting another call skips the "end current call" prompt so two calls run at once, and `endCurrentCall()` won't leave it. **Status: FIXED.** A session becoming removable now calls the new `CallsCoreHooks.removeCall` hook, and `SharedAccountContext.removeCall` clears `crossCallSession` only when it still holds that session (`callSlot(_:removing:)`); `crossGroupCall` is left alone. `dropCrossCall()` remains only for the conference hand-off, which clears both on purpose. Regression test: `CallRemovalTests.testRemovingACallClearsOnlyItsOwnSlot`.

Evidence:
1. Every `didSetCanBeRemoved = true` calls `sharedContext.dropCrossCall()` (`PCallSession.swift:372-378`), which nils **both** `crossGroupCall` and `crossCallSession` without an ownership check (`SharedAccountContext.swift:730-733`).
2. Concrete path:
   - Call A ends `.error(.disconnected)`. The recall screen stays open, A stays in `crossCallSession` (CALL-B4 steps 1-2).
   - The user clicks "Join voice chat": confirmation → Yes → `endCurrentCall` swaps A out and hangs (CALL-B4 step 5).
   - The user clicks "Join" again: `hasActiveCall == false` → `endCurrentCall` returns `.single(true)` → `applyGroupCallResult` → `showGroupCall(G)` → `crossGroupCall = G` (`GroupCallLaunch.swift:86-97`, `GroupCallWindow.swift:217-221`, `SharedAccountContext.swift:755-761`).
   - The user closes A's lingering window with End → `setToRemovableState()` (`CallScreenController.swift:252-255`; `PCallSession.swift:1308-1311`) → `didSetCanBeRemoved = true` → `dropCrossCall()` → `crossGroupCall = nil` while G is live.

The same over-clear also runs from `CallsCoreHooksInstall.swift:16`. That one is correct by design, because it clears before `applyGroupCallResult`.

**Suggested minimal fix.** Make the drop ownership-aware: `crossCallSession.modify { $0 === session ? nil : $0 }`. Do not touch `crossGroupCall` from `PCallSession`; keep a separate explicit clear for the conference hand-off.

**Testability:** Only after extraction. `SharedAccountContext` is app-only. Extract a small `CallRegistry` (two `Atomic` slots with `set` / `clear(ifOwnedBy:)`) into `TelegramCallsCore` and test it.


#### CALL-B6. Starting a scheduled voice chat: an error leaves the call stuck and blind to a remote start
**Impact: Medium.** The UI shows a started call stuck on "Connecting…" and never joins. **Status: FIXED.** The trigger needs a server error, for example two admins pressing Start together.

**Fix.** `startScheduled` now handles the request's error:
- it clears `isScheduledStarted` and restores the displayed schedule time;
- it calls `requestCall(movingFromBroadcastToRtc: false)`, which refetches the call and joins it if another admin has already started it.

The participants-update decision is now `scheduledCallUpdateAction` (`ScheduledCallUpdate.swift`), with unchanged semantics: while our start is in flight, updates are left to that request; otherwise a server start joins and a scheduled state updates the summary. Regression tests: `ScheduledCallUpdateTests`. The error handler itself needs a live `GroupCallSession` and has no unit test.

Evidence:
1. `startScheduled()` sets `isScheduledStarted = true` and `stateValue.scheduleTimestamp = nil` before the request (`PresentationGroupCall.swift:3666-3667`). It subscribes with `.start(next:)` only (`:3669-3675`). The request has a real error type, `StartScheduledGroupCallError.generic`: any RPC error, or a missing `updateGroupCall` in the reply (`GroupCalls.swift:376-397`). An error is silently dropped and `isScheduledStarted` is never reset.
2. `internalState` stays `.active(callInfo with scheduleTimestamp)`, so the join is never triggered: `shouldJoin` needs a scheduled → unscheduled `.active` transition (`:1533-1538`).
3. If another admin starts the call, the scheduled-participants subscription (`:2322`) delivers `state.scheduleTimestamp == nil`. The guard `if state.scheduleTimestamp == nil && !strongSelf.isScheduledStarted` (`:2567`) is now false, and the `else if !isScheduledStarted` branch (`:2569`) is also skipped. The remote start is ignored.
4. The UI already shows the call as started (`stateValue.scheduleTimestamp = isScheduledStarted ? nil : …`, `:2563`) but `networkState` stays `.connecting`. The only escape is `reconnect(as:)` (change "display as"), which re-requests (`:2773`).

**Suggested minimal fix.** Add an `error:` handler to `startScheduled` that sets `isScheduledStarted = false`, restores `stateValue.scheduleTimestamp = callInfo.scheduleTimestamp`, and calls `requestCall(movingFromBroadcastToRtc: false)` to refetch the real state. Also let `:2567` join when `state.scheduleTimestamp == nil` even if `isScheduledStarted` is set.

**Testability:** Only after extraction. `GroupCallSession` needs an engine and a `GroupCallPlatform`. Extract the decision at `:2563-2569` into a pure function (`(serverScheduleTimestamp, isScheduledStarted) -> .join | .updateSummary | .none`) and test it in `TelegramCallsCoreTests`.


#### CALL-B7. Mic level preview freezes after the input device disappears and comes back
**Impact: Low.** Affects the settings meter only, but the flags lie. **Status: CONFIRMED.**

Evidence:
1. The render holder is registered only in `init` (`MicroListenerController.swift:59`).
2. On a device emission without the selected device (`settings.audioInputDeviceId` set and unplugged, or no inputs) or without permission, `stop()` runs (`:87-89`). It sets `paused = true` and calls `removeAudioUnitHolder(self.id)` (`:223, 230`), but leaves `devicesDisposable` subscribed (contrast `pause()`, `:69-74`).
3. When the device comes back, the still-live subscription calls `start(device)` (`:87`), which builds and starts a new AudioUnit (`:96-215`). `rendererInputProc` looks up the holder by id (`AudioRecorder.swift:209-224`), finds none, and never calls `AudioUnitRender`. The meter stays at 0 while a unit runs and `paused == true`.

**Suggested minimal fix.** Pair the registration with the unit's lifetime: call `addAudioUnitHolder` in `start` after the swap and `removeAudioUnitHolder` in `stop`. Alternatively, keep the holder for the object's lifetime and remove it only in `deinit`. Do not set `paused = true` from the device-loss path.

**Testability:** Only partly. CoreAudio is involved and the object is private, so it is not testable as is. The holder registry functions in `TelegramMedia` are public and pure enough to test the pairing if it is extracted.

**Status: FIXED.** The listener has no render holder any more. Losing the device calls `close()`, which stops the microphone and keeps the device subscription, so a returning device is opened again. Regression test: `testALostMicrophoneReportsSilenceAndIsOpenedAgainWhenItReturns` in `MicroListenerTests`.


#### CALL-B8. The registry is updated asynchronously, so overlapping `PCallSession`s can coexist, and the displaced one drops its call with `.disconnect`
**Impact: Low–Medium.** **Status: FIXED.**

Original event sequence:
1. `PCallSession.init` registers itself via `DispatchQueue.main.async { showCall(self) }` (`PCallSession.swift:647-649`). Until that block runs, `hasActiveCall` is false.
2. **Incoming path.** `SharedWakeupManager` guards only on `hasActiveCall` and does not dedupe by `state.id` (`SharedWakeupManager.swift:145-163`). Its signal re-emits on every `isUpdating` change and every `ringingStatesUpdated` (`CallSessionManager.swift:594-614, 719-724`). Suppose two deliveries are queued on main before the first handler's async `showCall` runs. The second handler then creates a second `PCallSession` with the same `internalId`.
3. **Outgoing path.** An incoming call can arrive between `callSessionManager.request` (which returns immediately, `CallSessionManager.swift:1525-1538`) and `showCall(A)`, so the incoming B is created because `hasActiveCall` is still false.
4. **Effect in both cases.** `callScreen` reuses the live screen (`CallScreenController.swift:309-323`) and swaps `contextObject` to the second session. Then `showCall(first)` and `showCall(second)` run in order, `crossCallSession` ends up holding the second session, and the first session loses its last strong reference. Its `deinit` calls `drop(.disconnect)` (`PCallSession.swift:1169-1172`):
   - in the incoming duplicate case, that drops the very call being shown (same `internalId`);
   - in the outgoing race, it silently cancels the user's outgoing call.

**Fix.** The incoming handler keeps the pending-ID duplicate guard. The outgoing launcher loads local data before issuing a request and checks ownership when confirmation returns and the core acknowledges the request. A request still held by the launcher is dropped on disposal or if another call has become the owner. `PCallSession` registers synchronously on main. See the [November 16 follow-up](#november-16-beta-follow-up) for the transition table and fixture.

#### CALL-B9. A group call leaving fullscreen can clear the registry entry of the *next* group call
**Impact: Low–Medium.** Same consequences as CALL-B5. **Status: PLAUSIBLE** (timing race).

Evidence:
1. Call G1 is fullscreen. The user joins G2 from the main window (`requestOrJoinGroupCall` → confirm → `endCurrentCall` → `leaveSignal` → `endGroupCall` → `G1.leave`, `GroupCallLaunch.swift:86-97`; `SharedAccountContext.swift:736-737, 767-769`).
2. `G1.leave` → `markAsCanBeRemoved` runs synchronously (`PresentationGroupCall.swift:2797-2799, 2812`). G1's `removeDisposable` fires synchronously (deliverOnMainQueue on main) → `readyClose(last: true)` → the window is fullscreen, so the close is deferred to `_windowDidExitFullScreen` (`GroupCallWindow.swift:105-113, 147-152`).
3. G2 is shown at once (`applyGroupCallResult` → `showGroupCall`, `GroupCallWindow.swift:217-221`). Once its controller is ready, `readyPresent` → `updateCurrentGroupCallValue(G2)` (`:196-198`).
4. When G1's fullscreen exit finishes after that, `invikeClose(last: true)` → `updateCurrentGroupCallValue(nil)` (`:158-161`). This is an unconditional `crossGroupCall.modify { _ in nil }` (`SharedAccountContext.swift:763-765`), so G2 becomes untracked.

**Suggested minimal fix.** Clear the slot only if it still points at this context: `crossGroupCall.modify { $0 === self ? nil : $0 }`, via an `updateCurrentGroupCallValue(ifCurrent:)` variant.

**Testability:** Only through the same `CallRegistry` extraction as CALL-B5.

**Status: FIXED.** `GroupCallContext.invikeClose(last:)` clears the group-call slot only when `callSlot(_:removing:)` (`CallRules/CallRemoval.swift`, from CALL-B5) says the slot is empty or holds this context. A close deferred to the end of fullscreen now leaves the next group call registered. Each context has its own window (`makeGroupWindow`), so the deferred teardown touches only the leaving call's window. Regression test: `CallRemovalTests.testGroupCallClosingLateKeepsTheNextGroupCallsSlot`; the window wiring needs a live group call and has no unit test.


#### CALL-B10. An accepted incoming conference invite stays in `ringingStates`, and the wakeup manager later declines it as "missed" while the user is in the conference
**Impact: Low.** The server-side effect of `declineConferenceCallInvite` after joining is unverified. **Status: PLAUSIBLE.**

Evidence:
1. Accepting an invite does not tell `CallSessionManager` anything (`PCallSession.swift:671-684`). The invite context stays `.ringing` until its message shows missed or a duration (`CallSessionManager.swift:486-505, 1344-1362`).
2. After the hand-off, `crossCallSession == nil` and `crossGroupCall` is set (`CallsCoreHooksInstall.swift:16-19`).
3. On any later `ringingStates` re-emission (an `isUpdating` toggle on reconnect, or another call ringing), `hasActiveCall` is true and `p2pCall?.internalId != state.id` (`nil != id`). The handler then calls `drop(state.id, .missed)` (`SharedWakeupManager.swift:145-148`), which matches the invite context and sends `declineConferenceCallInvite` (`CallSessionManager.swift:801-822`).

**Suggested minimal fix.** In `SharedWakeupManager`, skip states whose `conferenceSource` matches the current group call's invite. Alternatively, have `acceptAfterAccess` drop or mark the invite context as accepted through a TelegramCore API.

**Testability:** No: it is app integration code.

**Status: FIXED.** Accepting an invite creates the conference with `conferenceSourceId` set to the invite's ringing id (`PCallSession.swift`). `incomingRingingAction` treats a ringing state whose id is the current group call's `conferenceSource` like the active call's own ringing and ignores it, so the wakeup manager no longer sends `declineConferenceCallInvite` for the conference the user is in. After leaving, a still-published invite follows the ordinary ringing rules. Server-side retirement was not exercised. Regression tests: `IncomingRingingTests.testAcceptedConferenceInviteIsNotDeclinedDuringTheConference`, `testAnotherCallDuringACallIsDroppedAsMissed`; the wakeup-manager wiring is in the app target and has no unit test.


#### Notes (not state-machine bugs, seen in passing)
- **Event-tap leak.** `PushToTalk.swift:124` returns `Unmanaged.passRetained(event)` from a listen-only event tap, which leaks every global key event. Return `passUnretained(event)` instead.
- **Wrong mic metered.** `MicroListenerContextObject.start(_:)` ignores its `device` argument and meters the system default input (`MicroListenerController.swift:132-141`). The preview therefore does not reflect the selected microphone.
- **Lost invitees.** `PCallSession.upgradeToConference` called twice before the conference exists overwrites `pendingInviteToConferencePeerIds` (`PCallSession.swift:1433`). The first selection is lost.

## Sandboxed call media (CallsMediaHelper)

Remote call media is decoded in `CallsMediaHelper.xpc` (`org.telegram.calls.RemoteVideo`, app sandbox only), on Linux and Windows in [`CallAudioService` and `CallVideoService`](#call-media-on-linux-and-windows) by the same rules. Two persistent preferences select it: `CallsRemoteSoftwareVideo` and `CallsRemoteOpusAudio`. Both read true when unset; Debug developer settings store an explicit value, and each call factory samples it when the call starts. When OFF, the original factories are returned and nothing is allocated. RTP/SRTP processing stays in the app. H.264/H.265 keep the system VideoToolbox decoder, which runs in Apple's `VTDecoderXPCService`.

Bootstrap drop: before `xpc_main` the helper creates and frees a small IOSurface and logs once at info level. `accept()` then runs `calls_media_bootstrap_drop()` (`service/CallsBootstrapDrop.hpp`) once, before it resumes the first peer connection, so no request is handled while the bootstrap port is still held. The drop clears `TASK_BOOTSTRAP_PORT`, sets `bootstrap_port` to null, releases every user reference to that name (including libxpc's), clears registered ports that still hold it, and logs `CallsMediaHelper: bootstrap dropped=1`. From then on `bootstrap_look_up` and `xpc_connection_create_mach_service` fail with EPIPE (pasteboard, LaunchServices, WindowServer, Dock, tccd, CARenderServer). New peers still arrive on the listener's receive right. The audio worker, `audio_hold`, the watchdog, IOSurfaces and the shared mappings don't use the bootstrap port. Every reply carries `bootstrap_dropped`; Debug app builds log it with `RTC_LOG` once per audio handshake and once per video transport. The lab harness is `tests/bootstrap/run.sh`.

### Remote software video decoder

The decoder factory wraps VP8, VP9 and AV1 in `remote/Proxy.cpp`, on Linux and Windows H.264 too.

| State | Event | Transition and effects |
|---|---|---|
| Awaiting keyframe | Configure | Store bounded settings, drop the previous transport; configure never waits. |
| Awaiting keyframe | Delta frame | Return `WEBRTC_VIDEO_CODEC_ERROR`; no software decoder is created in the app. |
| Awaiting keyframe | Valid keyframe after the retry delay | Open an XPC channel and submit the encoded frame. |
| Active | Decoded frame | Validate the reply and IOSurface, wrap its planes without a copy, deliver the callback. |
| Active | Hidden frame or ordinary codec error | Keep decoder state and pass the native return code through. |
| Active/awaiting | Helper crash, invalid reply or decode deadline (40 ms up to 1280×720, scaled with the last keyframe's pixel count, at most 160 ms) | Return an error, require a keyframe, back off 250/500/1,000 ms. Only an attributed native fault quarantines the payload. |
| Recovering | 30 consecutive decoded frames | Reset the failure counter. |
| Any | Main-thread decode | Return an error before connecting or waiting. |
| Any | Release/reconfigure | Cancel the channel; late replies cannot reach a decoder callback. Renderer leases keep their surfaces. |
| Renderer lease | Last buffer reference released | Unlock the surface and send its release token; at most one idle surface per session is reused. |
| Helper | Video decode still running after 200 ms | Mark the payload faulted so the client quarantines it, and leave the decode to finish on its session's queue. The helper keeps running. |
| Helper | Video decode still running after 2 s, audio operation stuck for 200 ms, or footprint above 512 MiB | Exit; clients return errors and require keyframes. |

Limits: 2 MiB encoded frames, six surfaces per session, 96 MiB of retained surfaces per process, 4096 pixels per side and 3840×2160 in total. With the switch ON the app skips the VP8 compressed-header QP parse. One 20 ms watchdog timer in the helper checks every session and samples the footprint every 250 ms; it is suspended while there are no sessions.

### Remote Opus decoder

`MediaManager`, `GroupInstanceCustomImpl` and the v2/reference instances wrap their `AudioDecoderFactory`; non-Opus formats keep the original decoder. A shared mixer reads each source's preferred sample rate inline and then collects all sources with one fan-out per 10 ms tick. Adding or removing a source starts or joins only that source's worker thread, outside the mixer lock.

| State | Event | Transition and effects |
|---|---|---|
| Starting | Decoder created | Return a proxy at once and start the helper on a private queue with a fresh shared PCM mapping. Until it is ready, NetEq keeps up to 200 packets / 1 MiB and plays muted 10 ms frames. |
| Starting | Handshake sent | Send an `audio_hold` request right after it. The helper keeps that reply until the session ends, so the app's XPC boost keeps the helper unthrottled and its worker realtime for the whole call. |
| Ready | Payload inspection, decode, FEC, CNG, PLC or reset | Run against the helper's decoder; validate metadata, channel layout and size before copying PCM. The app contains no Opus parser. |
| Ready | Playout tick | Collect every source concurrently under one 6 ms deadline; the remaining 4 ms stay for NetEq and mixing. |
| Ready | Request past the tick deadline | Keep it outstanding for up to 2 s; every tick until it completes returns pending, so NetEq conceals and does not reset the decoder. A slow request is not a connection failure. |
| Ready | Next request after a late one completed | Discard the late result and send the next request; the decoder state stays in stream order. |
| Ready | Connection error or interruption, helper exit, invalid reply or attributed fault | Drop the connection and mapping and report a helper failure to the process-wide reconnect gate; late replies cannot write into the new mapping. |
| Starting/Ready | Handshake or request unanswered for 2 s without a connection error | Drop the connection and report a stall: it backs off but does not count toward the breaker. The helper's own 200 ms watchdog turns a stuck operation into an exit. |
| Backing off | Any decoder operation | Return pending; NetEq keeps packets in its startup queue (200 packets / 1 MiB) and plays muted frames or concealment. |
| Backing off | Delay elapsed | One decoder probes the helper; the others wait for its handshake, or take over if it stays silent for 2.5 s. |
| Probing | Handshake succeeded | Every decoder may connect. A connection that stays up for 1 s clears the backoff. |
| Probing/Ready | Failure before a connection was stable | Count one failure per round, not per decoder; the delay doubles from 50 ms to at most 400 ms. |
| Ready | Failure after a stable connection | Restart the backoff at 50 ms and the breaker count at zero. |
| Any | 8 helper failures in a row without a stable connection (stalls don't count) | Open the breaker and log it: no more launches; decoders report no frames and NetEq plays silence for the rest of the call. |
| Ready | Helper worker not running realtime after 1 s | Log it once per connection. |
| Breaker open | Last decoder destroyed | Reset the gate for the next call. |
| Helper unavailable | Frame due | Play low-level comfort noise; missing packets use NetEq concealment. Nothing is decoded in the app. |
| Submitted request | Attributed native fault | Quarantine only that payload for the rest of the process; unattributed exits quarantine nothing. |
| Any | Decoder destroyed | Cancel queued work; keep attribution for up to 200 ms if native work is running. |

Limits: one outstanding operation per decoder, 65,536 encoded bytes and 5,760 samples per channel at 48 kHz mono or stereo. Tests: `packages/CallsMediaIsolation/tests/run.sh` (transport, reconnect gate, and audio with NetEq and the mixer).

### Call media on Linux and Windows

The rules above hold there too, because the code is the same: `audio/Proxy.cpp`, `MailboxTransport.cpp`, `Mixer.cpp`, `Playout.cpp` and `remote/Proxy.cpp` in the call library, `AudioSession.hpp` and `PictureSession.hpp` in the helpers. Only the way between them differs. `channel/Client.cpp` stands where the Mac has XPC, shared memory and IOSurfaces: each decoder is one `IsolatedChannel`, and `CallDecoders` in `CallEngine` carries its messages (`channel/Messages.hpp`) when the engine wakes it. Sound goes to `CallAudioService` and pictures to `CallVideoService`, so a picture that ends its helper leaves the voices alone.

| State | Event | Transition and effects |
|---|---|---|
| Starting | Sound decoder created | Open a channel, which starts the helper if none runs, and ask an empty question. Its answer makes the decoder ready. Give up after 10 s. |
| Awaiting keyframe, Ready | Picture arrived | Wait up to 500 ms, also while the helper starts. Then the proxy asks for a new keyframe. The limit is longer than on the Mac, because slow computers decode in software here. |
| Ready | Question answered | Check the sequence, every field and the exact number of bytes before anything is copied. A wrong answer is a helper failure. |
| Any | Channel ended | A helper failure. A packet whose `inspect`, `fec`, `dredParse` or `dredDecode` question was open is quarantined, because NetEq would hand it to the next helper. It may be the packet of a silent microphone, which is the same for everybody. Nobody hears that, because NetEq fills the gap with silence. A packet that was being decoded isn't handed over twice, and neither is a picture. A stream of pictures that had no question open goes on with its next keyframe, without a pause. |
| Any | Decoder closed with a question that is unanswered for 2 s, or for 10 s when no channel of this helper has had an answer yet | Give the helper up: `IsolatedChannels.giveUpHelper` ends the process and every channel, and the decoders reconnect. A helper that is still starting keeps its 30 s. The two programs have no watchdog of their own. |
| Helper missing or not started | Decoder created | Its channel ends. Sound stays silent and pictures stay away: nothing is decoded in the app. |
| Idle | No decoder for 10 s | The helper ends. |

H.264, which VideoToolbox decodes on the Mac, is decoded by `CallVideoService` within the same limits. The colour space of a picture isn't sent, because nothing on Linux and Windows reads it. The preferences of the Mac don't exist there; only `group_probe` of `core-xprojects/calls` decodes in its own process, with `call_engine_decode_here()`.

Tests: `CallEngineTests` in `packages/TelegramCallsCore` with `CLIENT_CALLS_LIBRARY` set. Calls in every engine version and pictures of every codec go through real helper processes, which are ended and stopped. Wrong and missing answers come from a stand-in inside the test. `group_probe` checks that the two group engines ask for every sound decoder as well.

### Broadcast parts (CallPartsService)

A listener of a large call gets one-second parts: Ogg Opus with a map of speakers, and MP4 films. The app never opens them. `GroupCallMedia` loads a part and asks `CallPart.read`, which submits it to `CallPartsService` (`IsolatedHelper.callParts`, two requests at a time). FFmpeg runs only there.

| State | Event | Transition and effects |
|---|---|---|
| Loading | Bytes arrived | Submit them: at most 4 MiB of sound or 32 MiB of film. |
| Reading | Sound answered | Validate milliseconds, video channels (32) and voices (256, together at most 8 MiB and each within one second of 48 kHz mono); the part counts as loaded. |
| Reading | Film answered | Validate codec, size (4096 per side), at most 512 frames of at most 8 MiB, times up to 60 s. The encoded frames wait in the app. |
| Reading | Refused, 2 s time limit, 5 s timeout, helper died | The part counts as loaded without sound or picture; the stream goes on with the next part, which starts the helper again. |
| Playing | A film's segment starts within 150 ms | Its first frames are decoded ahead, by VideoToolbox (H.264, HEVC) or `CallsMediaHelper` (VP8, VP9, AV1). |
| Any | Broadcast stops | Everything loaded is dropped; the helper ends after 90 idle seconds. |

Live streams (`GroupCallStreamPlayer`) still hand their MP4 slices to the FFmpeg player of telegram-ios in the app; only the part header is read in Swift.

Tests: `CallPartsTests` (contract, damaged parts, a dying helper) and the broadcast cases of `GroupCallTests`. On Linux `CallPartsProcessTests` sends parts to the real helper process; build [our FFmpeg](../core-xprojects/calls/README.md#only-ffmpeg) first, then run `swift test --package-path packages/CallsMediaIsolation`.

## Media playback and recording

Scope: `packages/TelegramMedia/Sources/AudioPlayerCore`, `AudioPlayerUI`, `MediaRecorderUI`, `HLSPlayback`, `BroadcastPlayback`, `TelegramMedia`, `PlatformMac` (video messages), and video playback in `GalleryUI` and `StoriesUI`.

**Confidence labels:**
- **CONFIRMED**: every step was followed in the code.
- **PLAUSIBLE**: the code path exists, but triggering it depends on timing or the environment, and the effect was not traced to the end.

**Test infrastructure available:**
- `packages/HLSPlayback/Tests`: a pure-Foundation simulated environment.
- `packages/TelegramMedia/Tests/TelegramMediaTests/AudioPlayerCore`: XCTest that drives a real `ChunkMediaPlayerV2` with `.externalParts` and a generated mp4.
- `packages/GalleryUI/Tests`: keyboard tests only.
- `tools/tests/<name>/run.py`: harnesses that cut method bodies out of the sources into a temporary SwiftPM package with fakes. Examples:
  - `audio-playback-session` covers `APController`.
  - `recording-send` and `recording-resume` cover `ChatRecordingState`.
  - `video-playback` covers `ChunkMediaPlayerV2` with real 3-second fixtures.


### Machines

#### MEDIA-M1. `HLSPlaybackController` (implicit; flags plus a load pipeline)
**File:** `packages/HLSPlayback/Sources/HLSPlayback/HLSPlaybackController.swift`. This is a copy of the iOS code: the README says not to edit it here and to fix it upstream.

**States**
- **Start gate:**
  - `isStartRequested` / `isStarted` / `isStopped` (170-174).
  - `preloadPlaylistTimer` / `isPreloadPlaylistWaitOver` (172-173).
- **Per-segment lifecycle:** issued (`loads`, `readySequence == nil`, `!isDataDone`) → data done → ready (`readySequence` set) → appending (`appendingRequest`) → buffered (`buffer`).
- **Init loads:** `initLoads[level]`, and `loadedInits` (181, 159).
- **Failure:**
  - `retryTimer` (192).
  - Per-level `levelErrors` / `levelFailures` / `levelErrorTrips` / `levelCooldownTimers` (161, 188-191).
- **ABR:**
  - Manual mode or Auto: `manualLevel` (163).
  - `forcedLevel` after an abandon (196).
  - `abandonTimer` / `abandonWatchedLoad` (193-194).
  - `flushAfterAppend` (198).
- **Re-entrancy guard:** `isScheduling` / `needsSchedule` (200-201).

**Invariants (all held under the traces examined)**
- **I1.** At most `maxSegmentLoadsInFlight` loads have `readySequence == nil` (`canStartAnotherLoad`, 734-749).
- **I2.** `appendingRequest != nil` means exactly one `environment.append` is outstanding. Parts are made one at a time (838, 1020).
- **I3.** `retryTimer != nil` means the scheduler issues nothing (765).
- **I4.** `isStopped` is terminal. Every public input returns early, and `stop` cancels every timer and load and clears the callbacks (411-435). Completions check `isStopped` (643, 931, 956, 1089, 1100, 1151, 1216).
- **I5.** A segment key sits in at most one of `buffer`, `loads`, or `appendingRequest`. The exception is the old part during `flushAfterAppend` (`pendingRequests`, 720-726; `nextSegment`, 549).
- **I6.** `levelErrors[l] > 0` holds exactly when `levelCooldownTimers[l] != nil` or `l` is rejected (275, 1073-1080, 1098-1104).
- **I7.** `abandonTimer != nil` implies all of: `manualLevel == nil`, `lastLoadedLevel != nil`, and the head load's level is above 0 (1129).

**Transitions**

| Event | From | To | Code |
|---|---|---|---|
| `start()` | not started | requested; started once every playlist is in or known missing | 404-408, 633-659 |
| Preload playlist wait elapses | waiting | started without it | 641-652 |
| `scheduleOnce` | idle slot | load issued, init-only load, or disk append | 764-850 |
| Load completes | issued | data done → ready → appending | 955-991, 1004-1028 |
| Load fails | issued | removed; retry timer, or level errored with a cool-down | 992-999, 1068-1095 |
| Append done | appending | buffered (flush forward if `flushAfterAppend`) | 1215-1249 |
| Append fails | appending | retry, and `loadedInits.remove` | 1250-1257 |
| `setManualLevel(l)` | any | cancel loads and retry, flush forward | 290-328 |
| `seek(to:)` | any | cancel loads that are not contiguous and not nearly done | 380-401 |
| Abandon check | Auto load in flight | cancel all, set `forcedLevel` | 1149-1201 |
| `stop()` | any | stopped (terminal) | 411-435 |

**Findings**
- No reachable invariant violation was found.
- Benign: `handleFailure` overwrites `retryTimer` at 1088 without cancelling the old one when two in-flight loads both fail. `ConnectedTimer.deinit` cancels the replaced timer (107-109), so no stray timer fires.
- Documented deviation from hls.js: a seek does not cut a pending retry short. hls.js leaves `FRAG_LOADING_WAITING_RETRY` when seeking. telegram-ios `docs/native-hls-player.md:98` records this as intended, so it is not reported as a bug.

#### MEDIA-M2. HLS native glue: waiters, part store, player source
**Files:** `packages/TelegramMedia/HLSStreaming/HLSNativeEnvironment.swift` and `HLSNativePlaylistLoader.swift`, `packages/GalleryUI/Sources/GalleryPlayer/HLSNative/HLSNativePartStore.swift` and `HLSNativePlayerSource.swift`, and `packages/GalleryUI/Sources/GalleryPlayer/HLSVideoNativeContentView.swift`.

**States**
- **Waiter** (`LevelState.waiters[id]`) goes from created (161) to exactly one of:
  - completed: by `rangesUpdated` (234), or the zero-missing async path (163-166);
  - failed: by a fetch error (178-179), or the bytes still missing 1 s after the fetch completed (180-188);
  - cancelled (192-197).
- **Part make** (`makeDisposables[key]`) goes from in flight (103) to appended or failed (110-119), or is disposed by `remove(keys:)` (147).
- **Playlist level** goes from unknown to `reportedUnavailable` → fetching → `retryTimers` → `delivered` or `rejected` (loader 27-34, 87-173).

**Invariants**
- A waiter's completion runs at most once: `removeValue` guards it at 193 and 214.
- A make's completion never runs once its key is removed. This is safe only because the controller never removes the key it is appending (I2/I5 above).

**Findings:** none. The ordering in `HLSNativePlayerSource` was checked: `ChunkMediaPlayerV2.seek` reports `updatePlaybackState(new)` before `seek(new)` (1019 vs 1022), and the controller handles that order correctly.

#### Decoder range reads shared by Gallery and Stories

[Gallery video](../packages/GalleryUI/Sources/GalleryPlayer/NativeMediaPlayer.swift) and [prerecorded Stories](../packages/StoriesUI/Sources/StoriesUI/StoryLayoutView.swift) use `MediaPlayer`. When the resource size is known, `IsolatedMediaFrameSource` opens a range-reader stream in the decoder service. Stories use this path for the selected rendition. The [RTMP group-call player](../packages/TelegramCallsCore/Sources/TelegramCallsCore/GroupCallStreamPlayer.swift) also reaches the callback through its chunk reader. RTC renders frames from the call engine.

| From state | Event | Guard | To state | Effect |
| --- | --- | --- | --- | --- |
| Reading a packet | FFmpeg requests bytes | The callback has bytes before the advertised end | Reading or packet ready | The callback reads at most 512 KiB and advances by the positive byte count. FFmpeg continues until it assembles the packet. |
| Reading a packet | Input reaches EOF | No bytes remain | Draining | The decoder drains pending frames. After the last frame, `MediaPlayer` runs its end action. |
| Reading a packet | Input or decoder returns an error | The active stream owns the result | Failed | `MediaPlayer` stops the renderers and publishes a paused status at the failure position. |
| Seeking or closing | An earlier stream replies | The seek generation changed or the source was released | Unchanged | `IsolatedMediaFrameSource` discards the stale reply. |

The reported 80.10-second clip failed around 78.44 seconds. `read_bytes` forwarded a 541,231-byte request, the decoder service rejected it at its 524,288-byte limit, FFmpeg marked the short packet corrupt, and VideoToolbox rejected it. The callback now caps each read before crossing the transport boundary, following the [bounded read pattern in iOS](../submodules/telegram-ios/submodules/MediaPlayer/Sources/ChunkMediaPlayerDirectFetchSourceImpl.swift). Normal EOF and actual I/O errors retain their existing transitions. `test-backend.py --large-video-read` compares every packet and EOF against the direct file path using an H.264 fixture with a packet larger than the cap. The regression fails with the original callback.

The [Gallery pager](../packages/GalleryUI/Sources/GalleryUI/GalleryPageController.swift) forwards mouse-up to AppKit while the timeline is scrubbing or the release is over the video controls. AppKit delivers it once. [Scrub completion](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/GalleryUI/Sources/GalleryUI/GalleryVideoLoomLibrary.swift) clears the live preview, cancels its frame request and restores playback if scrubbing paused it. An ordinary click outside the controls still follows the pager's dismissal path.

#### MEDIA-M3. `ChunkMediaPlayerV2` play/seek/end machine, plus the gallery's mirror of it

Media-p3 routes fragment video and audio through `IsolatedChunkMediaDataReader`, including asynchronous open, seek, bounded decoded-frame prefetch and service recovery. A pending open or read reports waiting and rearms on data availability. A missing audio track ends only that track; a terminal decode error stops both renderers, clears the displayed frame, invalidates the generation and discards every loaded part. The failed payload remains quarantined in MediaDecodeClient. Direct fetch delegates to MediaPlayer with `isolateDecoder: true`, so the app never starts the FFmpeg lookahead on that route. Other MediaPlayer callers retain their existing frame source through LocalMediaFrameSource. HLS part preparation awaits sandboxed fragment timing and suppresses publication after cancellation. Gallery scrubbing uses IsolatedMediaFramePreviewSource with the same service boundary.

Regression coverage: `media-production/test_media_p3.py`, `media-chunk-reader/run.py`, `media-production/run-chunk-failure.py`, `run-direct-controls.py`, `run-frame-source.py`, `run-preview.py` and `run-timing-parity.py`. WebM display retains one host prefetch layer plus helper read-ahead; removing the redundant four-frame transport buffer keeps thirty 512-pixel streams within shared admission (`media-lab/test_webm_grid_memory.py`). Signed grid timing remains the performance gate.

The media-p3 signed runner requires paired production scenarios and full-module macOS 10.13 x86_64 typechecking. Production scenarios use a current prebuilt Debug app supplied by `MEDIA_LAB_APP_DERIVED_DATA` and `MEDIA_LAB_APP_BUILD_LOG`, never an app build inside this runner. HLS uses the production native source/controller/player and a pinned beta player with 60 seconds of displayed frames, forward/backward seeks, quality switching and a frame barcode measured against the audio clock. Thumbnail scenarios display twenty previews and scroll eighty preview views. Missing or stale app artifacts, absent scenarios, missing previews, additional stalls or failed budgets fail the release run. These fixture-driven view scenarios do not exercise an authenticated chat account or live network variability.

**Files:**
- `packages/TelegramMedia/Sources/ChunkMediaPlayer/ChunkMediaPlayerV2.swift`.
- Gallery wrappers: `packages/GalleryUI/Sources/GalleryPlayer/HLSVideoNativeContentView.swift` and [ChunkedNativeMediaPlayer.swift](https://github.com/TelegramMessenger/telegram-macos/blob/b0db9c1f3487f7d3575b3f3b20e8ab9f6ba44c85/packages/GalleryUI/Sources/GalleryPlayer/ChunkedNativeMediaPlayer.swift).
- UI mirror: `packages/GalleryUI/Sources/GalleryUI/SVideoController.swift`.

**States**
- `isPlaying` (236).
- `pendingSeekTimestamp` (246): a seek is in flight.
- `pendingVideoFrameTimestamp` / `pendingVideoFramePresentation` (247-248): waiting for the seek frame.
- `stoppedAtEnd` (252).
- `seekId` / `renderGeneration` (244, 249).
- `renderSynchronizerRate` (255).
- `didSeekOnce` (235).
- The emitted status is derived: `.buffering` / `.playing` / `.paused` (807-814).
- Gallery mirror: `SVideoController.isPaused` (74) and the PIP flag `forcePaused` (`PIPVideoWindow.swift:86`).

**Invariants (intended)**
- **J1.** `renderSynchronizerRate != 0` holds exactly when `isPlaying`, not buffering, no pending frame, and not too short (767-791).
- **J2.** `stoppedAtEnd` implies the clock is at the end with `isPlaying == false`. It is reset only by a seek completing (1039).
- **J3.** `SVideoController.isPaused == (player not playing)`.
- **J4.** Replay at the end restarts from 0. The FFmpeg `MediaPlayer` does this in `play()` (`MediaPlayer.swift:478-481`).

**Transitions**

| Event | From | To | Code |
|---|---|---|---|
| `play()` | any | `isPlaying = true` (no `stoppedAtEnd` handling) | 869-873 |
| `pause()` | any | `isPlaying = false` | 941-944 |
| `togglePlayPause` | any | flip `isPlaying` | 946-954 |
| `seek(t, play)` | any | pending seek, new `seekId`, renderers flushed | 960-1044 |
| Seek settles (main async) | pending | `pendingSeekTimestamp = nil`, `stoppedAtEnd = false` | 1032-1041 |
| End reached with `.stop` / `.action` | playing | `stoppedAtEnd = true`, `pause()`, then `f()` | 833-856 |
| End reached with `.loop` | playing | `seek(0, play: true)` | 836-846 |
| Gallery `playOrPause` | `isPaused` x | `!x`, then `togglePlayPause` | `SVideoController.swift:188-196` |
| Gallery completion listener (videos ≥ 30 s) | any | `isPaused` is not touched | `SVideoController.swift:638-646` |

**Violations:** MEDIA-B1 (J2/J3/J4) and MEDIA-B7 (the PIP flag).

#### MEDIA-M4. FFmpeg `MediaPlayerContext` (explicit enum)
**File:** `packages/MediaPlayerCore/Sources/MediaPlayerCore/MediaPlayer.swift`.

**States:** `MediaPlayerState = .empty | .seeking(frameSource, timestamp, seekState, disposable, action, enableSound) | .paused(loaded) | .playing(loaded)` (51-56). Side flags: `stoppedAtEnd` (112), `actionAtEnd` (108), `tickTimer` (103).

**Invariants**
- **K1.** In `.seeking`, exactly one live seek subscription exists: the one held in the state's `disposable`.
- **K2.** `tickTimer` is armed only in `.playing` / `.paused` (`tick`, 672-886; invalidated in `seek`, 247).

**Transitions**

| Event | From | To | Code |
|---|---|---|---|
| `play()` | `.empty` | `seek(0, .play)` → `.seeking` | 441-466 |
| `play()` | `.seeking` | same state, action `.play` | 467-470 |
| `play()` | `.paused` | `.playing`, or `seek(0)` if `stoppedAtEnd` | 471-485 |
| `seek(t, action)` | `.paused` / `.playing` | `.seeking` | 224-300 |
| `seek(t, action)` | `.seeking` | `.seeking` (new frame source) | 238-245, 300 |
| Seek completes | `.seeking` | After the audio flush, the current frame source and latest intent determine whether playback is paused or playing. A superseded source cannot publish a transition. | `seekingCompleted` |
| `pause()` | `.playing` | `.paused` | 606-627 |
| `pause()` | `.seeking` | action `.pause` | 606-627 |
| `tick` at end | `.playing` | loop seek, or `stoppedAtEnd` + `.paused` | 864-885 |

**Violations:** MEDIA-B8 (K1).

#### Profile music visualization

Profile playback applies cached and fresh playlist snapshots in order. Each transition uses the previous applied snapshot as its base. The pill may seed the selected file while the first playlist response is pending. Queue entries retain the profile owner's saved-music reference, which TelegramCore uses when the file server expires a reference. The modal takes the shared player directly, so its controls work before the inline header mounts.

At the end of a profile queue with repeat off, the last player stays paused and can replay. Repeat one reopens the same file, and repeat all wraps the queue. [audio-playback-session](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/audio-playback-session) covers the snapshot race and queue transitions. [run-profile-player.py](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/media-production/run-profile-player.py) drives the real media player with a simulated expired reference and an audio renderer that consumes PCM against a Core Media clock. It checks progress and verifies that a pause made while a seek's audio flush is pending survives the flush.

The profile observes the active inline player only while its gift header is visible and motion is enabled. Account and peer IDs select the matching saved-music controller, and the controller publishes the actual player instance for each track. The renderer feeds decoded PCM without consuming its playback buffer. The display link samples the analysis at the audible playhead.

| From state | Event | To state | Effect |
| --- | --- | --- | --- |
| Detached | Visible gift header | Observing | Subscribe to the matching profile music player. |
| Observing | Track assigned | Warming up | Replace the subscription and prime analysis with unread PCM. |
| Warming up | Analysis covers the playing position | Reacting | Ease in the orbit pulse and colorful profile lighting. |
| Reacting | Pause or buffering | Warming up | Ease out the effect while retaining that track's analysis. |
| Reacting | Seek ID or track changes | Warming up | Clear analysis for the old position or track. Resume once the new position is covered. |
| Any visible state | Header hides or Reduce Motion is enabled | Detached | Dispose the subscription and clear the visual effect. |

`ProfileGiftMusicTests` drives the shared audio tap with PCM, checks changes to the orbit, and verifies clearing the beat across pause and seek.

#### MEDIA-M5. Global audio playback

[APPlayback](../packages/TelegramMedia/Sources/AudioPlayerCore/AudioPlayback.swift) owns the queue, selection, shuffle history, playback phase and last player position. Its reducer takes an event, the identity of its source, a fresh request identity and a shuffle choice. It returns ordered effects or rejects the event. [APController](../packages/TelegramMedia/Sources/AudioPlayerCore/AudioPlayerController.swift) delivers those effects to the player, observers and system controls.

| Event | Transition and effects |
|---|---|
| Start | Subscribe to [APPlaylistSource](../packages/TelegramMedia/Sources/AudioPlayerCore/AudioPlaylist.swift). A single resource is available immediately. Chat history uses a 100-message window around the selected message. Profile music can publish a cached selection before the first server result. |
| Select | Detach the previous player, bind the item and enter opening. The public status is stopped until file authorization succeeds. |
| Authorization succeeds | Open or resume the player and publish playing intent. A voice message is marked consumed only if it is still current after attaching observers. |
| Status, tick or seek | [APPlayerAdapter](../packages/TelegramMedia/Sources/AudioPlayerCore/AudioPlayerAdapter.swift) owns observation and interpolation. Ticks must match the current position sample. A seek cancels interpolation until the next player status. |
| Pause or resume | Pause uses playing intent even while buffering or downloading. Resume checks file authorization again and keeps the public status paused until approval. |
| End | Repeat one replays the same item. Repeat all wraps. With repeat off, profile music pauses at the end and other queues complete. Voice playback advances in playlist order. |
| Playlist update | Preserve the current item across moves and metadata edits. If its resource changes, reopen it while playing. If it disappears, follow the next surviving neighbor in playback order, or complete when paused or out of tracks. |
| Stop or close | Stop detaches the player and stops position updates. Completion also ends the playlist subscription and notifies listeners. A listener may synchronously start a new session during completion. |

The controller exposes intent through `APController.State`. [APItem](../packages/TelegramMedia/Sources/AudioPlayerCore/AudioItem.swift) reports what the decoder or download is doing. Buffering appears as `.paused` and an incomplete download can appear as `.fetching` while the controller still intends to play.

A snapshot belongs to a playlist subscription. Its ready signal survives a synchronous track change. Player callbacks belong to one playback session, including when repeat one opens the same file again. A pending authorization must also match its request. [MediaPlaybackControlCenter](../packages/TelegramMedia/Sources/AudioPlayerCore/MediaPlaybackControlCenter.swift) checks ownership and registration when executing queued commands, and checks the artwork request before updating Now Playing.

Use the archived [audio-playback-session tests](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/audio-playback-session/run.py) for the reducer, controller, Instant View, seek and remote-command tests. Use the archived [audio-buffering tests](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/audio-buffering/run.py) for the playlist and player bar observers.

#### Instant View audio (`InstantPageAudioPlayback`)
**File:** `packages/InstantPageUI/Sources/InstantPageUI/InstantPageAudioPlayback.swift`. One per Instant View session; it publishes the `instantPage.audio` source for the drawn audio rows. It holds at most one controller:
- **Owned:** tapping a row whose audio is not current creates an `APSingleResourceController`, held strongly. Releasing it (another row is tapped, the session goes away) calls `cleanup()`, so it stops.
- **Adopted:** when the app's own player already plays the same file (`currentSong.entry.isEqual(to: wrapper)`), the session observes that global controller, held weakly and never stopped by the session. Toggle and seek go to it only while `APController.current(context)` is still that controller and its current song is still that file. Otherwise it is released, the source publishes nil and the tap starts an owned controller.
- Only one audio is current: starting another row replaces the owned controller, and releases an adopted one without stopping it.

#### MEDIA-M6. `ManagedAudioRecorderContext` (voice recording; implicit)
**File:** `packages/MediaRecorder/Sources/MediaRecorder/ManagedAudioRecorder.swift`.

**States**
- `paused: Bool` (375).
- `microphone`: the running `PlatformMicrophone`, opened with `Platform.current.captureDevices.startMicrophone`. On Linux the start waits up to 5 seconds for a sound server that does not answer, and `.routeChanged` is never sent.
- `encoderState` (392): set while paused.
- `oggWriter` (`_finished` after `takeData`).
- Published `recordingState: .paused(duration) | .recording(duration, ts)` (935-938, 961).
- All mutations happen on the private serial `queue` (958). The microphone delivers 16-bit mono PCM on the same queue and nothing after `stop()`. Dictation listens to the same recorder through `beginPCMTap`.

The lifecycle is Idle (paused, no microphone) → Recording (`!paused`, microphone running) → Paused (`paused`, no microphone, `encoderState` set) → Recording … → Stopped (`paused`, no microphone, writer finished).

**Invariants (intended)**
- **R1.** `!paused` holds exactly when `microphone != nil`.
- **R2.** The published state is `.recording` exactly when `!paused`.
- **R3.** No PCM is written to the writer while `paused`, because `encoderState` was saved at pause (596). `resume` checks a digest of the file data (`opusenc.m` `restoreState`, `dataDigest`).

**Transitions**

| Event | From | To | Code |
|---|---|---|---|
| `start()` | idle / paused | open the microphone, then `paused = false` and publish `.recording` | `start()` |
| the microphone does not open | starting | stay `paused`, publish `.paused` | `failStart()` |
| `pause()` | recording | `paused`, microphone stopped, `encoderState`, publish `.paused` | `pause()` |
| `resume()` | paused | `writer.resume`, then `start()` (silent return if `resume` fails) | `resume()` |
| `stop()` / `discard()` | any | `paused`, microphone stopped | `stop()`, `discard()` |
| `.sound` arrives | recording | write frame, maybe publish `.recording`; dropped while `paused` | `receive(_:)` |
| `.lost`: the microphone is unplugged | recording | same as `pause()`, so what was said is kept | `receive(_:)` |
| `.routeChanged`: another default microphone | any | none, the recording stays on its microphone | `receive(_:)` |

**Past violations, both fixed:** MEDIA-B3 (R2/R3) and MEDIA-B4 (R1/R2).

#### MEDIA-M7. `VideoMessageMachine` (video message recording)
**Files:**
- `packages/MediaRecorder/Sources/VideoMessageRules/VideoMessageMachine.swift`: the pure machine, without a clock, files or a camera. `handle(event)` returns the effects.
- `packages/MediaRecorder/Sources/MediaRecorder/VideoRecorderPipeline.swift`: runs the effects on `VideoRecorderPipeline.queue` and publishes `VideoRecordingStatus`.
- `PlatformVideoMessageCapture` in `packages/PlatformServices`: camera, microphone, picture and movie file. `packages/PlatformMac` implements it with `MacVideoMessageCapture`, `MacVideoMessageRenderer` (Metal, Core Image on Macs without Metal) and `MacVideoMessageWriter`.

**States:** `idle`, `starting`, `recording`, `pausing`, `paused`, `stopping`, and the final `finished`, `stopped` and `failed`. The writer is a second state inside the machine: none, preparing, ending once prepared, running, ending.

**Invariants**
- **V1.** Every `end` effect follows `prepared`, and `ended` or `failure` answers it once.
- **V2.** The segments hold everything that was recorded before the movie is joined or sent.
- **V3.** `pausing` ends in `paused`, `finished`, `stopped` or `failed`.
- **V4.** `finished`, `stopped` and `failed` always emit `closeCapture`, so the camera light goes off.
- **V5.** A recording that lost a part emits `notStored` once, with the seconds that are left, or without them when nothing is.

**Transitions**

| Event | From | To |
|---|---|---|
| `start` | idle | starting, opens the capture |
| `ready` (first picture and sound) | starting | recording, begins the first segment |
| `pause` | recording | pausing, ends the segment once the writer is prepared; ignored while the first segment prepares |
| `elapsed` reaches 60 s in all segments | recording | pausing, and `resume` is refused until a trim makes the movie shorter |
| `deviceLost` (unplugged, session error, a picture that doesn't fit the movie, window closed) | recording | pausing; what was recorded is kept, the capture closes, `resume` is refused |
| `deviceLost` | idle, starting | failed |
| `deviceLost` | paused | paused, the capture closes |
| `ended` | pausing | paused; several segments are joined first. A segment without frames is dropped |
| `resume` | paused | recording into a new file; removes the joined movie |
| `trim`, `joined` | paused | paused with the shorter movie; a failed trim keeps the old one |
| `stop` | recording with 0.5 s or more, pausing | stopping, then finished |
| `stop` | paused | finished |
| `stop` with less than 0.5 s | any before the end | stopped |
| `cancel` | any before the end | stopped |
| `cancel` | finished | finished, but the file is removed with the pipeline |
| `failure` (permission refused, no device) | idle, starting | failed |
| `failure` (write error) | recording, pausing | paused with the finished segments, `notStored`, the capture closes, `resume` is refused; failed with `notStored` when they are shorter than 0.5 s |
| `failure` (write error) | stopping | the same, but finished instead of paused |
| `failure` | paused | paused, the capture closes |
| `joined` without a movie | pausing, stopping | paused or finished with the longest segment, `notStored`; failed when it is shorter than 0.5 s |

Hiding the app sends no event; recording goes on. The movie: H.264, 300 × 300 (`videoMessageSide`), 1000 kbit/s, mirrored; AAC mono 44.1 kHz, 64 kbit/s; MP4, identity transform. The first 10 samples are skipped, the file starts at the first picture, and segments are joined and trimmed without encoding again.

Tests: `VideoMessageMachineTests`, `VideoMessageLossTests`, `VideoRecorderPipelineTests`, `VideoRecorderLossTests` and, with a synthetic camera that is read back from the file, `MacVideoMessageCaptureTests`.

**Violations of the old pipeline:** MEDIA-B5 (V2) and MEDIA-B6 (V1/V3), both fixed.

#### MEDIA-M8. `ChatRecordingState` submission machine
**File:** `packages/MediaRecorder/Sources/MediaRecorder/ChatRecordingState.swift`.

**States**
- `submissionState`: `.idle | .preparing | .failed` (37-41, 82).
- Flags: `isCancelled` (80), `isPreparingSubmission` (81), `hasSubmitted` (83), `trimOperationId` (84).

**Transitions**
- `send` (217-252): to `.preparing` and then `.failed`, or to submitted (`completeSubmission`, 254-275).
- `cancel` (209-216): terminal.
- `applyTrimAndResume` (142-203): guarded by `trimOperationId`.

**Findings:** none here; [recording-send](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/recording-send) and [recording-resume](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/recording-resume) cover this machine. It forwards `stop()` to MEDIA-M6/M7, which is where MEDIA-B5 and MEDIA-B6 surface.

#### MEDIA-M9. `BroadcastPlaybackController` (skimmed only; calls code uses it)
**File:** `packages/BroadcastPlayback/Sources/BroadcastPlaybackController.swift`.

**States:** `State = .idle | .starting | .playing | .stalled | .stopped` (41-47). Sub-flags: `isRejoining` (190), `isAwaitingResyncEdge` (200), `pendingUnifiedPosition` (198), `isHoldingAfterStall` (199), `hasStartedPlaying` (192).

**Transitions**
- `start` (278-284): idle → starting.
- `updatePlayback` (unified, 233-245) and `updateTimeline` (listener, 1079-1095): → playing / stalled.
- `stop` (286-316): terminal. Every async entry checks `.stopped` (445, 501, 688, 705, 881, 904, 925, 944, 1033, 1071).

**Findings:** none confirmed. `.stopped` is terminal in every path read.

#### Not machines in practice
- `ManagedAudioSession` is vestigial on macOS.

#### MEDIA-M10. Gallery item player retention
**Files:** `packages/GalleryUI/Sources/GalleryRules/GalleryPlaybackRetention.swift` (decision and resume position), `MGalleryVideoItem.swift` + `SVideoController.swift` (video, HLS and chunked), `MGalleryGIFItem.swift` (GIF), `MGalleryPhotoItem.swift` (live photo).

`GalleryPageController` calls `releaseResources()` on every item more than one page from the selected one, and entering picture-in-picture calls it on every item except the PiP one. A played item then drops its player and decoded state. A video swaps its player view for a no-op `ReleasedVideoContentView` that reports the paused position, so the controls, `status` and `bufferingStatus` (both now `Promise`s that follow the current player) stay valid and no call can reach a missing player. A GIF or live photo gets a fresh `.empty` `MediaPlayer` and a fresh `MediaPlayerView`, so the old context's teardown never touches the new view. The item keeps the thumbnail path: `request()` re-sets the preview image and the new player is transparent until its first frame.

| State | Event | Guard | Transition |
|---|---|---|---|
| Live, played | `releaseResources()` | Not shown, not PiP, not fullscreen | Save the resume position (0 within 0.5 s of the end or when invalid); video: swap in the placeholder; GIF / live photo: fresh player and view |
| Live, shown | `releaseResources()` | — | Pending release; `disappear` performs it |
| Pending release | `request()` or `appear` | — | Cancel the pending release |
| Live | `releaseResources()` | PiP or fullscreen, or never loaded / never played | Nothing |
| Released | `releaseResources()` | — | Nothing (the release runs once) |
| Released video | `request()` (neighbour) or `appear` | — | `makePlayer`, rebind status, buffering and end action, `seek(resume, play: false)`; `appear` then plays from there |
| Released GIF | `appear` | — | `seek(resume, play: true)`, or `play()` from 0 |
| Released live photo | `appear` | — | Autoplay stays done; the next manual play starts the fresh player |

`GalleryPageController`'s `NSPageController` subclass skips AppKit's template image cache (`_updateTemplateImageCache`): with one identifier per item, AppKit kept a window-sized snapshot of every page it had cached until the gallery closed (41 MB for four GIFs, 16 MB in the video run), and a layer-backed page controller with a view-controller delegate never shows those templates.

`stopLivePhoto` now acts only on a player that was used, so a distant live photo no longer seeks (and decodes) its first frame on every page change. Regression tests: scratch package `gallery-retention` (11 cases) compiling the real `GalleryPlaybackRetention.swift`. In the running app: `tools/perflab/run.sh gallery-release <label>` (`GalleryReleaseLab.swift`, [README.md](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/docs/perflab/README.md)) walks the video rows (paging, PiP, thumbnail jump, close) and the GIF rows on the user's own media; the live photo rows are not covered.


### Bugs

#### MEDIA-B1. Replaying a gallery video after it ends leaves the player stuck past the end, and `SVideoController.isPaused` is inverted
**Impact: Medium-High.** It hits every HLS and chunked gallery video of 30 s or longer that is watched to the end. On replay, HLS shows a buffering spinner that never clears; chunked shows "playing" with a frozen frame and a clock running past the duration. Only scrubbing recovers.

**Confidence:** CONFIRMED for space or the play button after the end. The variant of swiping away and back to the same item is PLAUSIBLE: it depends on the pager reusing the item.

**Status:** FIXED. `ChunkMediaPlayerV2.play()` and `togglePlayPause()` (when it turns playback on) now seek to 0 and play when the player `stoppedAtEnd`, as the FFmpeg `MediaPlayer` does; the seek's completion clears `stoppedAtEnd`. `SVideoController`'s completion listener sets `isPaused = true` when it does not loop, so the next toggle resumes instead of inverting. Regression tests: `ChunkPlayerReplayAfterEndTests` in `AudioPlayerCoreTests` (a real `ChunkMediaPlayerV2` on a generated 2 s video). The `SVideoController` part needs an account context and has no unit test.

**Evidence**
1. Both gallery players set the end action to `.action`: `HLSVideoNativeContentView.swift:151-153` and `ChunkedNativeMediaPlayer.swift:56-58`. For videos of 30 s or longer, `SVideoController` keeps it and only adds a completion listener (`SVideoController.swift:631-646`).
2. At the end, `ChunkMediaPlayerV2.updateInternalState` reaches `.action(f)`, which sets `stoppedAtEnd = true; self.pause(); f()` (`ChunkMediaPlayerV2.swift:833-853`). `pause()` sets `isPlaying = false` (941-944).
3. The listener (`SVideoController.swift:638-646`) never sets `isPaused = true`, so `isPaused` stays `false` while the player is paused. This violates J3.
4. The user presses space: `GalleryViewer.swift:429` → `MGalleryVideoItem.togglePlayerOrPause` (243-244) → `SVideoController.playOrPause` (188-196). That sets `isPaused = !false = true` and calls `togglePlayPause()` → `ChunkMediaPlayerV2.togglePlayPause` (946-954), which sets `isPlaying = true`. The play button takes the same path through `interactions.playOrPause` (586-588).
5. Neither `play()` nor `togglePlayPause()` handles `stoppedAtEnd`. Only a completed seek resets it (1039). Contrast the FFmpeg player, which restarts from 0 (`MediaPlayer.swift:478-481`). This violates J4.
6. `updateInternalState` then runs:
   - **Directly after the toggle:** the last part matches, `previousValidPartEndTime >= duration - 0.5`, so `isBuffering = false` (668-669). `effectiveRate = baseRate` (767-771), the synchronizer runs, and the status is `.playing` (810-811). The end check is skipped because `stoppedAtEnd` is true (833-834).
   - **HLS (`.parts`), about 0.5 s later:** the clock passes `lastPart.end + 0.5`, so `validParts` is empty (497-499) and `previousValidPartEndTime` is nil. That gives `isBuffering = playableDuration(0) < 1.0`, rate 0, and status `.buffering(whilePlaying: true)` forever. `HLSPlaybackController` cannot load anything past the end (`nextSegment` returns nil, 823-826). `HLSVideoNativeContentView.noteStatus` (305-308) also marks `isPlayRequested`, which can push priority downloads.
   - **Chunked (`.directReader`):** `bufferedUntilEnd` gives `isBuffering = false` (680-681), so the status stays `.playing` with an unclamped timestamp that keeps growing past the duration.
7. `SVideoController.isPaused` is now `true` while the player plays, so every later toggle stays inverted. `isPlaying()` (221-223) also misreports to PIP (`PIPVideoWindow.swift:368`).
8. Swipe variant: `MGalleryVideoItem.appear` → `controller.play(0)` → `mediaPlayer.play()` (`SVideoController.swift:170-177`), which reaches the same state.

**Minimal fix**
- In `ChunkMediaPlayerV2.play()`, `togglePlayPause()` (when turning on) and `playOrPause`-style entry points: if `stoppedAtEnd` (or the position is at least `duration - endTolerance`), call `seek(timestamp: 0, play: true)`. This matches `MediaPlayer.swift:478-481`.
- In `SVideoController`, set `isPaused = true` in the completion listener, or derive `isPaused` from `status`.

**Testability:** Good. Use `tools/tests/video-playback` (real `ChunkMediaPlayerV2`, 3-second fixtures, a pattern already used for `.loop` at `VideoPlaybackTests.swift:158`), or the `AudioPlayerCoreTests` generated-video pattern (`VideoMediaControlPlaybackTests.swift:73-90`). The test: set `actionAtEnd = .action`, play to the end, call `play()`, and assert the timestamp comes back to near 0 with `.playing`. The `SVideoController.isPaused` part needs an `AccountContextProtocol`, so it needs extraction.

#### MEDIA-B2. Pausing a track while it loads

**Fixed.** The previous implementation consulted the item's observed state. Buffering and downloading could make the item appear paused or fetching while the decoder still had a pending play action. A passcode lock, voice recording, gallery video or media key could then fail to pause playback.

`APPlayback.reduce` accepts pause whenever the phase is playing. It sends the pause to the player and publishes the new intent. The regression tests are `testPauseWhileBufferingStopsPendingPlayback` and `testPauseWhileDownloadingStopsPendingPlayback` in [audio-playback-session](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/audio-playback-session).

#### MEDIA-B3. Recorder audio buffers that arrive after `pause()` / `stop()` are still encoded and republish `.recording`
**Impact: Medium.** The voice-recording UI flips back to recording mode while the recorder is paused, with the timer running and the AU torn down. Pause is then a no-op, so the user can no longer preview, trim or resume; only send or cancel remain. A frame is also written after the encoder state was saved, which can make a later `resume` fail through the digest check in `restoreState` (PLAUSIBLE).

**Confidence:** CONFIRMED: no guard exists and the interleaving is allowed. It is an intermittent race.

**Status:** FIXED. `receive(_:)` drops sound that arrives while the context is `paused`, so it neither reaches the encoder nor republishes `.recording`. Regression tests: `AudioRecorderPausedBufferTests` and `testSoundThatArrivesAfterAPauseIsDropped` in `MediaRecorderTests`.

**Evidence**
1. The IO thread renders and then calls `queue.async { context.processAndDisposeAudioBuffer(buffer) }` (`AudioRecorder.swift:222-252`).
2. `ManagedAudioRecorder.pause()` → `queue.async { context.pause() }` (1016-1018). `pause()` sets `paused = true`, tears down the AU (566-585: `swap(nil)`, then `AudioOutputUnitStop`), saves `encoderState = oggWriter.pause()` (596), clears `recordingStateUpdateTimestamp = nil` (598), and publishes `.paused` (599).
3. Two interleavings put a buffer behind the pause block on the serial queue:
   - The IO proc rendered before the `swap(nil)` but calls `queue.async` while `pause()` is executing; `AudioOutputUnitStop` waits for the IO proc.
   - The IO proc fired between `pause()` being enqueued and its `swap`.
4. `processAndDisposeAudioBuffer` (716-803) never checks `paused`. Each call delivers 1920 bytes, a full packet, roughly every second callback. It calls `oggWriter.writeFrame` (792), and because `recordingStateUpdateTimestamp` is nil it **publishes `.recording(...)`** (796-799).
5. `ChatRecordingAudioState.status` maps that to `.recording` (`ChatRecordingState.swift:394-402`). `ChatInputRecordingView` handles it with `updatePaused(false)` and `timerView.update(running: true)` (`ChatInputRecordingView.swift:220-231`). The next pause tap calls `recorder.pause()`, and `guard !self.paused` returns with no new state (590-592), so the UI stays stuck.
6. The encoder: `TGOggOpusWriter.restoreState` refuses when `dataDigest` does not match the current data (`OpusBinding/Sources/opusenc/opusenc.m:628`). If the late frame flushed a page, `resume()` silently returns at `AudioRecorder.swift:610-612`.

**Minimal fix:** at the top of `processAndDisposeAudioBuffer`, add `guard !self.paused else { free(buffer.mData); return }`. The existing `defer free` is declared later. Alternatively, stamp buffers with a start generation and drop stale ones.

**Testability:** Moderate. `ManagedAudioRecorderContext` is internal to TelegramMedia, so `@testable import TelegramMedia` works from `AudioPlayerCoreTests`. But `start()` touches the HAL. A `tools/tests`-style extraction of `pause` and `processAndDisposeAudioBuffer`, with a fake writer and `ValuePromise`, is the clean route: call `pause()`, feed a 1920-byte buffer, and assert the state is still `.paused` with no write.

#### MEDIA-B4. `start()` publishes `.recording` before the audio unit exists; failure paths leave a "recording" state with no AU, and two of them leak the AU instance
**Impact: Low-Medium.** On a Mac with no input device, or one whose rate cannot be set, the user sees a recording UI with a running timer but nothing is captured. Send produces no media and shows no error. `pause()` / `resume` then misbehave.

**Confidence:** The code path is CONFIRMED. The trigger, a CoreAudio call failing (for example `kAudioHardwarePropertyDefaultInputDevice` returning `kAudioObjectUnknown` when no microphone exists), is PLAUSIBLE.

**Evidence**
1. `paused = false` and `.recording` are published first (`AudioRecorder.swift:429-430`).
2. Every setup step returns early with no rollback: 436-437, 442-444, 447-449, 453-455, 462-464, **467-469 (no `AudioComponentInstanceDispose`, so the AU leaks)**, 473-475, 480-482, **494-496 (leak)**, 500-502, 507-509, 515-517, 521-523, 526-528. `table[0]` at 486 also crashes if the device reports zero sample-rate ranges.
3. No input-device check happens before `state.start()` (`ChatController.swift:4607-4611`).
4. If `AudioOutputUnitStart` fails, `audioSessionAcquired` calls `self.stop()` (539-546). That sets `paused = true`, but nothing republishes `.paused`, so the UI shows `.recording`. A later `pause()` returns at `guard !self.paused` (590-592).
5. When nothing was captured, `takeData` gives a duration of 0, `data` filters it out (`ChatRecordingState.swift:424-428`), and `sendMediaWithAnalytics` drops the empty list silently (`ChatController.swift:7172-7177`).

**Minimal fix**
- Set `paused = false` and publish `.recording` only after `AudioOutputUnitStart` succeeds.
- On every failure path, dispose the AU and publish `.paused(duration:)`, or a failure the UI can show.
- Guard `audioValueCount > 0`.

**Testability:** Moderate: extract the failure-handling decision, or use the extraction harness with a stubbed CoreAudio shim. Not testable as-is without hardware.

**Status: FIXED.** `ManagedAudioRecorderContext.start()` publishes `.recording` only after the platform returned a running microphone. Otherwise it stays `paused` and publishes `.paused(duration:)`, so the UI shows a stopped timer and Pause/Resume stay consistent. Regression tests: `AudioRecorderStartFailureTests` and `AudioRecorderMicrophoneTests` in `MediaRecorderTests`.

#### MEDIA-B5. `VideoRecorderPipeline.stop()` during a pending pause discards the video message, or drops its last segment
**Impact: Medium (silent data loss).**
- **First segment:** pressing Pause and then Return or Send before the asset writer finishes sends nothing and shows no error.
- **After a resume:** the in-flight segment is silently cut from the sent video.
- **Duration limit:** the 60-second auto-submit has the same effect if the user pauses just before the limit.

**Confidence:** The path is CONFIRMED. The trigger needs Send within the `finishWriting` window, which is tens to hundreds of ms.

**Status: FIXED.** The old pipeline decided on the recorded length before the pending segment was counted. In `VideoMessageMachine` a `stop` while `pausing` only moves to `stopping`; the pending `ended` then finishes, or drops a recording under 0.5 s. `resume` is refused until the pause ends. Regression tests: `VideoMessageMachineTests` (`testStopWhileAPauseIsPendingKeepsTheLastSegment`, `testPauseAndResumeJoinEverySegment`).

#### MEDIA-B6. `pause()` or `stop()` while the movie recorder is still preparing is a silent no-op; the pipeline never pauses, and a stop after a resume never finishes
**Impact: Medium-Low.**
- **Pause:** the UI stays in recording mode (`isPaused` is true internally, so there are no samples and the timer freezes). Pause and resume become dead, and Send of a first segment discards it.
- **Stop:** after "record more", Return or Send in the window leaves `status == .stoppingRecording` forever. `data` never emits, so the earlier segments are never sent while the UI closes.

**Confidence:** The path is CONFIRMED. The window is narrow: the duration of `prepareToRecord` on a LOW-priority global queue.

**Status: FIXED.** `VideoMessageMachine` keeps the end of a segment until the writer reports `prepared`, and drops a segment without frames. A pause while the first segment prepares is ignored, because nothing has been recorded yet. Regression test: `VideoMessageMachineTests.testPausesAndStopsWaitForTheWriter`.

#### MEDIA-B7. PIP is never resumed after the gallery closes: the condition in `playPipIfNeeded` is inverted
**Status:** FIXED. `playPipIfNeeded` resumes when `shouldResumePip(forcePaused:isPlaying:)` holds, which is `forcePaused && !isPlaying`. Regression tests: `PipResumeTests` in `GalleryRulesTests`.

**Impact: Low-Medium (UX).** Opening a video in the gallery pauses a playing PIP video. Closing the gallery should resume it but does not. `forcePaused` also stays set.

**Confidence:** CONFIRMED.

**Evidence**
1. `MGalleryVideoItem.appear` and `MGalleryExternalVideoItem.appear` call `pausepip()` (`MGalleryVideoItem.swift:105`; `MGalleryExternalVideoItem.swift:319`).
2. `pausepip` runs `if control.isPlaying() { control.pause(); forcePaused = true }` (`PIPVideoWindow.swift:365-372`). The only `PictureInPictureControl` is `SVideoController`, whose `pause()` sets `isPaused = true` (198-202), so `isPlaying()` (221-223) now returns false.
3. On gallery close, `GalleryViewer.swift:1773` / `1787` call `playPipIfNeeded()`. That requires `window.forcePaused && window.control.isPlaying()` (`PIPVideoWindow.swift:375-380`), which is false after step 2, so `play()` never runs.

**Minimal fix:** change the condition to `window.forcePaused && !window.control.isPlaying()`.

**Testability:** Moderate. The logic is in free functions over a fileprivate global `window`. Either extract a pure `shouldResumePip(forcePaused:isPlaying:)`, or use a `tools/tests` extraction with a fake `PictureInPictureControl`.

#### MEDIA-B8. FFmpeg `MediaPlayer` seek during an in-flight seek orphans the previous seek's subscription and frame-source thread (differs from iOS)
**Impact: Low.** Scrubbing the inline audio player or a non-chunked gallery video (`onChange` fires during the drag, `audio.playerbar.loom`) starts a new `FFMpegMediaFrameSource` and thread for each seek. The old seek's semaphore is never signalled. For streamable resources, the old thread stays blocked in `semaphore.wait()` while its own range fetch runs (`FFMpegMediaFrameSourceContext.swift:100-113, 250-269`). That wastes bandwidth and threads competing with the seek that matters. The old result is dropped because the old source holds itself weakly (`FFMpegMediaFrameSource.swift:272-275`).

**Confidence:** The divergence is CONFIRMED. The resource cost is PLAUSIBLE.

**Evidence**
1. macOS `MediaPlayer.swift:238-245`: in the `.seeking` → new-timestamp branch, only `seekState = seekStateValue` runs. `previousDisposable` is never disposed.
2. iOS `submodules/telegram-ios/submodules/MediaPlayer/Sources/MediaPlayer.swift:288-294` calls `previousDisposable.dispose()`.
3. The state is overwritten at 300.
4. The same leak exists in `toggleSoundEnabled` (513-516) and `continuePlayingWithoutSound` (548-552), which set `.empty` from `.seeking` without disposing.
5. The disposable is the only thing that signals the frame source's `currentSemaphore` (`FFMpegMediaFrameSource.swift:261-265`).

**Minimal fix:** call `previousDisposable.dispose()` in the else-branch at 242-244, and dispose the seeking disposable before `self.state = .empty` at 514 and 550.

**Testability:** Low as-is: `MediaPlayerContext` is private and needs Postbox and FFmpeg. It is feasible with a `tools/tests` extraction and a fake `FFMpegMediaFrameSource` that counts disposals.

**Status: FIXED**, matching iOS. A seek to a new timestamp disposes the in-flight seek's disposable. `toggleSoundEnabled` and `continuePlayingWithoutSound` dispose it before they reset `.seeking` to `.empty` and seek again, so the old frame source's semaphore is signalled and its thread and range fetch end. Regression tests: [ffmpeg-player-seek](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/ffmpeg-player-seek) ([ffmpeg-player-seek tests](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/ffmpeg-player-seek/run.py)). It compiles the real `seek`, `toggleSoundEnabled` and `continuePlayingWithoutSound` against a fake frame source that counts disposals; three of its four tests fail on the old code.


### Checked and not reported
- **HLS seek during a retry wait:** the retry is not cut short. This is deliberate (telegram-ios `docs/native-hls-player.md:98`).
- **`HLSPlaybackController.handleFailure` overwriting `retryTimer`:** benign, because the replaced `ConnectedTimer` is cancelled in its `deinit`.
- **`VideoRecorderPipeline` resume before `didFinishRecording`:** this would append the wrong `currentURL`, but the UI only enables resume after `.paused(info)` (`ChatInputRecordingView.swift:1075-1098`), so it is not reachable.
- **`MediaPlayer` `audioPaused`:** this callback (self-pause on session loss) is never invoked on macOS, so it cannot desynchronise `APController`.

## Payload and image caches

Scope: `packages/ChatMessageContent/Sources/EmojiAnimations`, the clipped-avatar cache in [AvatarUI](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/packages/AvatarUI).

### Dice and emoji payload retention

`DiceCache.swift` keeps animated-emoji metadata, dice/effect file catalogs and background downloads warm. Catalog promises contain only symbols and files. `EmojiPayloadData.swift` starts fresh MediaBox status observations and fetches for each requested pack, combines resource descriptors, then reads payloads through `MediaResourceData.read()`. Neither catalog promises nor `combineLatest` retain payload arrays. Original file ordering and public tuple types are preserved; cold reads are asynchronous on the resource queue. `interactiveSymbolData(..., synchronous: true)` delivers a pack whose payloads are all in RAM on the calling thread, and drops the identical first resource-queue emission that follows. `ensureLoaded()` and `cleanup()` guard their flags with a lock, so the main thread never waits on the resource queue to read the catalogs.

`DicePayloadCache.swift` retains at most 4 MiB / 256 payloads, evicts least-recently-used entries and expires entries after 60 seconds idle (a 5-second sweep). Oversized payloads are delivered without caching. Consumers can retain their own delivered arrays beyond this cache budget. A generation prevents a read already in flight from restoring cache entries after a purge.

| State | Event | Transition |
|---|---|---|
| Uninitialized | Animated metadata or payload API accessed | Start catalog subscriptions and background downloads without reading payloads |
| Catalog available, every payload cached | Synchronous consumer subscribes | Deliver the cached pack on the calling thread, then continue with the live stream and skip its identical first emission |
| Catalog available | Consumer subscribes | Observe current MediaBox descriptors and fetch requested files; deliver metadata and available payloads in pack order |
| Requested resource incomplete | Download completes | Read through MediaBox and deliver the updated payload array |
| Cached | Consumer reads / byte budget exceeded / idle timeout reached | Refresh last use / evict least recently used / remove expired bytes; run the sweep timer only while populated |
| Disk resource removed and RAM entry expired | A new consumer subscribes | Fresh MediaBox status and fetch restore the resource before delivery |
| Active request | Subscriber disposes or catalog changes | Dispose previous resource observations and fetches |
| Any | `cleanup()` or deinit | Serialize on the resource queue, stop subscriptions and requests, clear bytes and timers, and suppress teardown payload emissions |

Tests: `swift test --package-path packages/ChatMessageContent --filter EmojiAnimationsTests`. On Linux, `TELEGRAM_ENGINE` adds the configuration and sticker pack tests ([README](../tools/engine/README.md#stage)). Without it only the three caches are built and tested.

### Clipped-avatar cache retention

`AvatarContentView.swift` shares clipped images between `AvatarContentLayer` callers through `LoomScopedImageCache`. The cache owns only clipped images; its identity lookup holds weak references to the source and clip, and verifies both on a hit. Pixel storage is charged as `bytesPerRow * height`, with a 200-entry / 2 MiB limit, 60-second idle timeout and 10-second sweep interval. Evicting a cache entry does not clear an image still displayed by a view or layer.

| State | Event | Transition |
|---|---|---|
| Missing or evicted | Clip requested | Render, record weak identities and insert within the byte/count limits |
| Cached | Matching source, geometry, scale and clip requested | Return the cached clip and refresh its last-use time |
| Cached | Idle timeout reached | The next sweep releases cache ownership; the sweep timer stops when empty |
| Cached | App reports warning or critical memory pressure | `MemoryPressureMonitor` calls `purgeAvatarClipImageCache()`, clearing the clip cache and its identity table |
| Any | A weak identity no longer matches | Treat as a miss, including source-address reuse and hash collisions |

Archived [avatar-clip-cache tests](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/avatar-clip-cache/run.py).

### Memory shortages (`PlatformMemoryPressure`)

`Platform.current.memoryPressure` reports a warning or critical level to `MemoryPressureMonitor`, `DocumentMemoryPressure` and the widget feeds. `MacMemoryPressure` passes on every event of a `DispatchSource`. `LinuxMemoryPressure` listens to the `LowMemoryWarning` signal of the `MemoryMonitor` portal (50–254 warning, 255 critical) and reads the `avg10` stalls of `/proc/pressure/memory` and of the app's control group every 10 s (`some` at 5 % warning, `full` at 5 % critical). Stalls of the whole system count only while at most half of the memory is available. `WindowsMemoryPressure` reads the status at the low-memory notification and every 10 s: low physical memory or less than 10 % of the commit limit left is a warning, less than 5 % is critical. On Linux and Windows each observer has a `PlatformMemoryShortages`, so that one long shortage does not empty the caches again and again:

| State | Event | Guard | Transition |
|---|---|---|---|
| Calm | A level is read | — | Report it; the shortage starts |
| Shortage | A level is read | Above the reported level | Report it |
| Shortage | A level is read | Not above the reported level | Report nothing; the calm time starts over |
| Shortage | Enough memory is read, or a portal warning was handled | — | The calm time starts unless it runs already |
| Shortage | A level is read | 60 s of calm have passed | Report it as a new shortage |
| Any | Missing or malformed files or status | — | No change |
| Any | Another level while a report waits for the observer's queue | — | Deliver one report with the worse level |
| Any | Observation cancelled or released | — | Stop the sources; a report on its way is dropped |

The app on Linux and Windows gets its D-Bus and Win32 hosts from Loom's desktop shell. Regression: `PlatformMemoryPressureTests`, `LinuxMemoryPressureTests`, `WindowsMemoryPressureTests`, `MacMemoryPressureTests`.

### Time zone while the app runs (`LinuxTimeZone`)

On Linux, Foundation and the C library read the zone of the system once: without a refresh, `TimeZone.current`, `Calendar.current`, new `DateFormatter`s and `localtime_r` keep the zone of the launch, and nothing posts `NSSystemTimeZoneDidChange`, which `ChatDateId`, `FormatterCache` and `AppearanceGlobal` wait for. `LinuxTimeZone.system()` follows `/etc/localtime` (a link, as `timedatectl` writes it, or a file) through `PlatformRegularFiles.observeDirectory` on its folder, and through the `Timezone` property of `org.freedesktop.timedate1` when the host hands in a `LinuxTimeZoneBus`. It stays out when `TZ` is set, because Foundation and the C library follow `TZ` then.

| State | Event | Guard | Transition |
|---|---|---|---|
| Following | A change in the folder of the zone file, a `Timezone` change or a new owner of the bus name | — | Wait 0.25 s; a new event restarts the wait |
| Waiting | The wait is over | The zone file differs from the last one seen (link target, resolved path, time, size, inode) | Remember it; on the main queue call `NSTimeZone.resetSystemTimeZone()` and `tzset()`, then post `NSSystemTimeZoneDidChange` |
| Waiting | The wait is over | The zone file is the same | Do nothing |
| Any | `stop()` or release | — | Cancel the sources and the wait; a refresh on its way is dropped |

Regression: `LinuxTimeZoneTests`.

### Unused-app release (`MemoryPressureMonitor`)

`MemoryPressureMonitor` in `TelegramContext` holds the rules for every platform. `MemoryWiring.swift` in `AppWiring` passes the functions that release what the packages of both apps hold, and `Telegram-Mac/utils/MemoryPressureMonitor.swift` adds those of `StoriesUI`, `ModelPreviewUI` and `AIAssistantUI`, which only the Mac app links. The monitor owns two timers. The 20-second allocator trim is armed by `didResignActive` and cancelled by `didBecomeActive`. The 3-minute unused release runs only while the app is unused: inactive and with no main-capable window visible on screen (hidden, minimized, closed or fully covered; on the Mac status-item and panel windows do not count). It is re-evaluated on activation, hide/unhide, app and window occlusion changes, miniaturize and window close, and at creation, so an app launched hidden is covered too. The release drops only what nothing on screen holds, so showing the app again needs no reload: `LoomScopedImageCache.removeUnusedFromAll()` turns unheld images that qualify for purgeable storage into volatile entries and drops the rest (small emoji, sample-buffer entries, caches without volatile storage), keeping every image a view or layer retains; `UniqueGiftPatternGlyphs` and `ModelPreviewStore` drop entries that visible views keep their own references to; `AIAssistantChats.releaseUnused()` releases AI chat contents that nothing shows or uses (see Assistant chat contents); and `Postbox.clearCaches()` (every active account, inside a Postbox transaction, as iOS does on every backgrounding) drops decoded table rows that views already copied. One release per unused period.

| State | Event | Guard | Transition |
|---|---|---|---|
| In use | App resigns active | — | Arm the trim (20 s); re-evaluate unused |
| Any | Activation, hide/unhide, occlusion, miniaturize, close | Inactive and no main window on screen | Arm the unused release (3 min) unless armed or already released in this period |
| Unused, armed | Any of the above | App active or a main window on screen | Cancel the release; clear the released flag |
| Unused, armed | Release timer fires | Still unused | Release unused caches, trim the allocator 1 s later; mark released |
| Any | Memory pressure warning or critical | — | Release idle AI chat contents; purge every image cache, the clip, gift and 3D caches, `URLCache`, Postbox table caches; trim the allocator |
| Any | Monitor deinit | — | Invalidate both timers; a pending trim log is skipped |

Regression: `MemoryPressureMonitorTests` (TelegramContext, with a clock of its own). Release actions: `ScopedImageCacheTests` (Loom, LoomUITests), `ModelPreviewSnapshotCacheTests` (ModelPreviewUI), `UniqueGiftCacheTests` (UniqueGiftRenderer).

### 3D preview and gift glyph caches

`ModelPreviewStore` keeps at most 32 decoded models within 256 MiB and at most 48 snapshots within 24 MiB, each snapshot charged its backing bytes (`bytesPerRow * height` of the rendered `CGImage`; a 300×200 bubble at 2× is 0.94 MiB). `purge()` empties both. `UniqueGiftGlyph` keeps only the 8-bit mask; the BGRA template is built from the mask on first access (under a lock, once) and kept with the glyph. `UniqueGiftGlyphCache` holds at most 64 glyphs, least recently used first out, and drops glyphs unused for 10 minutes with a 60-second sweep that runs only while the cache is populated.

| State | Event | Transition |
|---|---|---|
| Glyph mask only | Live pattern or QR studio asks for `template` | Build the template from the mask once and keep it |
| Glyph cached | Read | Refresh last use and LRU order |
| Glyph cached | Unused 10 min / 65th glyph inserted / memory pressure or unused release | Drop the cache's reference; views keep theirs |
| Snapshot cached | Snapshot bytes exceed 24 MiB | `NSCache` evicts older snapshots |

### Inline emoji files, wallet card masks and file-extension icons

`InlineStickersContext` (one per account) keeps a file context per custom-emoji id while any layer subscribes. Subscriptions run on the main queue (`runOn`), and a disposal from another thread hops to main, so the bookkeeping is main-only. A context whose last subscriber leaves, or whose load finishes with none, joins an unused FIFO; past 2048 unused contexts the oldest without subscribers are dropped and the next show resolves the file again. Unsubscribing removes the subscriber from the context it joined, and a load that finishes after its context was replaced does not overwrite the newer one. `extensionImage(fileExtension:)` keeps at most 64 icons and redraws an icon cached at another backing scale.

| State | Event | Transition |
|---|---|---|
| Emoji context subscribed | Last subscriber leaves | Cancel an unfinished load (state back to inited); mark unused |
| Emoji context unused | A layer subscribes again | Leave the unused FIFO; deliver the cached file at once |
| Emoji context unused | More than 2048 unused | Drop the oldest unused contexts that still have no subscribers |
| Mask pair cached | Same size requested | Return both images if both are present and match the pixel side; otherwise render again |
| Mask pair cached | Over 8 images or 24 MiB / idle 2 min / unused release | Evict; cards keep the masks they installed |
| Extension icon cached | 65th distinct suffix | Clear the icon cache, then cache the new icon |

### Emoji, sticker and GIF panels: data release while hidden (`EmojiesDataLifecycle`)

An `EntertainmentViewController` lives as long as its host: one per account (built on the first chat open and preloaded on every chat open), the image editor's cached one, one per story viewer. Each of its panels, `EmojiesController`, `StickersPanelController` and `GifKeyboardController` (`packages/EntertainmentUI`), owns an `EmojiesDataLifecycle` driven by its own `viewWillAppear`/`viewWillDisappear` and by its host's: while the `EntertainmentViewController` is on screen (popover or the persistent trailing sidebar, across chat switches) no panel of it is released, the hidden tabs included, so a tab switch never finds an empty panel; the timers start when the host hides (`hostWillAppear`/`hostWillDisappear`; hosts that never call them, such as the standalone pickers, behave as before). 5 minutes after the panel was hidden it disposes its data subscriptions and clears its state and table rows; it rebuilds offscreen on the next chat open or when shown. Row views drop their sticker layers and GIF cells before the rows are removed, because `NSTableView` keeps removed row views in its reuse queue (7 of 7 stayed alive in an AppKit check). `ready` is never set back to false: `EntertainmentViewController` binds `ready` once to the selected section's `ready` at load and popovers wait on it; a tab switch waits for the target section's `ready` before the panel's pager slides to it (`on pick`), so a released panel presents at once and fills when its data arrives. Hosts that never forward appearance (the avatar constructor's embedded pickers) never arm the timer.

- **Emoji**: releases the installed custom-emoji Postbox view, featured emoji packs (subscribed only while on stage), sections and row layers; keeps search, selection and the last-used pack, which is scrolled to after a rebuild.
- **Stickers**: releases the windowed `itemCollectionsView` of installed packs (100 items at the top, up to about 900 after scrolling), the featured sticker packs, entries, search results and both tables' rows. One `featuredStickerPacks()` subscription (`PanelFeaturedPacks` in `PanelDataRelease.swift`) feeds both the pipeline and `hasUnreadFeatured` (the Featured tab's unread dot). The pipeline starts it and the release stops it, so nothing observes featured packs while released, and a rebuild reads the current unread state before its first transition. Keeps the search query and category, and the scroll position: the top visible pack and the offset into it become `StickerPacksScrollState.restore`, which rebuilds the Postbox view around that pack (as a click in the packs bar does), scrolls there without animation and centres the packs bar on it. At the top it rebuilds like the initial load, without the insert animation. A rebuild clears the previous entries on `prepareQueue` before it starts, so a transition computed for the old pipeline cannot become the diff base. The "choosing a sticker" activity is sent only while the panel itself is visible, and never for a scroll a transition caused (the rebuild restore, merges): clip-view scrolls report one main-queue turn later, so each transition counts as suppressing until a block it queues after its merge runs. Before, an offscreen rebuild on chat open could send the activity to the chat just opened.
- **GIFs**: releases the recent-GIFs Postbox view, the animated-emoji tab pack, trending, recommended and search results, requests in flight and both tables. Keeps the selected tab and the search query; a rebuild loads trending (as the first load does), the selected recommended tab and the query again. `hasData` holds transitions until recent GIFs and tabs arrive, so no empty frame is shown. The top visible GIF row and its offset are restored with the first transition that has the current tab's or search's content, if that row is still there; a tab or search change, `scrollup` (tapping the selected tab) or a user scroll (the offset moved away from where the last transition left it) cancels the restore. The next page loads only on a scroll while the panel is visible, never from an offscreen restore.

Chat open (`EntertainmentViewController.prepareForPresentation`) prepares only the selected section; the host's `viewDidAppear` prepares the other loaded sections that were released while it was hidden. A prepared panel that is not shown is released again 5 minutes after the host hides.

| State | Event | Guard | Transition |
|---|---|---|---|
| Live, shown | `viewWillDisappear` | Host hidden | Arm the release (5 min) |
| Live, shown or hidden | `viewWillDisappear`, prepare | Host on screen | Not armed |
| Live, hidden | Host hides | — | Arm the release (5 min) |
| Live, hidden, armed | `viewWillAppear` or the host appears | — | Cancel the release |
| Live, hidden, armed | Timer fires | Panel and host hidden | Record the scroll anchor; dispose data and transition subscriptions and stop featured packs; cancel searches; clear state and rows; `ready` untouched |
| Released | `viewWillAppear` (popover, sidebar, tab switch) | — | Restart the pipeline; restore the anchor with the first transition that has content |
| Released | Chat open (selected section) or host shown (other sections) | Panel hidden | Rebuild offscreen; re-arm the release unless the host is on screen |
| Rebuilding | Timer fires before the first transition | Hidden | Release again; work queued for after the rebuild is dropped |
| Any | Deinit | — | Invalidate the lifecycle, dispose subscriptions |

Code: `packages/EntertainmentUI/Sources/PickerLifecycle` needs only LoomCore and builds on Linux and Windows. It holds `EmojiesDataLifecycle`, the callbacks of the panel's tabs during a swipe (`EntertainmentSectionsLifecycle`), the loading plan of the emoji catalog (`PanelCatalogLoading`), and where a pack tab scrolls and when a scroll sends the activity (`StickerViewport`). The documents `entertainment.picker.data-lifecycle`, `entertainment.pager.lifecycle`, `entertainment.picker.loading` and `entertainment.stickers.viewport` decide; `PickerLifecycleHost.swift` hands them over on the Mac.

Tests: `LOOM_PORTABLE=1 swift test --package-path packages/EntertainmentUI --filter PickerLifecycleTests` on a Mac, `tools/test-linux-parsers PickerLifecycleTests` on Linux and Windows. They run these four documents: release after 5 minutes hidden, none while the panel or its host is on screen, callbacks after the first transition of a rebuild, no activity offscreen or from transition scrolls, and the tab callbacks of finished, interrupted and hidden swipes.

### Story viewer image cache

`packages/StoriesUI/Sources/StoriesUI/StoryImageCache.swift` keeps story-sized images (story photos, video first frames, the live-stream backdrop) out of TelegramTheme's `photosCache` and `photoThumbsCache`, where one 5–8 MB story image evicted several chat photos. Its `LoomScopedImageCache` holds at most 8 entries within 20 MiB, goes volatile after 30 s unused and drops entries after 60 s. Low-quality and full-quality results use separate keys; storing the full one drops the low one. Each story viewer takes a `StoryImageCacheLease`.

| State | Event | Transition |
|---|---|---|
| Viewer open | Story shown or paged back | Look up full, then low quality; a hit paints synchronously as before |
| Leases > 0 | Viewer `close()` or deinit | End the lease once; the last lease empties the cache |
| Any | Memory pressure warning or critical | `MemoryPressureMonitor` calls `purgeStoryImageCache()` |

### Image decode client cache under memory pressure

`ImageDecodeClient` keeps up to 64 MiB / 128 decoded results for 120 s. On a memory pressure warning or critical event `MemoryPressureMonitor` calls `ImageDecodeClient.shared.purgeCache()`, which removes every entry through `ImageDecodeCache.removeAll()` (each removal reaches `onRemove`, so the identity index empties too). The next draw decodes again. `ImageDecodeCachePurgeTests`: 62.4 MB held → 0 in 1.7 ms; the next draw is a service call.

## Chat screen and chat list

Scope: `packages/ChatUI`, `packages/ChatHistoryModel`, `packages/ChatModeTypes`, `packages/InputView`, `packages/ChatListUI`.
Abbreviations:

- `CC` = `packages/ChatUI/Sources/ChatUI/ChatController.swift`
- `CI` = `packages/ChatCore/Sources/ChatCore/ChatInterfaceInteraction.swift`
- `CPIS` = `packages/ChatCore/Sources/ChatCore/ChatPresentationInterfaceState.swift`
- `CIS` = `packages/ChatHistoryModel/Sources/ChatHistoryModel/ChatInterfaceState.swift`
- `CLC` = `packages/ChatListUI/Sources/ChatListUI/ChatListController.swift`
- `PLC` = `packages/ChatListUI/Sources/ChatListUI/PeersListController.swift`

Several machines in this area have already been hardened (deferred-send revisions, media-edit session ids,
`messageFocusRequestId`, AI-rewrite request ids, paid-price recheck). The bugs below are the ones still reachable
after those guards.


### Machines

#### CHAT-M1. Composer mode (ChatInterfaceState + derived `ChatPresentationInterfaceState.state`)

Files: `CIS` (stored state and reducers), `CPIS:619-945` (`state` derivation), `CPIS:1011-1048` (`abilityToSend`, `effectiveInput`),
`packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputAccessoryLoom.swift:59` (`ChatInputAccessoryResolver.keys`, which panel is shown).

The stored part is a bag of independent fields: `editState: ChatEditState?`, `replyMessageId` + `replyMessage`,
`forwardMessageIds` + `forwardMessages` + `hideSendersName`/`hideCaptions`/`tempSenderName`, `suggestPost: ChannelSuggestPost?`
(`mode: .new | .suggest(id) | .edit(id)`), `inputState`, `messageEffect`. `ChatState` is derived from them with a fixed
priority (`CPIS:619-945`):

`selectionState != nil` → `.selecting`; else bot start → `.botStart`; `recordingState != nil` → `.recording`;
`editState != nil` → `.editing`; `themeEditing` / preview → `.block`; frozen → `.frozen`; restrictions → `.restricted`/`.action`;
else `.normal`.

States (effective): Normal, Normal+Reply, Normal+Forward, Normal+SuggestNew, Editing, Editing+SuggestEdit (suggest-post
edit or "suggest changes"), Recording, Selecting, Blocked/Restricted variants.

Invariants that the code relies on:

- I1 `editState != nil` ⇒ `inputState` is frozen (draft preserved); typing goes to `editState.inputState`
  (`CIS:556-558`, `withUpdatedInputState` ignores `inputState` while editing).
- I2 `suggestPost.mode ∈ {.edit(id), .suggest(id)}` ⇒ `editState?.message.id == id`. The two are created together
  (`CC:6378-6386`) and the suggest panel's dismiss clears both (`ChatInputAccessoryLoom.swift:474-478`). **Violated by CHAT-B3.**
- I3 `forwardMessageIds.isEmpty` ⇒ `hideSendersName == false && hideCaptions == false` (`CIS:589` enforces it in
  `withUpdatedForwardMessageIds`). **Violated by CHAT-B5** (`withoutForwardMessages`, `CIS:598-600`).
- I4 `forwardMessages` mirrors `forwardMessageIds` (loaded asynchronously by `CC:12736-12745`). Transiently false after
  `withoutForwardMessages()` because that reducer keeps `forwardMessages` (`CIS:599`); the panel guards with
  `!forwardMessages.isEmpty && !forwardMessageIds.isEmpty` (`ChatInputAccessoryLoom.swift:503`), but `slowModeMultipleLocked`
  (`CPIS:974-996`) and the paid-stars count (`ChatInputView.swift:2265`) read the stale array until the loader re-emits.
- I5 All composer fields are scoped to `chatLocation` (peer + thread): they are persisted per `(peerId, threadId)`
  (`CI:1632-1666`), loaded when the chat opens (`CC:8974-8993`, `take(1)`) and read again as in the draft table below. **Violated by CHAT-B2.**
- I6 `state == .editing` ⇒ the send path edits instead of sending, except when I2's suggest mode is set (`CC:5136-5151`).

Transition table:

| Event | From | To | Code |
|---|---|---|---|
| Reply to message | any | +reply (replyMessage loaded async, guarded by subject) | `CC:4496-4533` |
| Dismiss reply panel | +reply | −reply, `dismissedForceReplyId` set | `ChatInputAccessoryLoom.swift:466-468` |
| Esc with empty text and reply | +reply | −reply | `CC:11359-11363` |
| Begin edit (menu, row action, "Suggest changes") | Normal | Editing (+SuggestEdit if message has `suggestPostAttribute`) | `CC:6367-6434`, `CI:1613-1614` |
| Begin edit while editing with changed text | Editing(A) | confirm → Editing(B) | `CC:6423-6432` |
| Cancel edit (Esc / panel X / `beginEditingMessage(nil)`) | Editing | Normal (reply/forward/**suggestPost** kept) | `CC:11343-11345`, `CI:1169-1201`, `CIS:576-577` |
| Dismiss suggest panel | SuggestX | Normal, `editState` cleared too | `ChatInputAccessoryLoom.swift:474-478` |
| Forward into chat | any | +forward (`hideSendersName` kept if ids non-empty) | `CI:1258-1263`, `CI:1868-1871`, `CIS:588-589` |
| Dismiss forward panel / "forward to another chat" | +forward | ids `[]`, hide flags and `forwardMessages` kept | `ChatInputAccessoryLoom.swift:464-466`, `:652-654`, `CIS:598-600` |
| Send of the field's text or the forward succeeded (next history transaction) | Normal/Editing | Normal, clears input/reply/forward/effect/suggest/edit | `CC:4761-4801` |
| Send without the field's text (voice, file, poll, location, bot command, inline result) | Normal/Editing | text, forward and an edit with text kept, and a new offer with the text unless the send took it (photos, polls, location); reply/effect, an empty edit and a suggested edit cleared; a stored step is not replaced | `ChatController+SendingActions.swift` |
| Edit submitted (immediate path) | Editing | Normal | `CC:4914-4936` |
| Start recording | Normal | Recording (after async permission + 0.1 s) | `CC:4547-4747` |
| Enter selection | Normal | Selecting | `CC:13254-13256` |
| Location change (topic switch) | any | **same composer state under new location** | `CC:8577-8636`, `CPIS:1767` |

The stored draft can also change on another device. `DraftSaves` answers one question for writing and reading: does the field (text,
formatting, reply, new suggested post) differ from the draft that was last loaded, stored or taken. It also remembers that the field
holds a draft taken from another device while the chat is open (`isTaken`), unless this Mac stored
the same text last; loading a draft or any change of the field resets that.

| Event | Field equals the last draft | Field differs, or a message left this chat after the last save |
|---|---|---|
| Window becomes active, page returns on screen | Read the stored draft and show it, write nothing | Active window: store the field. Page: keep the field |
| Window loses focus, chat closes, topic switch, quit | Store the local part (scroll, pins, forward), keep the stored draft | Store the field |
| Stored draft was cleared on another device | `isTaken`, or a reply without text: empty the field. Any other text, also in an open send window: keep it and store it again on that activation | As in the rows above |
| Stored draft arrives during an edit, forward, send, open send window or in another topic | Not taken, read again on the next activation | Not taken |

#### CHAT-M2. Send gate and post-send cleanup (implicit lock)

Files: `CC:4990-5372` (send), `CC:4752-4801` (after-send), [TransactionHandler.swift](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/LoomNative/Sources/LoomNative/Motion/TransactionHandler.swift),
`packages/ChatCore/Sources/ChatCore/ChatDeferredSendAction.swift`, `CI:138-157`.

States: Idle (`nextTransaction.handler == nil`, no forward prep), Preparing-forward (`composerForwardPreparation.isPending`),
Awaiting-transaction (`nextTransaction.isExutable`), AI-rewriting (`alwaysUseAIRequestId != nil`, `CC:5378-5495`).

Invariants: a send is accepted only from Idle (`CC:5119`, `CC:5397`); every deferred confirmation (schedule picker,
paid-stars alert, AI rewrite, forward fetch) re-validates with `ChatDeferredSendAction.takeIfCurrent`, whose revision is
bumped whenever any send-relevant field changes (`CI:396-398`, `chatHasSameDeferredSendState`).

Transitions: send → `nextTransaction.set(afterSentTransition)` (`CC:5193`, or immediately for scheduled `CC:5191`) →
next history transaction executes it (`CC:10663`) or `emptyHandler` does (`CC:5165`) → Idle.
A bot command first clears a typed `/` command, and an inline result clears its query. A shared contact and the auto-delete
timer store no step. A sticker runs a stored step first. Sent now, it also sends a waiting forward and the text, unless an edit
is open: then it goes alone and the forward stays. Scheduled, it runs its step at once and sends neither.

No reachable defect found here beyond notes: `TransactionHandler.execute()` runs the handler while holding a non-reentrant
`OSSpinLock`, so any synchronous `set(handler:)` from inside `afterSentTransition`'s observers would deadlock (not
observed); the after-send cleanup applies to whatever the composer contains when the transaction arrives, not to the
snapshot that was sent (window of one runloop turn, not worth a fix on its own).

#### CHAT-M3. Edit submission lifecycle

Files: `ChatInterfaceState.swift` (`EditStateLoading: none | loading | progress(Float)`), `ChatController+SendingActions.swift`
(`editMessage`, `submitEdit`), `RichTextEditorSession.swift` (`deliver`), `RefusedEdits.swift`, `ChatInterfaceInteraction.swift`
(`beginEditingMessage`, `cancelEditing`).

States: NotEditing → Editing(none) → NotEditing (submitted or cancelled) → Editing again (refused). [scheduled edit] Editing(none)
→ Editing(loading/progress) → NotEditing (completed) or Editing(none) (error/cancel).

Invariants: a change without a date goes through `submitEdit`, from the message field and from the article editor. Until the server
has answered, the message shows the change and `RefusedEdits` keeps it on disk, with its article if it has one. Starting an edit,
even on the same message, assigns a fresh UUID to `editSessionId`. Changing the edit session resets the link preview request,
media replacement and deferred actions. A scheduled edit's callbacks apply only while `isCurrentMediaEditSubmission(id)`
and the edited message id is unchanged.

Transitions: send in Editing → `submitEdit` (`pendingUpdateMessageManager.add`) if anything differs from the message, then
`beginEditingMessage(nil)`; refused → reopen the field or editor that sent the change. A plain paragraph from the article
editor goes back to that editor so that retrying keeps literal Markdown. A field edit still goes through the field's Markdown
parser if the stored message has since become an article. A paste that needs to load a message checks the chat and the
original field edit before opening the editor. A preview is reused only while its link still matches and the chat allows previews.

Recovery offers a submitted change before any unfinished drafts for the same message. If two windows share the same text,
moving the caret does not create a second draft. A change in either window splits the drafts. Cancelling or sending a shared
draft in one window removes its saved copy. A loaded link preview neither splits a draft nor saves it again. Continuing a
refused article and closing it without submitting also creates a separate draft, so a later submission in another window
cannot overwrite it.

Scheduled field edit → `requestEditMessage` with progress; Cancel in loading → disposes and goes back to Editing(none); Cancel in none →
Normal (ask before discarding a media replacement or a nonempty draft with changes, including a different link preview).
An article that the engine leaves out because the message has a link preview
counts as refused. A refused change is compared with the message as it is stored, and an article editor that closes without an
answer puts it back. A refused article whose message is gone is dropped; an article editor that was opened for an ordinary edit
stays open when its message is deleted. A scheduled message goes from the article editor to the server directly, with its time and
repeat period.

#### CHAT-M4. Slow-mode lock

Files: `packages/TelegramUtils/Sources/TelegramUtils/SlowMode.swift`, `ChatHeaderInputs.swift` (`applyingLimits`, sending ids and
cached data), `CC:12701-12719` (countdown timer), `CPIS:974-1037` (`slowModeMultipleLocked`,
`slowModeErrorText`, `abilityToSend`).

State: `slowMode: SlowMode?` = `nil` (slow mode off or user is admin) or `{validUntil, timeout, sendingIds}`.
Locked iff `timeout != nil || !sendingIds.isEmpty` (`SlowMode.swift` `hasLocked`), or `slowModeMultipleLocked`.

Invariants: `sendingIds` ⊆ pending messages **of this chat**; `timeout == max(0, validUntil - now)` while `validUntil > now`,
else `nil` (covered by `ChatSlowModeExpiryTests`).

Transitions: cached data or unsent messages change → `applyingLimits` sets or clears `validUntil`, `timeout` and `sendingIds`; every presentation change with
`validUntil > now` restarts a 0.2 s ticker that recomputes `timeout` (`CC:12701-12711`), else clears it
(`CC:12712-12718`). Locked + send/record/attach →
tooltip and `focusMessageId(sendingIds.last)` (`CC:5356-5363`, `CC:4561-4569`, `CC:7269-7274`, `CC:7342`).

The first invariant was violated until CHAT-B1 was fixed.

#### CHAT-M5. Chat location within one controller (forum / monoforum topic switching)

Files: `CC:8577-8636` (`updateChatLocationThread`), callers `CC:11813` (forum sidebar), `MonoforumHorizontalView.swift:284`,
`MonoforumVerticalView.swift:401`, `ChatTopicSeparatorItem.swift:411`, `CC:10300` (new-topic move);
reactions `CC:12881-12884`, `CI:396-411`, `ChatInputView.swift:1334-1346`, `ChatSearchController.swift:130-135`.

States: `presentation.chatLocation` = `.peer(id)` | `.thread(msg)` (forum topic / saved / monoforum thread).

Invariant (I5): composer state, selection, reply/edit/forward are those of the current location; leaving a location
persists them for it and entering a location loads its stored state.

Transitions on change: history location reset (CHAT-M14 `show`), forward-selection/date-header/media-edit/deferred-send
reset (`CI:396-411`), rich draft stored for old thread and reloaded for new (`ChatInputView.swift:1336-1345`), search
re-query (`ChatSearchController.swift:130-135`). **Plain composer state is neither saved nor reloaded** (CHAT-B2).

#### CHAT-M6. In-chat search header

Files: `packages/ChatHeaderPanels/Sources/ChatHeaderPanels/ChatSearchState.swift` (`CSearchContextState`), `packages/ChatHeaderPanels/Sources/ChatHeaderPanels/ChatSearchController.swift`
(query pipeline, `remove(animated:)` 356, `deinit` 137-146), `CC:547-566` (`ChatSearchInteractions`), `ChatHeaderController.swift`.

States: Inactive (no header), Typing (debounce 0.3 s), Loading (`loadingMessage = true`), Results(selectedIndex ≥ 0) / Empty,
Token modes (`tokenState: none | from(query, complete) | emojiTag`).

Invariants: results are applied only while search mode is active; `selectedIndex ∈ -1 ..< messages.count`.

Transitions: text change → reset results, loading on, `query.set` (`:1014-1049`); result → `updateSearchRequest`, set
messages, select 0, `jump(first)` if not a load-more (`:1095-1107`); prev/next clamp index (`:1283-1298`); cancel → reset
state + `searchMode(inSearch:false)` (`:1144-1148`, `CC:553-554`); header removal → `remove(animated:)` resets state
(`:809-812`) but the query disposable lives until `deinit`, which happens only after the 0.2 s fade
(`ChatHeaderController.swift:779-786`) (CHAT-B6).

Note: `isEqual(to:)` (`:995-1001`) compares against `ChatSearchView`, so it never matches the header itself; the
deinit `self.chatInteraction.remove(observer:)` targets the private interaction, not the parent it was added to
(`:802` vs `:1440`). Observers are weak, so this only leaves dead entries.

#### CHAT-M7. Voice/video recording start

Files: `CC:4547-4747`, `CC:11277-11298` (shortcut), `CC:11356-11358`, `CC:11461-11468` (Esc/Return),
`packages/MediaRecorder/Sources/MediaRecorder/ChatRecordingState.swift:131-292`, `ChatInputRecordingView.swift:580-600`.

States: Idle → (guard `recordingState == nil && state == .normal`, `CC:4583`) → AwaitingPermission (async,
`deliverOnMainQueue`) → [paid alert] → Started (`state.start()`, `CC:4611`) → Visible (`withRecordingState` after
`delay(0.1)`, `CC:4612-4614`) → Submitting/Cancelled → Idle (`MediaRecorderHooks.clearRecordingState`).

Invariant: one live recorder per chat and it is reachable from `presentation.recordingState` while running. Between
Started and Visible it is not (CHAT-B8, plausible).

#### CHAT-M8. Chat list folder and paging (`FilterData`)

Files: `CLC:663-760` (`FilterData`, `updateFilter`), `CLC:940-948` (view signal keyed by `filter`+`request`),
`CLC:1253-1297` (scroll paging), `CLC:1300-1350` (folder list/badges), `CLC:1626-1645` (scroll to top),
`PLC:1233-1234`, `PLC:2865-2875` (tab bar `setupFilter`).

States: `filter` (selected folder), `request: .Initial(n, scroll) | .Index(index, scroll)`, `isTop`, `requestTimestamp`.

Invariants: a non-premium user cannot select a folder at index > `dialog_filters_limit_default` (`CLC:729-736`); a folder
change resets `request` to `.Initial`, `isTop = true`, restarts `pollChatFolderUpdates` for the new folder and closes
search (`CLC:742-756`).

Transitions: shortcuts/menus → `updateFilter` (`CLC:1838-1841`, `1921-1925`); scroll at edge → `updateFilter{request = .Index}`
throttled by 0.5 s (`CLC:1284-1295`); folder list/badge emission → `updateFilter` (`CLC:1334-1349`);
**tab bar → `updateState` directly** (`PLC:2865-2875`) (CHAT-B4).


#### CHAT-M9. Forum topic icon search

Files: `PeersListController.swift` (`SearchContainer`, `showSearchController`), `ForumTopicIconTagsView.swift`,
`ForumSidebarRows.swift` (`search`), `SearchController.swift` (`updateForumTopicIcon`, `searchItems`).

| Event | Transition |
| --- | --- |
| Forum search opens | Request the first unfiltered page. Show the server-ordered icons when present. Empty or failed responses leave the strip hidden. |
| An icon is clicked | Select the icon, or clear it if already selected. With an icon selected, show only server-filtered topics using the current query. |
| Search tab changes | Hide the icon strip outside Topics. Other tabs keep their ordinary search. Returning to Topics restores the selected icon. |
| Query or icon changes | Replace the in-flight search through `mapToSignal`. Clearing the icon restores the ordinary search. |
| Search closes | Dispose the top-icon request and discard the search section and its selected icon. |

The strip is scoped to one search session in the forum List or Sidebar. A selected icon filters topics only and never supplies a message-search filter. Tabs keeps its existing chat message search.
The tag background and emoji keep their frames on selection, deselection, and theme updates. Selection changes the fill color.

#### CHAT-M10. AI Composer chat style

Files: `TranslateModalController.swift` (`updateState`), `ChatAIEditorSettings.swift` (`observe`),
`Translate.swift` (`_internal_setChatAIComposeStyle`) and `RestoreFetchedDrafts.swift`.

| Event | Transition |
| --- | --- |
| The server sends a chat draft with a style | Cache its tone, language and emojify independently of the draft text. The composer observes the cached style. |
| Always use is enabled or its options change | Send `aicompose.setChatStyle` with the selected options. Requests for the same peer are ordered by the network dependency tag. Store the style after a successful response. |
| Always use is disabled | Clear the server style and update the cache after success. |
| The style write fails | Keep the cached settings and show the request error. |
| The user selects Fix | Store proofreading on this device. The server style supports tone, language and emojify. |

#### CHAT-M11. Invite users to a bot

The profile, mini app, and deep link open the same peer picker. It has at most one active submission and accepts one to ten distinct users. The engine rechecks ownership and peers before sending, and the server confirms aggregate success.

| Event | Transition |
| --- | --- |
| Select recipients | Enable Invite when at least one person is selected. |
| Submit | Capture the selected IDs and disable Invite until the response. |
| Submit again while pending | Keep the active request. |
| RPC accepts at least one recipient | Close the picker and show aggregate confirmation. |
| RPC fails or returns false | Show the error and enable another submission with the current selection. |
| Picker is dismissed | Dispose the UI subscription. The server can still finish a request it already received. |

#### CHAT-M12. Outgoing media flight and upload on the Loom chat history

On `release`, `ChatMediaSendFlight` lifts the live `ChatRowView` into a window overlay and briefly fades the picker snapshot over it. `ChatInteractiveContentView` continues to observe the pending-message manager during flight, and `ChatRightView` continues to show the sending clock. The pending manager reports zero progress while waiting. It then reports the per-media value when available, falling back to overall progress. Photos use 85% of the pending value until acknowledgement, except for local forwards. Videos use the reported value. Acknowledgement and failure replace the upload state through the normal row update.

The Loom regression was a snapshot of the outgoing row and a hidden live row during the spring. A cold photo could lose its pixels, and changes to upload progress and the sending clock could be missed until landing. The reported photo send from the media preview showed this even after the photo artwork had been made continuous.

Loom now projects the existing row elements and their native media into the window overlay through `LoomView.setPresentationHosts`. `ChatLoomDrawnVisual` and the history documents still own the visual state and receive the same updates throughout the flight. The horizontal and scale duration is 0.185 s. The vertical spring starts after 0.07 s with stiffness 272 and damping 33. The sticker or attachment source snapshot fades over 0.1 s. A cold photo can retain the preview inside its image layer with the same per-corner radii as the decoded image. The upload ring and time stamp draw above the preview.

| Event | Media flight transition |
| --- | --- |
| A picker or preview submits a send | Keep the source frame and its permitted snapshot while waiting for a new matching outgoing row. A hand-over timeout removes the parked source. |
| The matching row is drawn and visible | Move its paint and native media to the window overlay. Preserve the existing element identities, subscriptions and target history geometry. |
| Pending progress changes, upload fails, or the server acknowledges the message | The live history row updates its progress and status in place. If acknowledgement replaces the drawn element or moves the target, return it to history immediately. |
| The animation lands while the upload is pending | Return the same row to the history immediately. The upload ring and sending clock continue there. |
| The photo has decoded, or the preview reaches its post-landing timeout | Fade the preview out inside the photo layer. |
| Scroll, a geometry change, chat exit, or a new flight invalidates the target | Restore the history row and remove the old overlay and preview. |

A flight excludes protected or spoiler media, honours reduced motion, and leaves the normal row responsible for cancelling an unsent upload. The independent text flight still uses a counted `ChatLoomHistoryFlightHold` to stage a hosted row. It releases that hold after the text view reattaches or its landing glow ends.

Regression coverage: the `chat.history` debug lab's `list-photo-flight` and `list-media-flight` scenes exercise the actual Loom history. The photo fixture delays decoded pixels and checks the rounded source artwork, progress updates in flight, progress through landing, and removal of the upload state on acknowledgement. `ChatLoomSendFlightHostingTests` and `ChatHistoryDrawnFlowTests.testAnArrivingOutgoingRowHostedForTheSendFlightKeepsItsTagHeightAndNeighboursThenReturnsDrawn` cover text flight holds.

#### CHAT-M13. Drawn row animation one-shots on the Loom chat history

Files: `ChatLoomTextBubble.swift` (`ChatLoomDrawnRows.stage`, `reactionsArriving`, `removeReactions`, `ChatLoomReactionsControl`),
`ChatLoomDrawnRowNative.swift` (`checkSlides`, `menuKey`, `setMenuKey`, `refresh`, `check`),
`ChatLoomHistoryModel.swift` (`morphs`, the `morphing` sets of `merge`), `ChatHistoryListPublication.swift` (`upd` in `drawnRowShape`, `drawnMorph`, `insertSignalled`).

Short-lived flags that let a drawn row play a legacy animation once, and never on a row realized by scrolling.

Invariants:
- A reactions arrival mark lives until the end of the run loop that staged it; a control created later fills its reactions unanimated.
- A check slide lives 0.25 s; an animated refresh that set one schedules a refresh after 0.3 s, which drops it.
- `menuKey` names at most one row, the one whose row menu is shown; it is cleared when that menu closes or another row menu starts.
- A row's `upd` (the edit morph, 0.2 s easeOut like the legacy `replace(item:animated:)`) is set only by the present that carries the updated item and only for a realized drawn row outside live scrolling and reading-space rows; the next publication of that row, or the run-loop clear shared with `ins`, writes it back to null. It never rides on the first present of a merge (the old item is still listed) nor on `reload`'s forced republish.

| Event | Transition |
| --- | --- |
| A staged drawn update gains `.reactions` | Mark the key; the new reactions control takes the mark and fills animated (chips spring in). |
| A staged drawn update loses `.reactions` while its view is shown | Move the reactions view from the control's container to the scroll document and remove it with `performSubviewRemoval(scale: true)`. |
| An animated interaction refresh gives a row its first check | Record the distance to the row edge until now + 0.25 s; the check record carries it as `in` until then. |
| A row menu is requested | Clear `menuKey`; when its items arrive and the menu shows, set it to that row (list-mode highlight). |
| The shown row menu closes | Clear `menuKey` and refresh. |
| An animated merge updates a realized drawn row (an edit, with or without a height change) | The present after `replace` writes `upd`; `TextBubble` puts it on the backdrop (the flipOwner mask follows the fill's bounds animation), quote boxes, body and extra text blocks, marks, time, edited label and the chrome header lines, boxes, texts, marks and avatars, so they move with the row motion instead of snapping. A text block whose size changes animates its bounds under the text layer's centre gravity, so the new text starts up to half the size change away from its place and crossfades in. |

Regression tests: `ChatHistoryDrawnFlowTests.testASelectionCheckEnteringSelectionModeSlidesInFromTheRowEdge`, `ChatHistoryDrawnFlowTests.testAListRowWithItsMenuOpenDrawsTheSelectMessageBackdropUnderItsContent`, `ChatHistoryDrawnFlowTests.testAnEditedRowMorphsItsBubbleTextTimeMarksAndChromeForThatUpdateOnlyLikeTheLegacyUpdateTransition`, `ChatLoomHistoryModelFlowTests.testAnAnimatedEditOfARealizedDrawnRowAsksForTheInBubbleMorphOnlyOnThePresentThatCarriesTheNewItem` (the reactions marks have no test).

#### CHAT-M14. Chat history loading

Files: `ChatHistoryMachine.swift` (the reducer, no signals and no side effects), `ChatHistoryLoader.swift` (its Postbox subscriptions and effects),
`ChatHistoryProjection.swift` and `ChatHistoryPipeline.swift` (the rows of one frame, off the main thread), `ChatStateStore.swift` (`ChatControllerState`, everything else the
chat shows), `ChatController+Header.swift` (`follow`, one subscription per source of that state).

State: `request` (the location asked for), `answer` (what is on screen until the next answer is complete), `preload` (a jump loading beside it), `heldBack` (newer messages
shown below a gap), `unread` (`awaiting` or `at(index)`), `inputs` and `overlay` (everything else a row depends on), the `change` the next frame carries and `landing` (the
place of a jump that isn't on screen yet). Answers and scroll reports bring the reader's `Place`: the visible messages and whether an end of the loaded rows is on screen.

Invariants:
- Every request has its own id. An answer, a live-edge read or an applied report with another id changes nothing.
- Scrolling inside the window, edits, deletions and changed inputs never load again. A page is asked for once per edge, after the current answer is on screen.
- The messages on screen and the target of a jump stay loaded: an answer without them is replaced by a load around them, and no page is asked for while a jump is landing.
- A frame waits until every awaited input has arrived. One frame is built at a time, later ones start at least 1/60 s apart, and the changes in between are merged into one.
- A jump keeps the rows on screen until its own answer is complete. Only the last jump lands.
- The unread index is taken once per topic, from the first answer that is neither loading nor anchor-only. A hidden floor has none and never pages into the past.

| Event | Transition |
| --- | --- |
| `show`, same topic and tag | New request. A page keeps the ids on screen. |
| `show`, another topic or tag | Also cancel the jump, drop the held-back messages and leave the focused message. Another topic restarts the unread index and stops interactive reading. |
| `answered` for the request | Replace the answer, merge its change into the pending one, settle the unread index, and read the live edge again if messages are held back. |
| `answered` after a gap was filled | Load again around the visible message, keeping the ids on screen. At the newest edge, first read the messages beyond the gap and hold them back. |
| `answered` for the jump | Wait while it is loading. A filled gap restarts it, a missing message ends it, a complete answer becomes the request. |
| `liveEdge` | Hold the messages back, and continue the load that waited for them. |
| `scrolled` near an edge, or an end of the loaded rows is on screen | Load the next page around the outermost visible row, or ask custom contents for more. |
| `jump` | Scroll if the target is loaded with half a window on both sides, otherwise preload it. |
| `unreadAnchor` | Put the divider there and scroll to it. |
| `applied` | Allow the next page. |

Regression tests: `ChatHistoryMachineTests` (with 150 random sessions), `ChatControllerInputsTests`, `ChatHistoryPositionTests`.

### Bugs

#### CHAT-B1. Slow mode locks a chat on pending messages from every other chat

- Impact: **High**. In any slow-mode group where the user is not an admin, sending text, voice, video messages and
  attachments is refused while any message anywhere in the account is still uploading (for example a large file in
  another chat), and pressing Send navigates away to that other chat or shows a "private chat unavailable" toast.
- Status: **FIXED**. `slowModePendingIds` (`ChatSlowModePendingIds.swift`) keeps only this chat's unsent ids before the
  messages are fetched, so uploads elsewhere no longer lock slow mode. Regression test:
  `ChatSlowModePendingIdsTests.testUploadsInOtherChatsDoNotLockSlowMode`. The secondary gap is closed too: the ids
  live in `ChatHeaderInputs.sending` and are applied whenever slow mode is.
- Evidence:
  1. `CC:3482-3492`: for channel peers, `unsentMessageIdsView()` is mapped to `messagesAtIds(Array(view.ids))`, filtered
     only by `.Unsent`, and written into `slowMode.sendingIds`. No `peerId` filter.
  2. `unsentMessageIdsView` is account-wide: `submodules/telegram-ios/submodules/Postbox/Sources/ViewTracker.swift:608-613`
     emits `unsentMessageView.ids`, fed from `MessageHistoryTable.unsentTable` (all peers, `MessageHistoryTable.swift:278`,
     `1807-1813`). Messages keep `.Unsent` until delivered (failed ones become `[.Failed]`,
     `PendingMessageManager.swift:189`).
  3. `SlowMode.hasLocked` is `timeout != nil || !sendingIds.isEmpty` (`SlowMode.swift`), so `abilityToSend` is false
     (`CPIS:1015-1019`).
  4. Send: `CC:5340-5366` shows `slowModeMultipleError` and calls
     `focusMessageId(nil, .init(messageId: sendingIds.last …))` (`CC:5360-5361`). The id belongs to another peer, so
     `CC:6793-6830` pushes `ChatAdditionController` for that chat if the user is a member (`CC:6814`), else shows a toast.
  5. The same lock and jump apply to recording (`CC:4561-4569`) and file/photo attach (`CC:7269-7274`, `CC:7342`).
  - Secondary: the update is `$0?.withUpdatedSendingIds(ids)`; if `slowMode` is still nil when the view emits (cached data
    not loaded yet), the ids are dropped and only reapplied on the next unsent-view change, so this chat's own pending
    messages can also be missed.
- Minimal fix: filter by peer before fetching, e.g. `Array(view.ids.filter { $0.peerId == peerId })` (thread-scope if
  needed), and keep the last ids so they can be applied when `slowMode` becomes non-nil.
- Testability: **Yes** after extracting the filter into a pure function (`slowModeSendingIds(unsent: [Message], peerId:)`
  or `[MessageId]` → `[MessageId]`). `ChatSlowModeExpiryTests` already builds `MessageId`/`SlowMode` without an
  `AccountContext`.

#### CHAT-B2. Switching forum/monoforum topics in place carries the composer to the new topic and overwrites its draft

- Impact: **High**. Data loss and wrong-destination sends in the forum sidebar and in monoforum topic bars:
  (a) the stored draft of the topic you switch to is never shown and gets overwritten by the previous topic's composer at
  the next save; (b) the previous topic's draft text appears in the new topic and is saved there; (c) a reply attached in
  topic A is sent into topic B as a cross-topic reply; (d) an edit, forward or selection started in A stays active in B.
- Status: **FIXED**. `updateChatLocationThread` now:
  - saves the old topic's composer first, with `saveState(true, detached: true)`, so a later save cannot cancel that write
    through `modifyDisposable`;
  - reads the new topic's stored state (`getOpaqueChatInterfaceState`), and applies it in the same update as the new
    location, with the new topic's own unfinished edit and never the edit of the topic left, and with no selection
    (`composerAfterTopicSwitch`, `ChatTopicSwitchComposer.swift`).

  The switch is therefore asynchronous for every branch. Only the move from the temporary "new topic" into the topic its
  first message created (`newTopicEvents` `didMove`) keeps the composer (`carryComposerOnThreadSwitch`). Regression
  tests: `ChatTopicSwitchComposerTests`, and `ChatPhoneDraftTests` for drafts and edits in an open chat.
- Evidence:
  1. Forum sidebar selection for any non-Saved-Messages peer calls `chatInteraction.updateChatLocationThread(threadId)`
     (`CC:11811-11813`). Monoforum bars do the same (`MonoforumHorizontalView.swift:284`, `MonoforumVerticalView.swift:401`),
     as do topic separators (`ChatTopicSeparatorItem.swift:411`).
  2. `updateChatLocationThread` (`CC:8577-8636`) only does `withUpdatedChatLocation(location)` (`CC:8603-8605`,
     `8616-8618`, `8625-8629`, `8632-8634`). `withUpdatedChatLocation` changes `chatLocation` only (`CPIS:1767`); there is
     no `saveState` before the switch and `interfaceState` is untouched.
  3. On the change, the controller only resets the history location (`CC:12881-12884`). `ChatInteraction.update` resets
     forward selection, media-edit session and date actions (`CI:396-411`), not `interfaceState` or `selectionState`.
  4. The stored state is read once per controller: `initialDataHandler.get() |> take(1)` (`CC:8974-8993`). Nothing reads the
     new thread's stored state again.
  5. The rich-text draft is already scoped correctly: it is stored for the old thread and reloaded for the new one
     (`ChatInputView.swift:1334-1346`). The plain composer is not.
  6. `saveState` writes the current `interfaceState` under `chatLocation.threadId` at call time (`CI:1645-1651`). After the
     switch that is topic B, and it runs on `windowDidResignKey` (`CC:10334-10340`), `windowDidBecomeKey`, leaving the chat
     (`CC:11631`), and on every input change (`CC:12723-12727`). Result: B's stored draft is replaced by A's composer
     (an empty composer clears B's synced cloud draft too, `CIS:407-421`). A pending delayed save of A (`CI:1653-1655`,
     10 s for non-empty text) is cancelled by that next forced save through `modifyDisposable.set` (`CI:1665`), so A's
     latest text can be lost as well.
  7. Reply: `takeReplyId` returns A's `replyMessageId` (`CC:3408-3427`) while the thread comes from the new location
     (`CC:3380-3393`, `makeThreadId64`). `enqueueMessages` only derives the thread from the reply when `threadId == nil`
     (`submodules/telegram-ios/submodules/TelegramCore/Sources/PendingMessages/EnqueueMessage.swift:1260-1281`), so the
     message is stored in topic B replying to a message in topic A.
  8. Only the `didMove(fromThreadId: newTopicThreadId)` path (`CC:10287-10300`) should carry the composer over (the
     message just moved to a new topic), as iOS does with `transferInputState`.
- Minimal fix: in `updateChatLocationThread`, `saveState` for the old location before switching, then load the stored
  state for the new `(peerId, threadId)` and replace `interfaceState` (clear `selectionState`, cancel edit), except for
  the new-topic move. iOS's `updateChatLocationThread` (`submodules/telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:11639`)
  does the save and the load.
- Testability: **Partly**. The save/load needs the engine. The decision (which fields survive a switch, the new-topic
  exception) can be a pure function over `ChatPresentationInterfaceState`, which tests already construct
  (`ChatPinnedTranslationPresentationTests.swift`).

#### CHAT-B3. Cancelling a suggested-post edit leaves "Edit/Suggest" mode active; the next send becomes a suggestion

- Impact: **Medium**. After Esc on "Suggest changes" (or on editing one's own suggested post), the composer returns to
  normal input with the suggest panel still shown. The next message the user sends goes out as a reply to the suggested
  post carrying a `SuggestedPostMessageAttribute` with the old price/date, not as a plain message. If no price was set,
  Send opens the price editor instead of sending.
- Status: **FIXED**. `ChatInterfaceState.withoutEditMessage()` now also drops a `suggestPost` whose mode is `.suggest` or
  `.edit`; a `.new` suggested-post draft survives. Regression test: `ChatSuggestPostEditExitTests`.
- Evidence:
  1. Entering: "Suggest changes" (`CI:1612-1614`) or the Edit menu → `beginEditingMessage` sets `editState` and
     `suggestPost = .init(amount, date, mode: incoming ? .suggest(id) : .edit(id))` (`CC:6378-6386`).
  2. Esc in `.editing` → `cancelEditing(userInitiated: true)` (`CC:11343-11345`) → `withoutEditMessage()`
     (`CI:1187-1196`), which sets only `editState: nil` (`CIS:576-577`). `suggestPost` stays. Same for the immediate edit
     submit (`CC:4929`) and `beginEditingMessage(nil)`.
  3. Only the suggest panel's own X clears both (`ChatInputAccessoryLoom.swift:474-478`). While `suggestPost != nil` the
     accessory shows only that panel (`ChatInputAccessoryLoom.swift:493-494`), so the user sees no "edit" context.
  4. Next send: state is `.normal`; `abilityToSend` requires `suggestPost.amount != nil` (`CPIS:1013-1015`), else the
     price editor opens (`CC:5342-5344`). With an amount, `isSuggestEditing` is true (`CC:5138-5146`), the edit branch is
     skipped, `takeReplyId` forces `reply = id` (`CC:3415-3423`), and `Sender.enqueue(… suggestPost:)` attaches the
     attribute (`CC:5166`, `SenderController.swift:222`).
- Minimal fix: make the edit-exit reducer clear `suggestPost` when its mode is `.edit`/`.suggest` (in
  `ChatInterfaceState.withoutEditMessage()` or in `cancelEditing`), leaving `.new` alone.
- Testability: **Yes**. Pure reducer in `ChatHistoryModel`; `ChatHistoryModelTests` exists and `Message` is constructible
  in tests (`ChatPinnedTranslationPresentationTests.swift:12`).

#### CHAT-B4. Chat-list tab bar selects folders outside `updateFilter`; for a non-premium user with locked folders the premium-limit screen reopens on every badge update and paging stops

- Impact: **Medium**. Applies to non-premium users who have more folders than the free limit (for example after Premium
  expired) and use the top tab bar. Selecting a folder past the limit succeeds without the premium gate. While it is
  selected, every unread-badge change and every scroll-to-end shows the premium-limit screen and is dropped: badges and
  folder edits stop updating and the list stops loading more. For all users, the tab-bar switch skips the folder-change
  reset (see the second part).
- Confidence: **CONFIRMED** for the gate bypass and the repeated modal. **PLAUSIBLE** for a visible anchoring glitch from
  the stale `request`.
- Status: **FIXED**. The tab bar's `setupFilter` now calls the overridable `selectFilter`, which `ChatListController`
  routes through `updateFilter`, so a tab-bar switch gets the premium gate, the request reset, `isTop`, folder polling and
  the search close. The premium gate (`chatListFolderSelectionIsLocked`, `ChatListFolderSelection.swift`) applies only
  when the selected folder changes, so badge and paging updates of an already-selected folder are no longer rejected.
  Regression tests: `ChatListFolderSelectionTests`.
- Evidence:
  1. Tab bar action is `arguments.setupFilter` (`PLC:1234`, `ChatListRevealItem.swift:316-324`). `setupFilter`
     (`PLC:2865-2875`) does `updateState { filterData = filterData.withUpdatedFilter(filter) }`; it does not go through
     `updateFilter`.
  2. `updateFilter` (`CLC:725-760`) is where the premium gate is (`CLC:729-736`) and where a folder change resets `request`
     to `.Initial`, sets `isTop`, restarts `pollChatFolderUpdates` and closes search (`CLC:742-756`). None of that runs for
     the tab bar.
  3. With a locked folder selected, the folder/badge subscription (`CLC:1334-1349`, `combineLatest(filterView, filterBadges)`)
     calls `updateFilter` and keeps the same folder (`CLC:1342-1343`). The gate computes the index from that result, finds it
     above the limit, calls `showPremiumLimit` and returns without applying (`CLC:729-735`). `filterBadges` re-emits on
     unread-count changes, so the modal reappears with incoming messages.
  4. Scroll paging also goes through `updateFilter` (`CLC:1289-1295`), so it is rejected the same way.
  5. Stale request: switching via the tab bar keeps the previous folder's `.Index(...)` request and `isTop`. The view
     signal is keyed by `filter` + `request` (`CLC:940-946`), so the new folder is first requested around the old folder's
     index. `folderUpdatesDisposable` keeps polling the old folder (`CLC:754` never runs).
- Minimal fix: route `setupFilter` through `updateFilter { $0.withUpdatedFilter(filter) }`. Separately, apply the premium
  gate only when the selected folder changes, not on every badge or paging update.
- Testability: **Yes** for the gate/reset decision if extracted as a pure function over `FilterData` (public struct,
  `CLC:663-718`); `ChatListStateProjectionTests` shows the style.

#### CHAT-B5. Dismissing a forward keeps (and persists) "hide sender names / captions"; the next forward silently inherits them

- Impact: **Low-Medium**. After toggling "Hide sender names" and dismissing the forward panel (X or "Forward to another
  chat"), the next forward into the same chat, even in a later session, is sent without sender names or captions unless
  the user notices the panel state.
- Confidence: **CONFIRMED**.
- Status: **FIXED**. `ChatInterfaceState.withoutForwardMessages()` now resets `hideSendersName` and `hideCaptions`, as
  `withUpdatedForwardMessageIds([])` already did. Regression test: `ChatForwardOptionsResetTests`.
- Evidence:
  1. Dismiss: `withoutForwardMessages()` sets `forwardMessageIds: []` but keeps `hideSendersName`, `hideCaptions`,
     `tempSenderName` and `forwardMessages` (`CIS:598-600`), unlike `withUpdatedForwardMessageIds([])` which resets them
     (`CIS:588-589`). Callers: `ChatInputAccessoryLoom.swift:464-466`, `:652-654`.
  2. The flags are persisted: `encode` writes `f.hc`/`f.sn` (`CIS:372-373`), `decode` restores them (`CIS:511-520`).
  3. A new forward (`ShareModalController.swift:1390`, `:1431`, `CI:1258-1263`, `CI:1868-1871`) uses
     `withUpdatedForwardMessageIds(ids)`, which keeps `self.hideSendersName` because `ids` is non-empty (`CIS:589`).
  4. Send reads them (`CC:5181-5182`) and passes them to `Sender.forwardMessages`.
- Minimal fix: make `withoutForwardMessages()` equal `withUpdatedForwardMessageIds([])` plus clearing `forwardMessages` and
  `tempSenderName`.
- Testability: **Yes**. Pure struct in `ChatHistoryModel`.

#### CHAT-B6. A search result that arrives after search was closed jumps the chat

- Impact: **Low**. If the user closes in-chat search (Esc / Cancel) while a request is in flight and the result arrives
  during the header's 0.2 s fade-out, the chat scrolls to the first result and highlights reappear until the header
  deallocates.
- Confidence: **CONFIRMED** as a reachable race (needs the response inside the 0.2 s window after close).
- Evidence:
  1. Close sets `searchMode(inSearch: false)` (`CC:553-554`, `CC:11353-11355`); the header is removed with a 0.2 s fade and
     kept as a subview until it completes (`ChatHeaderController.swift:779-786`).
  2. `remove(animated:)` resets local state and highlights (`ChatSearchHeader.swift:809-812`) but does not dispose `disposable`
     (the query pipeline, `:1095`) or `contextQueryState`; those are disposed only in `deinit` (`:1426-1441`).
  3. A late result runs `:1095-1107`: `updateSearchRequest(...)` re-sets highlights and `interactions.jump(first)` calls the
     parent's `focusMessageId` (`CC:547-548`), which does not check search mode (`CC:6785-6905`).
- Minimal fix: in `remove(animated:)`, `disposable.set(nil)` and dispose `contextQueryState`; or guard the result handler
  with `parentInteractions.presentation.searchMode.inSearch`.
- Testability: **No** in isolation (view needs `ChatInteraction` with a context). The guard is a one-line check.
- **Status: FIXED.** `ChatSearchController.remove(animated:)` (successor to `ChatSearchHeader.remove(animated:)`) disposes the query pipeline (`disposable`) and the mention query (`contextQueryState`), and clears `loadingMessage` and search highlights, so a result that arrives during the fade-out never runs its handler. Each search opens a new `ChatSearchController`, so nothing reuses the disposed pipeline. The header controller calls remove before fading even when search is the only header. [chat-search-integration tests](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/chat-search-integration/run.py) (`LateResult.swift`) runs `ChatSearchController.swift`, `ChatSearchState.swift` and `chat.header.part.search.loom`, taps the Cancel button in the Loom search row, emits outstanding search and mention results, and verifies both disposals and that no jump or highlight update occurs.

#### CHAT-B7. Deleting a message that is being edited can leave the composer editing a deleted message

- Impact: **Low**. The edit panel stays on a message that no longer exists; sending submits an edit to a deleted id and
  leaves editing at once (`CC:4914-4936`), so the edited text is lost without feedback.
- Confidence: **CONFIRMED** for the local delete path; remote deletion follows the same gap (nothing observes the message).
- Evidence:
  1. Delete confirm: if the edited message is among `messageIds`, `cancelEditing()` is called with `force: false`
     (`CC:6035-6038`), then the delete runs (`CC:6041`).
  2. Non-forced cancel with changed text shows "Discard changes?" (`CI:1187-1191`); choosing No keeps `editState`.
  3. No other code reacts to the edited message disappearing: the only `editState` reaction in `notify` is on id change
     (`CC:12635-12640`), and `EditMessageModel.swift` subscribes to nothing.
- Minimal fix: use `cancelEditing(true)` in the delete handler, and have the controller cancel editing when the edited id
  leaves the history view or Postbox.
- Testability: **Partly** (the force flag is trivial; the observer needs a controller).
- **Status: FIXED.** The delete handler calls `cancelEditing(true)`, so deleting the edited message leaves editing without asking "Discard changes?". When the edited message changes, `ChatController` also subscribes to it (`editedMessageRemovalDisposable`). If the message disappears, for example deleted on another device, it cancels editing with `force`. The watcher covers Cloud and ScheduledCloud messages only, which Postbox always stores under a stable id; quick-reply and business messages keep the old behaviour. Leaving editing still disposes the in-flight edit through the existing id-change reaction. No unit test: both paths need a controller.

#### CHAT-B8. Delayed recording state dropped immediate keyboard and mouse actions

- Impact: **Low**.
- Confidence: **Confirmed in the controller trace.**
- Evidence: the re-entry guard is `recordingState != nil || state != .normal` (`CC:4583-4586`), checked before the async
  microphone-permission signal (`CC:4701-4745`) and the optional paid-stars alert (`CC:4638-4690`). The recorder starts
  (`CC:4611`) and becomes visible only after `delay(0.1)` (`CC:4612-4614`). During that window: (a) a second shortcut press
  (`CC:11277-11298`) or long-press passes the guard and starts a second recorder that overwrites the first in
  `withRecordingState` (the first is only stopped when it deallocates, `ChatRecordingState.swift` audio `deinit`);
  (b) Esc/Return (`CC:11356-11358`, `CC:11465-11468`) find no `recordingState`; (c) a hold-to-record mouse-up is lost
  because the recording view installs its `.leftMouseUp` handler only when shown (`ChatInputRecordingView.swift:585-595`),
  so the hold recording stays open until the next click.
- Minimal fix: set a `isStartingRecording` flag (or the recording state) synchronously before the async steps and clear it
  on every exit path; drop the 0.1 s delay or make it cancellable.
- Testability: the recording-start wiring was traced from the real controller. A live microphone replay remains outstanding.

**Status: FIXED for voice recorder start.** The permission or paid-confirmation callback rechecks the chat location, composer state and held mouse button. The same main-queue turn starts the recorder and publishes it to `ChatInteraction`, which installs the existing recording controls. The shortcut and mouse-up can now find the recording as soon as it starts. Changing chat or releasing a hold before authorization discards the stale start.


### Not reported (checked and found guarded)

- AI auto-rewrite (`CC:5378-5495`): request id, deferred action, settings and draft equality are checked after both async
  hops; input changes cancel through `notify` (`CC:12617-12623`).
- Media replacement during edit (`CC:5652-5677`, `CC:6503-6545`): session id and edited-id guards on every completion.
- Message focus / jump-to-date (`CC:6785-6905`, `CC:4803-4830`): `messageFocusRequestId`, location and tag rechecked.
- Shift-range selection (`CC:8728-8773`): result rechecked against thread and tag; `withUpdatedSelectedMessages` keeps a nil
  selection nil (`CPIS:1542-1544`).
- Paid-stars confirmation: `chatPaidMessagePriceIsCurrent` plus deferred action.

## Story caption mention suggestions

The story editor owns one mention query and one replaceable search subscription. A suggestion can be applied only while the caption has focus, its query still matches the current caret, and the selected peer belongs to that query’s results.

| Event | Transition |
|---|---|
| Type or move the caret into an @mention | Cancel the previous search and fetch recent peers for an empty query or local users for a typed query. |
| Results arrive for the current editable caption | Show matching peers above the caption. Discard results after the query or focus changes. |
| Select a result | Close the suggestions, replace the active username, and move the caret past the following space. |
| Escape, focus loss, a non-editable caption, or editor dismissal | Cancel the search and remove the suggestion list and its key handlers. |

## App and account lifecycle

Scope: `Telegram-Mac/app`, `Telegram-Mac/account`, `Telegram-Mac/updater`, `packages/AuthUI`, `packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI` (+ app lock in `packages/AppWiring/Sources/AppWiring/AppLock.swift`), `packages/FeatureScreensUI/Sources/FeatureScreensUI/SidebarUI`, `packages/FeatureScreensUI/Sources/FeatureScreensUI/CrashRecoveryUI`, `packages/TelegramXPC/Sources/WidgetEngineXPC`, `packages/TelegramHelpers/Sources/TelegramHelpers/InAppPurchaseManager`, `packages/WebAppUI`.
`packages/LockdownMode` and `packages/LocalAgent` do not exist in this tree (no references anywhere in `packages/` or `Telegram-Mac/`). `SidebarUI` contains only pure folder-filter helpers (already unit-tested), no lifecycle machine.

Library semantics used below were checked in `submodules/telegram-ios/submodules/SSignalKit/SwiftSignalKit2/Source`:
- `Promise.set(_:)` **replaces** the source signal and disposes the previous one (`Promise.swift:28-52`); `Promise.get()` immediately replays the last value to new subscribers (`Promise.swift:55-71`).
- `Queue.async` runs inline when already on that queue (`Queue.swift:60-66`), so `deliverOnMainQueue` is synchronous on main.
- `Subscriber.putCompletion` terminates and disposes the subscription (`Subscriber.swift:295-320`).
- `combineLatest([])` == `.single([])` (`Signal_Combine.swift:380-383`).


### Machines

#### APP-M1. Passcode app lock — `packages/AppWiring/Sources/AppWiring/AppLock.swift` (the Mac, Linux and Windows app), `packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/PasscodeLock.swift` (shown as the Loom screen passcode.coldstart by `PasscodeLockController(...)` in the same file)

State variables:
- `trigger: PasscodeLockTrigger`: the current **lock trigger source** (one source at a time).
- `state: AppLockState {isScreenLocked, isPasscodeLocked}`, mirrored by `update` into the `states` signal and `PasscodeSession.setApplicationAvailable(!isPasscodeLocked)`. Every screen reads both from its shared context (`lockState`, `lockStates`).
- `absences`: why the screen counts as locked, the lock itself or a session in the background. Each ends only with its own event; when a session comes back, `awaitUnlock` also asks the system whether the screen is still locked, for up to 30 s.
- `isResolved`: the first answer about the passcode has arrived; until then the Mac keeps local agents out.
- `screens: [ModalPresentable]`, one Loom lock modal per window of `Host.windows`.
- per-window `unlocked: ValuePromise<Bool>(false)`, set to `true` when the screen closes with `ui.done(true)` (`on lockUnlocked`).
- `deferral: PasscodeLockDeferral`: the latest external action (link, notification, Spotlight) received while `isPasscodeLocked == true`; `update` runs it once on unlock.
- `Host`: what only the app knows, such as its windows, how to hide their content and how to erase its folder. The Mac's is made in `SharedNotificationManager.init`, the one for Linux and Windows in `StartApp.start`.

States (passcode axis; screen-lock is an orthogonal flag):
- **U-poll** Unlocked, trigger source = `idleCheck` (every 10 s, `true` iff passcode lockable and `Platform.current.input.idleTime > timeout`, filtered by `!isPasscodeLocked`).
- **U-manual** Unlocked, trigger source = one-shot transaction (after Cmd+L or screen lock).
- **Pending** trigger emitted `true`, screens being created (two main-queue hops before `isPasscodeLocked` flips).
- **Locked** `isPasscodeLocked == true`, `screens` non-empty, the content of every window hidden (`Host.hideContent`).

Intended invariants:
- I1: an idle-timeout source is active whenever a lockable passcode exists and the app is unlocked.
- I2: `isPasscodeLocked == true` ⇒ at least one visible lock modal that can unlock it (`screens` non-empty).
- I3: `isPasscodeLocked == false` ⇒ `screens` empty, split views visible, `PasscodeSession` available.
- I4: consumers of "is the app locked" see the lock **state**, not a stale trigger value.
- I5: while `isPasscodeLocked == true`, no external entry point (`tg://` link, notification click or reply, Spotlight result) navigates, sends or changes settings; the latest one runs after unlock (see APP-B12).

Transition table:

| Event | From | To | Code |
|---|---|---|---|
| init | — | U-poll | `AppLock.start` |
| poll tick, idle > timeout | U-poll | Pending → Locked | `idleCheck` → `lockWindows` → `update` |
| Cmd+L (main window) | U-* | U-manual → Pending → Locked | `installShortcut` → `lock()` |
| Cmd+L (external chat window) | U-* | same | `SupportAccountContext` → `lock()` |
| `screenDidLock`, `sessionDidResignActive` | U-* | U-manual (→ Locked if passcode) ; `isScreenLocked=true` | `AppLock.start` |
| `screenDidUnlock`, `sessionDidBecomeActive` | any | `isScreenLocked=false` | `AppLock.start` |
| correct passcode | Locked | Unlocked | `PasscodeLock.completePasscodeUnlock` → `unlock()` → `ui.done(true)` → `unlocked=true` → `lockWindows` emits `false` → the screens close, `isPasscodeLocked=false` |
| passcode submitted (Return or the arrow) | Locked | Locked, checking: the arrow morphs into a spinning arc and further submissions are ignored | `PasscodeLock.submitPasscode` → `ColdStartLockModel.setVerifying(true)` |
| wrong passcode (also the public default key, a rejected legacy code) | Locked, checking | Locked once 1 s has passed since the submission; then the arc morphs back and the field shakes | `ColdStartLockModel.rejectPasscode` (holds until 1 s after the submission, then `on lockRejected` shakes the field) |
| temporary device-key unavailability | Locked, checking | Quiet worker retries for 12 s, then calm waiting text with automatic retries; retain the pending code | `PasscodeLock.applyDeviceKeyStatus`, `DeviceKeyRecovery.swift:32` |
| other device key or envelope problem | Locked, checking | Locked with the existing recovery text immediately; the indicator resets without animation and a pending rejection is dropped | `ColdStartLockModel.showRecovery` |
| Touch ID success | Locked | Unlocked | `PasscodeLock.callTouchId` → `unlock()` |
| "Log out" on lock screen | Locked | **Locked with no UI** (see APP-B2) | `PasscodeLock.start` (`lockModel.logoutImpl`) closes itself, `unlocked` stays `false` |
| lock trigger with no authorized context | U-* | **Locked with no UI** (see APP-B2) | `lockWindows` without windows |
| lock trigger, the Loom lock screen can't be built for a window | U-* | Locked; that window gets no lock screen and stays hidden (fails closed; another window's lock still unlocks all) | `lockWindows` answers `.single(false)` for it and logs "the lock screen could not be loaded" |
| `tg://` link, notification click or reply, Spotlight result | Locked | Locked; the action replaces any earlier deferred one, a reply is dropped | `AppDelegate.processURL`, `AppDelegate.processSpotlightAction`, `AppNotifications.whenUnlocked` → `deferUntilUnlock` |
| unlock (`isPasscodeLocked=false`) | Locked | Unlocked, then the deferred action runs once; a deferred bot `start` link opens with a Start button (`ChatInitialActionBehavior.interactive`) | `update` → `PasscodeLockDeferral.updateLocked(false)`; `AppDelegate.processURL(_:receivedWhileLocked:)` |
| "Log out" on lock screen, completed | Locked | deferred action discarded before the lock is released | `logOutAndErase` → `discardPendingAction()` |

#### APP-M2. Cold start / launch with app encryption — `Telegram-Mac/app/AppDelegate.swift`, `packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/ColdStartLock.swift`

The delegate starts in `launching`. `ColdStartLaunchFlow.launchWithoutPasscode()` tries the device key and opens account metadata. If it needs user input, the delegate enters `coldLocked` and presents the lock. A successful check or retry continues launch through `launchAfterUnlock`. The lock stays in place until `selectPrimary` applies the first account selection. Logout writes a wipe marker under the local wipe lock, shreds the local key and relaunches. A failed marker write aborts logout.
Passcode entry on the cold lock uses the same checking state as APP-M1. The check runs synchronously on the main queue, so the controller sets the indicator to checking and runs the check on the next main-queue turn, after the click or key event has finished, flushing the Core Animation transaction first; the spinner and the button's press animation keep running on the render thread during the key derivation. A wrong code is shown after the same 1 s hold, any other failure status resets the indicator and shows its recovery text, and `.ok` keeps the spinner until the launch replaces the lock.
The wipe path starts a new process. It never invokes `launchApp` a second time in the current process.

#### APP-M2b. Media at rest — `submodules/telegram-ios/submodules/Postbox/Sources/MediaBoxContent.swift`, `MediaBoxEncryptionMigration.swift`, `packages/TelegramMedia/Sources/TelegramMediaUtils/TelegramAccountAuxiliaryMethods.swift`

Every MediaBox file (resources, partials, cached representations) is AES-256-CTR with the `TGMBENC1` header once its box is configured; the protected `Wallpapers/` and `lottie-animations/` folders use the accounts-metadata box's key.
- Key: created once by the owner process in `openPostbox` (account box) or `AccountManagerImpl` (accounts-metadata box) while `MediaBox.encryptsNewMediaByDefault` is set; `prepareAccountMedia` sets it at launch, before the Mac app and `StartAccounts.open` (Linux, Windows) open the accounts metadata. The key is stored in the already encrypted database, so the passcode, the device key and Log Out's key shred cover media too. A non-owner (share extension) only reads an existing key.
- Reads: every consumer goes through `MediaBoxContent` / `MediaResourceData.read()`; AVFoundation through `mediaBoxAsset` (resource loader, at most 4 MB per step so a cancel gets through); FFmpeg through `MediaBoxFileCursor` / `internal_readResourceData`. A file without the header still reads as plaintext. A file with the header under no registered box reads as nothing, never as ciphertext.
- Plaintext copies (leases): only for consumers in another process or that need a real file (QuickLook images, 3D model preview, drag, pasteboard, editors, send from gallery). Always a separate file: decrypted, or an APFS clone of a not yet encrypted one. States: created (into `<tmp>/tg-plain/<pid>-<start>/<uuid>/`, 0700/0600) → shared by refcount → released → removed after the grace period. `temporaryCopy` keeps a lease for up to an hour. Every lease is removed on screen or passcode lock (`SharedNotificationManager.updateLocked`) and on quit, and a lease whose decryption was running during that purge is discarded; folders of dead processes are removed at the next launch.
- Migration: 60 s after a box is configured with writes on, existing plaintext files are encrypted in place. A file is skipped (and retried at the next launch) while its resource has an open file, keep or representation context, is suspended, or changed between the copy and the commit (inode, size, mtime or link count); hard links are moved to the new file; a plaintext partial is encrypted in place along its `.meta` map, so it stays sparse, and one untouched for 7 days is removed instead.
- Key reset: the owner records the key id in `.encryption-configured`. A database that was recreated gets a new key, so files sealed with the old one can no longer be read: when the recorded id differs, the migration runs at once, purges those resources and resumes their storage (their status turns Remote, so they are fetched again) and removes such cached representations. The app removes such files from `Wallpapers/` and `lottie-animations/` 30 s after launch, and plain animation caches (written before the accounts-metadata key existed) right after it opens the accounts metadata. On Linux and Windows the start removes such files together with the migration and encrypts plain wallpapers in place. Plain frames written by an earlier version go with the cleaner of `startLottieCacheCleaner`, because the version in the names of the frame files went up when the folder became protected there.
- Exports to user-chosen places (Save As, Downloads, export) are plaintext by design.

#### APP-M3. Login flow — `packages/AuthUI/Sources/AuthUI/AuthController.swift`

Two layers:
- Server-side step persisted in the unauthorized postbox: `UnauthorizedAccountStateContents` = `.empty | .phoneEntry | .confirmationCodeEntry | .passwordEntry | .passwordRecovery | .awaitingAccountReset | .signUp | .payment` (TelegramCore writes most of them).
- UI overlay `AuthController.State` (`:286-303`): `tokenAvailable/qrEnabled/tokenResult` (QR sub-machine), `locked` (request in flight), per-step errors (`error`, `codeError`, `emailSetupError`, `passwordError`, `emailError`, `signError`), `lockAfterLogin` (terminal), passkey fields.
Store: `ValuePromise(ignoreRepeated: true)` + `Atomic` (`:450-455`); every emission re-renders via `updateState(_:)` (`:597-1235`). While `locked`, controller switches are suppressed (`:1229-1232`).

Invariants:
- A1: `locked == true` iff exactly one tracked request is in flight; every exit path of that request clears it.
- A2: errors shown on a step belong to a request issued from that step.
- A3: completions of a request issued for step S never mutate the flow once the user left S.
- A4: `lockAfterLogin` is terminal (no further renders, `:612-614`).

Transition table (UI-driven):

| Event | From | To | Code |
|---|---|---|---|
| state view emits | any | `state = contents` | `:498-508` |
| tap QR / cancel QR | phone / QR | `tokenAvailable` toggles | `:716-721`, `:622-627` |
| QR token result | QR | displayToken / changeAccountAndRetry / passwordRequested / loggedIn | `:618-681` |
| render in QR mode | QR | **always re-requests a token** | `:705` (see APP-B11) |
| submit phone (after confirm alert) | phoneEntry | `locked=true` → sentCode (postbox → codeEntry) / error / timeout | `:1238-1307` |
| submit code | codeEntry | `locked=true` → loggedIn / signUp / error (`codeExpired` → postbox `.empty`) | `:888-980` (untracked `_ = signal.start` `:942`) |
| edit number (link in description) | codeEntry | `locked=false, codeError=nil`, postbox `.empty` | `:876-887`; link not gated by `locked` (`Auth_CodeEntry.swift:221-228`) |
| Back (verify alert) | codeEntry+ | postbox `.empty`, clears some errors | `cancelOrBack` `:392-434` |
| submit password | passwordEntry | `locked=true` → `lockAfterLogin=true` / passwordError | `:1004-1035` |
| forgot password | passwordEntry | local `.passwordRecovery` | `:1060-1085` |
| sign up | signUp | `locked=true` → `lockAfterLogin=true` / signError | `:1169-1205` |
| passkey (App Store) | QR/phone | `locked=true` → account switch / alert | `:1554-1597` |

#### APP-M4. App updater — `Telegram-Mac/updater/`

Files: `AppUpdater.swift` (sources, checks, 20-minute timer, app entry points), `UpdateDriver.swift` (shared state and the Sparkle 2 driver), `ChannelUpdateDriver.swift` (the files-channel transport), `UpdateSelection.swift` (appcast parsing, item selection), `UpdateVerification.swift` (feed signature and host facts, also compiled into Autoupdate). The feed's format, size limit, download and plain notes are `UpdateFeed` and `UpdateDownload` in `packages/FoundationUtils`, shared with Windows and Linux (APP-M4a). The installer's extractor is `buildbox/sparkle2/Extraction.swift`.

States `AppUpdateLoadingState`: `nonInited, initializing, loading(item,cur,total), unarchiving, readyToInstall, installing, uptodate, failed`. `enum AppUpdater` owns the shared state: `driver` (the current Sparkle driver; only it writes state), `staged` (a newer update staged over a ready one: `promote`, `drop`, `cancelStaged`) and `update(_:)`. `updaterSource` is `.internal(context)` / `.external(context?)`, compared by context identity (`UpdaterSource.isSame`); `checkForAppUpdates` runs the 20-minute re-check.

Each `ExternalUpdateDriver` holds one explicit `Phase`: `idle → fetching(generation) → checking → confirming(proceed) → ready(reply) → installing → handedOff(retry)`, with `aborted` terminal until the next `prepareFeed`. A feed result is accepted only in `fetching` with the same generation; the install reply exists only in `ready`; quit installs only from `ready` or `installing` (`installAtTermination`), and a quit-time retry exists only in `handedOff`.

Invariants:
- U1: while `loading | unarchiving | installing`, no new check starts and the driver is not replaced (this is what `resetUpdater` encodes at `:766-767`).
- U2: only the current driver writes shared state.
- U3: `readyToInstall` is only left by install or by promoting a staged newer update.
- U4: before Sparkle sees the appcast, each item's enclosure is swapped for the archive of the architecture this binary was built for (`arm64…` / `x86_64…` attributes: url, length, DSA, file name, channel link), all or nothing; an item without a complete set keeps the universal archive (`UpdateArchitecture`, `ExternalUpdateDriver.appcastDidFinishLoading`, both sources).
- U5: the downloaded file's extension picks the extraction tool, so it follows the selected item, not the server. An item whose URL ends in `.tar.xz` (the thin archives) is saved as `Telegram.app.tar.xz` whatever name the response or the files channel gives (`ExternalUpdateDriver.downloaderDidSetDestinationName`, `InternalUpdaterDownloader.suggestedFilename`). The universal zip keeps the server's name, or `Telegram.app.zip` from the channel. Before macOS 10.15 (bsdtar 2.8.3, whose xz support is unverified; 10.15 ships bsdtar 3.3.2 with liblzma) a tar.xz item keeps the universal zip, like a translated process (`UpdateArchitecture.extractsXzArchives`).
- U6: an archive is never extracted before its signature is checked, and never into the folder that holds it (`ExternalUpdateDriver.extractUpdate`, `UpdateArchive.extract`, both sources).
  1. The download moves into a private folder outside the update folder.
  2. Authentication reads the held descriptor. When the old host has `SUPublicEDKey`, its Ed25519 key must verify the archive's `sparkle:edSignature`; a missing or malformed key/signature cannot fall back to DSA. Hosts without that key retain Sparkle's DSA check. The validator is handed back to Sparkle as prevalidated only after that authentication succeeds. Full archives use a read-only mapping of the descriptor; deltas authenticate the buffer handed to the helper.
  3. tar (`-x -f -`) for `.tar.xz` or ditto for `.zip` extracts from that same descriptor, with an empty environment, into the empty update folder. That folder is made 0700. Any other format is refused.
  4. The folder must then hold exactly one `.app` with the installed app's bundle identifier; a package is refused. The bundle's `CFBundleVersion` must be present and strictly newer than the host's version, independently of the enclosure version. Its `Contents` must be a real folder. Every symbolic link inside must be relative and resolve inside the bundle. Nothing may be other than a file, folder or link.
  5. The signature is checked strictly, across all architectures and nested code. If the installed app is signed with a certificate, the update must satisfy the installed app's designated requirement, so a valid DSA signature alone can't install an app signed by someone else. An ad hoc or explicitly unsigned installed app only needs a signed update to be valid. If the installed app's signature can't be read, nothing is installed.
  6. `ExternalUpdateDriver.install` repeats checks 4 and 5 on the update folder just before handing it to Sparkle's installer, so content changed while the update waited ready or staged is refused.
  Failures are signature or unarchiving errors, so U4's fallback to the universal archive applies, and that archive has to pass the same checks.
- U7: a universal-only mark is dropped when the installed version reaches it or Sparkle selects a newer item (`didFindValidUpdate`), never merely because the feed lists a newer item that this Mac can't install.
- U8: arm64 archive variants and deltas. An item may carry an ARM64-filtered archive (`arm64Bcj…` attributes: xz with the ARM64 BCJ filter and a 64 MiB dictionary) and up to 8 deltas (`arm64Delta<N>{From,CDHash,Url,Length,DsaSignature,EdSignature,FileName,InternalUrl}`). Every signature type present on the universal enclosure must also be present on the selected variant or delta. Old clients ignore both, and native `<sparkle:deltas>` are stripped from every item, so deltas only come from those attributes.
  1. When the feed has either, `ExternalUpdateDriver.appcastDidFinishLoading` computes two host facts off the main thread before Sparkle sees the feed (`UpdateArchitecture.hostFacts`):
     - whether `/usr/bin/tar` extracts a 192-byte embedded ARM64-filtered probe correctly within 2 s, checked once per process;
     - the installed app's code-directory hash.
     Nothing of this runs outside an update check.
  2. The ARM64-filtered archive is taken only if the probe passed. Each variant is all or nothing.
  3. A delta is offered to Sparkle only if both its `From` version and its code-directory hash equal the installed app's. Its version is the item's parsed version, and an item without one gets no delta.
  4. A delta is applied without touching the installed app or the downloaded path:
     - the downloaded bytes (at most 256 MB) are read once into memory. An EdDSA host verifies that buffer directly with its old key, and a legacy DSA host uses Sparkle's check through a private pipe (`/dev/fd/<n>`). Its SHA-256 is taken from the same buffer, and the helper gets the same buffer through another pipe. The old-macOS Ed25519 verifier uses an unlinked temporary descriptor; normal delta selection already requires macOS 10.15 or later;
     - the installed app is cloned into the private folder (`clonefile`/`copyfile` without following links), and the clone must have the delta's base code-directory hash, the bundle structure and a strict signature with the designated requirement;
     - `Contents/Helpers/TelegramUpdateDelta` applies it. It is a separate executable with no entitlements (parsing in Swift, sandbox and file calls in C), never the app binary, and it takes no paths: `posix_spawn` hands it the delta on descriptor 3, the folder holding the clone on 4 and an empty output folder on 5 (`POSIX_SPAWN_CLOEXEC_DEFAULT`, empty environment), with the SHA-256 and the app's name as arguments;
     - the helper sets its own limits (300 s CPU, 1 GB per file, no core files), enters a deny-default sandbox (reads only the two folders, writes only the output folder; no network, exec, sysctl or Mach lookups such as securityd), and watches its memory footprint (1.5 GB) and the output's size (2 GB over the source). A folder it can't measure stops it;
     - it reads the whole delta into memory and checks the SHA-256 before parsing anything, then parses only that copy with the portable `UpdateDelta` module (`packages/BoundedInflate`): the xar header and table of contents (a strict XML reader, no document types), each entry's data straight from the in-memory heap (bzip2, zlib or stored) against the archived and extracted checksums, and bsdiff patches, written to a temporary file in parts of 1 MB. libxar isn't used, and no file is read twice;
     - entry paths must be relative without `.`/`..` and never pass through a link or file; entries must be files, folders or symlinks, unique, and never under a link (except the delete-only children of a folder that became a link, which are skipped), without xattrs, ACLs or BSD flags; base64 names are decoded before these checks; extracted files are 0755 or 0644, folders 0755, and `mod-permissions` may only set 0755 or 0644 (0755 on folders), so nothing can hide part of the tree; the helper writes every file, folder and link itself, relative to parent folders it opened by walking each path with `O_NOFOLLOW` from the app folders it holds, so a link swapped into the path is refused rather than followed; the source and result must match the delta's tree hashes;
     - the updater kills a helper still running after 600 s (SIGTERM, SIGKILL 2 s later), reaps it before cleanup and keeps at most 64 KB of its output;
     - the result is moved into the empty update folder and gets checks 4–6 of U6.
  5. Every failure, download or extraction, steps down one rung: delta → ARM64-filtered archive → plain arm64 archive → universal. A failed delta marks its version in `telegram.updater.noDeltaVersions` and falls back through `failedToApplyDeltaUpdate`, so a later re-check doesn't offer it again. An archive falls back through the persisted per-version marks `telegram.updater.plainArm64Versions` and `telegram.updater.universalOnlyVersions`. All three are dropped as in U7.

- U9: feed authentication in the Sparkle 2 updater. `ExternalUpdateDriver.prepareFeed` assigns each HTTP or channel request a generation. Both transports pass bytes to `receiveFeed`; on a utility queue `SignedUpdateFeed.content` validates the exact XML bytes against the pinned Ed25519 key before `SUAppcast` can parse them. The result returns to main only while its generation is current. Replacing the request, aborting it, or consuming its result invalidates the generation; late transport errors and verification results cannot change a later check. A signature failure follows the existing failed/staged-drop path and cannot publish items or release notes. Release notes use `UpdateFeed.plainText`, without the HTML importer. On macOS 10.13/10.14 the verifier calls the fork's Ed25519 implementation through the `TelegramUpdateBridge` Objective-C class (`buildbox/sparkle2/Bridge.m`), found by name at run time; on 10.15+ it uses CryptoKit. `UpdateDownload` bounds HTTP receipt to 8 MiB before appending each chunk, regardless of `Content-Length`, and rejects an oversized declared length before accepting the body. Its serial delegate queue and lock allow one completion; success, error and cancellation invalidate the session and release buffered bytes and the completion. Local feeds are read in bounded chunks from a regular, non-symlink descriptor. Tests: [test_feed.py](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/update-lab/test_feed.py), `test_ingress.py`, `test_archive_signatures.py` and `SelectionTests.swift` (both transports, cancellation and delegate lifetime, size boundaries, missing/false lengths, stale failures, valid and malformed signed XML, wrong/missing/tampered signatures, delta EdDSA selection, release notes). The production driver now implements `SPUUpdaterDelegate` and `SPUUserDriver`. Verified bytes are stored under `$TMPDIR/tg-updater` and parsed by the fork before the same signed feed is passed to `SPUUpdater`.

The DEBUG update lab additionally observes `ready → held until quit → install`, `ready 101 → rejected staged feed → install 101`, and `install → launch installed 101`. These controls only run with `TG_UPDATE_ARCH_LAB`; they do not alter release transitions. Both baseline and candidate compile the same lab controls around their respective updater implementations. [test_runner.py](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/update-lab/test_runner.py) checks lifecycle evidence, runtime evidence, budget failures and cleanup after observer errors. `test_ingress.py` exercises the real internal driver accepting signed channel bytes and rejecting unsigned ones with fixture network results. Round 5 adds separate `host 100 with framework 1.21 or 2.9.6 → signed archive/feed → installer callback → installed 101 loading framework 2.9.6` transitions in `migration.py`, with `test_migration.py` checking runtime requirements and isolated framework construction. The old-client transition uses the unchanged baseline harness; the modern transition uses the production user driver. Round 7 gives the modern feed an HTTPS enclosure and redirects its download through `willDownloadUpdate` to a regular, nonsymlink fixture under `$TMPDIR/tg-updater`; `test_migration_transport.py` tests the fork's parser and this delegate handoff. The legacy transition retains its local enclosure. The runner now builds the candidate from the production Sparkle 2 project and updater source. Its modern installation transition uses the deploy worktree’s `versions` and `sign_update` output, with a test Ed25519 key. Both runtime evidence and the paired performance budgets remain mandatory. Signed execution is pending the night driver.

Old clients. Builds before these checks (283510 and earlier) still extract next to the archive and install on a valid DSA signature alone. Whoever can hand such a client archive bytes can install any app on it by embedding a genuine signed archive. No change to new builds protects those clients while they update. What does:
- Beta and stable direct builds (`STABLE || BETA || DEBUG`) update through the files channel once a logged-in account exists (`updater_resetWithUpdaterSource(.internal(context:))`). The feed XML is the last message of `macos_beta_updates_xml` / `macos_stable_updates_xml`, and the archive is the message its `internalUrl` names; both arrive over MTProto. Without an account context, and in other build flavours, there is no channel source (`alternateUpdaterSource` returns nil). Keep posting rights on those channels and the deploy bot's token tightly held for the whole transition.
- The HTTP source is the fallback for those builds and the only source for other flavours and for clients without an account. It reads the feed from the fixed `SUFeedURL`: https://mac-updates.telegram.org/beta/versions.xml for beta, https://mac-updates.telegram.org/updates/versions.xml for stable. It downloads archives from the feed's https `url`, or from `https://<autoupdate_url_prefix host>/<environment>/<fileName>` when the server config sets a mirror (the Sparkle fork hardcodes https). TLS uses the system trust store with no pinning, and ATS arbitrary loads are on, so the feed must list only https URLs. A network attacker needs a trusted certificate for one of these hosts; control of mac-updates.telegram.org or of the mirror host is enough on its own.
- To keep old clients off the mirror for the transition release, publish its enclosure without the `environment` attribute (or without `fileName`); `SUAppcastItem` rewrites to the mirror only when both are present. The fork then keeps the feed's own https URL on mac-updates.telegram.org. Clients that can only reach the mirror fail over to the files channel if they have one (see the first point); others can't update until they reach mac-updates.telegram.org. The versions tool always writes both attributes today.
- Old clients can't be pinned to a certificate: their code has no pinning. Release the first fixed build promptly, so each client goes through one unprotected update and every later one uses the checks above.

Known residual (new clients). U6's last check runs on the update folder just before `super.install`, but Sparkle 1's Autoupdate re-finds the install source in that folder (`SUInstaller.installSourcePathInUpdateFolder`) after the app exits and moves it into place without checking it again. The folder is 0700 in the user's caches, so only a process running as the same user can swap the app in that window, and such a process can already modify the installed app. Closing it needs an installer that validates the exact bundle it installs, from a location the user's other processes can't write. That belongs to the Sparkle 2 migration (branch `sparkle2`, see its updater notes), not to Sparkle 1's Autoupdate.

Transition table:

| Event | From | To | Code |
|---|---|---|---|
| `updater_resetWithUpdaterSource` | loading / unarchiving / installing | unchanged; the source is kept as pending (fixed APP-B4) | `updater_resetWithUpdaterSource`, `applyPendingUpdaterSource` |
| same | readyToInstall | (source updated) stage newer if `force` | `updater_resetWithUpdaterSource`, `stageNewerUpdate` |
| same | initializing | driver replaced and check restarted if the source changed, else no-op | `updater_resetWithUpdaterSource` |
| same | any other | driver replaced if the source changed; `initializing` and check if `force` | `updater_resetWithUpdaterSource`, `checkForAppUpdates` |
| state leaves loading / unarchiving / installing | * | pending source applied as above | `AppUpdater.update`, `applyPendingUpdaterSource` |
| periodic tick | readyToInstall / loading / unarchiving / installing / other | stage / no-op / no-op / no-op / check | `checkForAppUpdates` |
| check starts | * | initializing | `appUpdateCheck`, `ExternalUpdateDriver.prepareFeed` |
| appcast parsed, update found | initializing | loading | `ExternalUpdateDriver.showUpdateFound` |
| download progress | loading | loading(cur) | `ExternalUpdateDriver.showDownloadDidReceiveData`, `InternalUpdateDriver.fetchArchive` |
| extract | loading | unarchiving | `ExternalUpdateDriver.showDownloadDidStartExtractingUpdate` |
| unarchived | unarchiving | readyToInstall (or promote staged) | `ExternalUpdateDriver.showReady`, `AppUpdater.promote` |
| no update | initializing | uptodate (or drop staged) | `ExternalUpdateDriver.showUpdateNotFoundWithError`, `AppUpdater.drop` |
| download/abort/installer failure | * | failed → try alternate source | `ExternalUpdateDriver.abortUpdateWithError`, `trySwitchUpdaterBetweenSources` |
| install | readyToInstall | installing | `appUpdateInstall`, `ExternalUpdateDriver.install` |

Account changes replace the network settings subscription in `ApplicationServices.observeUpdater`. Its five-second delay and source selection also apply to sign-in. Crash recovery uses `resetUpdater`.

#### APP-M4a. App updater on Windows and Linux — `packages/FoundationUtils/Sources/AppUpdates`

`AppUpdater` reports `checking → upToDate | downloading(item, received) → preparing → ready`, or `failed`. One check runs at a time on its own queue. A later check that fails or finds nothing keeps `ready`; a newer build replaces it only when it is unpacked, and `beginInstall` freezes the ready build before installation begins. Nothing in the feed is parsed before its Ed25519 signature is checked, and nothing is unpacked before the length and the signature of the archive are.

`UpdateInstallation` keeps everything in `.telegram-update` inside the app's folder, so each replacement is a rename on one disk. Each archive is unpacked into a folder of its own in `new`, and `prepared.json` names the files of the one that is ready. `journal.json` exists only while files are replaced (`replacing`) or the new build hasn't shown its window yet (`starting`). Only the copy that holds the lock (`claim`) checks, prepares, replaces or recovers. New files and the journal are flushed to the disk before the first rename, and the journal and `old` stay until every old file is back.

| Event | From | To | Code |
|---|---|---|---|
| update unpacked | — | `prepared.json` | `stage`, `commit` |
| install after exit | prepared | the app starts itself with `--install-update` and ends | `installAfterExit` |
| the lock is free | prepared | `replacing`: the old files move to `old`, the new ones into place, the program last | `replaceAndRestart`, `replace` |
| every file is in place | replacing | `starting`, the new build starts | `replace` |
| the new build shows its window | starting | no journal, `started` names the build; a missing journal is enough for the installer | `confirmStart`, `hasStarted` |
| the new build ends or stays silent for a minute | starting | the old files are back, the build is in `refused.json` and is not offered again | `replaceAndRestart`, `restore` |
| the computer stopped in between | replacing | the old files are back at the next start | `recover` |

#### APP-M5. Mini app page / browser — `packages/WebAppUI`

- Page (`WebpageModalController.swift`): `inProgress` (placeholder visible, webview opacity 0) set `true` on load (`:754-758`, `:1436`, `:1447`, `:1457`), cleared only by `didFinish` (`:1265-1267`) and `web_app_ready` (`:2922-2925`). Published `WebpageModalState` has `isLoading`/`error` (`:931-1003`), but `error` is never assigned anywhere in the controller. `needCloseConfirmation` gates close (`:1124-1133`, `:3090-3103`); `keepAliveSignal` termination closes the page (`:1448-1454`).
- Browser window (`WebappBrowser.swift`): `isHidden`, `markAsDeinit` (terminal), `visibilityGeneration` (stale-animation guard) — `show` `:1939-1946`, `hide` `:2020-2057`. Tabs state with `loadingState` + `external` (`:1564-1568`, `:2221-2234`); container shows `ErrorLoadingView` from `loadingState == .error` or `external.error` (`:1612-1660`).
- Per-account `BrowserStateContext` (`BrowserState.swift:132-520`): holder map, `show/hide(close:)`, recently-used store `BrowserRecentApps` of the portable target `WebAppState`, cancellable open with privacy confirmation (`:446-518`).

Invariants: W1 every navigation ends in loaded or failed (never "loading forever"); W2 after `markAsDeinit` no show/add; W3 recently-used store publishes every content change. W2 is well guarded (generation counter + `markAsDeinit` checks in every closure). W1 and W3 fail (APP-B5, APP-B9).

#### APP-M6. In-app purchase transactions — `packages/TelegramHelpers/Sources/TelegramHelpers/InAppPurchaseManager/InAppPurchaseManager.swift`

Per product id: `paymentContexts[productId]` (subscriber + purpose, registered on `stateQueue` at subscription `:198-240`, removed on dispose if still the same object `:233-238`). Per transaction id: `TransactionAssignments` `new → inProgress → finished` (`TransactionAssignments.swift:3-33`). Persistent `PendingInAppPurchaseState` per product (`:730-749`). Restore: `onRestoreCompletion` (`:117`, `:160-166`, `:446-485`).

| SKPaymentTransactionState | Action | Code |
|---|---|---|
| purchasing | save pending purpose if a context exists | `:330-341` |
| purchased, assignment `new` | notify subscriber `.purchased` (completes the signal), begin assignment, send receipt | `:310-321`, `:355-420` |
| purchased, `inProgress` | Ignore the duplicate assignment and keep the buyer subscribed. | [Transaction observer](../packages/TelegramHelpers/Sources/TelegramHelpers/InAppPurchaseManager/InAppPurchaseManager.swift) |
| purchased, `finished` | Finish the StoreKit redelivery and keep the buyer subscribed. | [Transaction observer](../packages/TelegramHelpers/Sources/TelegramHelpers/InAppPurchaseManager/InAppPurchaseManager.swift) |
| failed | finishTransaction, subscriber error | `:326-329`, `:208-224` |
| restored / deferred | notify only | `:322-325`, `:342-344` |
| assignment done / failed | `end`, clear pending if not superseded, notify `.assignFailed`, finishTransaction | `:425-444` |

Invariants: one receipt-assignment attempt per tracked transaction ID. A redelivery can ask StoreKit to finish the ID again. Only a new purchased transaction notifies the buyer of its product. `InAppPurchaseManagerTests` covers assignment and redelivery. The buyer completes before receipt assignment, so `.assignFailed` is unreachable in that path (APP-B10).

#### APP-M7. Widget engine XPC channel — `packages/TelegramXPC/Sources/WidgetEngineXPC`

Every widget session, engine, validator or renderer, is one channel of the shared `WidgetService` helper (`WidgetServiceHelper`, [START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services)); its role is fixed when it opens. Client: `Created → Opening → Open → Gone`. `attach` races the open reply against a 15-second deadline through `Once`. The end of the channel, an unreadable message and an unanswered open enter `Gone`; an explicit close silences the receiver first. Morph and trusted evaluation finish once, including a five-second deadline; evaluation replies are capped at 1 MiB. Diagnostic/death errors are capped at 4096 UTF-8 bytes.

`SandboxEngine.clientEnqueue` owns admission before queueing every asynchronous callback, including task notifications, logs, malformed calls and rejected actions. Queries reserve the same admission across their synchronous queue call. Binary/canvas/stats decoding enters through `SandboxRemoteClient.remoteDecode` before allocating decoded arrays. A reservation lasts through execution. Per engine: 64 MiB/1024 callbacks retained, 8192 callbacks/128 MiB per second. Process-wide: 256 MiB/8192 retained, 32768 callbacks/256 MiB per second. The first violation queues one terminal death; later calls cannot enqueue, even after the rate window expires. Request/wallet parsing and log truncation happen inside admission. Logs, diagnostic details and fatal text are bounded to 4000 UTF-8 bytes, diagnostic kinds to 64 bytes, always at scalar boundaries. The host independently caps retained log payloads at 4 MiB and diagnostic keys/details at 1 MiB, in addition to its count limits; releasing a callback lease cannot grow retained diagnostics past these bounds. Uncaught errors and their handlers receive the same bounded text. `SandboxRemoteServer` sends a task's start with the task's first callback and its end only after an announced start (nested tasks keep their depth), so a task that produces nothing, such as a timer that changes nothing, costs the client no callbacks; the shim clamps a timer nested past five levels to 4 ms (HTML), so one `setTimeout(f, 0)` chain runs at most 250 tasks a second instead of ~17 000 (`EngineTaskLimitTests.testIdleTimerTasksCostARemoteClientNoCallbacks`, `testRemoteTasksThatSayAnythingKeepTheirBoundaries`, the shim's nesting test in `shim.test.ts`).

Server: each engine channel opens one `SandboxRemoteServer`; a message that can't be read ends only its own channel. All engine message strings, data and geometry are checked before decode/dispatch. Service-owned engine and validator `JSThread` blocks, including delayed timer callbacks when they execute, run under `WidgetNativeWatchdog`: an independent timer terminates the process if native work exceeds eight seconds. Renderer entry points and rendering/cache/teardown operations use the same watchdog. The unguarded in-process engine path keeps its existing execution behavior. One engine task stops within 2 s of thread CPU and 5 s of uptime in all (`SandboxEngine.taskCpuLimitMs` / `taskWallLimitMs`, or the slice when a host configures a longer one); each inline script keeps its own 500 ms slice inside them, so a task of many scripts dies with `CPU limit exceeded: more than 2000 ms of scripts in one task` instead of holding the thread until the watchdog ends the service (25 scripts × 400 ms were a 10.2 s task). Promise jobs a task leaves pending after its bounded `settle` go on in a follow-up `jobs` task, deferred by the JS quota like a timer, so a long `await` chain finishes while the widget is idle and an endless job loop is throttled (`EngineTaskLimitTests`).

Recovery binds host-known HTML to the backend. Task start (sent with a task's first callback) enters engine work; completion enters native work because deferred layout/rasterization can still run after the script finishes. Native ownership lasts until close or failure, including when the open reply arrives after completion. The first disconnect freezes attribution only when one live session owns engine or native work; every disconnected channel uses that same classification. Shared live sessions, sessions that never started a task and ambiguous concurrent work cannot poison content. Two attributed failures from distinct helper generations quarantine the content in a bounded 256-entry process-local ledger. Duplicate channels count one process failure once, including identical HTML. At most eight failed helper generations are admitted per minute, including ambiguous failures. A local callback-budget violation is attributed to its own channel attempt without changing other sessions' active state: it only quarantines its content (two kills of the same content) and never counts toward the eight, since the helper is still alive. `HTMLWidgetStops.outcome` decides a bubble's stop: an engine process loss restarts the widget up to three times per 60 s; past that, and for the restart-budget and quarantine refusals, the bubble shows the unavailable placeholder and retries after the 10 → 300 s backoff without recording a crash, so another content's engine crash never stops an innocent bubble. The widget's own deaths (CPU, memory, callback budget, counted limits, main-thread time past its restarts) still count toward the two-crash stop. The generation of the channel groups failures. Explicit close, refusal of an unsupported backend and other reported open errors do not poison content. A channel remains single-use; recovery creates a new channel.

Renderer surfaces snapshot geometry once. Checked pixel conversion, a 16384-pixel axis bound, 256-MiB allocation bound, row/allocation padding bounds and a 512-MiB process-wide retained-surface budget cover pending, displayed and server-ring leases. A server allocation may transiently exist before its lease is rejected. Snapshot copying checks both pixels and padded row bytes against a 16-MiB budget and copies only requested rows. Reset can retain the shown lease until replacement; destroy clears pending/current/shown leases and layer contents.

Renderer diagnostics copy at most 128 UTF-8 bytes for the kind and 4096 for the detail, ending at Unicode scalar boundaries, before dispatch. Their shared main-queue admission charges both retained strings plus closure overhead; the existing 32-pending/50-per-second limits remain. `RendererDiagnosticTests` stalls main delivery under distinct multi-megabyte graphemes, checks resident growth and byte accounting, and verifies normal Unicode ordering and destruction cleanup.

Callback admission uses a lease propagated through host validation, executor delivery, main-thread handlers, messages waiting for renderer readiness and the remote renderer's FIFO outbound queue through `proxy.send`. Releasing the engine callback does not release its retained-work budget. Host destruction drops pending renderer messages and their leases; already queued outbound messages retain admission until their send finishes, including after the channel has ended. `RemoteWidgetOutboundTests` stalls the actual outbound queue while draining upstream work, verifies both byte and count exhaustion, and checks ordered task delivery and lease release after drain/teardown. Load notification delivery is idempotent; the host retains at most one unanswered post-load render acknowledgement. If the first operations arrive after that query, its answer still schedules the one follow-up query needed to confirm first content. `testDrainingLoadedCallbacksKeepOneUnansweredRenderAcknowledgement` and `testCoalescedLoadStillAcknowledgesContentArrivingAfterTheFirstQuery` cover draining floods and both first-content orderings.

Service renderers install an optional watchdog hook at metered layout and native raster execution, including both deferred tile jobs and layer/backing-store drawing. Queued jobs capture the hook and start its deadline when they execute. The service's immediate, delayed and urgent scheduling paths guard their execution too; queue and timer waiting is outside the deadline. In-process renderers leave the hook unset. `RemoteWidgetRenderer` forwards task boundaries through the same FIFO outbound queue as operations and queries, preserving the native renderer's existing task coalescing.

The service waits for the first operations before producing a frame, so an empty startup frame cannot consume the interval preceding the first content frame. Nested startup tasks wait for their outer boundary. A layout query releases this wait even inside a task, including the post-load query for a widget with no operations. After startup the existing frame pacing applies. `WidgetRenderStartupTests` covers configuration-only startup, operations, nested tasks, layout queries, empty widgets and noncanonical JSON.

Service frame pacing (`WidgetRenderSession.tick`): the frame clock is a leaky bucket, `lastFrame = max(lastFrame + interval, now - interval)`, the same rule as the client's receiver, so timer lateness never accumulates; a continuous ambient animation stays at its 60 fps target, and after an idle gap at most one extra frame may follow immediately. One process-wide `beforeWaiting` observer (order 2000001, after Core Animation's commit) ticks every open session under one watchdog lease per pass; it is added with the first session and removed with the last. A tick first asks the ring whether anything changed (`WidgetFrameRing.needsRender`: a pending full frame, a new root or size, or a non-empty `CARenderer.updateBounds`, which also covers running Core Animation animations); only then does it look for a free slot and take the render path. The idle trim keeps one repeating timer per session: rendered frames only record their time, the timer moves its fire date while frames keep coming, trims 2 s after the last frame and then parks at `distantFuture`. The animation timer records its due time instead of reading `fireDate`. Canvas changes (`setSize`/`setViewport` that regrow the canvas) on a hidden session that already produced a frame resize only the stage, then release the ring and reset the client; they neither allocate surfaces nor render while hidden, and `setVisible(true)` rebuilds the ring at the new size. A hidden session that has not produced its first frame keeps allocating so offscreen preparation still delivers one. `WidgetRenderPacingTests` covers ambient pacing (≥ 58 fps at a 60 fps target), hidden resizes before and after the hidden trim, render-path entries with nothing to draw for 24 idle visible sessions beside an animation (and reports their per-pass main-thread cost), and observer removal.

Regression coverage: `CallbackAdmissionTests` stalls both the engine and downstream host queues, checks renderer-readiness retention and timer-fired native stalls, floods all 21 asynchronous sink methods and rejected queries, tests rate exhaustion and a stalled native thread. `WidgetEngineXPCTests.testCrashedContentIsQuarantinedBeforeAnotherStart` verifies one recovery then quarantine; `testSilentOperationsHaveAWholeRequestDeadline` verifies silent RPCs. `SurfaceAdmissionTests` covers extreme geometry, row/allocation padding, metadata snapshots, aggregate lease release and padded snapshot allocation. `RemoteWidgetDestructionTests` covers shown/pending/late lease teardown.

`WidgetEngineRecoveryTests` covers duplicate content in one failed process, frozen ambiguous attribution, shared live sessions around one active engine, completion → native failure → reopen quarantine, native ownership cleanup, independent callback-budget failures, callback-budget kills that quarantine without refusing other widgets and process failures that still fill the restart budget; `HTMLWidgetStopsTests.testServiceStopsNeverCountAsTheWidgetsOwnCrash` covers the bubble's outcomes. `CallbackAdmissionTests` drains oversized combining-grapheme logs and diagnostics through a live host, checks retained byte caps, and verifies Unicode boundaries and uncaught-error delivery. The signed lab measures peak RSS while draining distinct multi-megabyte grapheme clusters below the callback rate limit. `testHealthySessionsCanReopenAfterAnotherSessionFails` reopens duplicate and distinct healthy sessions across repeated shared disconnections. `DeferredNativeWatchdogTests` stalls deferred layout and raster execution while keeping scheduled waiting outside the deadline. `RemoteWidgetTaskTests` verifies operation/query ordering and one native layout for seventeen operation batches over the shared channels. The lab separately expires stalled timer, deferred-layout and raster child processes and records per-sample rendering phases without changing the existing latency budgets.

#### ModelPreview import admission and recovery — `packages/ModelPreviewUI`

| State / event | Guard and transition |
|---|---|
| New UI request | `ModelPreviewStore` retains at most 64 distinct loading sources and 64 consumers per source. Requests try remote admission immediately. Busy keeps consumers loading and schedules one shared 100-ms retry wakeup; canceled consumers are pruned before retry. Overflow completes without negative caching. |
| New host request | Reserve one of eight tickets before opening a descriptor or queueing work; reject excess as retryable busy. Input must be a read-only regular file of at most 64 MiB (4 MiB for plugins), checked on both sides. Store retries pass the original deadline, so waiting plus the eventual import share the existing 30-second whole-operation budget. A request without a deadline may wait 240 seconds for the imports ahead of it. |
| Host queue admission | Reject quarantined content or a request whose deadline expired; answer busy after eight failures blamed on a model within a minute. The request then belongs to the isolated transport ([START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services)), which sends one import at a time and only after the helper answered its start frame, so a launch failure or an older connection cannot quarantine a waiting model. |
| Every consumer of a loading source cancelled | The store withdraws the request (`cancelIfWaiting`): one that still waits completes with `cancelled` and frees its ticket; an active import keeps running and caches its model. A consumer that re-requests in the same main-queue turn joins the running import instead. If new consumers joined before the `cancelled` reply, the store restarts with a fresh whole-operation deadline. Late replies are matched by a per-attempt token. |
| Host idle | 60 s after the last request finishes, the transport stops the helper without counting a failure; the next request starts a new one. |
| Model cache | Decoded models are bounded by bytes (256 MiB, cost = geometry + normals + texcoords + indices + texture pixels) and 32 entries, instead of 6 entries regardless of size. |
| Bubble receives no model | A final failure (service error, unreadable, quarantined, invalid payload, unsupported) shows the failed state. A transient one (timeout, connection, busy expiry, store overflow) keeps the bubble loading; it retries when the bubble returns to a window or the pointer enters it. |
| Service admission | One connection and one import at a time. The host ends the helper after 20 seconds of one import, and the helper ends itself one second later. An import whose caller's deadline passed may still finish within its 20 seconds before the helper is replaced. |
| Reply ingress | A payload up to 128 KiB travels in the frame, a larger one in one IOSurface whose size is checked against the declared count; data over 128 MiB (16 MiB for plugins) or any other attachment is an invalid reply. The app copies the surface once and only decodes the copy. Aggregate retained replies over 256 MiB produce retryable busy. |
| Reply consumption | Remove pending state and close its fd exactly once. Retain admission through `ModelPreviewStore` decoding via the consume/release callback. Busy releases its ticket before retry scheduling. Retry expiry delivers once without negative caching; permanent failures keep their existing cached failure behavior. |
| Crash / timeout / malformed reply | The transport replaces the helper and the waiting requests go to the new one. A lost connection, an expired 20-second time limit, a malformed frame or an invalid reply quarantines the import that was running, using SHA-256 plus format, and counts one failure. A caller's deadline, a failed launch and reply-budget pressure never poison content; failed launches are only delayed, up to 2 s. Persist the newest 256 entries for this build in a `FailureLedger`. Hash normal requests only when a same-format/same-size quarantine candidate exists. |

`ModelPreviewRemoteTests` covers refused inputs, bounded descriptors, hostile replies (short, oversized, foreign or extra surfaces, files, empty data), active-versus-waiting crash attribution, the execution time limit against the caller's deadline, the restart budget, withdrawal of waiting requests and a missing helper. `ModelPreviewAdmissionTests` covers read-only/regular-file checks, cross-path content quarantine and bounded persistent ledger loading; `ModelPreviewPolicyTests` covers tickets and the reply budget. `ModelPreviewStoreTests` covers nine concurrent preview consumers recovering after eight-ticket pressure, bounded waiting, cancellation, shared-source coalescing, busy expiry, permanent errors and the original deadline across retries. `ModelPreviewPayloadTests` and `ModelPreviewCoreTests` retain format, geometry, texture and stage coverage. The signed harness (`packages/PlatformMac/Harness/IsolatedXPC`) imports small and large models in the sandboxed helper and kills it mid-import.

`ModelPreviewStoreTests` also covers withdrawal of abandoned offscreen imports (service imports 7 → 2 for one visible model behind five abandoned ones), an immediate re-request joining a running import, transient versus final failures, and the byte-bounded model cache.

#### APP-M8. Sleep/wake and presence — `packages/TelegramContext/Sources/TelegramContext/AccountPresence.swift`

`AccountPresence` follows the accounts of `OpenAccounts` on every platform. Every opened account keeps its connection (`shouldBeServiceTaskMaster`) unless the system sleeps; it stays connected while only the displays do, so that calls and messages still arrive. The primary account and an open support account are online while the displays are awake, the app is active, not hidden and not locked, and the last input is less than 30 s old. The state is read again and set on every account when the app becomes active, resigns or hides, when the lock or the sleep state changes, and every 5 s.

#### APP-M9. Crash marker / recovery — `packages/FeatureScreensUI/Sources/FeatureScreensUI/CrashRecoveryUI`, `AppDelegate.swift:1408-1440`

`Disarmed → Armed` (`launchApp` `AppDelegate.swift:593`, after recovery `:1428`) → crash writes marker (C signal handler) → next launch: read+clear (`:1409-1411`), instant crash (`elapsed < 15 s`, `CrashMarker.swift:18-20`) → modal recovery (`CrashRecovery.swift:174-228`, update sub-state mirrored from APP-M4 via `crashRecoveryUpdater` in `Telegram-Mac/updater/AppUpdater.swift`, on Linux and Windows from APP-M4a via `StartUpdates.recovery`) → continue / reset data / install. Clean quit disarms+clears (`AppDelegate.swift:1664-1669`). Recovery UI coalesces state updates (`CrashRecovery.swift:243-258`). No reachable invalid transition found (the "Continue" button stays enabled during `.installing`, `CrashRecovery.swift:133-134`, which only lets launch proceed while Sparkle relaunches — cosmetic).

#### APP-M10. Account selection and sign-in

`ApplicationLifecycle` in `Telegram-Mac/app/AppDelegate.swift` owns the displayed primary account. `observeAccounts` follows the two independent streams from `SharedAccountContext.activeAccounts` on the main queue. Sign-in can overlay a running account.

| Event | Transition | Effect |
|---|---|---|
| Cold lock required | `launching` → `coldLocked` | See APP-M2. |
| New primary selected | Keep the displayed account until the replacement is ready | `primaryAccountLaunch` cancels superseded initial data reads. `observeAccounts` cancels the previous readiness subscription, including delivery queued on main. |
| Ready | → `main(new)` or `locked(new)` | `selectPrimary` stops the previous agent, detaches its root, activates the new account, runs its launch action and replays pending links. |
| Primary cleared | → `signIn` or `locked(nil)` | Cancel pending readiness, detach the old account and reset analytics and assistant state. |
| Passcode engaged | → `locked(primary)` | Keep the account mounted. APP-M1 owns deferred actions. |
| Passcode released | `locked(primary)` → `main(primary)` or `signIn` | Resume without reinstalling the account. |
| Login account changed | Preserve the primary | `presentSignIn` closes the old modal and shows the new one if present. |

`ApplicationServices` owns app observers, appearance and the replaceable updater subscription. `stopServices` disposes app and account subscriptions at termination. Each `AuthorizedApplicationContext` owns its per-account subscriptions. Use the archived [app-lifecycle tests](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/app-lifecycle/run.py) for the offscreen transition tests and `python3 -B tools/tests/passcode-integration/run.py --launch` for cold launch, migration, lock models and local wipe.

#### APP-M10a. Launch window reveal — `AppDelegate.swift` (`hideWindowUntilLaunchContent`, `revealLaunchWindow`)

AppKit orders the main window front by itself right after `applicationDidFinishLaunching` returns (`-[NSApplication _sendFinishLaunchingNotification]` picks it as the best key window candidate), long before any content exists. The window therefore starts transparent and becomes opaque only once something is in it.

States: `Hidden` (alpha 0, reveal work pending) → `Revealed` (alpha 1, no pending work). Reveal lays out and displays the window and flushes the Core Animation transaction before setting alpha, so the first visible frame already has the content.

| Event | From | To | Code |
|---|---|---|---|
| `applicationDidFinishLaunching` with a container | — | Hidden, 1.5 s fallback scheduled | `AppDelegate.swift:358` |
| authorized context ready, root view added | Hidden | Revealed on the next main-queue turn (after the chat list's transition finishes) | `AppDelegate.swift:1112` |
| unauthorized context shown (login modal) | Hidden | Revealed after `LoomScreens.present` | `AppDelegate.swift:1143` |
| cold start passcode modal shown | Hidden | Revealed after `LoomScreens.present` | `AppDelegate.swift:604` |
| database key migration or account upgrade progress shown | Hidden | Revealed | `AppDelegate.swift:717`, `:822` |
| fallback timer | Hidden | Revealed (blank window, as before this change) | `AppDelegate.swift:418` |
| any reveal | Revealed | Revealed (no-op) | `revealLaunchWindow` guard |

Invariant: a launch path that puts UI into the main window must call `revealLaunchWindow()`; a missed path shows the window only after the 1.5 s fallback.

#### APP-M10b. Work kept off the launch path

The account postbox rebuilds its unread counters on every open as a safety net (`PostboxImpl.init`, `submodules/telegram-ios/submodules/Postbox/Sources/Postbox.swift`). It used to run inside the open's first transaction, so every read the launch makes (account state, launch settings, folders, the chat list) waited behind it: 41 ms in Release, about 100 ms in Debug.

| Stored flag at open | Rebuild | Code |
|---|---|---|
| set (unread version bump, or an earlier open whose rebuild never ran) | in the open's first transaction, as before | `PostboxImpl.init`, `reindexRequired` |
| clear | a separate transaction `routineUnreadReindexDelay` (2 s) after the open; the flag stays set until it commits | `PostboxImpl.init`, `queue.after` |
| temporary or cache-less postbox | none | |

Invariants: the flag is cleared only by a finished rebuild, so a quit before the delayed one leaves it set and the next open rebuilds inline; the delayed rebuild goes through `Transaction.reindexUnreadCounters`, so open views get the corrected totals.

Recent chats in the system search (`SpotlightContext`, `packages/AppWiring/Sources/AppWiring/SpotlightContext.swift`, one per open account in `SpotlightAccounts`, used by the Mac app and `TelegramStart`) go through `PlatformSearchPublisher` to `Platform.current.searchIndex` on a serial utility queue. The publisher lives only on that queue: it sends nothing until the hidden chats are known, checks every list against the latest hidden chats when it applies the list, and removes a chat as soon as it is hidden. `deinit` removes the published entries there, after any update already queued. The keyboard-language cache (`LocalAgentLanguages.keyboardLanguages`, main thread only because of TIS) is filled 3 s after launch instead of before `NSApplicationMain`; until then only main-thread callers, which read it fresh, see keyboard languages.

#### APP-M11. Dictator from Settings: install, update, uninstall. `DictatorInstaller` in `tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent/DictatorInstaller.swift`, checks in `DictatorInstall.swift`, panel in `packages/AIAssistantUI/Sources/AIAssistantUI/DictatorController.swift`

The Settings row "Dictator" (every build: Debug, Beta, Stable and App Store) opens the Dictator panel. The installer is a main-queue singleton whose state (`app`, `task`, `notice`) feeds both the row and the panel.

**States (`task`):** `idle`, `checking` (loading the update list of the Dictator channel), `downloading(percent)`, `installing` (unpacking, checking and moving on `workQueue`), `quitting` (waiting up to 60 s for Dictator to quit), `removing` (moving it to the Trash). `notice` keeps the last outcome: up to date, an available build, a local build, installed, updated, uninstalled, or a failure message. `app` is re-read from LaunchServices when Telegram becomes active and when Dictator launches or quits.

**Invariants:**
1. One task at a time: install, check, update and uninstall start only from `idle`.
2. Every way out of a task returns to `idle`: success, a list or download error, a failed check of the download, a stall of 120 s without progress, and Dictator not quitting within 60 s.
3. Nothing reaches Applications unless it is the announced build of `org.telegram.agent-harness`, signed by team 6N38VWS5BX (`SecStaticCodeCheckValidity` with `anchor apple generic`). An update replaces the installed bundle under its own name and folder.
4. A copy built on this Mac (build 1 or lower) is never replaced from the channel.
5. A late download step, install result or Trash result after the task ended is ignored: each handler checks the task first.

| Event | From | To / effect | Code |
|---|---|---|---|
| Install | idle, no app | checking; request the update list; arm the stall timer | `install(account:)` |
| Install while installed | idle | open Dictator | `install(account:)` |
| Check for Updates | idle | checking → idle with up to date, available or local | `checkForUpdates(account:)`, `decide` |
| Update to a build | idle, published app | downloading → (quitting if running) → installing → idle, updated; reopen | `update(to:account:)`, `downloaded`, `place` |
| download progress | checking, downloading | downloading(percent); re-arm stall | `progress` |
| install result | installing | idle with installed/updated and open the app, or idle with the failure | `placed` |
| Uninstall | idle, app | (quitting if running) → removing → idle, uninstalled | `uninstall`, `quit` |
| Dictator doesn't quit in 60 s | quitting | idle; failure | `quit` → `fail` |
| list or download error, no build for this Mac | checking, downloading | idle; failure | `error:` → `fail` |
| 120 s without progress | checking, downloading | idle; failure; the download is disposed | `armStall` → `fail` |
| Telegram active, Dictator launched or quit | any | re-read `app` | observers in `init` |

Tests: `DictatorInstallTests` (choosing the build, the destination, refusing anything but the announced signed app, a real archive, replacing a copy under its own name, the update decision, reading an installed copy). The account-driven parts (download, quit, Trash) have no unit test.

#### APP-M12. Dictator keeps the Mac awake

`KeepMacAwake` in `tools/agent-harness/Sources/AgentHarnessApp/KeepMacAwake.swift:28` owns the persisted `keepMacAwake` preference (default off), one optional IOKit assertion and one weakly capturing monitoring timer. `AppPresence` owns it for the app's lifetime. `HarnessController.swift:242` applies the preference before starting the control server, background VM setup or agent.

Invariants: all transitions run on the main actor; at most one assertion is owned; an inactive assertion is released before replacement; a failed release retains ownership and blocks replacement; quit is terminal and preserves the preference. The assertion prevents idle system sleep, while the display may turn off and lid-closed sleep still follows macOS clamshell requirements.

| State / event | Transition and effects |
| --- | --- |
| Launch, preference off | No assertion or monitor. Log off. |
| Launch or toggle on | Persist on when changed; acquire `PreventUserIdleSystemSleep` with the reason `Dictator: keeping the agent reachable`. Monitor every 10 seconds with 1 second tolerance. |
| On, assertion still active | Keep the existing assertion without retaining or creating another. |
| On, assertion lost or inactive | Log the loss; release the old ID, then create one replacement. Missing IDs (`not found` or `bad argument`) have no remaining ownership. |
| Creation fails | Log the IOKit status; retain the enabled preference and retry on the monitor. |
| Release fails | Log the IOKit status; retain the ID and retry, without creating another assertion. |
| Toggle off | Persist off; release the assertion and invalidate the monitor after release succeeds. |
| Quit requested or app terminates | Mark stopped, release and invalidate monitoring. Late refreshes and toggles cannot reacquire. A second stop retries a failed release. |
| Owner deinitializes | Invalidate monitoring and attempt to release any remaining assertion. |

Regression coverage: `AgentHarnessAppTests/KeepMacAwakeTests.swift` covers default off, one assertion across refreshes, off, 100 repeated toggle cycles, quit, owner release, persistence at launch, lost/inactive assertions, both missing-ID return codes, and create/release failure recovery.


### Bugs

#### APP-B1. Idle auto-lock is permanently disabled after the first manual lock (Cmd+L) or macOS screen lock
- **Impact: High** — security feature ("auto-lock after N minutes") silently stops working for the rest of the process; a user who pressed Cmd+L once (or whose screen locked once) can leave the Mac unlocked and Telegram never locks.
- **Status: FIXED.** The lock trigger is now `PasscodeLockTrigger` (`packages/FeatureScreensUI/Sources/AppRecovery/PasscodeLockTrigger.swift`). A manual or screen-lock trigger runs `lock |> then(idle)`, so the idle poll resumes after the one-shot trigger completes; once unlocked, the poll's next `false` also clears the latched `true` that `AppDelegate.passlock` replayed. Regression test: `PasscodeLockTriggerTests.testIdleTriggerStillFiresAfterManualLock` (new `PasscodeUITests` target and scheme).
- Evidence:
  1. The only idle-timeout source is installed once at init: `SharedNotificationManager.swift:276-306` (`_passlock.set(passlock)` at `:306`). No other code re-installs it (`_passlock.set` appears only at `:306`, `:314`, `:344`).
  2. Cmd+L: `ApplicationContext.swift:704-726` (also `SupportAccountContext.swift:153-158`) calls `updatePasslock(tx)`, which does `_passlock.set(signal)` (`SharedNotificationManager.swift:310-315`).
  3. Screen lock: `screenIsLocked` does `_passlock.set(accountManager.transaction{…})` (`:341-352`) — even when no passcode is set (the transaction returns `false`).
  4. `Promise.set` disposes the previous source (`Promise.swift:28-52`, `MetaDisposable.set`), so the 10-second poll subscription is gone.
  5. After the user unlocks (`PasscodeLock.completePasscodeUnlock` → `SharedNotificationManager.swift:226-255`), `_passlock`'s source is the completed one-shot transaction; nothing re-arms the poll. Invariant I1 is violated until relaunch.
  6. Secondary effect (I4): `_passlock` keeps its last value `true`, and `AppDelegate.passlock` (`AppDelegate.swift:237-241`) replays it to every new subscriber: the free-space warning (`AccountContext.swift:869-877`) and the auto-archive suggestion (`ChatListController.swift:1655-1677`) are suppressed forever; `WalletWordsController.swift:125-150` consumes the stale `true` synchronously at subscribe (while `close` is still nil) and its `take(1)` disarms "dismiss on lock"; `WalletTransactionController.swift:1878-1883` calls `invalidateCommentSession()` immediately on open.
- Minimal fix: never replace the poll. Install `_passlock` once as `merge(poll, manualTriggers.signal())` with a `ValuePipe<Bool>`; `updatePasslock`/`screenIsLocked` push into the pipe (keep the `!passcodeLock` guard). Expose the lock **state** (`isPasscodeLocked`, `:156-158`) instead of the trigger to `passlock` consumers.
- Testability: not testable in place (app target, `AccountManager`, global `SystemIdleTime`). Extracting the trigger composition into a small type in `PasscodeUI` (inputs: tick signal, `idleTime: () -> Int64`, timeout signal, manual-trigger pipe, `isLocked: () -> Bool`) makes it a pure SwiftSignalKit unit testable in XCTest (regression: "manual trigger, unlock, then idle > timeout still emits true"). `PasscodeUI` has no test target yet; add one like `packages/FeatureScreensUI/Package.swift:72`.

#### APP-B2. `passcodeLock` latches `true` with no lock UI (logout from the lock screen, or a lock trigger while no account is logged in)
- **Impact: Medium** — after logging back in during the same run: the account never reports online (presence), every notification is redacted ("locked" preview, no sender/reply), Cmd+L and auto-lock are inert, the status-bar lock state is stuck, and `PasscodeSession.setApplicationAvailable(false)` stays set (resource-scoped wallet passcode sessions unavailable). Fixed only by a relaunch.
- **Confidence: CONFIRMED** (both paths traced)
- **Status: FIXED.** The lock pipeline now maps the lock screens' results through `passcodeLockIsActive(unlockedByWindow:loggedOut:)` (`Portable/PasscodeLockState.swift`):
  - With no window to put a lock screen on, it reports unlocked; the first emission is also `false` then, so nothing flickers.
  - Logging out from a lock screen sets a `loggedOut` promise when the logout completes, which releases the lock and closes the lockers.

  Regression tests: `PasscodeLockStateTests`. The wiring in `AppLock` has no unit test.
  - A window whose Loom lock screen can't be built (`PasscodeLockController(...)` returns nil) is not a window without a lock: it appends `.single(false)`, so the app stays locked with that window hidden rather than unlocking (source check in `PasscodeLockFlowTests`).
- Evidence, path (a): logout from the lock screen
  1. Lock created per context with `unlocked = ValuePromise(false)` (`SharedNotificationManager.swift:213-223`); the unlock signal is `combineLatest(doneValues)` → `false` only when some controller reports `true` (`:226-233`).
  2. "Log out" → `logoutImpl()` → `SharedNotificationManager.logout()` (`:321-330`) → on completion the lock just calls `close()` (`PasscodeLock.start`, `lockModel.logoutImpl`); `unlocked` is never set to `true`.
  3. So `start(next:)` (`:237-256`) never receives `false`; `_lockedValue.passcodeLock` stays `true`, `lockers` keep the closed controllers.
  4. `updateLocked` is the only writer (`:148-154`) and is reached only from `:253-255`, `:354-356`, `:361-363` — nothing resets it on logout or on the next login (no relaunch, `SharedAccountContext` simply moves to the auth context).
- Evidence, path (b): trigger with no authorized context
  1. Normal logout from Settings does not clear the passcode (`setAccessChallengeData(.none)` exists only in the lock-screen logout, `SharedNotificationManager.swift:328`).
  2. On the auth screen, the poll (`:276-303`) or `screenIsLocked` (`:341-352`) emits `true`. `enumerateExternalChatContexts`/`enumerateAccountContexts` (`AppDelegate.swift:571-580`) enumerate nothing, so `signals == []`, `combineLatest([])` is `.single([])`, mapped to `true` (`:226-234`) → `passcodeLock = true` with no controller to unlock it. Invariant I2 violated.
- Consequences after the next login: `updatePeerPresence` requires `!passcodeLock` (`AppDelegate.swift:1327-1333`) → `presentAccountStatus=false` → `shouldKeepOnlinePresence=false` (`SharedWakeupManager.swift:179`); notifications read `data.isLocked` (`SharedNotificationManager.swift:553-556`, redaction at `:634`, `:652-654`, `:711-718`); `updatePasslock` guard (`:311-313`), `screenIsLocked` guard (`:343`) and poll filter (`:300-302`) all drop lock requests.
- Minimal fix: (1) in the lock pipeline, do not enter Locked when `signals.isEmpty` (emit `false`/skip); (2) when logout from the lock screen completes, report unlock (set `_doneValue` to `true`, or have `logout()` call `updateLocked { $0.withUpdatedPasscodeLock(false) }` and empty `lockers`).
- Testability: same extraction as APP-B1. A tiny "lock session" reducer (`lock(windows:)`, `unlock`, `logout`, `windowsEmpty`) is pure and XCTest-able; the current code is not (app target, `appDelegate` globals).

#### APP-B3. Login: phone step stays `locked` forever after a send-code timeout
- **Impact: Medium** — on a slow or blocked network (where users need a proxy), dismissing the connection alert or picking "Use proxy" leaves the phone input and Next button disabled; the user must quit the app to retry.
- **Confidence: CONFIRMED**
- **Status: FIXED.** The timeout branch now applies `AuthController.stateAfterSendCodeTimeout` (clears `locked`) before showing the connection alert, and "Use proxy" calls `openProxy()`. "Try again" re-locks through `sendCode` as before. Regression tests: `AuthSendCodeTimeoutTests` (new `AuthUITests` target and scheme).
- Evidence:
  1. `sendCode` sets `locked = true` (`AuthController.swift:1262-1266`).
  2. The request has `timeout(20, alternate: .fail(nil))` (`:1267-1273`).
  3. Error handler: a non-nil error clears `locked` (`:1290-1296`), but `error == nil` (timeout) only shows an alert (`:1297-1305`); "Try again" (`.basic`) re-calls `sendCode`, "Use proxy" (`.thrid`) does `break`, and Cancel/Esc go to the default no-op `cancelHandler` (`AlertsUI/Alerts.swift:34-36`, `:39-68`). In these two exits `locked` is never reset.
  4. `Auth_PhoneNumber.swift:150-154` drops Next while `locked`; `:235-244` disables the input. No other transition resets `locked` at this step: QR toggle (`AuthController.swift:716-721`), Back (`cancelOrBack` `:404-415` does not touch `locked`; Back is hidden at the phone step anyway, `:1338`), and state-view emissions (`:500-507`) do not touch it.
  5. Also, "Use proxy" does not open the proxy screen (`:1302-1303`), although `openProxy()` exists (`:572-594`).
- Minimal fix: clear `locked` (and set a timeout error) in the `error == nil` branch before showing the alert; wire `.thrid` to `self?.openProxy()`.
- Testability: not in isolation today (transitions are closures inside `viewDidLoad`/`updateState`, `UnauthorizedAccount` needed). Extract `AuthController.State` updates into a pure reducer (`reduce(state, .sendCodeTimedOut)`) in AuthUI, then add an AuthUI test target; the reducer needs no AccountContext.

### Sparkle 2 production adapter (night sparkle2-b, round 2)

Builds made with `TELEGRAM_FEED_CHANNEL` store the private feed URL and `TelegramDisableUpdateChannel = true` in the synchronized source plist before archiving and signing. For these builds, `makeUpdateDriver` always creates `ExternalUpdateDriver`, `alternateUpdaterSource` returns nil, and `setAppUpdaterBaseDomain` clears domain overrides. Initial checks, retries and staged checks therefore use the private HTTP feed and cannot enter the Telegram XML/archive transport. Without the variable the plist stays byte-identical and source selection is unchanged. [test_feed_channel.py](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/update-lab/test_feed_channel.py) executes the plist transformation and compiles the production driver-selection, fallback and domain functions for both cases.

The workspace builds `core-xprojects/Sparkle2/Sparkle.xcodeproj`, generated from the pinned fork by `buildbox/sparkle2/project.py`. It retains the fork’s configuration and helpers, removes unused XPC targets from the framework’s dependencies and package-manager dependencies used only by command-line utilities, and disables the legacy updater classes. The app embeds Versions/B through `buildbox/embed-sparkle2.sh`; an incorrect framework version, stale Versions/A, or XPC services fails the build. App Store embedding removes Sparkle.

`ExternalUpdateDriver` owns one `SPUUpdater`, its signed feed, user-driver replies, and cancellation generation. `InternalUpdateDriver` supplies channel bytes and archives through the same authenticated path. Selection validates the original item’s eligibility, transforms the enclosure for architecture/BCJ/custom delta, and returns a top-level item without native Sparkle deltas. Only a selected custom delta reaches the helper adapter. Validation errors may retry delta → full thin archive → plain arm64 → universal; permission failures do not.

Autoupdate compiles `buildbox/sparkle2/Extraction.swift` (the extractor, `UpdateArchive`) and `Telegram-Mac/updater/UpdateVerification.swift` (shared with the app) directly; Objective-C reaches the extractor through the `TelegramUpdateExtraction` class declared in `buildbox/sparkle2/Extraction.h`. Its Autoupdate adapter authenticates the held archive descriptor, extracts with the existing checks, or runs the installed `Contents/Helpers/TelegramUpdateDelta` with descriptor inputs. The fork still performs its EdDSA and old designated-requirement checks. Before final installation, the adapter repeats bundle structure, version, and signing checks on the prepared app. This does not claim to remove the residual same-user race between the final check and filesystem replacement.

| State | Event | Next state and effect |
|---|---|---|
| Checking | Authenticated eligible item | SPU delegate selects architecture/variant; user driver starts download |
| Channel download finishes | Export reaches the adapter | Own the export before dispatching to main, move it into the adapter directory, and delete its export directory; a cancelled generation drops the owned export without publishing progress or completing the request (`InternalUpdateDriver.fetchArchive`, `OwnedArchive`) |
| Local archive handoff | Sparkle reports download progress | Preserve the completed channel progress while Sparkle reads the local archive (`ExternalUpdateDriver.showDownloadDidReceiveData`) |
| Downloaded | Installer begins extraction | Remove the adapter directory after Sparkle has downloaded its copy; Autoupdate runs Telegram’s extractor (`ExternalUpdateDriver.showDownloadDidStartExtractingUpdate`, `TelegramUpdateExtraction`) |
| Active adapter | Failure, cancellation, or application termination | Remove the adapter directory explicitly; queued owned exports also observe termination and clean up before process exit (`InternalUpdateDriver.abortUpdate`, `OwnedArchive.removeExport`) |
| Ready | New staged feed is unsigned, malformed, ineligible, or no newer | Keep the original ready updater |
| Ready | Authenticated newer eligible staged feed | Keep the old ready session and its install reply; prepare the replacement in a distinct installer service namespace |
| Replacing ready | Replacement fails | Drop the replacement; the original extraction and install reply remain available offline |
| Replacing ready | User installs original | Cancel the staged session and invoke the original install reply |
| Replacing ready | Replacement reaches ready | Promote it, cancel the original installer, and release the old driver |
| Ready | Quit or install | Set the installer relaunch choice separately from the installation veto, then send the SPU install reply; quit returns `terminateLater` from `applicationShouldTerminate`, then replies asynchronously after the stage-2 acknowledgement or a five-second abort deadline |
| Ready or staged | Target exits without explicit handoff | Do not install; an invalidated updater connection cleans up the uncommitted session |
| Failed variant | Retry permitted | `prepareFeed` moves the driver to `fetching`, which drops the previous handoff and termination retry; a fresh installer namespace prevents resuming the failed installer; callbacks from superseded SPUUpdater objects are ignored |
| Any active check | Account settings change | Existing APP-B4 pending-source gate continues to own the session |

The generated framework sources share a per-attempt namespace across updater probes, launcher jobs, installer connections and progress services. The installer checks the original host identifier and retains all signature checks. It installs only after explicit handoff, so overlapping ready and staged sessions cannot both install on termination. Archive filenames come from the selected enclosure URL, independently of HTTP Content-Disposition. Tests: `test_lifecycle.py`, `test_installer_sessions.py`, `test_review_regressions.py`, `test_runner.py`, and the signed `bad-arch-signature`, `staged-offline`, `staged-refresh`, `ready-tamper`, `install-on-quit`, and `http-filename-*` scenarios.

Round 3 fixes the generated project's basename-only source references so the framework actually compiles the updater, installer driver, launcher and download adapters together. `test_production.py` checks all eight adapters through the production targets' source phases and their generation phases. The lab's measurement lifecycle is now `harness running → harness exited → target terminated → installation confirmed`, with RSS sampling active throughout. Relaunch waits for the installed app's launch record; migrations execute the installed app to confirm its framework. Installer jobs launched by launchd and their descendants are included in the aggregate RSS budget, including reparented delta helpers. Timeout, unavailable process sampling, and missing completion evidence fail acceptance. `test_measurements.py`, `test_runner.py`, and `test_migration.py` cover these measurement transitions on both paths.

Round 4 moves the quit handoff out of `applicationWillTerminate`. `installAtTermination` owns one completion and one cancellable deadline; acknowledgement, failure, abort, and timeout consume it once. It never pumps a nested run loop from the main dispatch queue. `test_lifecycle.py` delivers the SPU reply asynchronously while quitting from that queue. `test_consumers.py` compiles the complete update-row function and Settings state-text closure against Sparkle 2; the signed runner includes these checks before installation scenarios.

For ordinary user-domain installations, the generated launcher starts only Autoupdate. Its local `SPUInstallerAgentProtocol` implementation observes all matching executable processes with dispatch process sources and their start times, sends the standard quit AppleEvent, and relaunches through LaunchServices. It invalidates the monitors with its owning installation session. It does not create a separate progress window; the app user driver owns progress until termination. Privileged/root installations keep Sparkle's external Updater.app agent. Both helpers are still embedded. Ready and replacement sessions retain independent validation, extraction and explicit-handoff state; eliminating their resident AppKit progress apps avoids the roughly 60 MiB per-session cost observed in round 3. The signed runner retains its original aggregate RSS and latency limits; current signed measurements are required before declaring those limits satisfied. `test_local_agent.py` checks target liveness, termination delivery, already-exited targets and the generated launcher routing; `install-on-quit`, `relaunch`, `staged-refresh`, `staged-offline` and migration scenarios cover the complete signed path.

Round 5 resets the reused driver's handoff state when a new feed attempt starts. An archive validation failure can now recover through universal fallback, reach ready, and send exactly one install reply on quit. `test_recovered_archive_failure_installs_on_quit` reproduces that combined transition, and `fallback-install-on-quit` adds it to both signed paths. The existing staged, stale-callback and asynchronous-quit tests guard neighboring transitions.

The final beta review adds `test_archive_handoff.py`: owned export transfer and failed storage, cancellation and termination before queued delivery, explicit adapter cleanup on extraction/failure/cancellation/termination, borrowed fixture preservation, channel-progress continuity, late channel callbacks after completion, and normal HTTP progress. Deploy feed generation selects DSA-only legacy behavior from embedded Versions/A and requires matching EdDSA keys for Versions/B; an already-signed feed cannot be rewritten unsigned. Buildbox checks source signing requirements before building and the embedded layout after verification, while the current beta’s legacy source plist and built layout remain deployable without EdDSA. `test_signing.py` and the deploy checkout’s `test_sparkle2.py` / `test_variant_pipeline.py` cover both layouts and the signing/notarization entry point. Normal CI continues to fetch deploy master, so the compatible deploy branch must be merged there before shipping this app.


The privileged Updater.app is now headless too: its progress request cannot activate the app, its delegate cannot construct a window, and its target contains no status-window sources or resources. The generated installer driver forces the progress byte to zero before sending the install reply. `SPARKLE_BUILD_UI_BITS=0` and empty framework resource phases also remove standard Sparkle UI. `test_user_interface.py` executes the actual generated progress handler and checks the project wiring and forbidden app references. The signed runner records the controller's state signal on both paths, compares ordinary/channel/quit/relaunch ordering against the Sparkle 1 baseline, and rejects visible windows owned by any tracked update process. Missing WindowServer observations fail acceptance.

The shared lab `ValuePromise` now matches production's synchronous, registration-ordered delivery. This preserves the `installing` notification before the baseline's immediate quit exit and keeps a reentrant ready-to-install callback from overtaking earlier UI observers. `test_user_interface.StateDeliveryTests` covers both transitions plus latest-value replay, duplicate suppression and subscriber disposal; the signed preflight includes these tests and retains the full UI-sequence gate.

The RSS gate uses the maximum of the sampled process-tree sum and the harness's kernel peak plus companion RSS sampled while the harness was unreaped, including the target sampled before launch. This conservative envelope preserves overlap when the harness exits between samples. After-exit helper growth remains inside the completion measurement without being added to the historical harness peak. `test_measurements.py` replays sparse and dense sampling of the same 61 MiB harness and 58 MiB target; both must report 119 MiB. The time and RSS budgets are unchanged.

Unsigned checks cover the framework build, production harness compilation, feed and archive authentication, selection, deploy signatures, and source-change transitions. The signed lab must still verify launchd handoff, concurrent staging, install-on-quit, 10.13 Swift-runtime loading, and latency/RSS on the driver’s signed fixtures. Lab environment forwarding is compiled only with `TELEGRAM_UPDATE_LAB=1`; the production project defaults it to zero.

#### APP-B4. Updater: account switch (or any `networkSettings` emission) aborts an in-flight download, unarchive or install
- **Impact: Medium** — on non-App-Store builds, switching accounts (or opening "add account") while an update downloads throws the download away and restarts from "checking"; during `unarchiving` the extracted update is orphaned; `installing` can be overwritten with `initializing`. The guard meant to prevent this is bypassed.
- **Confidence: CONFIRMED**
- Evidence:
  1. Every authorized context, 5 s after its `networkSettings` preference view emits, calls `updater_resetWithUpdaterSource(.internal(context:))` / `.external(context:)` (`AppDelegate.swift:1173-1194`); the auth-context path does the same (`:1239-1264`).
  2. `UpdaterSource` equality is context identity (`UpdaterSource.isSame`), so a new account context is always a "different source".
  3. `updater_resetWithUpdaterSource` special-cases only `readyToInstall` (`:791-797`). For `loading/unarchiving/installing` it replaces `driver` (`:801-804`, which also flips `currentDriver`, so the old driver's progress/finish callbacks are ignored by `updateSharedState` `:445-449`), then **sets `.initializing` first** (`:806-809`) and calls `resetUpdater()` (`:810`).
  4. `resetUpdater` re-reads the state, which is now `.initializing`, so the protective `case .installing, .unarchiving, .loading: break` (`:766-767`) is never hit and `driver?.checkForUpdates` runs (`:768-769`). Even when the source is unchanged, the same driver is told to check again in the middle of its download.
- Minimal fix: in `updater_resetWithUpdaterSource`, if the state is `loading/unarchiving/installing`, record the new source as pending and return (apply it on the next terminal state); otherwise keep the current order but evaluate the guard before overwriting the state.
- Testability: the Sparkle-driven code is in the app target and not unit-testable. Extract a pure decision function (`resetAction(state:, sourceChanged:, force:) -> .ignore | .deferSource | .stage | .restart(replaceDriver:)`) and test it; it needs no AccountContext.
- Also reachable: a source change while `initializing` replaced the driver but started no check, because the old code skipped `resetUpdater()` in that state. The replaced driver's appcast result is then ignored (U2), so the updater stayed on "checking" until the next 20-minute tick.
- **Status: FIXED.** `updater_resetWithUpdaterSource` checks `holdsUpdaterSource` before it changes the driver or loading state (`Telegram-Mac/updater/AppUpdater.swift`). During `loading`, `unarchiving` or `installing` it keeps the driver and state and records the latest source as pending. `AppUpdater.update` applies the pending source once the state leaves those three, so a finished download stages with the new source and a failed one retries with it. A source change while `initializing` now restarts the check on the new driver. Regression tests: [updater-source-change](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/updater-source-change) ([updater-source-change tests](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/updater-source-change/run.py)) compiles the real updater functions against a fake driver; The suite verifies nine cases, including a newer settings change superseding a queued source.

#### APP-B5. Mini app: a failed page load leaves the placeholder pulsing forever (no "failed" transition)
- **Impact: Medium** — opening a mini app while offline, or with a DNS/TLS/server failure, shows an endless loading placeholder with no error and no retry (only manual Reload or close). The container's error UI exists but is never fed.
- **Confidence: CONFIRMED**
- **Status: FIXED.** `WebpageModalSession` receives `.failed` from its web view. A failure that `webAppPageLoadError` (`WebAppPageLoadError.swift`) maps to an error stops the placeholder and publishes `WebpageModalState.error`, so the browser shows its error screen. A cancelled load and an interrupted one are ignored. `.finished` clears the error, and `reloadPage` with an error showing reloads the original URL with the placeholder. Regression tests: `WebAppPageLoadErrorTests` and, with a `HeadlessWebView`, `MiniAppPageTests`. Content-process termination is still unhandled.
- Evidence:
  1. `inProgress = true` on load (`WebpageModalController.swift:754-758`, `:1436`, `:1447`, `:1457`): webview at opacity 0, placeholder animation repeating 1000× (`:761-800`).
  2. It is cleared only by `didFinish` (`:1265-1267`) and by the page's `web_app_ready` (`:2922-2925`). A failed main-frame navigation calls neither.
  3. The controller is the `WKNavigationDelegate` (`:1014`, `:1435`) but implements no `didFailProvisionalNavigation`/`didFail`/`webViewWebContentProcessDidTerminate` (grep: the plain-site browser (`WebsiteController.swift:758` at the time, now `WebsiteSession` in `WebsiteLoomLibrary.swift`) handled failures; the mini-app page (`WebpageModalLoomLibrary.swift`) now also implements `didFailProvisionalNavigation`/`didFail`).
  4. `WebpageModalState.error` (`:959`) is never assigned, so `WebpageContainerView` (`WebappBrowser.swift:1612-1660`), which would show `ErrorLoadingView` with retry, never does for mini apps.
- Minimal fix: implement `didFailProvisionalNavigation` and `didFail` for the main frame (ignore `NSURLErrorCancelled` and WebKit 102 "frame load interrupted"), set `inProgress = false` and publish `error` in the page state; reload or show the error in `webViewWebContentProcessDidTerminate`.
- Testability: the controller needs an `AccountContextProtocol` and a WKWebView, so it is not testable in isolation. The error mapping (`Error -> RequestWebViewError?` with the cancel filters) can be extracted as a pure function and tested; WebAppUI has no test target yet.

#### APP-B6. Login: a stale "invalid code" error survives Back and is shown on the next code screen
- **Impact: Low** — after a wrong code, Back, and a new send-code, the fresh code screen opens with "Invalid code" and a shake before the user types anything.
- **Confidence: CONFIRMED**
- Evidence: a wrong code sets `codeError` (`AuthController.swift:960-971`). Back → `cancelOrBack` clears `error/signError/emailError/passwordError` but not `codeError` or `emailSetupError` (`:404-415`). `sendCode` success clears only `error` and `locked` (`:1277-1282`). The new `.confirmationCodeEntry` render passes `state.codeError` (`:876`), and `Auth_CodeEntryView.update` shakes and shows it (`Auth_CodeEntry.swift:240-259`). (The "edit number" link does clear it, `:877-881`.)
- Minimal fix: clear `codeError` and `emailSetupError` in `cancelOrBack`'s reset and on `sendCode` success.
- Testability: through the same reducer extraction as APP-B3.
- **Status: FIXED.** `cancelOrBack`'s reset is now `AuthController.stateAfterCancellingLogin`, and `sendCode` success applies `AuthController.stateAfterSentCode`. Both clear `codeError` and `emailSetupError` along with the other errors. Regression tests: `AuthStaleCodeErrorTests`.

#### APP-B7. Login: untracked code-verification completions mutate the flow after the user left the step
- **Impact: Low–Medium** — a late `codeExpired` from the old number resets the postbox to `.empty` and throws the user out of the *new* number's code entry. A late `invalidCode` shows an error on the new screen. Any late error sets `locked = false` while the new number's send-code is still in flight, which re-enables Next.
- **Confidence: CONFIRMED path, timing-dependent** (needs a slow response)
- Evidence:
  1. `authorizeWithCode` / `verifyLoginEmailSetup` are started with `_ =` and never cancelled (`AuthController.swift:899-926`, `:937-980`; also the word/phrase path `:801-844`, password `:1026-1034`, sign-up `:1190-1205`).
  2. While the request runs (`locked = true`), the "edit number" link is still active (`Auth_CodeEntry.swift:221-228`; only the code control is locked, `:238`), and so is Back (`:457-459`, visible from step 3 on, `:1338`).
  3. Edit → `locked=false`, postbox `.empty` (`:877-886`); the user sends a code for number B (`locked=true`, `:1262`).
  4. The old request's error handler unconditionally sets `codeError`/`error`/`locked=false` (`:960-971`) and, for `codeExpired`, writes `.empty` to the postbox (`:972-979`) through `self?.account` (the current account), which also kicks B's flow back to phone entry. Invariant A3 is violated.
- Minimal fix: route these signals through a step-scoped `MetaDisposable` (cancelled in `takeEdit`/`cancelOrBack`/new `sendCode`), or capture the phone number/hash at start and ignore the completion if the current postbox state differs.
- Testability: the generation-token guard is testable through the reducer; the network part is not.
- **Status: FIXED.** The step requests now go through one `stepRequestDisposable` instead of `_ =`: code and word verification, email setup verification, password and sign-up. Leaving the step disposes it, so a late result never runs its handler. That covers "edit number", confirmed Back, Back that removes the auth, and a new `sendCode`. No unit test: the requests need an `UnauthorizedAccount`, and the controller has no seam for them.

#### APP-B8. Sleep/wake observers are wired backwards
- **Status: FIXED.** `willSleepNotification` now goes to `receiveSleepNote` and `didWakeNotification` to `receiveWakeNote`, matching the screen notifications. The wiring is in `AccountPresence` now, and `AccountPresenceTests` covers it.
- **Impact: Low** (mostly masked) — at system wake `isSleeping` becomes `true` and every account is set to `shouldBeServiceTaskMaster = .never`; on system sleep it becomes `false`/`.always`. The network part is overwritten within 5 s by `updateAccounts` (`SharedWakeupManager.swift:172-174`, triggered by the 5-second presence timer `AppDelegate.swift:1308-1311`). But if `screensDidWake` arrives before `didWake`, `isSleeping` stays `true` after wake and presence reports offline (`AppDelegate.swift:1329`) until the next display sleep/wake.
- **Confidence: CONFIRMED wiring; PLAUSIBLE user-visible impact** (depends on the OS's notification order)
- Evidence: `SharedWakeupManager.swift:60-61` registers `receiveWakeNote` for `willSleepNotification` and `receiveSleepNote` for `didWakeNotification`, while `:64-65` registers the display notifications correctly. Handlers: `:99-116`.
- Minimal fix: swap the two selectors at `:60-61`.
- Testability: not unit-testable as is (app target, NSWorkspace). A one-line fix; at most, extract the handler logic.

#### APP-B9. Recently-used mini apps: inverted `==` makes the store drop updates
- **Status: FIXED.** `WebappRecentlyUsed.==` is now identity (`===`). The inverted comparison was also hiding an in-place mutation: `setExternalState` changed the shared instance, so old and new state held the same object and only "same item compares unequal" let that update through. `setExternalState` now stores a new instance, so a reorder, a replaced item and an external-state update are all published, and an unchanged state is still deduplicated. Regression tests: `WebappRecentlyUsedTests`.
- **Impact: Low** — reordering the recently-used list (reopening an older app, or any update where every position changes) is not published, so the "recent apps" menu shows a stale order or stale tab data.
- **Confidence: CONFIRMED**
- Evidence: `WebappRecentlyUsed.==` returns `lhs.tabdata.unique != rhs.tabdata.unique` (`BrowserState.swift:108-110`). `WebappsState` synthesizes `==` from that (`:117-127`), and the store is `ValuePromise(ignoreRepeated: true)` (`:270`). Example: `[B, A]` → `add(A')` → `[A', B]` (`:365-377`); element-wise comparison gives `B==A'` true and `A==B` true, so the arrays are "equal" and the update is dropped. Also, `setExternalState` mutates the shared class instances in place (`:381-388`), so previous snapshots change too.
- Minimal fix: compare `===` (or `unique ==` plus content), and preferably make the element a struct.
- Testability: pure types. Testable in XCTest if a `BrowserTabData` can be constructed (WebAppUI needs a test target).

#### APP-B10. IAP: `.assignFailed` can never reach the buyer (dead transition); success is reported before the receipt is assigned
- **Impact: Low** (inherited iOS design, but the error case is unreachable code) — if `assignAppStoreTransaction` fails, the UI has already shown success, gets no error, and the transaction is finished anyway (`:440-442`).
- **Confidence: CONFIRMED**
- Evidence: on `.purchased` the context's subscriber does `putNext(.purchased)` + `putCompletion()` (`InAppPurchaseManager.swift:199-207`, `:348-351`); completion disposes the subscription (`Subscriber.swift:295-320`), whose disposable removes the context (`:233-238`). When assignment fails, `completeAssignment` looks the context up again (`:430`); it is gone, so `context.subscriber(.assignFailed)` (`:434-436`) never runs. If a newer purchase of the same product registered a context, the `!==` check skips it (`:431-433`). All callers additionally `take(1)` (e.g. `PremiumStoreOperation.swift:82`, `Star_ListScreen.swift:1584`).
- Minimal fix: decide on semantics. Either keep the subscriber open until `completeAssignment` and emit `.purchased` there (error on failure), or remove `.assignFailed` from the public error set.
- Testability: **yes**, with the existing harness (`packages/TelegramHelpers/Tests/TelegramHelpersTests/InAppPurchaseManager/InAppPurchaseManagerTests.swift`: `FakePaymentQueue`, `FakeServer`, `Harness`). Test: buy, deliver purchased, fail the server request, then assert the buyer observed `.assignFailed` (fails today).

#### APP-B11. Login: every render in QR mode re-requests a login token (and passkey data)
- **Impact: Low** — extra `auth.exportLoginToken` requests on every state emission (countries, configuration, passkey, token itself). If the server ever returns a different token per call, render → refresh → new token → render becomes an unbounded request loop.
- **Confidence: PLAUSIBLE** (amplification CONFIRMED in code; the loop depends on server behavior)
- Evidence: `refreshToken()` runs unconditionally at the end of the QR branch of `updateState` (`AuthController.swift:705`), independent of the 30 s timer (`:649-652`) and token events (`:654-656`). Its result writes `tokenResult` (`:471-476`), and `ignoreRepeated` (`:451`) is the only thing that stops recursion. In App Store builds, `checkPasskeyAvailability` is likewise re-issued on every render while `passkeyChallengeData == nil` (`:641-646`, `:740-744`, `:1435-1458`).
- Minimal fix: refresh only on the timer, on token events, or when `tokenResult == nil`/the account changed; check passkeys once in `viewDidLoad`.
- Testability: via the reducer extraction (render must not emit "refresh" for an unchanged token).
- **Status: FIXED.** The QR branch of `updateState` requests a token only when `AuthController.renderNeedsLoginToken(state)` holds: QR mode is visible and there is no token yet. A shown token is refreshed only by its expiry timer and by login-token events, `changeAccountAndRetry` still refreshes explicitly, and `.loggedIn` no longer exports another token. Switching back to QR mode ("takeToken") clears the old `tokenResult`, so the code refreshes at once instead of showing an expired one until the timer fires. `checkPasskeyAvailability` now requests passkey data once per controller instead of on every render. Regression tests: `AuthLoginTokenRefreshTests`.

#### APP-B12. External actions run behind the passcode lock screen
- **Impact: High** — with Telegram locked by its passcode, anyone who can open a URL on the Mac (a web page, another process, `open tg://…`) acts on the locked account: `tg://resolve?domain=<bot>&start=<payload>` opens the bot chat behind the lock screen and, for a bot with history, sends `/start <payload>` (`ChatInterfaceInteraction.invokeInitialAction`); other links open chats (marking messages read), check invite links, or apply a proxy. A notification's quick reply sends a message, a notification click navigates, and a Spotlight result navigates or switches accounts, all without the passcode.
- **Status: FIXED.** `AppLock` owns a `PasscodeLockDeferral` (`packages/FeatureScreensUI/Sources/FeatureScreensUI/Portable/PasscodeLockState.swift`) that follows `passcodeLock` in `updateLocked`. While locked, `AppDelegate.processURL`, `AppDelegate.processSpotlightAction` and `AppNotifications` hand their action to `AppLock.deferUntilUnlock` and only bring the window (and its lock screen) forward. After the correct passcode or Touch ID, the latest deferred action runs once, as a cold start with a passcode already did for links. A bot `start` link received while locked opens the bot with a Start button and never sends `/start` by itself, as iOS does for every bot link (`ChatInitialActionBehavior.interactive`; links opened while unlocked keep the macOS rule of starting automatically when the chat has history). Nothing is sent or changed while the app is locked (owner rule, 2026-12-25): a notification reply typed while locked is dropped and only brings the lock screen forward, "Mark as Read" is ignored, menus, popovers and mini apps are taken off the screen, the shortcuts of the window reach only the lock screen, and a voice or video recording is paused and gets its controls back after the unlock. Logging out from the lock screen discards the deferred action. Notifications posted while locked no longer offer a reply button for groups either (`hasReplyButton` ignored the lock for groups and supergroups). Regression tests: `PasscodeLockDeferralTests`, `ChatBotForumControlsTests` (interactive start). The wiring in the app target has no unit test.
- Evidence: `processURL` checked only for an authorized context before `execute(inapp:isExternal:)`; `processSpotlightAction` and `activateNotification` had no lock check; `SharedNotificationManager` set `hasReplyButton = !screenIsLocked` and then overwrote it with `canSendMessage` for groups.

#### Latent / noted (not reachable bugs today)
- `LockNotificationsData.==` compares `lhs.passcodeLock == rhs.screenLock` (`SharedNotificationManager.swift:105-107`); no consumer dedupes on it today (`isPasscodeLocked` maps to Bool first, `:156-158`). Fix it before anyone adds `distinctUntilChanged`.
- `resignTimestamp` is never written (observers commented out `:196-197`), so the "time since Telegram lost focus" auto-lock branch (`:289-294`) is dead; only system idle time counts.
- IAP finishes transactions even on generic assignment errors (`:412-414`, `:440-442`). This is deliberate (commit e20a9a04f, test `testTerminalErrorFinishesTheTransaction…`), but it means a transient server-side RPC error loses the redelivery.
- The former cold-lock logout path that launched twice in one process has been replaced by a wipe and relaunch (APP-M2).

## Payments, transfers, downloads and export

Scope: `packages/WalletUI`, `packages/WalletEngine` (Swift side is a generated UniFFI binding, `WalletEngineFFI.swift` line 1, so not audited), `packages/StarsUI`, `packages/PaymentsUI`, `packages/FetchManager`, `packages/StoriesUI`, `packages/ProxyUI`, `packages/ProxyUtils`, `packages/NetworkLab`, `packages/ChatExportUI`. `packages/Wallet` and `packages/TelegramExport` do not exist; export lives in `ChatExportUI`. `WalletContext`, `PasscodeCore`, `TelegramCore` and `LoomNative` were read only to understand semantics.

Two framework facts several findings depend on:

- **PAY-F1: modal close is always asynchronous.** `Modal.close` ([Modal.swift:514](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/InputDataUI/Sources/InputDataUI/Modal/Modal.swift)) goes through the 0.25 s alpha animation of the chrome or the morph path; only `.noneDelayed` skips the fade, and it still waits for its delay. `viewDidDisappear` and `afterDisappear` run after the caller of `close()` has returned.
- **PAY-F2: no progress overlay for the first second, and no debounce (historical).** `showModalProgress`, now deleted, showed its blocking overlay only after `timeout: Double = 1.0`. Until then the window stayed interactive, and `InputDataController.returnKeyAction`/`validateInput` called `validateData` on every click or Return press, with no debounce. Today the Pay or Buy button spins and ignores taps until the write finishes, and the modal can't be closed meanwhile (`meta closable = "slot"`, `docs/loom/design/guidelines.md` 2.11).


### Machines

#### PAY-M1. Wallet send form (peer and address mode)
File: [WalletSendController.swift](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/WalletUI/Sources/WalletUI/WalletSendController.swift)

**State:** `WalletSendState` (`:76-103`), plus closure-local flags:
- In-flight flags: `isSending`, `isResolvingSigningAccess`, `isEstimatingFee`, `isResolving`, `isLoading`.
- Other state fields: `feeEstimate`, `resolved`.
- Closure-local flags: `closesWithoutConfirmation` (`:1112`), `sendDisposable` (`:1458`), `signingAccessDisposable` (`:1060`), `restoreAuthorization` (a `WalletFlowAuthorization` with a `generation`).

**Effective states:**

| State | Meaning |
|---|---|
| Idle | Editable; Send is enabled iff `walletCanSend` (`:291`) |
| ResolvingSigningAccess | `isResolvingSigningAccess = true`; password prompt or restore is in flight |
| WaitingFee | `isSending = true`; waits on `walletSendFeeReadiness != .estimating` |
| Registering | `isSending = true`; waits for `activeOperation == nil`, then `beginWalletFlow`, then `registerPendingTransfer` |
| Registered | Detached submission started, close animation queued |
| Closed (terminal) | `closesWithoutConfirmation = true`; modal closed |

**Invariants that should hold:**
- I1: `isSending || isResolvingSigningAccess` implies Send is disabled. `walletCanSend` enforces this (`:292`).
- I2: `isResolvingSigningAccess` is true only while a restore attempt is actually in flight, or while its error alert offers Retry or Cancel. Every exit (next, failed, retry, abandon) must clear it.
- I3: while `isSending`, the form does not offer "Discard transfer?". Either dismissal is blocked, or it reliably cancels the registration.
- I4: a registered transfer is submitted exactly once (`walletDetachedSubmissions[transferId]`, `:858`, `:1030-1032`).

**Transition table:**

| Event | From | To | Code |
|---|---|---|---|
| Send click (`submitImpl`) | Idle, amount below min | Idle (clamped, shake) | `:1559-1568` |
| Send click | ResolvingSigningAccess | no-op (early return) | `:1556-1558` |
| Send click, `.wallet(canSign)` | Idle | `abandonRestoration`, then `openPreview`, then `sendDirectly` (peer mode) or preview child (address mode) | `:1597-1599`, `:1577-1586` |
| Send click, `.wallet(canExportPhrase)` | Idle | ResolvingSigningAccess | `:1600-1619` |
| Restore `next` | ResolvingSigningAccess | Idle, then `openPreview` | `:1606-1611` |
| Restore `failed` (user picked Cancel in the error alert) | ResolvingSigningAccess | Idle | `:1612-1615`, `WalletFlowAuthorization.swift:111-117` |
| Restore error, user picks **Retry** | ResolvingSigningAccess | **calls `submitImpl`, which returns early; stays ResolvingSigningAccess** (bug PAY-B3) | `:1603-1605`, `WalletFlowAuthorization.swift:106-110`, `:1556` |
| Wallet identity changes | any | `abandonRestoration`: `isResolvingSigningAccess = false` | `:1293-1300`, `:1541-1549` |
| `sendDirectly` | Idle | WaitingFee (`isSending = true`) | `:1484-1488` |
| Fee ready | WaitingFee | Registering | `:1490-1513`, `:1514-1530` |
| Fee changed or estimating error | WaitingFee | Idle (`finish(.authorizationCancelled)` or error alert) | `:1509-1512`, `:1536-1538` |
| Registration `next` | Registering | Registered: `submitWalletPeerTransferDetached`, then `closeAfterTransferRegistration` | `:1531-1535` |
| Registration error | Registering | Idle (`isSending = false`, error alert) | `:1467-1478`, `:1536-1538` |
| `closeAfterTransferRegistration`, form visible | Registered | Closed (`isSending = false`, `closesWithoutConfirmation`, close, `completed?()`) | `:1388-1456` |
| Close or Esc (`requestDismiss`), amount > 0 | **any, including Registering** | "Discard transfer?" alert | `:788-790`, `:1781-1797` |
| Alert "Yes" | any | Closed. `onDeinit` disposes `sendDisposable` once the controller is freed | `:1789-1791`, `:1671-1674` |

The detached submission sub-machine, `WalletDetachedSubmissionState` (`WalletUIBehavior.swift:156-194`), has the flags `submitCompleted`, `observationStopped`, `hasObservedTransfer` and `successPresented`. Its cleanup runs when `submitCompleted && observationStopped`. It is already unit-tested (`WalletUITests.swift:259-280`), and I found no reachable invalid transition in it.

#### PAY-M2. Wallet authorized operation (password prompt and retry)
File: `packages/WalletUI/Sources/WalletUI/WalletAuthorizedOperation.swift`

**State:**
- `WalletAuthorizedOperationHandle.finished` (`:144-157`)
- `WalletPasswordRetryState.retriedWithoutRemovedPassword` (`WalletUIBehavior.swift:146-154`)
- The prompt's `WalletPasswordPromptState.isLoading` (`:121-140`)
- Prompt presence

**Effective states:**

| State | Meaning |
|---|---|
| RunningNoPassword | Operation runs without a password |
| PromptIdle | Password prompt is open and idle |
| PromptSubmitting | Prompt is open and `isLoading` |
| RetryingWithoutPassword | The single retry after 2FA was removed |
| Finished (terminal) | Exactly one of `next` or `failed` has been delivered |

**Invariant:** exactly one terminal callback (`next` or `failed`) per operation, and none after `Finished`.

**Transition table:**

| Event | From | To | Code |
|---|---|---|---|
| Start | (none) | RunningNoPassword | `:300`, `:280-298` |
| Error `.requestPassword` | RunningNoPassword | PromptIdle (`presentPrompt`) | `:291-293` |
| Other error or success | RunningNoPassword | Finished (`failed` or `next`) | `:287-296` |
| Continue | PromptIdle | PromptSubmitting (`isLoading`) | `:185-196` |
| Invalid password | PromptSubmitting | PromptIdle | `:204-208` |
| Success | PromptSubmitting | Finished (`finished = true`, `dismiss`, `next`) | `:197-202` |
| `.twoStepAuthMissing`, first time | PromptSubmitting | `finished = true`, `dismiss` (asynchronous, PAY-F1), `passwordRemoved`: `finished = false`, RetryingWithoutPassword | `:209-215`, `:270-277` |
| Prompt `afterDisappear` with `finished == false` | **RetryingWithoutPassword (wrong)** | `failed(.authorizationCancelled)` while the retry is still running (bug PAY-B7) | `:231-236` |
| Other error | PromptSubmitting | Finished (`failed`) | `:216-223` |
| Dispose | any | cancel, then (enqueued) `finished = true` and dismiss | `:149-156`, `:302-307` |

#### PAY-M3. Bot payment checkout
File: [PaymentsCheckoutController.swift](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/StarsUI/Sources/StarsUI/PaymentsUI/PaymentsCheckoutController.swift)

**State.** Implicit:
- `completion` (non-nil means the outcome has not been reported yet; `invokeCompletion` nils it, `:457-465`)
- `state.form` loaded (gates the Pay button, `:868-869`)
- `state.paymentMethod`, `validatedInfo`, `shippingOptionId`, `recurrentAccepted`

There is **no "paying" state**: nothing marks an in-flight `sendBotPaymentForm`.

**States:**

| State | Meaning |
|---|---|
| LoadingForm | Form request in flight |
| Ready | Form loaded; validation decides the next step |
| Paying | Implicit; only the 1 s delayed progress overlay (PAY-F2) represents it |
| ExternalVerification | 3DS web view is open |
| Reported(paid / failed / cancelled) | Terminal for `completion` |

**Invariants:**
- I1: at most one `sendBotPaymentForm` in flight per form.
- I2: the reported outcome matches the server outcome. A paid invoice must not be reported as `.cancelled` or `.failed`.

**Transition table:**

| Event | From | To | Code |
|---|---|---|---|
| Form fetched | LoadingForm | Ready | `:782-799` |
| Form error | LoadingForm | Reported(failed) + close | `:800-804` |
| Pay click, with unfilled info, shipping or method | Ready | Opens the matching sub-form | `:817-841` |
| Pay click, all valid | Ready | `arguments.pay(nil)`, async pre-steps: `cachedTwoStepPasswordToken` (`:679`), then `checkSignal` (`:651-654`), then optional liability alert, then `pay()` | `:842-844`, `:578-711` |
| `pay()` | Ready (any number of times) | Paying: `sendBotPaymentForm` (`:593`) under `LoomScreens.presentProgress` (`:595`) | `:590-640` |
| `.done` | Paying | Reported(paid) + close + toast | `:597-612` |
| `.externalVerificationRequired` | Paying | ExternalVerification | `:614-615` |
| Error | Paying | alert + Reported(failed) + close | `:617-640` |
| Close or Esc | any | Reported(cancelled). The in-flight request is **not** cancelled (`_ =` at `:595`) | `:851-854` |

#### PAY-M4. Stars purchases, gifts and bids
Files in `packages/StarsUI/Sources/StarsUI/`:

**(a) `Star_PurchaseInApp.swift`, explicit session.** `StarPurchaseSession` (`StarPurchaseSession.swift`) has the states Open/Idle (`open && pending == nil`), Open/Pending(id), Open/Paying(id) (`paying`, the payment request is on the wire), Detached(id) (closed while paying; only the request's result may still `finish`) and Closed.

| Event | From | To | Code |
|---|---|---|---|
| `begin` | Open/Idle | Pending(id) | `begin` |
| `markPaying(id)` | Pending(id) | Paying(id) | `markPaying` |
| `finish(id)` | Pending / Paying | Idle | `finish` |
| `finish(id)` | Detached(id) | Closed | `finish` |
| `finish(id, paid: true)` | Pending / Paying / Detached | Closed | `finish` |
| `close` | Paying | Detached, returns `.detached` | `close` |
| `close` | Open/Idle / Pending | Closed, returns `.cancelled` | `close` |
| `close` | Detached / Closed | unchanged, returns `.alreadyClosed` | `close` |

Buy:

| Event | From | To | Code |
|---|---|---|---|
| Buy, insufficient balance | Pending | top-up screen; the screen's deinit runs `finish` | `Star_PurchaseInApp.swift:829-845` |
| Buy, enough balance | Pending | `sendStarsPaymentForm` | `Star_PurchaseInApp.swift:846-923` |
| Dismiss | any | `session.close()`, `completion(.cancelled)`, **dispose `paymentDisposable` (cancels the in-flight payment)** | `:720-728`, `:933-936` |

Double submit **is** guarded here.

**(b) `PreviewStarGiftController.swift`, send gift.** No state at all.

| Event | Effect | Code |
|---|---|---|
| Send click (`validateData`) | balance check, then `make()` × `count` (`fetchBotPaymentForm` + `sendStarsPaymentForm`) under `LoomScreens.presentProgress` | `:1564`, `:1582-1602` |
| Success | confetti, `closeAllModals` | `:1602-1613` |
| Error | **no handler** | `:1602` |

**(c) `Star_AuctionBidController.swift`, place bid.** No state.

| Event | Effect | Code |
|---|---|---|
| Place-bid click (`validateData`) | `placeBid(value).startStandalone`, which runs `fetchBotPaymentForm` then `sendStarsPaymentForm`, with no progress overlay and no flag | `:1098-1143`, `:929-971` |

**(d) `GiftingController.swift`, transfer a unique gift.**

| Event | Effect | Code |
|---|---|---|
| Confirm (`LoomScreens.presentAlert` OK) | `transferStarGift(...).startStandalone()` with errors ignored, success toast shown at once, close | `:1045-1049` |

**Invariants:**
- I1: one purchase or bid per explicit confirmation.
- I2: success UI only after a server success; failure is always surfaced.
- I3: a server success is never reported to the caller as `.cancelled`.

##### PAY-M4a. On-chain gift checkout

Files are `WalletUIIntegration.swift` and `StarGift_Nft_Controller.swift`.

| Event | Transition |
|---|---|
| Choose buy, list, price change or removal | Verify Wallet access and acquire one operation per account and gift. Request the contract payload, then preview the Wallet transfer. |
| Dismiss the confirmation | Discard the prepared Wallet transfer and release the operation. |
| Confirm | Hold the operation through the transfer's validity window, then submit the prepared transfer once. |
| Wallet accepts submission or its outcome is unknown | Show a disabled Waiting for Confirmation button and poll for the expected listing price or Wallet ownership. Purchases sent as gifts wait for the indexed owner ID or a Wallet address resolved to the selected recipient. |
| Server reports the expected gift state | Release the hold and refresh Wallet collectibles. When the preview is visible, refresh the catalog and gift preview and show the result. A legacy Fragment price change can now open the separate listing form. |
| Seller closes the preview while an on-chain price change or cancellation is pending | Keep the bounded confirmation poll active. Refresh Wallet and release the hold when indexed confirmation arrives. Open the Fragment relisting form only while the gift preview is still open. |
| Poll times out | Show the pending state. Keep the hold until the transfer expires. |
| Preparation or submission fails | Release the operation. A stale listing or changed price triggers a gift refresh. |

On-chain purchases use the gift confirmation with the listing price, prepared Wallet payment, and estimated network fee. Fixed-sale transfers keep the gasless list as an alternative. The server's gift state confirms escrow activation, price changes and ownership. A saved contract association is scoped to the account, Wallet and gift slug, with the gift address retained as a compatibility key. The active listing's owner must match the saved contract.

#### PAY-M5. Chat export / full export sessions
Files: `packages/ChatExportUI/Sources/ChatExportUI/ChatExportController.swift`, `packages/ChatExportUI/Sources/ChatExport/ChatExportManager.swift`

**State:**
- `ChatExportSession` (`ChatExportController.swift:230-289`): `finishedFlag`, `lastState` (`ChatExportUpdate`: progress / completed / failed), the running `disposable` and `onFinished`.
- `FullExportSession` (`:947-1003`): the same, plus a server takeout session (`takeoutId`) that must be closed with `finishTakeoutSession` (`:1322`).
- Worker: `ChatExportRun` with `cancelled: Atomic<Bool>` (`ChatExportManager.swift:125-140`, `:204-342`).

**States:**

| State | Meaning |
|---|---|
| Running | Worker active |
| Completed | Terminal: reveal in Finder, header hidden |
| Failed | Terminal |
| Cancelled | Terminal: user pressed Cancel |
| Orphaned (invalid) | Session deallocated without `finish`: worker cancelled silently, no `onFinished`, takeout never finished |

**Ownership invariant:** a Running session must be strongly owned until it reaches a terminal state. Since the PAY-B4 fix, that owner is `runningExport` (`RunningExport.swift`): `startChatExport` and `startFullExport` claim it, and the session's `finish` releases it. `NavigationHeader.contextObject` also holds it. The header view holds the session weakly (`:295`, `:1009`). The progress modal holds it only while the modal is open.

**Single-export invariant:** at most one export (chat or full) runs at a time. Opening either export screen, or starting an export, while one runs shows the running export's progress modal instead.

**Transition table:**

| Event | From | To | Code |
|---|---|---|---|
| `startChatExport` / `startFullExport` | (none) | Running; claims `runningExport`; replaces `rootNavigation().additionalHeader` | `startChatExport`, `startFullExport` |
| export screen opened or export started | Running (another) | unchanged; the running export's progress modal is shown; a fresh takeout is finished with `success: false` | `presentRunningExport`, `beginFullExport`, `startFullExport` |
| `.completed(url)` | Running | Completed (`finish(url)`) | `:253-254`, `:272-278` |
| `.failed` | Running | Failed | `:255-257` |
| Cancel button | Running | Cancelled (`finish(nil)`, dispose) | `:451-454`, `:280-282` |
| Second export started (before the fix) | Running (previous) | **Orphaned**: `set(additionalHeader:)`, then `hide(false)`, which sets `contextObject = nil`; the session deinits and disposes the worker | `NavigationViewController.swift:715-719`, `:148`; `ChatExportController.swift:284-286`, `:998-1000` |
| Worker sees `cancelled` | Running | returns without finalizing; no `index.html` or overview pages are written (fixed PAY-B4) | `ChatExportRun.run`, `FullExportRun` |

#### PAY-M6. FetchManager download entry (queue, pause, resume, cancel)
File: `packages/TelegramMediaResources/Sources/TelegramMediaResources/FetchManager/FetchManagerImpl.swift` (an app-side port of iOS `FetchManagerImpl`)

**State:**
- Per entry: `references` (Bag), `userInitiated`, `userInitiatedPriority`, `isPaused` (`:31-73`)
- Per category: `topEntryIdAndPriority` and `activeContexts[id]` (`:131-141`)
- Status: `FetchManagerStatusContext.isPaused` (`:114-128`), mapped to `.Paused(progress)` (`:85-110`)

**States:**

| State | Meaning |
|---|---|
| Queued | Entry exists, not top, no active context |
| Active | Entry is top and has an active context with a fetch disposable |
| Paused | `isPaused`, no active context |
| Done | Entry removed; status `.Local` (completed) or `.Remote` (cancelled or failed) |

**Invariants:**
- I1: `isPaused` implies no active context and no running fetch.
- I2: `isPaused` implies the entry is never `topEntryIdAndPriority`.
- I3: the status shown matches reality. `.Paused` must mean no bytes are moving.

**Transition table:**

| Event | From | To | Code |
|---|---|---|---|
| `interactivelyFetched` (new) | (none) | Queued, or Active if it has the best key | `:760-797`, `:163-196`, `:310-446` |
| `interactivelyFetched` on a paused entry | Paused | Queued/Active (`isPaused = false`) | `:777-778` |
| `toggleEntryPaused(true)` | Active/Queued | Paused (top cleared, active context removed, `mediaBox` fetch cancelled), for every entry of the same file | `toggleEntryPaused`, `toggleInteractiveFetchPaused` |
| `toggleEntryPaused(false)` | Paused | Queued/Active | `:513-560` |
| Fetch completed | Active | Done(`.Local`) | `:716-724`, `:457-511` |
| Fetch failed | Active | Done(`.Remote`), the next queued entry becomes Active. The queue does not retry: a new `interactivelyFetched` does (`FetchManagerTests`) | `entryFinished`, `cancelEntry` |
| Cancel | any | Done, together with every other entry of the same file, because `mediaBox` cancels by file (`FetchManagerTests`) | `cancelInteractiveFetches`, `entryIds` |
| Fetch signal disposed (reference removed) | any | key recomputed in `withEntry`: **a paused entry can become top and get activated** (bug PAY-B6) | `:800-829`, `:183-196`, `:310-446` |

#### Machines reviewed, no reachable invalid transition found
- **`PaymentFormRequestState`** (`PaymentsUI/.../PaymentFormRequestState.swift`): begin/take/invalidate/suspend/resume, used in shipping-info and payment-method forms. Already hardened.
- **`StoryPrivacyModalController` submission** (`StoriesUI/.../StoryPrivacyModalController.swift:1289-1478`): `submissionId` plus `submissionCommitted`. Double submit and cancel are both guarded.
- **`StoryCreationController` flags** (`busy`, `sharing`, `choosing`, `closing`, `savingDraft`, `confirmingClose`; `StoryCreationController.swift:114-136`): guards are consistent on every entry point I checked (`:1790-1792`, `:3033`, `:3062-3069`).
- **`WalletTransactionController.PreviewOperation`** (ready / preparing / submitting / pending / submissionUnknown / confirmed; `:195-211`): every mutator I checked is guarded by `operation == .ready || .preparing` (`:1754`, `:1786`, `:1827`, `:1365-1366`).
- **Proxy check** (`SettingsUI/.../ProxyUI/ProxyAlertLoomLibrary.swift:117-184`): a single `statusDisposable`, disposed on completion, cancel and deinit. A ping with no result stays "Checking..." forever, but that depends on library timeouts (MTProxyConnectivity), so I did not report it.


### Bugs

Ordered by impact.

#### PAY-B1. Sending a star gift can buy it twice; a failed purchase shows no error
- **Impact: High.** Each click creates a **new** payment form, so the server cannot dedupe. Stars are bought with real money. With `count > 1`, a mid-batch failure gives no feedback, and the user then retries.
- **Status: FIXED.** Sending a star gift now goes through `starGiftPurchaseSignal` (`StarsRules/StarGiftPurchase.swift`), gated by the controller's `StarPurchaseSession`: a second Send while a purchase is in flight is refused, a failure releases the gate and shows an alert (and reloads the profile's gift list, since earlier gifts of a batch may have gone through), and a completed purchase closes the session. Regression tests: `StarGiftPurchaseTests` (new `StarsUITests` target and scheme). The auction bid (`Star_AuctionBidController`) goes through the same gate with its own session, which stays open after a placed bid so the bid can be raised; the top-up path now completes instead of returning `.never()`, so it releases the gate (`testSecondBidWhileABidIsInFlightIsRefused`, `testPlacedBidLeavesTheSessionOpenForARaise`, `testBidThatOpensTheTopUpScreenReleasesTheSession`). A gift transfer (`GiftingController`, and the same fire-and-forget shape in `StarGift_Nft_Controller`, `PeerMediaGiftsController` and `Star_Transaction`) now goes through `starGiftTransferOutcome` (`StarGiftTransfer.swift`): the success modal appears only after the transfer completes, and a failure shows an alert (`StarGiftTransferTests`).
- **Evidence, double purchase:**
  1. The Send button is `ModalInteractions(accept: { controller?.returnKeyAction() })` ([PreviewStarGiftController.swift:1642-1643](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/StarsUI/Sources/StarsUI/PreviewStarGiftController.swift)). It goes to `validateInput`, then `validateData` (PAY-F2: no debounce).
  2. `validateData` (`:1564`) for `.starGift`: the balance check `starsState.balance.value < option.totalStars(...)` (`:1582`) uses the cached balance, which does not change until the first payment completes, so it passes again.
  3. `make()` (`:1589-1595`) calls `fetchBotPaymentForm(source:)`, then `sendStarsPaymentForm(formId: $0.id)`. Every call gets a fresh `formId`.
  4. `_ = LoomScreens.presentProgress(signal: combined |> take(count), for: context.window).start(completed: ...)` (`:1602`). Nothing records "in flight". The overlay appears only after 1 s (PAY-F2), and the modal stays open until `closeAllModals` runs on completion (`:1604`).
  5. A second click, or a second Return, inside that window repeats steps 2-4 and buys another `count` gifts.
- **Evidence, error swallowed:** `.start(completed:)` at `:1602` has no `error:` handler. `make()` maps every send error to `.generic` (`:1591-1593`), so out-of-stock, user-limit and disallowed errors are all lost. If gift k of N fails, gifts 1..k-1 are already bought, the progress overlay disappears, and the modal stays open with nothing shown.
- **Same shape:**
  - `Star_AuctionBidController.swift:1098-1110`: `validateData` runs `_ = placeBid(value).startStandalone(...)`. There is no progress overlay at all, and `placeBid` (`:929-971`) fetches a fresh form and sends a stars payment. Both concurrent requests carry the same stale `update: state.auctionState?.myState.bidAmount != nil` (`:946`). The button is `returnKeyAction` (`:1161-1162`). **CONFIRMED** client-side. Whether the server double-charges depends on server-side handling of a duplicate bid.
  - `GiftingController.swift:1045-1049`: `transferStarGift(...)` is started with `startStandalone()` and no handlers. `LoomScreens.presentSuccess` is shown **before and regardless of** the result, and the controller closes. A failed transfer (e.g. a paid transfer rejected by the server) is reported as success. **CONFIRMED.** Medium.
- **Suggested minimal fix:** reuse `StarPurchaseSession` (already in StarsUI). Call `begin()` before `make()`, `finish(id)` in both the `completed` and the new `error` handlers, and `close()` on dismiss. Add an `error:` handler that shows the server text and the number of gifts already bought. In the auction-bid controller, wrap `placeBid` the same way and disable the accept button while pending. In `GiftingController`, show success only from `completed:` and show an alert from `error:`.
- **Testability:** `StarPurchaseSession` is a plain class (an `NSLock` and two vars) and can be built in XCTest. StarsUI has **no test target yet**: one is needed, modelled on `packages/WalletUI/Package.swift:67`. The controller wiring itself needs an AccountContext, so tests can only cover the session gate, not the call sites.

#### PAY-B2. Checkout can submit the same payment twice, and can report "cancelled" for a paid invoice
- **Impact: Medium-High.** Either way the caller can get the wrong terminal outcome: a WebApp receives `invoice_closed` with status `cancelled` or `failed` for an invoice that was paid. The duplicate submission itself is probably rejected server-side, because it reuses the same `formId`.
- **Confidence: CONFIRMED** (client side). The server's handling of the duplicate request is unknown.
- **Status: FIXED for bot checkout.** `PaymentsCheckoutController` holds a `CheckoutPaymentSubmission` (`StarsRules/CheckoutPaymentSubmission.swift`): the request step refuses a second submission while one is in flight, the gate is released when the result or error arrives, and closing the checkout while a payment is in flight no longer reports `.cancelled`; the request's own result then reports `.paid` or `.failed`. Regression tests: `CheckoutPaymentSubmissionTests` (new `PaymentsUITests` target and scheme).
- **Status: FIXED for Stars in-app purchase.** `Star_PurchaseInApp` marks the attempt with `StarPurchaseSession.markPaying` before it sends `sendStarsPaymentForm`. Dismissing the sheet then closes the session as `.detached`: the payment request is not disposed and `.cancelled` is not reported, and the request's own result reports `.paid` or `.failed`; the failure toast is skipped once the sheet is gone. Dismissing before payment (idle or during a top-up) still closes as `.cancelled`, disposes the request and reports `.cancelled`. Regression tests: `StarPurchaseSessionTests`. The sheet wiring needs an AccountContext and has no unit test.
- **Evidence, double submit:**
  1. Pay is `returnKeyAction` ([PaymentsCheckoutController.swift:847-849](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/StarsUI/Sources/StarsUI/PaymentsUI/PaymentsCheckoutController.swift)). It reaches `validateData`, then `.doSomething { arguments.pay(nil) }` (`:842-844`). There is no in-flight check.
  2. `pay` (`:578`) goes through asynchronous gaps where Pay stays enabled: `cachedTwoStepPasswordToken() |> deliverOnMainQueue` (`:679-682`), then `checkSignal`, a `combineLatest` of accountManager and postbox transactions (`:651-654`).
  3. `pay()` starts `sendBotPaymentForm` (`:593`) under `LoomScreens.presentProgress` (`:595`), which shows its overlay only after 1 s (PAY-F2).
  4. A second Pay click or Return in that window runs steps 2-3 again, with the same `formId` and credentials (`.generic` web token or `.saved(id, tempPassword)`).
  5. The two results race. If the duplicate's error arrives first, `invokeCompletion(.failed)` and close (`:637-639`) run, and the real `.done` later finds `completion == nil` (`:459-465`) yet still shows the "Paid" toast (`:604-609`). The caller is told `failed` for a paid invoice. If `.done` wins, the user still sees an error alert after the success toast.
- **Evidence, cancel after pay:** the closeHandler runs `f(); invokeCompletion(.cancelled)` (`:851-854`), but the payment request is fire-and-forget (`_ =` at `:595`). Pressing Esc or X within the first second after Pay (before the overlay) reports `.cancelled`, and the payment then completes. For WebApps, `presentBrowserInvoice` ([BrowserHooksInstall.swift:228-246](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/Telegram-Mac/packages-integration/hooks/BrowserHooksInstall.swift)) reports `result` at deinit; it stays `"cancelled"` because `.paid` never reaches `update`.
- **Same shape in Stars:** `Star_PurchaseInApp.swift:722-728`, `:933-936`. Dismiss calls `session.close()`, then `completion(.cancelled)`, then `actionsDisposable.dispose()`, which disposes `paymentDisposable` (`:720-721`, `:847-849`) while `sendStarsPaymentForm` may already be on the wire. If the server processed it, the stars are spent while the caller gets `.cancelled`. **CONFIRMED** path; the server outcome is timing-dependent.
- **Suggested minimal fix:** add a `PaymentCheckoutSubmission` gate, shaped like `StarPurchaseSession`: `begin()` before step 2 (return when already pending), `finish` in `next`, `error` and external-verification callbacks, and disable the Pay button while pending. While a payment is pending, make the closeHandler either refuse to close or defer `invokeCompletion` until the request resolves. Do not dispose an in-flight payment on dismiss; instead, detach it and report the real result.
- **Testability:** the gate is testable as a small class, like `PaymentFormRequestState`. PaymentsUI has no Tests folder, so a target is needed. The controller itself needs an AccountContext.

#### PAY-B3. Wallet send: after a failed signing-access restore, "Retry" does nothing and Send stays disabled until the form is closed
- **Impact: Medium.** After a transient error, for example a network error while restoring signing access, the send form is stuck. The user must close it and loses the entered amount and comment.
- **Confidence: CONFIRMED.**
- **Status: FIXED.** The restore error's Retry now applies `walletSendStateForRestoreRetry` (clears `isResolvingSigningAccess`) before calling `submitImpl`, so the retry actually runs and Send is enabled again. Regression test: `WalletUITests.testRetryAfterFailedSigningRestoreAllowsSendingAgain` (new shared `WalletUITests` scheme).
- **Evidence:**
  1. Send in a wallet that `canExportPhrase` but cannot sign: `setResolvingSigningAccess(true)` ([WalletSendController.swift:1600-1601](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/WalletUI/Sources/WalletUI/WalletSendController.swift)), then `walletRestoreSigningAccess(..., retry: { submitImpl?() }, ...)` (`:1603-1605`).
  2. The operation fails. `walletRestoreSigningAccess.failed` (`packages/WalletUI/Sources/WalletUI/WalletFlowAuthorization.swift:102-118`) shows `presentWalletRestoreError` with Retry and Cancel (`:65-75`). `isResolvingSigningAccess` is still `true`, and the generation is still current.
  3. Retry calls `retry()` (`WalletFlowAuthorization.swift:106-110`), which calls `submitImpl()`, which hits `guard !state.isResolvingSigningAccess else { return }` (`WalletSendController.swift:1556-1558`) and returns.
  4. No path resets the flag now. `failed` runs only on Cancel (`:1612-1615`). `abandonRestoration` (`:1541-1549`) runs only on a wallet change (`:1293-1300`) or in the `canSign` branch of `submitImpl`, which is unreachable behind the guard. `walletCanSend` stays false (`:292`), so the Send button is permanently disabled (`:1716`).
  5. The sibling caller shows the intended pattern: `WalletTransactionController.swift:1269-1275` clears `isDecryptingComment` before re-invoking `decryptComment`.
- **Suggested minimal fix:** in the `retry` closure, call `setResolvingSigningAccess(false)` (or `abandonRestoration`) before `submitImpl?()`. Alternatively, give `submitImpl` an internal `isRetry` flag that skips the guard.
- **Testability:** testable once the transition is a pure function on `WalletSendState`, for example `walletSendAfterRestoreRetry(_:) -> WalletSendState`, asserted with `walletCanSend`. `WalletUITests.swift:37-52` already builds `WalletSendState` through `sendState()` and checks `walletCanSend` (`:197-211`). The closure as written cannot be tested without an AccountContext.

#### PAY-B4. Starting a second export silently aborts the running one, leaves a truncated export on disk, and never closes the takeout session
- **Impact: Medium.** The user loses the running export without being told. The folder looks complete, because a partial `index.html` is written. For a full ("Export Telegram Data") export, `finishTakeoutSession` is never sent, so the server-side takeout session is left open.
- **Confidence: CONFIRMED.**
- **Evidence:**
  1. Export A starts: `startChatExport` creates `ChatExportSession` (`packages/ChatExportUI/Sources/ChatExportUI/ChatExportController.swift:474-476`), calls `navigation.set(additionalHeader: H_A)` (`:486`) and `H_A.show(contextObject: A)` (`:491`). The progress modal also captures A (`:425-471`).
  2. The user closes the progress modal with X (`:463-465`). The banner keeps the export running in the background. A's only strong owner is now `H_A.contextObject` (`NavigationViewController.swift:51`, `:89-90`); `ChatExportHeaderView.session` is `weak` (`ChatExportController.swift:295`).
  3. The user starts export B: another chat's Export (`:787`), or Export Telegram Data (`:1293`/`:1297`, then `startFullExport` `:1316-1342`). Nothing checks for a running export. `navigation.set(additionalHeader: H_B)` runs `self.additionalHeader?.hide(false)` (`NavigationViewController.swift:715-719`), which sets `self.contextObject = nil` (`:148`), and then replaces the header.
  4. A is deallocated. `ChatExportSession.deinit { disposable.dispose() }` (`ChatExportController.swift:284-286`) runs the `ActionDisposable`, which sets `cancelled = true` (`ChatExportManager.swift:136-138`). `finish`/`onFinished` never run (`:272-278`): no toast, no Finder reveal. For `FullExportSession`, the same happens through deinit (`:998-1000`), so `finishTakeoutSession` (`:1320-1323`) is never called.
  5. The worker sees `isCancelled`, breaks out of the loop, and still runs `resultEntryURL = try writer.finish()` (`ChatExportManager.swift:325-331`) before `if isCancelled { return false }` (`:335-337`). This leaves a finalized but truncated export. It also happens on an explicit Cancel.
- **Suggested minimal fix:** keep running sessions in a strong module-level registry (e.g. `ActiveExports`), removed in `finish`. Make `startChatExport`/`startFullExport` refuse to start, or ask to cancel the current export, while one is running. In `ChatExportRun.run`, check `isCancelled` before `writer.finish()`, and delete or mark the partial folder. In `FullExportSession.deinit`, call `finishTakeoutSession(success: false)` if the session never finished.
- **Testability:** the sessions need an AccountContext, and `exportChatToHtml` is a free function, so they cannot be tested as they stand. A registry or "single active export" gate would be a small pure class, testable once ChatExportUI has a test target (it has none today).
- **Status: FIXED.** `RunningExport` (`packages/ChatExportUI/Sources/ChatExportUI/RunningExport.swift`) holds the running session strongly until its `finish` releases it, so nothing else can orphan it. `showChatExportModal`, `showFullExportModal`, `startChatExport`, `beginFullExport` and `startFullExport` show the running export's progress modal instead of starting a second one. `beginFullExport` checks before it requests a takeout session, and reserves the same slot during the takeout request, before its progress overlay is shown. `ChatExportRun.run` and `FullExportRun` check `isCancelled` before finalizing, so a cancelled export no longer writes its `index.html` or overview pages; the partial folder stays on disk. Regression tests: `RunningExportTests` (new `ChatExportUITests` target and scheme). The wiring needs an AccountContext and has no unit test.

#### PAY-B5. Wallet send offers "Discard transfer?" while the transfer is being registered; "Yes" does not reliably cancel
- **Impact: Medium.** The user answers "discard", but the money can still move. Outcome is decided by a race between the alert and registration.
- **Confidence: CONFIRMED** path; the exact outcome is timing-dependent.
- **Status: FIXED.** `on close()` in `wallet.send.loom` decides: while `data.isSending`, closing the form calls `walletSend.cancelSend()` (which disposes `sendDisposable` synchronously and clears `isSending`) and then `walletSend.close()`, with no "Discard?" prompt that registration could overtake. Registration results are delivered on the main queue, so either the transfer was already submitted and the form closed itself (`closesWithoutConfirmation`), or it never will be. Closing during the send already cancelled it before (through deinit, 0.25 s later); now the cancellation happens before any further delivery. Regression tests: the three `closing …` tests in `wallet.send.test.loom`.
- **Evidence:**
  1. Send in peer mode: `sendDirectly` sets `isSending = true` (`WalletSendController.swift:1484-1488`). It then waits for the fee estimate (0.4 s delay plus network, `:1257-1260`), then `activeOperation == nil`, then `beginWalletFlow`, then `registerPendingTransfer`, which does network I/O (`WalletPendingTransferRegistration.swift:69-80`) (`:1490-1530`).
  2. During that window the close button (`:1771-1773`) and Esc both reach `InputDataModalController.close`, then `closeHandler` (`InputDataController.swift:186-190`), then `requestDismiss` (`:788-790`). `requestDismiss` (`:1781-1797`) checks only `closesWithoutConfirmation` and whether there is input, **not `isSending`**, so it shows "Discard transfer?".
  3. If registration delivers while the alert is up, `submitWalletPeerTransferDetached` runs (`:1534`), the transfer is submitted, and `closeAfterTransferRegistration` closes the form (`:1388-1398`). The alert is still showing "Discard?", and both answers are now no-ops.
  4. If the user answers "Yes" first, the modal close is asynchronous (PAY-F1). Registration can still deliver to the live controller during the 0.25 s close and submit the transfer. Only after deinit does `onDeinit`, then `actionsDisposable.dispose()` (`:1671-1674`), cancel the chain. `registerPendingTransfer`'s `discardResult` (`WalletPendingTransferRegistration.swift:27-29`) cleans up only if disposal happens first.
- **Suggested minimal fix:** in `requestDismiss`, when `state.isSending`, either block dismissal (no-op or a short toast) or show a different confirmation that synchronously disposes `sendDisposable` and sets a `cancelled` flag that the `next` handler at `:1532` checks before `submitWalletPeerTransferDetached`.
- **Testability:** the decision can be extracted to a pure helper, `walletSendDismissAction(state:closesWithoutConfirmation:hasInputText:) -> {close, confirm, block}`, and tested with `WalletSendState` in WalletUITests. The race itself needs the controller and cannot be tested in isolation.

#### PAY-B6. A paused download resumes on its own when the view that started it goes away; the UI keeps showing "Paused"
- **Impact: Medium.** The user's explicit pause is ignored. Bandwidth is used while the row shows `.Paused(progress)` with progress increasing, and the file then flips to downloaded. If another download was already running, it can also be pre-empted.
- **Confidence: CONFIRMED** (code trace; the trigger is a normal user sequence).
- **Status: FIXED.** `withEntry` now updates the top entry through `fetchTopEntry(afterUpdating:priority:isPaused:currentTop:)` (`FetchManager/FetchTopEntry.swift`), which never promotes a paused entry and clears top when the top entry is paused; the activation search already skipped paused entries. Regression tests: `FetchTopEntryTests` (new `FetchManagerTests` target and scheme). This diverges from the upstream iOS copy of the same code.
- **Evidence:**
  1. The user clicks download on a file in a chat. The former `ChatFileContentView.fetch(userInitiated: true)` called `interactivelyFetched` (now in `packages/TelegramMedia/Sources/MediaFetchPolicy/FetchMediaUtils.swift:37`), creating an entry with `references = {.userInitiated}` and `userInitiated = true` (`FetchManagerImpl.swift:770-797`). It becomes Active.
  2. In Downloads (`galleryType == .recentDownloaded`), the user clicks the control. `cancelFetching` calls `toggleInteractiveFetchPaused(isPaused: true)` (`PeerMediaUI/.../PeerMediaFileRowContent.swift:158-166`). `toggleEntryPaused` (`FetchManagerImpl.swift:513-560`) then sets `isPaused = true`, clears top, removes the active context and cancels the `mediaBox` fetch (`:869-878`). `maybeFindAndActivateNewTopEntry` skips paused entries (`:314-316`); with no other downloads, top stays nil.
  3. The user leaves the chat, or the row view is freed. `ChatFileContentView.deinit` calls `fetchDisposable.dispose()` (`ChatFileContentView.swift:118-121`). The `ActionDisposable` (`FetchManagerImpl.swift:800-829`) calls `withEntry(takeNew: nil)` and removes the reference.
  4. In `withEntry`, `priorityKey` is still non-nil because `userInitiated` (`:58-64`) ignores `isPaused`, but it differs: `topReference` went from `.userInitiated` to nil. With top nil, `self.topEntryIdAndPriority = (entry.id, updatedPriorityKey)` (`:192-194`); there is no `isPaused` check. If top is a non-user-initiated entry, the `<` branch at `:187-188` gives the same result.
  5. `maybeFindAndActivateNewTopEntry` (`:310-446`): top is set, so the search with its paused skip is bypassed. It goes straight to `entries[topEntryId]`, creates an `activeContext` (`:368-371`) and starts `fetchedMediaResource` (`:416`). The status context keeps `isPaused = entry.isPaused` (true) (`:291-296`), so the UI shows `.Paused(progress)` (`:93-107`) while the bytes download. On completion, `cancelEntry(isCompleted: true)` sets the status to `.Local`.
- **Suggested minimal fix:** in `withEntry`, only promote to `topEntryIdAndPriority` when `!entry.isPaused`, and clear top if the paused entry was top. In `maybeFindAndActivateNewTopEntry`, guard the activation with `!entry.isPaused` (clear top and re-search). The same code exists upstream in iOS, so a fix here diverges from it.
- **Testability:** not testable as is. `FetchManagerCategoryContext` is private and needs a `Postbox`. The top-selection rule ("is this entry eligible to be top?") can be extracted into a pure static function over `(isPaused, priorityKey, currentTop)` and unit-tested. FetchManager has no test target.

#### PAY-B7. Wallet password prompt: when 2FA was removed meanwhile, the operation reports "cancelled" and then also delivers its real result
- **Impact: Low.** It needs 2FA to be removed between the server asking for a password and the user submitting it. The consequences are still incorrect: in `walletRestoreSigningAccess` the cancel ends the authorization (`WalletFlowAuthorization.swift:111-117`), and the retried result is then dropped by the generation guard (`:97-99`), so restore silently aborts. In `WalletReplaceController.swift:132-147` it resets `isCreating`, and the in-flight `createWallet` keeps running.
- **Confidence: CONFIRMED** (PAY-F1 makes the ordering deterministic).
- **Evidence:**
  1. The prompt submits (`packages/WalletUI/Sources/WalletUI/WalletAuthorizedOperation.swift:185-196`) and the error is `.twoStepAuthMissing`. That branch runs `handle.finished = true; dismiss?(); passwordRemoved()` (`:209-215`).
  2. `dismiss` is `modalController.close()`, which is asynchronous (PAY-F1). `afterDisappear` is deferred about 0.25 s.
  3. `passwordRemoved` runs synchronously: the first retry is allowed (`:271-274`), so it sets `handle.finished = false` (`:275`) and calls `runWithoutPassword()` (`:276`, `:280-298`).
  4. `afterDisappear` fires: `if !handle.finished { handle.finished = true; failed(.authorizationCancelled) }` (`:231-236`). That is a spurious terminal callback.
  5. The retry later delivers `next(value)` or `failed(error)` (`:287-296`), a second terminal callback.
- **Suggested minimal fix:** give each prompt its own token, for example a `promptId` on the handle captured by `afterDisappear`, and ignore `afterDisappear` from a prompt that is no longer current. Or set a `promptReplaced` flag before `dismiss()` in the `.twoStepAuthMissing` branch and check it in `afterDisappear`.
- **Testability: yes.** `WalletAuthorizedOperationHandle` is already constructed in XCTest (`WalletUITests.swift:422-436`). A token-based handle can be tested by simulating `afterDisappear` after the retry has started.
- **Status: FIXED.** Each prompt takes a token from `WalletAuthorizedOperationHandle.beginPrompt()`. The `.twoStepAuthMissing` branch releases the token before closing the prompt, and `afterDisappear` reports `.authorizationCancelled` only through `promptDisappeared(_:)`. That requires the prompt to still be current and the operation unfinished, so the closing prompt cannot cancel the retry, and the retry's own result is the only terminal callback. Regression tests: `WalletUITests` (`testPromptClosedForARemovedPasswordRetryDoesNotReportCancelled`, `testClosingThePromptReportsCancelledOnce`, `testClosingThePromptAfterTheOperationFinishedReportsNothing`, `testOnlyTheCurrentPromptCanCancel`).


### Notes and lower-confidence observations (not counted as bugs)
- **Checkout 3DS:** after `.externalVerificationRequired` (`PaymentsCheckoutController.swift:614-615`), closing the web view leaves Pay enabled while the first attempt may still complete server-side. Pay can then be clicked again. PLAUSIBLE; it depends on how the server handles a re-sent form.
- **`Star_PurchaseInApp`:** `sendStarsPaymentForm` returning `.externalVerificationRequired` hits `default: break` (`Star_PurchaseInApp.swift:884-885`), and the attempt is never `finish`ed. `begin()` then returns nil forever and Buy is dead. Stars verification is practically unused (`TelegramCore/.../Stars.swift:1695-1697`). PLAUSIBLE, low.
- **`NetworkLab.runLoginCode`** (`NetworkLab.swift:683-711`): `start(next:)` on a postbox transaction mutates `self.loginCodeTimer` and calls `done` off the main queue. In-flight ticks can call `done` twice. This is a debug tool; low.

## Local security and migration

### Database key envelope

Run the focused regressions together with `python3 tools/tests/security/run.py --include-release --repeat 3`. The isolated suites use fixtures for UI/metadata boundaries; the full app build and platform integration tests remain separate checks.

`BuildConfig.AppEncryptionParameters` preserves the existing 32-byte database key and 16-byte database salt. Its authoritative envelope is `.tempkeyEncrypted.v2`; pending and lock files retain their original names. After verified migration, `.tempkeyEncrypted` becomes a private directory guard, installed with an atomic swap. Interrupted guard sidecars are removed only after their key matches the authoritative key. The v2 envelope uses a random 16-byte salt, PBKDF2-HMAC-SHA256 (600,000 iterations), independent encryption/authentication keys, a random AES-CBC IV, PKCS#7 padding and HMAC-SHA256 over the entire header and ciphertext. Authentication precedes decryption. Parsing bounds the iteration count and envelope size. Legacy 64-byte envelopes must also have the twelve zero-padding bytes written by every known legacy writer, preventing a weak checksum alone from authorizing migration. Short numeric passcodes still have limited entropy; this format raises the cost of offline guessing without adding a new Keychain dependency to opening an existing profile.

Envelope v3 (same file, magic `TGKEY003`) binds the key to the device: rounds u32be | flags u8 (bit 0 protected by passcode, bit 1 rotation requested, other bits zero) | device-key check 4 (the first bytes of HMAC-SHA256(device key, `telegram.database.device-key-check.v3`)) | salt 16 | IV 16 | AES-CBC of the 48-byte key+salt, or 96 bytes while a rotation keeps the previous key+salt after it | HMAC-SHA256 over everything before it (145 or 193 bytes). A device key whose check differs is reported as `deviceKeyMismatch` before any PBKDF2. KEK = HMAC-SHA256(device key, `telegram.database.kek.v3` ‖ X), X = PBKDF2-SHA256(passcode, salt, rounds) when protected (rounds 600,000–3,000,000) and empty otherwise (rounds 0, no PBKDF2); encryption and MAC keys come from the KEK as in v2. The device key is 32 random bytes, service `org.telegram.database.device-key.v1` under the keychain scope (`org.telegram.scoped.debug/…` in Debug), account `profile.<last path component of the container root>`, not synchronizable; no passcode or wallet reset touches that name. It lives in the data-protection keychain (shared access group from `PasscodeEnvironment.sharedAccessGroup()`, `kSecAttrAccessibleAfterFirstUnlock`) when the build may use it, which only the App Store build (keychain-access-groups) can: Debug and the direct beta/stable builds have only the app-group entitlement and get errSecMissingEntitlement there. The provider caches successful entitlement decisions for the process; a negative lookup is reevaluated on the next read from the binary's own entitlements (`SecTaskCopyValueForEntitlement`: `keychain-access-groups` containing the group, or an application identifier together with the group in `com.apple.security.application-groups`), never from an error: in an entitled build errSecMissingEntitlement is only `unavailable`, so a spurious error can never create a second key in the login keychain. Then the key is a login-keychain item with the same names whose access list trusts exactly the containing app and its `Contents/PlugIns/TelegramShare.appex` (resolved from the main bundle, also inside the extension), so both read it without a prompt; another binary gets a keychain prompt, and a build signed with a different identity would too. `AccountManagerSetup.readDatabaseDeviceKey` reads the data-protection keychain (entitled builds only), then the login keychain, and returns the first key found; it reports damaged for a found item of the wrong length (never overwritten, `deviceKeyDamaged` with Log out), missing only when every store it reads says errSecItemNotFound, and unavailable for any other result. Asked to create, it adds to the data-protection keychain in an entitled build and to the login keychain (with the access list) otherwise, never while either store holds a key, and an errSecDuplicateItem race reads the winner back. `configureDatabaseDeviceKey()` installs it into BuildConfig on macOS 10.15+. Only the main app is the owner: it alone creates the key, and only while neither the authoritative nor the pending envelope is v3. Without a provider (10.13/10.14, tests) and while the key is unavailable, the profile keeps using v2; a v3 envelope then reports `deviceKeyUnavailable` and is never rewritten. A failed attempt to create the key (fresh store, migration, passcode change) is not repeated for that root for 60 seconds, until an explicit `retryAccess` for that root, or until the provider is installed again, so a v2 profile does not ask the keychain to create a key on every `decrypt`.

Each instance reads the device key at most once per operation (an unavailable result is not retried within it) and keeps a key it read until `applyPasscode` clears its credentials, so `hasPasscode`, `status` and `decrypt` agree after a transient keychain failure; an instance that already holds the key can still change the passcode during a keychain outage. The AccountManager access-challenge resolver stores a lock only when `hasPasscode` is YES and `status` is wrongPasscode or recoveryPending; for ok (a keychain flicker between the two calls, or an undecided first passcode whose current envelope is still unprotected), damaged and every deviceKey status it leaves the stored challenge unchanged, so a transient outage never persists a lock for a profile without a passcode.

| State | Event | Transition |
|---|---|---|
| v2, plaintext `.tempkey` or legacy 64-byte key opened by the owner | Device key available or created | Seal v3 with the exact 48 bytes and rotation requested (v2: same salt and rounds, the v2 derived key as X, so no second PBKDF2); verified write and the legacy guard as for v2. Never while a journal exists: a v2 journal resolves first, then the next open migrates |
| Share extension (non-owner) | Opens any format | Reads; never creates the device key, never seals v3 (legacy migration still writes v2 as before) and never rotates |
| v3 | Device key missing / unavailable | `status` = `deviceKeyMissing` / `deviceKeyUnavailable`; decrypt, change and `hasPasscode` fail closed (`hasPasscode` = YES); no key is created and no file changes. An unprotected v3 opens again on a later decrypt of an instance holding default credentials once the key is back |
| Passcode change | v3 | The journal envelope is v3 and carries the full payload (current and previous) and the rotation flag; `change:requestingRotation:credentialUpdate:` also sets the flag |
| `beginRotation` (owner, verified credentials, no journal, no previous key) | | Reseal {new random 48 bytes, previous = old} with the same KEK, salt and rounds, clearing rotation requested; refused while a previous key is present. The main app calls it after a verified launch unlock (see Database key rotation below) |
| Older unprotected v3 copied back over a newer protected one | Same device key | Opens without the passcode; closed by step 2, which rotates the database key on every passcode set or change, so an old envelope then holds only the previous key |
| `finishRotation` (owner, verified credentials, previous present) | | Reseal the current 48 bytes only, keeping the flags: `beginRotation` already cleared rotation requested, so it is set afterwards only if a passcode change requested a rotation during this one |

`decrypt` returns the optional `previousKey`/`previousSalt`. `status` is evaluated afresh on every call and distinguishes ok (the held credentials open the envelope, or no passcode protects it and no journal is undecided), wrongPasscode, recoveryPending (undecided journal, neither candidate opened), deviceKeyUnavailable, deviceKeyMissing, deviceKeyMismatch, deviceKeyDamaged and damaged (unreadable or missing envelope, invalid journal, candidates with different keys, an unprotected envelope that fails its MAC). The cold-start screen and the share extension show terminal initial statuses before the passcode field and, after a failed attempt, shake only for wrongPasscode/recoveryPending. A deviceKeyUnavailable status enters the quiet recovery window described below. An initial ok, or ok after a failed attempt, runs the same path as Try Again: apply the default credentials, then launch if `status` is ok, `hasPasscode` is NO and `decrypt` succeeds (the share extension also requires the legacy account passcode when one is set); otherwise the passcode field is shown. Unavailable offers automatic recovery and a delayed calm waiting panel with Try Again; damaged offers Try Again immediately; missing (which also suggests restoring the previous login keychain), mismatch and a damaged key item explain and leave the existing Log out. The in-app lock screen checks `status` off the main thread before verifying a code and shows the same panel. Credentials an instance already verified (the KEK cached for the exact envelope bytes) keep opening the envelope while the device key is unavailable, so a running app needs no new passcode; the running lock screen retains the pending check while its recovery panel is visible and resumes that check after automatic recovery or Try Again. The cold-start flow resets to default credentials on retry, so a protected profile asks for the passcode again. `accountsMetadataEncryption(withPath:status:)` returns HMAC-SHA256(device key, `telegram.accounts-metadata.v1`) and the first 16 bytes of HMAC-SHA256(device key, `telegram.accounts-metadata.salt.v1`) without creating the key; the app opens AccountManager with it (see below).

The public default key is never a user passcode: every unlock surface rejects it before verification. Its derived key is public, so the process caches it per exact envelope bytes; a protected envelope (header byte 12) never runs the default-key derivation, which keeps `AppEncryptionParameters(path:)`, `hasPasscode()` and the AccountManager access-challenge resolver free of PBKDF2. A verified unlock hands its instance to the app (`adoptCredentials(from:)`) instead of deriving again, and the in-app lock screen verifies off the main thread. A first database key may be generated beside an `accounts-metadata` directory (it holds no data encrypted with this key), never beside `account-*` data.

| State | Event | Transition |
|---|---|---|
| Legacy encrypted key or plaintext key | Correct passcode opens the original 48 bytes | Seal, decrypt-verify, stage privately, sync, read back, atomically replace; remove plaintext legacy key only after verification |
| Migration write fails | Original key was opened | Continue with the original key and preserve the source; retry on a later open |
| Existing key is corrupt, unreadable or missing beside account data | Open or change | Fail closed; never generate a replacement database key |
| Passcode change requested | Old code and credential are valid | Hold the cross-process envelope lock, stage the new envelope and its transaction identifier |
| Staging fails | Before credential commit | Keep the old envelope and credential |
| Credential changes | Keychain record is atomically replaced | Store the envelope transaction identifier in that same record |
| Restart with pending envelope | Credential marker matches | Use the pending envelope as authoritative, promote it and remove the journal |
| Restart with pending envelope | Credential marker differs | Keep the old envelope and discard the uncommitted journal |
| Pending envelope committed but promotion fails | Open | Read the verified pending envelope; block another passcode change until promotion succeeds |
| Credential store unavailable (or no resolver, as in the Share extension) | Open | Preserve both files and defer recovery; the old or the pending passcode opens the database without promoting or discarding the journal; if both open, their keys must match |
| Journal damaged or inconsistent with the current envelope | Open | Preserve both files and fail closed |
| Envelope unprotected, wallet credential still holds a passcode | Install a passcode | Abort the staged envelope (`setPasscode(session: nil)` refuses); report `walletPasscodeWithoutDatabasePasscode`; both stores unchanged |
| Envelope opens with the code, wallet credential rejects it, no journal | Change, disable or wallet protection | Report `walletPasscodeMismatch` (one counted credential attempt); both stores unchanged. With a journal the same check reports `recoveryRequired` |
| Either desync reported | User cancels the alert | Nothing changes; the operation stays refused |
| Either desync reported | User ticks the recovery-phrase box and confirms "Reset Wallet Protection and Continue" | Recheck: the envelope still opens with the code (or is still unprotected) with no journal, the credential still holds a passcode, and verifying the code fails with a wrong-code or cooldown error (anything else refuses). Then `resetWalletLocalSecrets()` once and retry the original operation once; a retry that is still out of sync fails without another prompt |
| Legacy unlock migrates the envelope with the non-transactional `change:` | Migration succeeds | Adopt the wallet credential for that code in the background; a credential already holding a different passcode is left as is and reported by the settings flows |

Nonempty legacy passcode metadata is preserved until the wrapper is protected and decryptable. A stale legacy value never rewrites an already-protected envelope. If migration cannot write, the lock screen accepts only the matching legacy challenge plus a valid default-key envelope; it does not accept the public default key as the user passcode. It retains metadata for retry and refreshes the shared encryption credential only after protection succeeds. Retries, closure, Touch ID and logout cancel stale legacy checks.

The Keychain marker binds the pending envelope digest. The original and pending files never store passcodes. The runtime encryption object retains derived credentials bound to exact envelope bytes and a verified migration candidate when needed, rather than the user’s passphrase. Legacy SHA-512 material is retained only while needed to finish migration of a legacy encrypted key; modern profiles retain none. Wrong credentials invalidate prior authorization; every access rereads and authenticates the authoritative envelope. An unavailable transaction marker defers recovery: either verified candidate opens the database read-only, another change is refused, and `hasPasscode` stays true; committed and aborted candidates invalidate the corresponding stale credentials once the marker is readable. AccountManager reconciles its lock metadata from the recovered envelope after a restart. File staging is flushed with `F_FULLFSYNC` (falling back to `fsync`) before rename, and the directory after rename. This is a crash-recovery protocol, not a guarantee against storage hardware failure. Downgrading to an app that only understands the legacy envelope is unsupported after migration. The directory guard makes the known old startup code refuse access instead of replacing the database key; the separate v2 file remains intact. The regression runner compiles that old implementation and checks the behavior.

Regression tests: `submodules/BuildConfig/Tests/AppEncryptionParametersTests.swift` (every case runs without a provider and again, in `DeviceBoundAppEncryptionParametersTests`, with an in-memory device key), `DatabaseKeyCompatibilityTests.swift` beside it (also outside the Mac: files written by the earlier Objective-C module still open, and damaged ones are refused) and `python3 tools/tests/passcode-database-transaction/run.py`. `python3 tools/tests/database-security/run.py` also kills real fixture processes before/after credential commit and races independent writers, with v2 and with v3 envelopes. `python3 tools/tests/passcode-integration/run.py` runs the hooks against v3 through the app's `readDatabaseDeviceKey` with an in-memory keychain and checks its query attributes, the login-keychain fallback and its access list, and the status mapping. `python3 tools/tests/database-security/keychain-acl-probe.py --write-login-keychain` is an opt-in probe (not run by any suite) that creates one throwaway login-keychain item through the real provider from an ad-hoc signed app bundle, reads it from its sibling `TelegramShare.appex` and deletes it; run it only while at the Mac, since a wrong access list shows a prompt. Tests use synthetic profiles and an in-memory credential store, never an existing user's keys.

### Device-key retry recovery

Both controllers perform keychain work on worker queues. `PasscodeVerification` serializes cold-start submissions and retries, rejects duplicate requests, delivers UI updates on main, and discards completions after disappearance. `ColdStartLaunchFlow` accepts a successful launch once; AppDelegate dispatches launch UI work to main, and closes the cold-start modal when the context is ready or before showing migration progress.

| State | Event | Transition |
|---|---|---|
| Running lock, passcode check blocked by unavailable key or damaged envelope | Automatic retry / Try Again | Retain the original completion, reread off-main, then resume verification. Further failures keep the same completion. Disappearance, Touch ID, logout or a newer generation invalidates the retry. |
| Cold-start recovery | Automatic retry / Try Again | `retryAccess` clears this instance's held credentials and this root's creation backoff, repeats safe initialization, and rereads metadata and the envelope. Wrong-passcode/recovery-pending restores and focuses entry; unprotected `.ok` launches once. |
| Metadata probe or envelope access blocked | Later retry | No plaintext AccountManager is opened while its envelope is inaccessible. Rerun the key and database probes before constructing it, so recovery can open encrypted metadata. An already usable AccountManager is reused. |
| Process entitlement probe fails | Recovery | Return device-key unavailable without creating a key; only an error-free absent entitlement selects the file keychain. Retry reevaluates failures and negative decisions; positive signature decisions remain cached. `PasscodeEnvironment.sharedAccessGroup()` reads configuration each time and does not cache a failure. |
| Keychain read or add fails | Diagnostic | Log operation, data-protection/file store and exact numeric OSStatus through Logger; never log queries, returned data, generated keys or passcodes. SHARE installs its file logger after the wipe check and before any metadata probe or service logging. |
| Verified running unlock, including an unresolved journal | Credential handoff | Adopt the verified credentials without resolving the journal on main. Fallback passcode application and wallet credential synchronization run on the worker queue. |
| Launch metadata ready, including a nonempty legacy challenge and unresolved journal | Legacy migration | Run `migrateLegacyAccountPasscode` on a serial worker before delivering its result and metadata to main. Clear only the unchanged challenge after successful migration, then continue launch UI on main. `ActualPasscodeHookIntegrationTests.testLaunchCompletionWithUnresolvedJournalNeverReadsKeychainOnMain` exercises the production callback and credential-store outage for both legacy challenge kinds. |
| SHARE startup or metadata recovery | Prepare / automatic retry / Try Again | Run the real metadata probe, read-only open, theme/localization/challenge reads and envelope verification on one serial worker. Main presents recovery or continues launch once. A failed metadata open is retried with fresh probes; cancellation suppresses late UI and launch delivery. |
| SHARE passcode entry or envelope recovery | Submit / automatic retry / Try Again | `SEPasslockController` runs verification on the same preparation worker, ignores duplicate requests while checking, and delivers status on main. Recovery restores focused entry; success launches once. Cancellation/disappearance discards verification delivery. No timed delay or extra provider reads are added to normal startup. |

`AppEncryptionParameters.status()` and database probes do not cache failed statuses. `operationDeviceKey` lasts only for one locked operation; `heldDeviceKey` intentionally keeps successful credentials usable through an outage and is discarded by explicit retry. The creation backoff applies to migration/creation, not reads of an existing v3 key. AccountManager's deferred credential preparation/cleanup does not represent a failed database open: failed database construction traps rather than returning a retained failed manager. The metadata gate also checks the envelope before accepting plaintext metadata during a device-key outage, so that recovery cannot retain a plaintext manager from the failed attempt.

Regression coverage: `DeviceBoundAppEncryptionParametersTests.testExplicitRetry*`, `PasscodeVerificationTests` in `AppRecoveryTests`, and `ActualPasscodeControllerTests`, `ActualColdStartControllerTests`, `ColdStartLaunchFlowTests`, `DatabaseDeviceKeyProviderTests` and `ActualShareControllerTests` in `tools/tests/passcode-integration`. SHARE regressions execute its real preparation, verification, metadata probe and device-key provider with blocked reads; UI and database APIs use fixtures. They cover launch/retry responsiveness, serial verification, focused recovery, duplicate requests, cancellation, failed database opens and both legacy challenges. `tools/tgcheck --1013` and CI check availability at macOS 10.13. Signed wake/login keychain behavior and full AppKit modal presentation require app validation. Only deviceKeyUnavailable enters the automatic retry lifecycle below; normal reads retain their timing and other failures keep their original status mapping.

### Quiet device-key recovery

`DeviceKeyRecovery` (`packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/DeviceKeyRecovery.swift:5`) is compiled into PasscodeUI and the share extension. Each lock controller owns one instance. Its state lives on main; controllers execute all credential operations on their existing serial worker queues. The successful first read installs no observers or timers and adds no asynchronous hop.

| State / event | Transition and effects |
|---|---|
| Idle / deviceKeyUnavailable | Keep the normal lock appearance without error text. Start a fixed 12-second deadline, subscribe to session activation, screens wake, system wake and distributed screen unlock, then retry after 0.25 s. |
| Quiet / unavailable retry result | Retry after 0.5, 1, 2, then 4 s, capped at 4 s. Retry outcomes retain provider OSStatus diagnostics and log encryption status, attempt count and elapsed time without credentials. The worker holds a timing snapshot so launch may release its controller before status delivery without losing the recovery log. |
| Quiet or waiting / availability signal or Try Again | Retry immediately on the worker. Coalesce signals during an in-flight read into one follow-up if the read remains unavailable; never overlap reads or extend the quiet deadline. |
| Quiet / deadline | Show “Waiting for macOS to unlock your keychain…” and “Telegram will continue automatically.” with Try Again and the existing exit controls. Keep observers and poll every 30 s. A read already in progress does not delay the panel. |
| Quiet or waiting / key available | Remove observers and timers, log total recovery time, and continue through the existing fresh-launch/unlock path. Cold start and SHARE reset to default credentials and restore passcode entry when needed; in-app lock resumes the original pending code, including an outage during verification after a successful preflight. Launch remains once-only. |
| Any / missing, mismatch, damaged key or envelope, database unavailable | Stop automatic retries and retain the corresponding existing screen and retry policy, without a quiet delay. |
| Quiet or waiting / disappearance, cancellation, successful biometrics, logout or owner release | Cancel timers and observations and release the pending continuation. Generation checks and existing disposable ownership discard late work. |

Regressions: `DeviceKeyRecoveryTests` uses a controlled clock to verify the exact backoff, deadline, 30-second polling, all four notification names and removal, in-flight coalescing, elapsed-time logging, terminal statuses, first success and owner release. `ActualColdStartControllerTests`, `ActualPasscodeControllerTests` and `ActualShareControllerTests` execute production controller methods for quiet third-attempt recovery, immediate signals, expiry and later continuation, pending-code resumption, cancellation, first-read launch and unchanged terminal screens. `testMetadataAutomaticRecoveryLogsAfterTheLockControllerIsReleased` exercises the SHARE metadata handoff and succeeds only when logging survives controller teardown. The quiet and signal regressions fail on the previous controller implementation; `testUnavailableDuringPasscodeVerificationResumesThePendingCode` additionally fails before the verification-status handoff.


### Database key rotation and accounts-metadata encryption

`packages/TelegramContext/Sources/TelegramContext/DatabaseKeyRotation.swift` (the Mac app, TelegramShare and `TelegramHost`; the launch check, migration and finisher are not compiled into the Share extension), the decisions and the cold-start flow in `AccountManagerSetup.swift` (`accountsMetadataAccess`, `databaseEnvelopeVerifiesDeviceKey`, `databaseKeyAfterUnlock`, `ColdStartLaunchFlow`), and `AppDelegate.launchInterface`/`launchAfterUnlock`. Every `ValueBoxEncryptionParameters` built from the envelope goes through `databaseEncryptionParameters`, which carries the envelope's previous key and salt as `previous` (launch, Share extension, `SharedAccountContext`, `DeveloperAppResetBackupStore`, Developer > Reset App), and the assistant storage is configured with the previous key while one exists. An owner `SqliteValueBox` handed keys that do not open its database recreates it, so no path hands Postbox a key that has not been shown to open the database or does not come with the right `previous`.

Accounts metadata (`accounts-metadata/db` and `guard_db`) is encrypted with the device-derived key (`accountsMetadataEncryption(withPath:status:)`, never creating the device key). Before AccountManager exists, both databases are probed (`SqliteValueBox.probeDatabaseKeyState`; without the key the probe uses a random key, so an encrypted database shows as unreadable):

| Device key | Probes (both databases) | Access |
|---|---|---|
| any | either `unavailable` (busy, I/O, disk full) | Blocked: databaseUnavailable ("the disk is busy, full or unavailable", Try Again) |
| not read | not probed: less than 64 MB is free and `profileStorageAcceptsWrites` can't write 4 MB (main app only; the read-only probes open a database whose `-shm` file no longer fits on the disk) | Blocked: databaseUnavailable |
| available | every state missing, plaintext or current | Open with the key; the main app forces encryption (a plaintext database is re-encrypted crash-safely), the Share extension never does |
| available | either unreadable (or previous), main app, and the v3 envelope's device-key check verifies the key (`status` ok, wrongPasscode or recoveryPending) | Corruption: open with the key as before this change, so the owner recreates the unreadable database (account records survive in `atomic-state`) |
| available | either unreadable, otherwise (v2 envelope, mismatch, damaged envelope, Share extension) | Blocked: deviceKeyMismatch (Log out); never opened with any key |
| unavailable / missing / damaged | every state missing or plaintext | Open without a key |
| unavailable / missing / damaged | anything else | Blocked: deviceKeyUnavailable (Try Again) / deviceKeyMissing (Log out) / deviceKeyDamaged (Log out) |

`AppEncryptionStatus.databaseUnavailable` is never returned by BuildConfig; the app uses it for these launch blocks. While blocked, the main app constructs no AccountManager and shows the cold-start screen with that status and the default theme; Try Again re-probes, and once access is allowed it opens AccountManager and continues as an ordinary cold start (passcode field, or launch). A blocked metadata step never reads the envelope. The Share extension opens AccountManager with `AccountManager.openReadOnly` and the same key (it never writes or deletes, `removeDatabaseOnError: false`); while blocked, or when `openReadOnly` returns nil, it shows the status (databaseUnavailable for nil) with Try Again or Cancel. A profile whose device key is created later in a launch (first v3 migration) opens metadata in plaintext for that launch and encrypts it at the next one. Downgrading to a build from before this encryption makes that build's owner AccountManager find an encrypted database it cannot read and recreate it: settings stored in accounts metadata are lost, the account records survive in `atomic-state`.

`SqliteValueBox.probeDatabaseKeyCodes` never writes and reads without waiting for the owner. Plaintext is a read of the main file alone (`immutable=1`); a key is first checked by page 1's HMAC on a one-page copy (`cipher_integrity_check`), then by a read of the main file alone. When one of these fails while a non-empty `db_sqlite-wal` sits beside the file, a read-only connection that sees the WAL confirms it: page 1 failing its HMAC (torn by a crash) with that key, the main file failing after page 1 passed (a crash mid-checkpoint wrote page 1 and not the pages after it) with that key, and, only once every candidate is unreadable, without a key (a plaintext database left so). A wrong key fails every page's HMAC wherever the page is read from, so none of these lets it through; a transient result of the confirmation is reported as unavailable.

| State | Event | Transition |
|---|---|---|
| Verified unlock at launch (no passcode, Try Again, or the cold-start passcode) | Before any Postbox opens | Probe every non-empty `account-*/postbox/db` with the unlocked key (and its previous key) through `SqliteValueBox.probeDatabaseKeyCodes`. A database opens only if a key actually reads it; it is a key mismatch if every key gets a key-mismatch code (`isKeyMismatchCode`; a garbage file is classified so too) and no non-empty `db_sqlite-wal` sits beside it (with one, a torn main-file page 1 could make the right key look wrong, so it counts as unknown); anything else, SQLITE_CORRUPT included, is unknown (with a WAL beside the file a wrong key can report CORRUPT, so CORRUPT never proves the key). None exists or at least one opens: continue. All key mismatches: blocked as deviceKeyMismatch (Log out), nothing is launched or rotated; this is what a stale envelope gives (an older copy restored, or a second instance after a finished rotation), and a profile whose only database is garbage is blocked the same way. Mismatches and unknowns only (a profile whose only database is corrupt included): blocked as databaseUnavailable (Try Again) |
| Check passed | `rotationRequested` and no previous key | `beginRotation`, then decrypt again: use {new, previous = old} if the envelope now holds the unlocked key as current or previous, otherwise keep the unlocked key (nothing has been migrated yet) |
| Unlocked key without previous | | `launchApp` at once, as before |
| Unlocked key with previous | | Close the cold-start screen, show the database progress view (bytes exported, polled from the export file), and on a background queue migrate every database that opens only with the previous key (force off, so plaintext databases stay plaintext). A database is skipped when the free space on its volume is below its size (with WAL) plus 64 MB, or when Postbox reports `lowDiskSpaceFailureReason` (neither is recorded as a failure), or while it is backing off after a failed export (`.database-key-migration-failures` in the profile: count and time per database, 1 h doubling to 7 days, cleared on success). Skipped or failed databases stay on the previous key for Postbox's lazy path and the finisher. Then `launchApp` with {current, previous} |
| Running with a previous key | Assistant `previousKeyMigrationDidFinish`, or a retry (30 s doubling to 30 min) | Off the main thread: refuse while Telegram is passcode-locked or the assistant storage is locked (a screen lock locks the storage only as described under Assistant access and storage); enumerate (refuse when incomplete, below); migrate any database still on the previous key; require every database to probe missing, plaintext, current, or unreadable with a key-mismatch code (SQLITE_NOTADB, `SqliteValueBox.isKeyMismatchCode`) from both the current and the previous key and no non-empty `db_sqlite-wal` beside it (a mismatch with a non-empty WAL stays pending until the WAL is gone; any other result, e.g. CORRUPT, READONLY or I/O with either key, counts as unavailable and blocks; a garbage file counts as unreadable, as in the launch check); require `isPreviousKeyMigrationComplete`; probe everything again; recheck the lock; then `finishRotation` on the app's verified instance and reconfigure the assistant storage without the previous key |
| `finishRotation` refused (passcode change journal, credentials of another instance) | | Keep the previous key; retry later or at the next launch, which migrates and finishes again |
| Passcode installed or changed | | `change:requestingRotation:YES` in the same transaction; disabling does not request one. The rotation starts at the next launch; during a rotation the flag survives `finishRotation`, so the next launch rotates again |
| `launchApp` migrates a legacy account passcode into the envelope (non-transactional `change:`) | Migration succeeds | Adopt the wallet credential for that code in the background (`syncPasscodeCredential`), as the lock-screen legacy unlock does. No rotation is requested: the non-transactional change has no rotation flag |

The enumeration walks the profile folder without following symlinks and returns every directory holding a `db_sqlite` file: `account-*/postbox/db`, `account-*/developer-reset-backup` and its `.preparing-*` staging folders, the MediaBox storage databases (`postbox/media/storage`, `postbox/media/cache-storage`, plaintext and kept so) and anything added later. It skips `accounts-metadata` (its own key), top-level `.wipe-leftover-*` entries (a wiped profile's quarantined data, never opened), Postbox's `db_sqlite-reencrypt` export folders and the rest of `postbox/media` (media files and caches; no SQLite database lives there). A symlink to a directory inside the profile is fine (its target is walked where it is), a symlinked `db_sqlite` is listed, a symlink to a file is ignored; a symlink to a directory outside the profile, a dangling one, or any folder it cannot read makes the enumeration incomplete, and an incomplete enumeration blocks the finish. Entries that vanish during the walk do not. A database missed here would be recreated by the first owner that opens it after the previous key is gone.

Tests: `AccountsMetadataAccessTests` and `ColdStartLaunchFlowTests` (blocked metadata, retry, passcode, a blocked launch, the legacy credential sync) and the rotation hook tests in `python3 tools/tests/passcode-integration/run.py`; `DatabaseKeyRotationTests` in `python3 tools/tests/sqlite-value-box-key-rotation/run.py` (real SQLCipher and BuildConfig envelope: a fixture container with every database kind, launch migration, a busy database and a straggler keeping the finish pending, reopening with only the new key, a stale envelope after a finished rotation blocking the launch without wiping, a corrupt previous-key database blocking the finish, symlink rules, the free-space skip and the failure back-off, metadata probes with available, other, unavailable, missing and damaged device keys).

### Lock-screen Log out (local wipe)

Log out on either lock screen erases the profile instead of re-wrapping its database key. The confirmation says that it logs out of all accounts, erases Telegram's messages, media and other local data on this Mac and restarts Telegram; its button is the destructive "Log Out and Erase" (Return still confirms, as in every app alert). App preferences in `UserDefaults` (FastSettings) are not erased. The wipe marker is `.local-wipe-pending` in the profile folder (`ApiEnvironment.containerURL`) with exactly the bytes `telegram.local-wipe.v1\nprofile.<profile folder name>\n`. It is written to `.local-wipe-pending.staging` (`O_EXCL | O_NOFOLLOW`, mode 0600), flushed with `F_FULLFSYNC` (falling back to `fsync`), renamed into place, the folder synced and the result read back. Only a regular file with exactly these bytes starts a wipe. Shredding means deleting every `.tempkey*` entry (v2/v3 envelope, pending journal, lock, legacy key and guard) and the device key. The wipe lock is an exclusive `flock` on the profile folder itself, which the wipe never removes; the main app takes it to write the marker and keeps it until it quits, and the launch wipe holds it while it runs, so two instances never wipe at once (the relaunch keeps `open -n`, which guarantees a new instance once the old one has exited). The launch polls the lock without blocking; if another instance still holds it after about 1 s, a panel says that another Telegram window is still erasing local data and offers Quit, and it closes by itself once the lock is free.

| State | Event | Transition |
|---|---|---|
| In-app lock screen | Log out confirmed | Off the main thread, under the wipe lock: write the marker. If it cannot be written, release the lock, change nothing (no shred, no logout) and show an error; the lock screen stays. Otherwise shred and reset the wallet secrets, then on the main thread revoke the assistant gates, mark every active account logged out and wait at most 5 s for the existing account cleanup to send `auth.logOut` and remove the records. Then relaunch (`appRelaunchProcess`) and quit, also when the relaunch cannot start. The lock and its progress stay up until the app quits; Log out in another lock window joins the same attempt |
| Cold-start lock screen | Log out confirmed | Under the wipe lock: write the marker (if it cannot be written: error, nothing changes), shred, relaunch. No server logout (the accounts cannot be opened). Nothing is reopened or removed in-process, so the wipe runs once, at the next launch |
| Launch, before the device-key provider, the envelope and AccountManager | Valid marker | Under the wipe lock: remove `.tempkey*` (rename any that cannot be removed), delete the device key, rename every other top-level entry in place to `.wipe-leftover-<UUID>` (one rename per entry, no deletion on the main thread, so the window appears at once), remove the marker, restart the logger and continue as a fresh install. No code opens anything under `.wipe-leftover-*`, so the fresh profile cannot reach the old data; the only reader of the profile tree, the database-key rotation's enumeration, skips top-level `.wipe-leftover-*` entries (as it skips `accounts-metadata`), so an entry that cannot be removed never holds a rotation open |
| Launch wipe | An entry can be neither renamed nor removed (up to three passes), e.g. a file locked in Finder or a write-protected profile folder | `failed`: the marker stays and no fresh profile starts. A critical alert says that items in the data folder are locked or write-protected, names the folder and explains the fix (File > Get Info, turn off Locked or grant Read & Write, or delete the folder); Try Again runs the wipe again, Show Folder reveals it, Quit quits |
| Every launch, after the wipe step | `.wipe-leftover-*` entries exist | Delete them on a background queue; an entry that does not delete gets its folders made owner-writable (never following symlinks) and is retried. What still cannot be removed has each regular file truncated when it is its only hard link and can be opened for writing; failures are logged and retried at the next launch. This never blocks the launch or starts a wipe; media and logs may remain until they become removable (e.g. files locked in Finder) |
| Launch wipe | The device key cannot be deleted (prompt denied, keychain error) | Finish the wipe, remove the marker and log `wiped(deviceKeyDeleted: false)`. The fresh profile seals its new key with the surviving device key, or with v2 while that key is unreadable. Deletion is not retried later: the new envelope may already depend on that key |
| Launch | Something other than a valid marker exists at the marker name (other contents, another profile's marker, a directory, a symlink) | Remove that entry only (a symlink, not its target) and log `invalidMarker(removed:)`; nothing else changes, so the Share extension is not blocked forever |
| Crash at any point after the marker is written | Next launch | The launch wipe resumes from the marker |
| Share extension | Anything exists at the marker name (or it cannot be checked) | Cancel the request before configuring or opening anything |

The marker and shred come before the server logout, so a crash or force-quit during the 5 s wait leaves the data unreadable and the wipe pending; a killed process may leave its server sessions active. Neither lock screen removes the profile folder itself or empties it without a marker: an empty profile folder at launch makes `ApiEnvironment.migrate()` move every top-level entry of the group container into it. A `.wipe-leftover-*` entry keeps its contents until a background pass removes it; its database files are useless without the deleted envelope and device key. Device-key deletion repeats `SecItemDelete` until nothing matches, in the data-protection keychain only when the process has that entitlement (errSecMissingEntitlement counts as nothing there) and in the login keychain (errSecNoSuchKeychain counts as nothing there), then fails if either store still returns a key, including a wrong-length one. The wipe never follows a symlink or hard link out of the profile folder. `deleteDatabaseDeviceKey` and the wipe helpers are not compiled into the Share extension.

The wallet reset is unchanged from before: the in-app Log out calls `resetWalletLocalSecrets()`, and a fresh install after any wipe resets the wallet secrets in AccountManager's prepare step. The wallet credential and vault use the same keychain names in every non-debug build (Debug has its own scope), so where two builds on this Mac reach the same items, logging out of one build's profile also resets the wallet secrets of the other. This sharing predates the local wipe.

Tests: `LocalWipeTests` in `python3 tools/tests/passcode-integration/run.py` (synthetic profile folders and the in-memory keychain).

The marker, the shred and the launch wipe are `submodules/BuildConfig/Sources/LocalWipe.swift`, the same on every system; the wipe lock stays in the Mac app. On Linux and Windows `StartFolder` holds the folder's lock instead and keeps that file. It erases only the default folder or one that was empty when Telegram first used it, and a wipe that fails ends the start with a message. For the default folder the web pages go first (`DataRemoval.removePages`, up to 50 tries 0.1 s apart), because a browser process of the app that just quit may still hold them. If they stay, the wipe is done and its leftovers are removed, but the marker stays and the start ends with a message that names the folder: Telegram doesn't open there until the pages are gone.

### Assistant access and storage

LocalAgent access starts unavailable until authoritative passcode state arrives; the passcode state is evaluated right after bootstrap and then every 10 seconds. It is closed while Telegram is passcode-locked. A macOS screen lock closes it only when Telegram has a passcode or the "Lock When the Mac Locks" setting is on (table below); without a passcode the agent keeps working on a locked Mac by default. The screen state is read from the login session at launch (only a reported screen lock or a missing session counts, not a session that is merely off the console), and a fast user switch away counts as a screen lock; when the session becomes active again the screen state is rechecked every second for 30 seconds, and `com.apple.screenIsUnlocked` always unlocks. Each operation captures the lock generation and dispatcher lifetime. Locking and unlocking invalidate every old operation permanently. Detaching a background account revokes that account's dispatcher. An account switch stops the service, which revokes the open account's and every background account's dispatcher, so their queued and running actions end; it no longer advances the shared lock generation, so assistant chat requests and other work authorized only by the lock state keep running across the switch. Assistant chat streaming requests also hold their account's gate: when an account leaves the active accounts, or on logout from the lock screen (all accounts), that gate is revoked, held messages for it are dropped, its chats are forgotten and its call listeners detach; a later login of the same account gets a fresh gate. A fast user switch away passcode-locks Telegram like a screen lock. An action result is completed once: after its body is written, a lock no longer aborts reading the answer, and a lock error replaces the payload only when the transport failed before an answer. Confirmations, queued UI work, batches, streaming responses and IPC delivery recheck the same authorization. An already accepted server mutation cannot be undone; its stale response and queued follow-ups are suppressed.

#### Screen lock and agent access

`LocalAgentLockPolicy.access(passcodeEnabled:screenLocked:passcodeLocked:locksWithScreen:)` (`tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent/LocalAgentLockPolicy.swift:34`) decides; `SharedNotificationManager` (`Telegram-Mac/account/SharedNotificationManager.swift:177-216`) applies it. Inputs: the passcode is known only after the first passcode-trigger decision (`hasPasscodeState`) and the first `accessChallengeData()` value (`isLockable`, `:274`); `screenLock` and `passcodeLock` from `LockNotificationsData`; `locksWithScreen` is `local_agent_locks_with_screen` in Telegram's `UserDefaults` (off by default, Settings → AI Assistant → Lock When the Mac Locks; it lives outside the permission files Dictator can write, and the AI Assistant settings, agent access, connect, Dictator and agent profile screens register with `AIAssistantProtectedScreens`, so the agent's UI actions are refused there).

| Result | When | Effects |
|---|---|---|
| Pending | passcode state unknown, Telegram and screen not locked | Gate closed; assistant storage keeps its launch state (`AppDelegate.swift:987` locks it when the session is locked) |
| Locked | Telegram passcode-locked, or screen locked and (passcode set, passcode state unknown, or `locksWithScreen`) | Gate closed, history flushed, assistant storage locked (decrypted files removed) |
| Open | passcode state known, Telegram not passcode-locked, and the screen unlocked or locked with no passcode and `locksWithScreen` off | Storage unlocked, history flushed, gate opened |

| From | Event | Guard | To |
|---|---|---|---|
| Open (no passcode) | Mac locks or fast user switch away | `locksWithScreen` off | Open (nothing changes) |
| Open (no passcode) | Mac locks | `locksWithScreen` on | Locked |
| Open (passcode set) | Mac locks | | Locked at once; the passcode trigger then shows the lock screen and `passcodeLock` follows |
| Locked (screen, `locksWithScreen`) | Mac unlocks | no passcode | Open |
| Locked (screen and passcode) | Mac unlocks | Telegram still passcode-locked | Locked until the passcode is entered, then Open |
| Locked (screen, passcode set) | Passcode removed while the screen is locked | `locksWithScreen` off | Open |
| Open (no passcode, screen locked) | Passcode set while the screen is locked | | Locked |
| Open (no passcode, screen locked) | `locksWithScreen` turned on | | Locked |
| Locked (screen, `locksWithScreen`, no passcode) | `locksWithScreen` turned off | | Open |
| Pending or launch with the session locked | Passcode state arrives | | Recomputed by the table above (a launch on a locked Mac without a passcode opens) |

`updateLocked` applies the result on every lock event, as before; passcode-state and setting changes apply it only when it differs from the last applied result, so the direct gate close in the passcode trigger (`:285`) is never reopened by them. The plaintext media lease purge stays on any lock transition (`screenLock || passcodeLock`), independent of agent access. The passcode-locked error tells the agent to unlock Telegram, and the Mac if it is locked.

The hook outbox pauses while locked, resumes after unlock and does not spend retry attempts on lock cancellation. Sensitive audit payloads are omitted.

Assistant messages from the agent that arrive while storage is locked are held in memory, acknowledged as queued rather than delivered, and written after unlock, one per main-thread turn; they are lost if Telegram quits while locked. At most 200 messages or 64 MB are held; beyond that the harness gets the passcode-locked error instead of `queued`. Held messages carry their account, and a message that arrives while earlier ones are still waiting is queued behind them. The harness drops a refused agent message at once and a refused chat message after a few minutes, so refusing them while locked would lose them.

A call listener holds its account context weakly and resolves the account's chats by account id when it delivers, so switching accounts away and back keeps its notes; it detaches only when the account leaves the active accounts or is logged out from the lock screen, and then drops deferred transcription, delivery and journal writes with the call's audio, and creates no chats for that account. Each call has its own encrypted journal (`call-in-progress-<id>.json`); recovery reads all of them and the old `call-in-progress.json` at launch and after each unlock, skipping journals that a call or a recovery of the same launch has already taken. A lock while a request body is being written is reported as the passcode lock, so a deferred chunk is kept. Call audio for call notes and live transcripts is recorded into `assistant-call-audio/<pid>-<id>/call-<id>` (0700) under the temporary directory. Launch removes folders of dead processes and legacy `ai-assistant-call-*`/`ai-assistant-live-*` folders untouched for ten minutes, termination removes this process's folder, and a lock removes every call folder no listener still owns. Transcription and usage uploads send nothing while locked: call chunks wait on disk until unlock, a request a lock interrupts is deferred rather than counted as a failure, and usage events stay buffered. A call that ends while locked keeps its chunks and encrypted journal; after unlock the remaining chunks are transcribed and the transcript is handed to the agent, and only then are the chunks and journal removed (the journal stays if the prompt could not be stored, so the recovery of the next launch retries it). If its agent is removed in Telegram before the notes are handed over, they go to the main chat. Live transcripts resume deferred chunks after unlock while the call lasts; chunks still deferred when it ends are dropped with a visible note.

Assistant storage derives separate authenticated encryption keys from the unchanged database key and account-relative directory. Format 2 authenticates the version marker and the file's account-relative path (a damaged copy binds to its original name), so files cannot be swapped; format 1 files still read without being rewritten, and the background migration pass after bootstrap or unlock re-encrypts them to format 2 keeping their modification time. Legacy files migrate through verified atomic replacement. A directory whose migration finished gets a `.assistant-migrated` marker; plaintext found there afterwards is an authentication failure and is never migrated over good data. Migration removes leftover `.encrypted-*` staging files and runs once per directory per process. Missing keys and authentication errors block writes, deletes and conversation-ID reuse instead of replacing existing content with empty state. Pending history writes retry after unlock. Known assistant directories of unopened accounts migrate in the background after bootstrap. Decrypted attachment caches are temporary and removed on lock, termination or replacement of the profile key. Legacy failed-request preferences migrate into a verified encrypted profile archive; importing an accountless request requires explicit destination-account confirmation and restores it into the composer without sending. Recoverable storage failures are visible in the assistant UI; unlock retries unavailable stores, and an open chat restores its purged attachments and voice messages again after unlock. Assistant-owned MediaBox copies are evicted on lock/quit, while encrypted originals are retained. Storing an assistant copy tracks its resource ID (`MediaBox.trackResourceStorage`): the ID enters the journal in the media directory's hidden `.purge-journal` folder (out of Clear Cache and size-based cleanup), and every guarded `<id>.<ext>` hard link (Quick Look opens images through `completedResourcePath`) and cached or short-lived representation written for it records its path in memory. Eviction calls `MediaBox.purgeResourceStorage`, which never blocks or scans on main: it invalidates only those resource IDs' write generations and records them in the journal; on the data queue it cancels their representation and file contexts (MediaBox holds a file context's only strong reference, so dropping it stops every fetch), waits only for writes admitted before that generation and unlinks the complete file, `_partial`, `.meta` and every recorded path of each ID still suspended at that generation. A purged ID is untracked, so storing it again journals it again; the purge then notifies status subscribers of the purged IDs on the status queue and drops from the journal only IDs still suspended at its generation and not tracked again, and only its own instance's entries (a scanning purge also drops abandoned ones). Lock and quit need no directory scan; quit waits for that step at most 3 s in total. A directory scan of the media, `cache/` and `short-cache/` directories runs only as a utility-priority backstop: at the next main-process launch for abandoned journal entries (each entry carries the owner's pid, process start time and MediaBox instance; an entry is abandoned when that pid no longer runs a process with that start time, when it is this process but the instance is no longer alive, or when it uses an older format) and for the launch sweep of assistant attachments from older builds. It matches `<id>.<suffix>` (any suffix without whitespace or `/`, or an alphanumeric extension of at most 8 characters when the ID contains a dot) and cache entries whose name before any colon is `<id>` or `<id>_partial`; for IDs that are a prefix of another resource's ID followed by `.` or `:` it can also remove that resource's links or cached representations, which is acceptable because only assistant IDs (`telegram-local-file-N`) are journaled. The journal is read and rewritten under an `flock`, so instances do not drop each other's IDs; unreadable lines are logged and dropped. Restore re-materializes an ID that is suspended even if its file is still visible. Writes are fenced per resource: suspension waits only for that ID's active writes, and unrelated resources never wait on I/O. Queued writes and hard-link creation, `<id>.<ext>` included, recheck the captured generation before disk mutation; a suspended resource gets no link or path, and unlock cannot revive stale work. Fresh authorized materialization resumes the resource, and a purge still pending then skips it.

During a database key rotation the storage is configured with the current and the previous key. Reads try the current key, then the previous one, and never rewrite a file; writes always use the current key. While a previous key is configured, each pass after configure or unlock checks every assistant file (`account-*/ai-assistant/**`, `account-*/agent-hook-events.json`, the legacy prompt archive, and any file a read had to open with the previous key) by its HMAC, remembers verified files by inode, size and timestamps for that key pair, and reseals previous-key files outside the storage lock, swapping each in under the lock only if it is unchanged and keeping its modification time. A file neither key opens stays as it is; a file that cannot be resealed does not stop the others. Rotation is reported complete only in memory, after a pass of this process verified every file for the key pair, and never while locked: `isPreviousKeyMigrationComplete` re-checks every file (call it off the main thread), and a read that needed the previous key, a copy kept aside or a changed file revokes it; `previousKeyMigrationDidFinish` reports each pass. Deletions of assistant files and folders take the storage lock, so a reseal cannot bring them back.

Tests: [media-storage-suspension tests](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/media-storage-suspension/run.py), `python3 tools/tests/local-agent-passcode/run.py`, [assistant-storage tests](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/assistant-storage/run.py) and the corresponding `LocalAgentTests` cases.

### Assistant chat contents (`AIAssistantChats`, `AIAssistantLoadedChats`)

`AIAssistantChats` is the only place that creates an `AIAssistantChatContents` for a conversation, and each contents owns that conversation's `AIAssistantHistory`, the only writer of its `history.json`. Every other holder (chat controllers, the floating assistant and its spare, live transcripts, shortcut hosts, call listeners) gets it from `contents(_:)`. `AIAssistantLoadedChats` keeps a strong table of loaded contents and a weak table of released ones: `contents(_:)` returns the strong entry, else a released one that something still holds (moved back to the strong table), and creates a new one only when no live object exists, so there is never more than one writer per conversation. A new history flushes the previous object's pending save before it reads the file.

A loaded contents is kept while it is the current conversation, written to by a live transcript, running a shortcut, shown by the floating assistant, or while `releaseHolds` (`AIAssistantChatHolds`) is not empty: temporary (its history is in memory only); unsaved (`AIAssistantHistory.hasUnsavedRecords`: a save is scheduled, being written or failed and kept pending, or was skipped because the file is unavailable or damaged and not yet copied aside); storage (AI storage is locked or the history's key is unavailable); viewed or parked (`viewers`); working (answering, streaming, tasks, goals, loops, compaction, attachment loads, confirmations, draft sends, the thinking timer); retry (`statusWaiting` or an offline status card younger than 10 minutes, which the connection handler retries when the agent comes back); composing (staged files, a quote or a selection); attached (an app attachment or a floating window). A released contents that becomes busy again while something still holds it moves back to the strong table. Otherwise it is released after 150 s without use (a 30 s sweep that runs while non-current contents are loaded), or at once on `AIAssistantChats.releaseUnused()` (memory pressure, unused-app release). A released contents frees its records only when no one else holds it.

| State | Event | Guard | Transition |
|---|---|---|---|
| Unloaded | `contents(id)` | — | Create, forget the stored blank/empty answers for `id`, hold strongly, arm the sweep |
| Held | Sweep or `releaseUnused()` | Kept (see above) | Stay held; the idle clock restarts |
| Held | Sweep | Not kept, idle ≥ 150 s | Move to the weak table |
| Held | `releaseUnused()` | Not kept | Move to the weak table |
| Released, alive | `contents(id)` | — | Same object back to the strong table |
| Released, alive | Last holder lets go | — | Deinit (never with unsaved records, see the unsaved hold) |
| Any | AI storage unlocks (`setLocked(false)`) | — | Flush every history saver, then post `didUnlock`; `reloadIfUnavailable()` also flushes its file's saver before reading, so a contents opened while locked reloads the writes made during the lock |
| Held or released | Delete, prune, fresh-chat cleanup, temporary discard | — | Remove from both tables, then remove its files. The tab, the floating assistant and the screens that remember the chat forget it |

Launch: `init` reads only `conversations.json` (titles, previews, unread) and starts `AIAssistantHistory.probe` on a utility queue for every non-temporary conversation (blank, empty, and for regular chats whether an interrupted turn, running task or live loop needs its contents). The probe answers seed the stored blank/empty answers only for conversations not created, deleted or reloaded since the probe started. Then the launch fresh chat is chosen (reuse the newest blank chat without a project, discard other blank chats, resetting the harness for the unloaded ones), unless the user already picked or opened a chat (`select`, `open`, a notification click) or a chat is on screen (any loaded contents with viewers); the floating assistant's window attach settles first, before it reads its stored conversation (`AIAssistantLaunchChat`). Regular chats that need attention are loaded so their turns resume as before. `current`, the sidebar and the floating assistant settle the fresh chat synchronously if they need it before the probe returns, and pruning requested by the tab during the probe runs after it.

Which chats exist is decided in the portable target `AssistantRules`; `AIAssistantChats` passes the facts in and carries out the edits that come back.

| Event | Rule (`AssistantChatList`, `AssistantGroupList`) |
|---|---|
| New chat, launch | Reuse the newest blank chat of the project. A chat with an attachment or an unread report is not blank. A blank chat that another place shows (the window, the floating assistant, an editor) is never removed, and reused only while it has nothing in it. The assistant of a screen never takes a chat that is on screen elsewhere |
| Sidebar opens | One blank chat stays for every project, and all that are on screen |
| Temporary chat | It goes when it is neither current nor on screen. A new one replaces only the one of its own place |
| Chat deleted | Every place that showed it gets another chat |
| Groups loaded | Every group has a chat, chats of groups that are gone become ordinary, removals that Dictator has not confirmed are sent again |
| Group saved | Only this group is touched; without a loaded list nothing is known about the others |
| Groups not loaded | Again after 2, 4, 8, 16, 32 and 60 s; a reconnect starts the pauses again |
| Event with a chat key | The chat with exactly this key, else the general chat. For the key of a temporary chat that is gone only messages go there, progress is dropped |

Tests: `python3 tools/test-linux-parsers AssistantRulesTests` for the rules; scratch XCTest lab compiling the real `AIAssistantLoadedChats.swift`, `AIAssistantHistoryProbe.swift`, `AIAssistantHistory.swift` and `AIAssistantEncryptedStorage.swift` against stub modules (`AIAssistantLoadedChatsTests`, `AIAssistantLoadedChatsControlTests`, `AIAssistantHistoryProbeTests`, `AIAssistantReleaseHoldsTests`: lock-time writes are never released and survive reopen, a chat opened while locked reloads them on unlock, reload flushes a pending write first, the retry hold, the launch-chat decision).

### Mini App secrets

Biometric token identity includes the Telegram account, bot and production/test environment. Scoped tokens live only in the data protection keychain (`kSecUseDataProtectionKeychain` on 10.15+); legacy tokens keep their original query shape. Permission denial blocks both reads and writes. Only one consent/authentication operation is active; navigation, hiding and permission revocation cancel its generation, and a write re-checks the generation under the token lock right before it lands. `token_saved` comes from an in-memory per-account, per-bot record updated by writes and imports; a failed Keychain lookup is not remembered. A legacy token counts only for the account whose own state recorded a saved token, as on iOS.

The launch URL's origin is always trusted. With `sameOrigin` it is the only trusted origin, as on iOS, and the proxy script is installed for it alone. Without `sameOrigin` a second origin is trusted when the initial main-frame navigation commits on the target of its own server redirect and that target is the launch host's `www.` counterpart (either direction), uses https and keeps the port; no other parent, child or sibling host is ever adopted, and later navigations never change the set. A privileged message is accepted only when its sender origin is trusted and equals the current main-frame origin. Native checks and final JavaScript execution both verify this for privileged events, independently of the server's `sameOrigin` flag: a response is sent only while the current main-frame origin is trusted and runs only if `window.location.origin` still equals it. A rejected request that has a failure event gets it, without data, unless `sameOrigin` is set; it runs only if `window.location.origin` equals the origin that sent the request.

Legacy biometric token ownership is unknown. Import requires explicit consent naming the destination account and native Keychain authentication, then scoped write and read-back verification. The interactive reads run outside the token lock with one authentication context, so the import prompts once; the write and verification run under the lock without interaction. The original remains intact. A per-account handled marker prevents a deleted token from reappearing through legacy fallback.

Secure Storage keychain work runs on its own queue under a lock separate from biometric tokens. Writes are capped by sanity limits that no real app should hit (key 1 KB, value 1 MB; iOS has none), and deletion works for any key. Restore candidates must parse as `WebBot{bot}U{digits}Key_{key}`. Transfer proceeds through enumerate/read all → empty destination check → journal → copy/verify all → reverify all → delete sources → remove journal. Any error before cleanup preserves all sources. A journal is accepted only when its source and destination parse as prefixes of the same bot with different canonical uuids and the source uuid belongs to no logged-in account; anything else is dropped without touching values. A leftover journal is resolved before the next restore or transfer: a source is deleted only when its destination holds identical bytes, a missing destination is copied and verified first, a destination that differs keeps both values, and the journal is then removed. Existing destination values are never silently overwritten.

Tests: `python3 tools/tests/web-app-security/run.py` (also `--configuration release`) and existing WebKit completion tests.

## News

### For you refresh on open

| State | Event | Transition |
|---|---|---|
| Awaiting snapshot | News appears, the app activates or For you is selected | Defer until the cached snapshot and its messages resolve |
| Empty feed | Snapshot resolves | Count the initial load as the head refresh and let the feed perform it |
| Cached or loaded posts | For you opens with no refresh in flight | Refresh if this is the first open, the clock moved back or at least ten minutes elapsed |
| Refreshing on open | Resolved result arrives | Preserve the visible rows, update the header tint and blur with the scroll anchor, track the new posts above and retry a deferred load-more if still at the bottom |
| Refreshing on open | Pull or Reload Feed takes over | Clear the unseen posts and use the existing manual refresh presentation |
| Unseen posts above the viewport | Scroll or tap New posts | Clear the marker as the user sees the posts, including all posts on reaching the top |

The open refresh runs only while For you is visible outside search. Manual refreshes share its cooldown. The pill has no count and only scrolls to the top. The Added pill keeps its existing behavior. See `NewsFeedModel.refreshForYouOnOpen`, `applyForYouFeed` and `forYouPillTitle`.

## November 15 beta editor and attachment follow-up

Re-audited the macOS app on local beta `1f81314ba`. The fetched GitLab tips were beta `7daadbfe9` and master `5d04298f3`. The recent merge exposed four reproducible defects across the article editor, attachment preview and reply composer. The tests drove the native canvas or ran the real transition handlers in existing fixtures. Native VoiceOver delivery and server submission were outside this pass. The older preview pending-actions fixture could not compile on either the baseline or the fixed tree because its extracted send path lacks dependencies. The caption-close and album fixtures ran independently.

### Confirmed bugs by impact

| ID | Impact | Status | Reachable failure before the fix | Regression |
|---|---|---|---|---|
| CHAT-B9 | Medium | Fixed | Select existing article text, enter marked text, update the composition, then cancel through Escape or an empty marked-text update. The first update replaces the selection and cancellation removes only its replacement. The saved draft can lose the selected content. | Both Escape and an empty marked-text update failed to restore the selection on the old handler. The new `CanvasMarkedTextTests` cases pass with both paths. |
| CHAT-B10 | Medium | Fixed | Select a word from a displayed message summary, then choose Quote. The menu excludes translations but admits summaries, and the unmapped-selection fallback builds a quote from the displayed words. The result contains text the message does not have at the specified offset, which the server can reject. | The baseline quote fixture produced a quote of “summary” for “Original text”. The fixed handler produces a plain reply. All 343 quote and 78 copy-text checks passed. |
| CHAT-B11 | Medium | Fixed | Apply caption formatting without changing its characters, then close the attachment preview. A plain-string comparison treats the caption as clean and discards the edit without asking. | `testFormattingOnlyChangeRequestsConfirmation` failed on the old controller. It and `testCaretOnlyChangeClosesWithoutConfirmation` pass in the 22-case close suite. |
| CHAT-B12 | Medium | Fixed | Retain the VoiceOver “Move Later” action for the second attachment, move a different attachment across it, then deliver the retained action. Its old array index now belongs to a different attachment and the wrong file moves. | The extracted action and reorder fixture reproduced the wrong order. It now verifies the original attachment moves and a later action at the new boundary preserves order. All five album scenarios passed. |

### Article editor composition

The canvas is the AppKit text-input client. It owns the marked range and selection, and the article modal forwards keys while a range is marked. A composition starts from the current document and selection, including a reopened draft. Marked updates retain the first model snapshot. Explicit cancellation restores the snapshot and selection. An IME commit or unmark ends the composition, and replacing the document clears marked state. The existing undo path still handles undo during composition.

| From state | Event | Guard | To state | Effects |
|---|---|---|---|---|
| Editing | First marked-text update | The input client produces a nonempty marked range | Composing | Capture the model and selection, then apply marked text to the requested range. |
| Composing | Additional marked-text update | An active range exists | Composing | Replace the marked range and preserve the original snapshot. |
| Composing | Escape or empty marked-text update | AppKit routes `cancelOperation:` or clears the marked text | Editing at the original selection | Clear the marked range, restore the model and selection, discard the platform composition, and notify selection and accessibility observers. |
| Composing | Insert committed text or unmark | Input client completes the run | Editing | Finish with the resulting text and release the original snapshot. |
| Composing | Undo or document replacement | A different model is installed | Editing | End marked state and load the replacement model. |

[Canvas text-input callbacks](../packages/RichTextEditorViews/Sources/RichTextEditorViews/Canvas/DocumentEditor%2BTextInput.swift) · [Modal key handling](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/ChatUI/Sources/ChatUI/RichTextEditorWindowController.swift)

### Quote selection and reply

The chat context menu owns the displayed selection until it hands the reply to the composer. The wire contract requires quoted text and its UTF-16 offset to refer to the original message. The original, translated, and summarized views can each display a different string. Cancelling the composer clears its reply state through the existing reply flow.

| From state | Event | Guard | To state | Effects |
|---|---|---|---|---|
| Original message with selection | Open context menu | Eligible chat mode and original text on screen | Quote offered | Capture the selected range. |
| Translated or summarized message | Open context menu | A translation or summary view is active | Quote unavailable | Leave regular reply actions available. |
| Quote offered | Select Quote | Source range maps and is within the limit | Quoted reply | Build text and entities from the source and account for whitespace trimmed from its offset. |
| Quote offered | Select Quote | Mapping fails or the mapped selection trims to empty | Plain reply | Keep the reply target and omit quote data. |
| Quote offered | Select Quote | Mapped selection exceeds the limit | Quote offered | Show the existing length error. |

[Message display and summary substitutions](../packages/ChatUI/Sources/ChatUI/Compact/ChatCompactTextEntry.swift) · [Quote menu and handler](../packages/ChatUI/Sources/ChatUI/ChatMessageMenuItems.swift)

### Attachment preview caption

The preview controller owns the active caption, the initial content snapshot and the pending confirmation token. The initial content comes from supplied text or the restored composer draft. It includes sendable formatting. Selection and caret changes do not mark the caption dirty. A terminal send or close invalidates all confirmations.

| From state | Event | Guard | To state | Effects |
|---|---|---|---|---|
| Opening | Seed caption | Preview loaded | Clean | Record the canonical caption text and attributes after seeding. |
| Clean or dirty | Close button or modal close request | Still open and unsent, current caption equals the initial content | Closed | Close directly and invalidate pending actions. |
| Clean or dirty | Close request | Still open and unsent, caption text or attributes differ | Awaiting confirmation | Open the existing discard prompt with a one-shot token. |
| Awaiting confirmation | Confirm or cancel | Token and originating chat remain current | Closed or editing | Close on confirm. Keep the caption on cancel. |
| Awaiting confirmation | Late or duplicate completion | Token is stale, consumed, or preview already ended | Current state | Ignore the delivery. |

[Preview seeding, close and draft restoration](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderController.swift) · [Confirmation tokens](../packages/PreviewSenderUI/Sources/PreviewSenderRules/PreviewSenderPendingActions.swift)

### Attachment preview album

The row owns local attachment URLs, media layout and parameters. The controller owns the full attachment list and resolves the source and target URLs again when it accepts a move. Both local and global orderings must retain attachment identity, including in later albums and after a row refresh.

| From state | Event | Guard | To state | Effects |
|---|---|---|---|---|
| Row loaded or refreshed | Expose accessibility actions | A move is available for that attachment | Action available | Capture the attachment URL and relative direction. |
| Action available | Deliver VoiceOver move | No pointer drag, source URL still in the row, target slot in bounds | Reordered | Resolve both positions against current row order and use the same apply path as the pointer. |
| Action available | Deliver after removal or after the attachment reaches the boundary | Source or target is unavailable | Current order | Decline the move. |
| Pointer dragging | Drop | Layout recognizes an in-row destination | Reordered | Move layout, URLs, parameters and content views together, then send the source and target URLs to the controller. |
| Reorder delivery | Apply to full preview | Both endpoint URLs still occur in the controller | Reordered preview | Move the current source to the current target and refresh the preview. |

[Album row and accessibility delivery](../packages/PreviewSenderUI/Sources/PreviewSenderUI/MediaGroupPreviewRowItem.swift) · [Global attachment order](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderController.swift)

### Open coverage

- `CALL-B8` remained open at the end of this pass. The [November 16 follow-up](#november-16-beta-follow-up) records the fix.
- `APP-B10` retains the existing StoreKit completion contract. Changing the first success event affects callers that take only the first result. The receipt-assignment behavior remains documented above.
- Picker keyboard navigation, writing direction, media-tag extraction and the read-only accessibility audit were inspected as adjacent paths. The confirmed fixes in this pass cover the four machines above.

## Profile gifts

`ProfileGiftOrbitDriver` in `packages/PeerInfoUI/Sources/PeerInfoUI/ProfileGiftOrbitDriver.swift` steps the shared iOS orbit (`ProfileOrbit.swift`) and the snow-globe sparkles per display frame and applies what `Loom/peer.info.gift.orbit.loom` decides: which gifts are pinned, each frame's placement (suck-in, the plane behind or in front of the avatar, the top clamp, bubble deformation, glass sticker drift, lights, the intro from the avatar centre), which plane takes a press, and the press, drag and release gestures. The front plane is `Media("peerHeader:giftOrbit:front")` raised over the whole page in `peer.info.page.loom`; the back plane's input is `Media("peerHeader:giftOrbit:back")` under the header controls in `peer.info.header.loom`; both hosted layers answer `LoomHostedHitShape.takesPointer(at:)`, so the page keeps every click no gift lies under. Gifts behind the avatar draw in a plain layer that the driver keeps directly under the avatar's layer in the header row.

- The driver owns a display link only while the front plane is shown (its window is on screen), the header is not fully collapsed and the orbit, a held gift or the intro is moving. A detached, hidden or collapsed header cancels the grab and invalidates the link.
- A visible gift behind the avatar cannot receive input through the avatar. A gesture that crosses the drag threshold cannot open gift details.
- A peer or gifts-context replacement cancels the current gesture and replaces the subscription. The gift used as the profile status is excluded.
- Reduce Motion sets the idle cruise to zero, skips the intro and uses the shared damped motion for direct manipulation.

| Input | Source state | Destination and effect |
| --- | --- | --- |
| Pinned gifts arrive or change | Idle or visible | `select` picks up to twelve; `updateGifts` updates orbit IDs and keeps existing members' positions. |
| Press on a visible gift (front plane, then back plane outside the avatar) | Orbiting | `press` starts a grab; the held gift draws in front of the avatar. |
| Press in the spin area outside the avatar's frame | Orbiting | `press` with no gift spins the rings. |
| Release | Grab or spin | `release` applies the velocity of the last 100 ms. A release that moved under 8 orbit points inside the viewport opens the gift's detail window with a morph from its frame; the gift hides while the window holds it. |
| Scroll starts collapsing gifts | Grab or spin | `refresh` clears the pointer and cancels the active orbit touch. |
| Header hides, detaches or fully collapses | Any | `refresh` clears the pointer, hides the gifts and invalidates the display link. |
| Last gift leaves or reduced motion settles | Moving | `render` releases departed layers and stops ticking. |

## Isolated code highlighting

`CodeHighlightClient` (`packages/TelegramXPC/Sources/CodeHighlightXPC/CodeHighlightClient.swift`) owns the cache, de-duplication and failure policy on one serial queue; no request waits on main. The connection, watchdog, retries and idle stop belong to `IsolatedTransport` ([START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services)). Tokenization runs only in CodeHighlightService, one request at a time.

| State | Event | Transition and effects |
|---|---|---|
| Any | Request already cached | Answer from the bounded cache, off main |
| Any | Request already waiting | Add the completion to it; the helper gets it once |
| Any | Input poisoned, or its language or key in backoff | Answer nil without asking the helper |
| Helper starting | First connection, before `resume()` | `CodeHighlightService.run()` has checked its sandbox and loaded `grammars.dat`. `helper_bootstrap_drop()` frees every reference to the bootstrap port and logs `CodeHighlightService: bootstrap dropped=1`; later mach-service lookups fail. Each process serves one connection and exits with it, so a relaunched helper drops it again |
| Waiting | Valid spans | Cache them, clear the key's backoff, answer every waiting completion |
| Waiting | `timeLimitExceeded` (0.75 s) | Poison the key at once: persisted hash, never tried again for this build |
| Waiting | `connectionLost` | Back off; a second loss on the same key within 300 s poisons it |
| Waiting | Any other failure | Back off for that key without poisoning or caching |
| Any | Failure | Log `CodeHighlightClient failed reason=` through `CodeHighlightClient.log` |
| Poison full | New culprit | The `FailureLedger` drops its oldest of 4096 hashes; never disable globally |
| Chat/editor pending | Success | Remove pending subscription, insert valid result into bounded cache, update presentation |
| Chat/editor pending | Failure, edit, destruction | Remove/dispose pending state; failure is never an empty successful highlight |
| Rich block plain | Matching keyed notification or binding | Coalesce background recoloring using original line ranges; main installs paint lines and frame-coalesces drawing only |
| Rich block lookup active | Matching result arrives | Set one follow-up lookup so the completion cannot be missed |
| Rich block lookup misses | Live owner, retries remain | Retry after 1/2/4/8 seconds with weak ownership and generation checks; duplicate owner callbacks replace previous ones |
| Rich block retry pending | Success, owner disappears, newer lookup | Complete/remove callbacks or ignore obsolete retry; no row layout mutation |

Invariants: every request completes once; unsent text never inherits another request's crash; only repeated culprits persist; all caches evict or expire; colors do not change text/font metrics; highlight completion never invokes row makeSize. Regression coverage: CodeHighlightClientTests, CodeHighlightFailurePolicyTests, CodeHighlightServiceTests, CodeHighlightTokenizerTests, editor SyntaxHighlightTests, tools/tests/code-highlight-chat-cache.py, tools/tests/code-highlight-app.py, and the Release harness `packages/PlatformMac/Harness/IsolatedXPC/run.sh <scratch>`.

## Duck frames from Dictator

The floating assistant's duck is drawn by Dictator; Telegram keeps the animation program, eyes, blinks, mouth, dim, flights and hit-testing, and never loads the rig or creates Metal objects for it. `AIDuckRigLayer` (a plain `CALayer`) builds an `AIDuckFrameRequest` per tick and hands it to `AIDuckRemote` (`packages/AIAssistantUI/Sources/AIAssistantUI/DuckWire/AIDuckRemote.swift`, portable, with the socket and memory in `AIDuckConnection.swift`), whose serial queue owns the socket, the shared slots and `AIDuckRemotePipeline`. Main never waits on Dictator. Wire format: `AIDuckWire.swift`, a byte-identical copy of Dictator's `DuckWire.swift` (diff them after any change). `AIDuckRigStore.isAvailable` is true only when the installed Dictator ships the rig and its Info.plist range `TGDuckRendererOldest...TGDuckRenderer` contains `DuckWire.version`. `AIFloatingBubbleView.usesDuck` is `AIDuckRigStore.isDrawing`: the plain glass bubble shows until a frame or still has arrived, and comes back 2 s (`lostGrace`) after a remote reports `unavailable` with no frame since; while it shows, `applyDuckMode` probes with a rest still.

| State | Event | Transition and effects |
|---|---|---|
| Idle | Request | Store it as pending (latest wins), connect: `duck.sock` next to `agent.sock` (`agent-duck.sock`, shorter than `agent-harness.sock`, in the app group), peer checked with `LocalAgentClient.serverRequirement` through `LocalAgentPeerTrust`, hello with version, pixel size, slot count and `sRGB`/`displayP3` (the window space mapped by `wireSpace`) |
| Idle | Socket path doesn't fit `sun_path` | Unusable: no retries, no watcher, report `unavailable` |
| Connecting | Welcome `ok`, same version, exactly one passed descriptor that `PlatformRegularFiles.isSharedMemory` confirms is shared memory of the expected size (`proc_pidfdinfo` on macOS, a memfd sealed against shrinking on Linux) | Map it read-only (shared memory can't be truncated after sizing), enter Ready, send pending |
| Connecting | No socket, refused connect, no valid welcome in 2 s, wrong descriptor count or kind | Waiting: retry after 0.25 s doubling to 30 s; the socket-folder watcher retries at once, only from Waiting |
| Connecting | Welcome `unsupportedVersion` or a different version | Unusable until Dictator's bundle changes (`AIDuckRigStore.generation` makes the layer build a new remote) |
| Connecting | Welcome `badConfiguration` / `unavailable`, untrusted peer | Refused: retry after 120 s; the watcher doesn't shorten it |
| Ready | Request | Pending replaces the older pending one; `pump` sends while fewer than 2 are in flight and a slot is free, unless held |
| Ready | Reply `ok` for an in-flight sequence and slot | Copy the slot into a CGImage the client owns, converted on the client queue to the window's exact color space (one cached vImage converter per source/target pair, rebuilt when the window's space changes, skipped when they match) so Core Animation never re-renders it on main; drop non-finite or absurd (beyond ±4) beak anchors, deliver to main if newer than the last delivered sequence, report `drawing`; pump |
| Ready | Reply `noModel` / `failed` / `unknownPose` / `badRequest` | Hold further frames 1 s doubling to 30 s (newest pending kept), report `unavailable` |
| Ready | Oldest in-flight request older than 2 s (`stallTimeout`) | Count a stall, drop the connection, Waiting with backoff |
| Ready | EOF, send failure, any received descriptor, malformed stream | Unmap, put the newest in-flight request back as pending, Waiting with backoff |
| Any | New pixel size or wire color space | Close and reconnect with a new hello |
| Any | Duck paused (`isPaused`) | Drop pending; 20 s without requests closes the socket, unmaps, stops watching |

Invariants: at most 2 frames in flight on at most 3 slots; a slot is copied on the client queue before the next request for it is sent; delivered sequences only increase; `layer.contents` is always an image Telegram owns. Every SCM_RIGHTS message is read with a 2048-byte control buffer (the kernel's limit for one message) so every passed descriptor is seen; anything but exactly one descriptor in one `SCM_RIGHTS` message (or `MSG_CTRUNC`) closes them all and drops the connection, because XNU installs every passed descriptor even when the buffer only fits one. Frost mask stills (256 px) are fetched one at a time over their own connection; the mask is computed on the CPU. Regression coverage: `AIDuckRemoteTests` (AIAssistantUI, also on Linux), `AIDuckRemoteImageTests` and `DuckRenderHostTests` (Dictator).

## Photo editor saves

`PhotoEditSession` in the portable `PhotoEditing` target of `ImageCanvasUI` owns the lifecycle of one open photo editor. `EditImageCanvasSession` (drawing) and `ImageCanvasHost` (crop and layers) keep one each. A save remembers its edit and the preview choice it started from.

| State | Event | Transition |
|---|---|---|
| Editing | Save | Saving; the answer belongs to this save only |
| Saving | Success, same edit and same choice | Editing with `saved`; the drawing editor closes and applies the saved edit |
| Saving | Success after a change or another choice | Editing with `overtaken`; the editor stays open with the newer edit |
| Saving | Failure | Editing with `failed`; the save can be repeated |
| Saving | Cancel | Editing; the late answer is `ignored` |
| Saving | Another save | Saving; the answer of the older one is `ignored` |
| Any open state | Another choice | Same state; answers of older choices are no longer current |
| Any open state | Close | Closed; only the first close reports back, and later answers are `ignored` |

### Steps of the drawing canvas

`CanvasEditing` in the same target owns what is drawn, the chosen tool, the selection and the history. `EditImageCanvasSession` keeps one and publishes it after each change. A step stores the canvas as it was before the change, without the text that is being typed. At most 100 steps are kept, and a new step drops the redone ones.

| State | Event | Transition |
|---|---|---|
| Idle | Stroke, or an element is added, changed, moved to the front or deleted, or everything is cleared | Idle, one step |
| Idle | Color or size of the selected element, not final | Continuous change, one step |
| Continuous change | Color or size | Same step; the final value returns to Idle |
| Continuous change | The color picker opens or closes, or the eyedropper opens | Idle; the next value is a new step |
| Idle | Color without a selected element that has one, or size without a selected element | The setting of the tool changes, no step |
| Idle | Undo or redo | The stored canvas; the selection stays while its element exists |
| Idle | A text is added or opened | Typing; undo, redo and Delete are refused |
| Typing | Text, color, size or style | Typing, no step |
| Typing | Commit | Idle; one step if the text changed, and an empty text is removed |
| Typing | Cancel | Idle; the text returns to what it was, a new one is removed |

## Isolated image wallpaper preparation

`TelegramPresentationTheme.backgroundMode` keeps only successfully resolved remote wallpapers. A cold image/file/custom wallpaper requested on main returns the existing bundled placeholder and starts one background request per theme. Cache hits return pixels directly. Locks protect state only and are never held over file reads, XPC waits or image generation.

| State | Event | Transition |
|---|---|---|
| Unresolved | Background thread reads mode | Resolve through isolated image decoding, cache only success |
| Unresolved | Main thread reads mode | Start background work once; return bundled placeholder |
| Loading | Another main-thread read | Keep displaying any previously resolved image for this wallpaper and palette darkness. Use the bundled placeholder on a first selection |
| Loading | Decode succeeds | Store pixels and wallpaper cache entry; coalesce a main-thread appearance refresh |
| Loading | Decode fails | Keep the cache empty; allow a subsequent read to retry after one second |
| Ready | Theme with the same wallpaper/palette is derived | Reuse the decoded image when it covers the requested size. For a larger request, keep the existing image visible while decoding at the new size |
| Ready | Async refresh runs after the active theme changed | Copy the current global theme, never restore the completed request's old theme |

An appearance refresh increments a revision in a new theme copy so existing value-equality filtering delivers the decoded wallpaper. Derived themes preserve that revision. Emoticon wallpapers retain their theme-specific lookup and do not inherit a different emoticon theme's background. Pending work captures its theme weakly, and no registry retains views or themes.

## Isolated image publication

Encoded remote image bytes are decoded on worker queues through ImageDecodeXPC before UI publication. The synchronous adapter returns only a cached image on the main thread; a cold synchronous call must not be used as a loading strategy.

| Owner | State/event | Transition and invariant |
|---|---|---|
| `AppWiring/Dock.setCustomAppIcon` | Requested path changes | Increment the generation before checking the already-applied path; decode on `iconQueue`, leaving the current icon visible |
| Dock | Decode reply | Apply only when the captured generation still matches and decoding succeeded; an old request cannot replace a newer selection, including a selection of the already-applied icon |
| Dock | Reset to default | Advance the generation and apply nil immediately; late decoded icons are ignored |
| `AudioPlayerCore/APController` artwork | Resource completes | Decode on the worker queue and publish on main if the owner, artwork request and resource ID still match |
| `ChatUI.copyImageToPasteboard` | Copy requested | Capture the pasteboard change count and prepare the temporary file and decoded pixels off main |
| Clipboard image copy | Reply reaches main | Write only if the pasteboard change count still matches; report success after `writeObjects` succeeds |
| `AIAssistantChatContents` incoming image | Metadata needed | Ask the service asynchronously, carry bounded original dimensions in `IncomingFile`, then resume delivery; the normal storage-lock checks run again when delivery resumes |
| Assistant Markdown | No cached result | Record the requested source in a bounded pending map and parse on a worker, including service-only data-image probing; display the existing text while it loads |
| Assistant Markdown | Worker completes | Remove the pending entry; publish only for the same source, live owner, and available history storage. Forgetting a record also removes its pending source, so a late reply cannot recreate it |
| Assistant staged images | Send requested | Capture the staged files, decode their images off main, then recheck storage on main before preparing and sending attachments; no image decoder fallback runs in the send branch |
| `ChatFileContentView` Markdown open | Requested | Use the existing `openFileDisposable` to load on a worker and return on main; ignore a reply after the view switches messages or is destroyed |
| `PreviewSenderController` metadata | New URLs or a changed file revision | Replace the options request, disable sending, and probe on prepareQueue. Initial media preparation waits for options; an unchanged cached revision returns immediately |
| Preview sender metadata | Probe completes | Match current URLs and the stat revision; reprobe changed files before publication. Closed/sent controllers and superseded requests discard the result |
| Preview sender editor | Paint or crop requested | Decode the original image on resourcesQueue; only a live attachment-edit token may present a pixel-backed editor. Removing/replacing the attachment, a newer editor, or closing the preview prevents late presentation |


Validation: [preview-image-preparation](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/preview-image-preparation) exercises cold/warm metadata, replacement, closure, and file-revision races; `preview-pending-actions` verifies sending waits for metadata. Peripheral package typechecks plus the ImageDecodeXPC failure tests cover the boundary and API integration. These publication guards have been source-reviewed; signed-app UI cancellation and rapid account-switch exercises remain runtime checks.

### Image decoder XPC lifecycle

| State | Event | Transition and effects |
|---|---|---|
| Relaunch paused | Synchronous decode, or any one-time decode while the pause outlasts a helper start | `IsolatedLimits.refusesPausedRequests`: the transport refuses requests whose deadline ends before the next launch, and all of them when that launch is more than `startupTime` away. The client returns `.unavailable` at once; `decodeWithRetry` and batches retry after 1, 2, 4, then 8 s. `testSynchronousDecodesFailAtOnceWhileACrashingHelperIsPaused` |
| Any | Blamed payload or lost request | Log through `ImageDecodeClient.defaultLog`, which `.shared`, its `install(_:)` replacement and every `uncached()` client fall back to; idle exits are not logged |

App log sinks: `installLottieRenderHooks()` (Telegram-Mac/packages-integration/hooks/LottieRenderHooksInstall.swift) installs `DocumentClient.log`, `ImageDecodeClient.defaultLog`, `MediaDecodeClient.log` (disconnects with generation, phase and board markers) and `CodeHighlightClient.log` into `Logger.shared.log`, limited to 30 lines per service per minute with a suppressed-line count.

Client state, completion delivery and legacy synchronous work each use separate serial user-initiated queues with no custom target. The transport completes image requests on its own serial queue (`completesInOrder`) and its timers fire on a serial queue, so a saturated global pool cannot hold a reply back (`testTwoHundredGlobalSynchronousDecodesCompleteWithoutPoolStarvation`). Synchronous callers wait on a semaphore signalled from the state queue and enforce their own monotonic deadline. Cached completions stay inline.


Static/animated sticker signals now retain asynchronously prepared CGImages before emitting a transformation. Cache-only hits still emit in the caller's pass, and full-size success avoids fallback decode/blur. Disposed subscriptions suppress publication. Legacy file, clipboard, wallpaper, artwork and rendering signals use dedicated serial image queues; attachment preparation keeps its original maximum four workers using serial queues, including the underlying queues of cancellable operations. WebP frame rendering has its own four native workers in app/share, separate from TGS/WebM.

`ImageDecodeClient` is a cache, coalescing and admission layer; `IsolatedTransport` owns the helper's `stopped → starting → ready` lifecycle, generations, relaunch delays and idle exit ([START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services)). An ordinary request finishes after its second loss. Batches and cancellable sticker decodes keep their requests across losses; terminal payload failures finish once.

`.crashed`, `.timeLimitExceeded` and `.invalidReply` name the request that caused them, and its content hash is refused for the entire client session, including uncached playback clients and callers that cancelled before the helper ended. Requests that were only in flight get `.connectionLost` and are retried once. The set holds 4,096 hashes, fails closed when full and never clears after successful frames. Remote sources and app/share players stop terminal payloads; an in-range transient failure retries the same frame with backoff.

Each client admits at most 128 requests and 128 MiB of encoded data plus SVG slot pixels and requested display profile bytes, with at most 16 service calls in flight. The service globally admits 16 requests/128 MiB and executes two to eight workers, capped at half the active processor count with a two-worker minimum. Dynamic per-connection count shares allow an uncontended connection to use capacity while preserving slots for other connections. A global input-byte cap bounds retained input. A large waiting input does not reserve bytes or block a smaller fitting request on either connection; large work retries as capacity becomes available. Overload returns `busy`, not decode failure. The client does not guess output storage from the maximum side. The service charges GIF, PNG/APNG, TIFF, BMP and unclassified ImageIO decoders against their full canvas even for thumbnails. JPEG/HEIF reserve the explicit factor-2/4/8 decoder canvas when the thumbnail maximum fits that subsample; factor-1 and full-size requests retain full-canvas accounting. If a supported thumbnail exceeds the per-request 512-MiB budget, its native maximum moves to the half-canvas boundary before admission. Shared contention returns busy without lowering preview dimensions. The 8064×6048 8/10-bit JPEG regression remains admitted at 4032×3024 for a 4096-pixel request and at 64×48 for a tiny request. The combined working-set limit remains 512 MiB, including encoded input, codec scratch estimates and output reservations. The service admits output allocation using actual clamped dimensions and aligned row bytes, up to 128 MiB concurrently. Output pressure returns busy for that request; it does not reject a batch or reserve capacity ahead of smaller outputs. Each batch stably orders its admitted requests by encoded input plus SVG-slot and display-profile bytes on the client queue, so small inputs reach the service first even with default maximum dimensions. Equal-cost entries retain their input order, separate batches retain FIFO order, and callbacks retain their original indices. Incremental batches invoke onResult for each completed entry and invoke completion only after those callbacks return, without retaining the batch pixels. The compatibility array overload retains its results for the caller. Main-thread cache lookup uses byte equality only for input plus slots and display profile up to 256 KiB; larger retained Data objects have an identity index into the result cache, with newly allocated equivalent data resolved on workers. The index holds at most one buffer per cached result and drops it when the result cache evicts, replaces or expires that entry, so it never keeps inputs or pixels beyond the 64 MiB / 128-entry result budget. With caching on, a request whose bytes, options and retry policy match an in-flight request joins it instead of reaching the service; every waiter receives the one outcome, cancelling or timing out one waiter answers only that waiter, and the request itself is cancelled when its last waiter leaves. `cancellablePrefetchBatch` returns a task that cancels its entries (avatars use it); `prefetchBatch` stays fire-and-forget. Returned IOSurfaces/BGRA and metadata remain validated before host image creation. There is no host decoder fallback.


Direct display requests may capture an immutable `ImageDecodeColorSpace` once on main from the destination window/screen and set `ImageDecodeOptions.displayColorSpace`; intermediate requests retain the sRGB default. The descriptor holds the trusted original CGColorSpace and an RGB ICC profile capped at 1 MiB. Profile bytes participate in request/cache identity and byte accounting. The service validates profiles and caches at most eight/4 MiB for 120 seconds, then performs its final bitmap draw into the requested color space. The host validates the echoed profile bytes against the request and tags pixels using the trusted original object, without parsing a returned profile. Surface and byte-buffer outputs share premultiplied BGRA 8/32-bit little-endian format and row alignment of at least 64 bytes plus the platform IOSurface requirement. A display change requires a new descriptor; its distinct cache key cannot return pixels converted for the old display. Wallpaper and editor paths instead request source-profile preservation. The service converts source RGB pixels into an enumerated named space: sRGB, Display-P3, Adobe RGB, Rec.2020, or extended-linear sRGB when the source does not exactly match a named space. The host constructs that space with CGColorSpace(name:) and rejects returned ICC data. Wide spaces use 16-bit RGBA; the extended-linear fallback uses half-float RGBA to retain negative and above-one components. These high-precision outputs use bounded aligned byte buffers, with working-set, output and cache costs based on their eight bytes per pixel. This mode has its own cache identity and cannot be combined with an explicit display profile. Wallpaper preprocessing requests this mode, keeps float originals intact during eight-bit migration, and uses the image space/depth for dark composition. Float dark variants use TIFF because PNG/JPEG encoding clamps extended values; ordinary variants retain PNG/JPEG encoding.

`ImageDecodeConsumer` is an idempotent lifetime lease. Chat appearance plus actual window visibility acquires a lease; disappearance, occlusion, minimization, closing, hiding the app and controller teardown release it. Multiple chats share the same connection, and reconnect restores the aggregate visibility state. App launch initializes and prewarms the shared client on a background queue.

| Service state/event | Transition and invariant |
|---|---|
| Launched | Check the sandbox and serve one app connection without NSApplication initialization |
| Request received | Queued and running requests prevent idle exit |
| Visible consumer arrives | Take one transport lease and send a warm-up, even with no pending image requests; a lost lease is renewed |
| Consumer leaves or connection closes | Release its visibility lease and restart the idle interval |
| No active work or consumers for 30 seconds | Exit successfully; the host CGDataProvider retains and read-locks each received IOSurface independently of the creator process |
| Next uncached request after idle exit | Start a new connection immediately; cached host pixels need no service |
| Surface provider destroyed on main | Transfer its retained surface and outstanding read lock to a serial worker; unlock and final release run there |
| Surface provider destroyed on a worker | Unlock and release directly; each retained surface is consumed exactly once |

`ImageDecodeMainDelivery` coalesces worker completions through a signaled main-run-loop source installed in common modes. Each source callback publishes at most eight results with a 1-ms work target; overflow re-signals the source and lets the run loop return after handling it. Publication uses CoreAnimation's normal implicit transaction and flush opportunities, without forcing a commit for each small group. The source wakes the loop immediately and works in tracking modes; no display clock or timer delays publication. Its lock-protected pending action is removed before invocation, allowing overflow and worker arrivals to signal the next pass without losing a wakeup. The scheduled closure captures delivery weakly, and teardown invalidates the source. Work inside an individual callback and later CoreAnimation commits cannot be preempted or bounded by the callback timer. Already-cached main-thread emissions remain inline; drawing and reply validation remain on workers. The signal subscriber and renderer generation discard canceled or superseded queued publications.

Validation: `ImageDecodeClientLifecycleTests` additionally covers first-retry timing, incremental result ordering, stable small-input-first batch scheduling with default options and original callback indices, FIFO ordering between batches, default-size requests sharing slots with small images, and consumer restoration/release. `ImageDecodeMainDeliveryTests` checks coalescing, yielding, cached inline delivery, bounded source-handled returns in a custom common mode, worker arrivals during delivery, and invalidation of a signaled source on teardown. `ImageDecodeClientLifecycleTests` covers retryable busy, lost helpers, a helper that never starts, a stuck decode, cancellation during busy, and cancelled requests that never reach the helper. `ImageDecodeServiceSchedulingTests` covers connection shares, large waiters, same-connection starvation, and GIF source admission. `ImageDecodeHostileMessageTests` truncates and mutates every message and checks property bounds, replies that do not answer their request, and the release of ended source sessions. `ImageDecodeDownsamplingTests` decodes real 8064×6048 8-bit and 10-bit JPEGs at preview and tiny-thumbnail sizes under the working-set budget. `ImageDecodeColorSpaceTests` verifies Adobe RGB, Rec.2020 and P3 color preservation, extended-linear half-float values, named-space validation, returned-ICC rejection, wide row/area limits and SVG output reservation. [wallpaper-color](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/wallpaper-color) exercises saved migration/dark pixels, float originals and transparent patterns. Lifecycle tests cover healthy uncached connections after one loss and recovery-window expiry. `WebPSessionAvailabilityTests` covers 24 pending probes, caller-visible busy, cancellation, deadlines and static/idle LRU eviction; [image-animation-failure](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/image-animation-failure) also extracts the production startup branch to verify that TGS/WebM workers remain available.
Tests: `ImageDecodeTests` verifies pixel transport, metadata, main-thread cache behavior, malformed replies, request bounds, batch completion, orientation, incremental input, SVG rasterization, and prepared-SVG validation. Real pictures through the signed helper and a kill mid-decode: `packages/PlatformMac/Harness/IsolatedXPC/run.sh`.


### Image progress and first-frame hotfix (283532 follow-up)

Progress is per request: each running decode has its own five-second limit in the transport, and queued requests have none, so a slow batch never resets a healthy helper.

QR wallpaper generation and deferred presentation-theme wallpaper loading use `ImageDecodeClient.synchronousQueue`. Animated sticker/emoji representations use the separate serial, user-initiated `stickerRepresentationQueue`; startup wallpaper migration and imports cannot occupy that queue. Both queues have bounded width one and no global concurrent target.

Regressions: `ImageDecodeStarvationTests.testASecondClientWaitsItsTurnBehindASlowBatchWithoutLosingTheHelper` runs 18 slow decodes on two workers plus a second client. [image-stall](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/image-stall) extracts production routing and sticker signal code to check QR/theme routing, first-frame isolation, serial width, retry without nil publication, cancellation, warm inline delivery and terminal thumbnail fallback.

The ImageDecode caller audit also traced the RemoteImageSource, SVG, import/editor, avatar, theme-generation and rendering wrappers. The additional global wait was the deferred presentation-theme background load. Remaining cold ImageDecode waits use named serial queues or bounded native pools; main-thread and explicit cache-only lookups return without waiting. This audit does not change the adjacent LottieRenderXPC transport.

### Isolated GIF conversion

`TGGifConverterXPC.IsolatedGifConverter` owns bounded GIF conversion from encoded input to a local H.264 file. It opens a dedicated uncached connection and requests a GIF source session. Metadata and sequential frames reuse one service-side CGImageSource and its previous composited frame; the platform movie writer receives pixels only. GIF session caches admit at most four sources, sharing a 256-MiB estimated encoded/parser/compositor budget with at most 16 retained WebP playback sessions; contention returns busy. GIF session sources expire after 120 idle seconds and release on connection close. Static WebP sources expire after one idle second and animated WebP sources after five. Under pressure, the service evicts the least recently used static or at least one-second-idle WebP source whose decode lock is available; active animated sources remain retained and contention returns busy. WebP probes run asynchronously, and frame waits are cancellable and bounded to two seconds. App/share players retry busy/unavailable initialization indefinitely with capped backoff without occupying TGS/WebM initialization workers; releasing a player cancels its pending probe and delayed retries capture it weakly. Decode errors and attributed poison remain terminal. The five-second watchdog covers each individual active frame, never the duration of the conversion. Source construction is isolated by per-session try-locks; the global session registry only snapshots eviction candidates. Contended source/session locks return retryable busy without waiting, so only the active parser can receive timeout attribution. `ImageDecodeSessionContentionTests` covers a stalled parser alongside distinct healthy input and same-session/frame contention.

| State/event | Transition and invariant |
|---|---|
| Start | Admit at most 64 MiB encoded GIF; validate at most 4,096 frames and bounded dimensions/duration |
| Frame needed | Require the next sequential index, decode from the retained source, publish progress after checked pixels arrive |
| Service busy | Retain the pending request and retry without consuming failure attempts |
| Writer not ready | Wait at most 15 seconds; failure removes the partial output |
| Cancellation | Interrupt the synchronous worker wait within its 50-ms polling interval; release the dedicated connection/source when conversion exits |
| Decode/write failure | Stop, cancel writing, remove partial output and close the session |
| All frames written | Finish writing, publish completed output and close the session |

Validation: release tests pass the four boundary/transport cases; four H.264 writer tests explicitly skip because this environment has no usable encoder (AVFoundation -11834). Three-frame anonymous-XPC pixels and timing match an independent ImageIO reference. Encoder completion, cancellation, and output lifetime still require runtime checks with an available encoder.

### Image preparation before render workers

`ImageDataTransformation.prepare` completes inline for an all-cached batch and asynchronously for misses before `TransformImageRenderer` enters its two-worker drawing pool. With `synchronousLoad`, a cached-only scope paints on the main thread in the same pass. Any legacy decoder cache miss discards provisional output and retries on the drawing pool; no cold decoder call waits on main. Cache reads also return a miss immediately when a worker holds the cache lock, as covered by `ImageDecodeCacheTests.testMainLookupDoesNotWaitForWorkerPayloadComparison`. Prepared avatar cache hits similarly bypass their graphics-pool hop. Chat photos (complete and incremental), web-file photos, webpage snippets, grid photos/videos and video thumbnails batch their exact display-sized image and optional 150-pixel blur preview. Wallpaper transformations prepare complete and fallback pixels before execution. `WallpaperPreviewView.loadImage` awaits preparation for each resource emission before drawing on the graphics pool; newer emissions replace pending preparation, and selection replacement or view teardown suppresses late publication. [image-review-display](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/image-review-display) extracts this caller and covers cold imported JPEGs, cancellation, replacement and dark pattern pixels. Gallery video posters wait for the same transformation preparation, then draw on the graphics pool; disposal suppresses late preparation publication. Peer avatars submit the same asynchronous batch API before their five-worker graphics pool. The shared client's queue dispatches independent subscriptions concurrently to the service's two-to-four workers. A new transformation/argument pair disposes the previous signal subscription; a late preparation reply cannot publish its old transform. Remote work already sent may finish, within the client/service admission bounds.

Poll file imports keep decoding, temporary-image encoding and media generation under the existing per-slot `_gen` disposable. A replacement disposes the prior preparation and upload before starting; deletion and controller teardown suppress late decode publication. Invalid images retain the original-file generation fallback. [poll-image-import](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/poll-image-import) covers replacement, deletion, teardown and fallback.

Each wallpaper transformation owns an `active`, `released` or `obsolete` preparation state (`WallpaperPreparedImageState` in WallpaperImages.swift). Preparation requests only missing images and merges successful results; once all required pixels are retained, subsequent preparation completes inline and drawing reads those pixels. A failed full-size or fallback request remains eligible for asynchronous preparation without discarding the other image. This ownership also covers images larger than the client's 32-MiB cache-entry limit. The subscription holds only a weak reference to its latest preparation state.

| State / event | Transition and invariant |
|---|---|
| Active / next resource emission | Mark the previous transformation obsolete and release both prepared images immediately. The replacement owns fresh preparation state. |
| Active / disposal before source completion | Release both prepared images and stop retaining decode replies. The emitted transformation still owns its encoded data and may draw through the existing source decoder when downstream needs it after `take(1)` and `deliverOn`. |
| Active / natural source completion | Preserve the current preparation, including an outstanding decode, for downstream drawing and resize reuse. |
| Released or obsolete / late preparation reply | Complete the preparation callback without retaining the returned images. Later preparation does not submit new work. |
| Obsolete / execute | Return nil without decoding or drawing. `TransformImageRenderer` discards the nil context without publication or caching (`TransformImageView.swift:210`); the standalone wallpaper preview also ignores nil images (`WallpaperPreviewController.swift:809`). |

`WallpaperPreparedImagesTests` restores seven ownership regressions; `WallpaperDisposalTests` covers synchronous and asynchronous sources followed by `take(1)` and queued delivery. `WallpaperPreparationBehaviorTests` covers late natural completion, inline reuse and partial retry. `TransformImageDiscardTests` covers view/layer preservation, pending replacement, protected rendering, explicit clearing and transparent frames. [image-review-display](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/image-review-display) covers large decoded images, cold/warm preparation, preview cancellation/replacement, dark pattern pixels, and the actual avatar export adapter with a cold anonymous-XPC decode.

Caller audit: `ThemeGridControllerItem`, `WallpaperPatternPreviewView`, `Avatar_BgListView`, `AvatarConstructorController` and `WPArticleContentView` feed the shared renderer. `WallpaperPreviewView.loadImage` prepares and draws separately; `avatarPatternBackground` executes after `filter(fullSizeComplete) |> take(1) |> deliverOn`. `patternWallpaperImage` has no callers in the repository. The main chat background uses `TelegramPresentationTheme.backgroundMode`; `wallpaperPreview` and `crossplatformPreview` use `generateBackgroundMode`, independently of this preparation state.

PDF rendering reserves page pixels and embedded resources before drawing. Images, masks, forms, patterns, Type3 glyphs and inline resources share the request's working-set reservation; exceeding the request ceiling fails, while shared-budget contention returns retryable busy. Reservations release with the request on success and failure. Stream-length repair, aliases, cycles, predictor/fax geometry and compressed expansion are covered by `ImageDecodePDFResourceTests`. Conservative full-input expansion estimates reject some valid PDFs; [the package limits](../packages/ImageDecodeXPC/README.md#pdf-resource-admission) describe that compatibility boundary. They do not impose an operating-system RSS ceiling.

The service uses ImageIO thumbnail decoding at the requested display pixel size before returning pixels, including incremental sources. Native ImageIO results remain request-scoped. Gzip SVG/WebP is inflated only in the image service, with an 8-MiB ceiling, before native parsing.

Validation: [image-display-preparation](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/image-display-preparation) exercises actual anonymous-XPC thumbnail/metadata preparation; `LoomNativeTests/ImageDecodePreparationTests` checks asynchronous renderer preparation and cancellation. [image-review-display](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/image-review-display) exercises cold and warm wallpaper preparation through anonymous XPC, gallery preparation/cancellation and worker drawing, and visible pixels from the bundled rating-badge SVGs. Image client tests cover screenful batches, independent queued/in-flight caps, stalled main-thread access and compressed images.

### Compressed widget payload loading

`HTMLWidgetStore` creates a state with its message geometry and data immediately. `HTMLBubbleState.loadWidgetPayload` moves `loading → ready/unavailable` asynchronously through `WidgetPayloadDecoder` and `WidgetService`; the host never expands compressed widget HTML. The service uses native zlib with a 4-MiB output ceiling, two workers, and the 64-request/64-MiB admission of the shared transport, which completes each request once. The client gives it a five-second deadline and rechecks the returned UTF-8 size. The decoded source returns because host summaries, pin/script detection, and the existing widget host API need it.

A pending state skips offscreen preparation. On main, a reply must match its state's payload generation before updating source/summary, invalidating layouts/prepared hosts, and refreshing any visible bubble. Pending/live hosts are dropped before the bubble adopts the decoded source. Failure uses the existing unavailable placeholder. Closures hold the state weakly; replacing a store entry or releasing its state cannot make a late reply change a newer state. Widget data/context and fixed geometry remain attached to the same state during loading. Admitted server jobs may finish after disconnection, but cannot publish into released state.

Validation: five `WidgetPayloadTests` use real anonymous XPC for gzip/zlib, exact limits, corruption/bombs/invalid UTF-8, asynchronous main-thread admission and uncached timings. `tools/tests/widget-payload-lifecycle` checks seven controlled publication/generation/lifetime cases using the production load method.

### Attributed animation failures and share frame publication

`LottieRenderPool` exposes one `LottieFrameSource` (installed as `FrameSource.shared`) backed by one `LottieIsolatedClient` on the shared transport ([START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services)): one helper process, up to 16 requests at once, each animation under a random ID that a new helper refuses, and byte-only BGRA replies (28-byte open reply carrying timing and dimensions; frames returned as bytes with an 8-byte render duration trailer). Both Loom scenes and `LottiePlayer` (via `LottieFrameSourceSession`) open and render animations through `FrameSource.shared` keyed by canonical content identity, options, colors and mirroring so identical stickers share one helper instance and one Rust in-memory LZ4 frame cache (`rust/frame-source`, `rust/sticker-frames`). Open keys retain their cached frames while open (evicting only closed keys when full) and release their helper handle via `park` once a complete loop is cached. Every `open` (including failed opens) pairs with one `close`. Render-failure policy runs in Rust (`rust/frame-source/src/policy.rs`, bridged via `LottieIsolatedClient`): terminal content hashes stay separate from expiring failure records. An animation whose own request crashed the helper (`crashed`), ran out of time or sent an invalid reply cannot reopen or render for the rest of the session; the terminal set caps at 4,096 entries and fails closed on saturation. Animations only busy when the helper died (`connectionLost`) or hit a transport `protocolViolation` get a suspicion: two suspicions are a strike, one loss strikes at most one animation, and three strikes block it for 15 s, doubling up to 10 minutes, until a clean loop clears them (transient render refusals reopen rather than permanently disabling the animation). The transport waits up to 8 s between launches, and after eight losses within a minute no helper starts until the oldest loss is a minute old. A sequential batch stops at `end - 1`, single-frame reads accept up to `end`, and a clean pass completes once frame `end - 1` has rendered. Deadlines and block times use the monotonic `ProcessInfo.systemUptime`.

LottieRenderService drops its bootstrap port before it serves any request. `XPCIsolatedHelper.run` checks the sandbox, then `prepare` runs `helper_bootstrap_prepare`. When the app connects, `willServe` calls `helper_bootstrap_drop()` before the connection is resumed. That clears `TASK_BOOTSTRAP_PORT` and `bootstrap_port`, frees every reference to the old port and logs `LottieRenderService: bootstrap dropped=1`. From then on mach-service lookups fail (pasteboard, LaunchServices, WindowServer and the rest). The process serves that one connection and exits with it. The share extension's copy behaves the same way. In Debug builds `prewarm()` logs the bootstrap status through the `bootstrapStatus` operation. Harness: `packages/TelegramXPC/Harness/LottieRender/BootstrapDrop/run.sh`; real frames and a kill mid-render: `packages/PlatformMac/Harness/IsolatedXPC/run.sh`.

The share player publishes frame index and frame count into lock-protected cached values. Main-thread completion reads those values without synchronously entering its renderer queue. Terminal playback clears queued frames, cancels rendering, and publishes failed state. Transient starvation retries with backoff.

Editor export carries the selection bitmap dimensions with its crop rectangle, converts into the actual bounded export bitmap space after orientation, and scales overlay coordinates consistently. Decode, composition, crop, animation rendering and encoding failures emit a distinct failure result. Crop and paint editors keep the current edits open, show an error and allow saving again. Only a successful export publishes a replacement URL and closes the editor; the original URL is successful only for an unchanged image. Preview sender returns a failed rendering attempt to editing without replacing the attachment or its edited data. Closing disposes the pending export, and late confirmation callbacks are generation-checked. Source RGB decoding preserves colors through trusted named spaces. Extended-range composition and color-preserving orientation retain floating-point channels; blur retains the source channel format. Float still exports and sticker archives use TIFF to avoid PNG/JPEG gamut clipping, while ordinary exports/archives remain JPEG/PNG.

Editor loading and export reloads use the probed original dimensions and request source bit depth. Eight-bit named RGB sources keep their gamut in four-byte pixels, allowing full-resolution 12-MP images within the existing output limit; higher-depth and extended-linear output retain their precision and service limits. [image-import-editors](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/image-import-editors) exercises modal, preview and export reloads, orientation, invalid input and large-image output bounds. Poison-attributed local import probes and conversions return the existing import failure instead of publishing original bytes; ordinary undecodable-file fallback is unchanged (`testPoisonedImportProbeNeverFallsBackToOriginalBytes`, `testPoisonedImportConversionNeverFallsBackToOriginalBytes`). Conversion poison stops smaller-size retries, remains failed for uncached clients and covers both photo and file imports.

Editor validation: [image-editor-export](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/image-editor-export) covers decode/composition/crop/encoding/write failures, failure then retry, stale paint snapshots and strict blur composition; `image-editor-lifecycle` covers cancellation, successful closure and superseded confirmation; `preview-editor-identity` and `preview-pending-actions` cover attachment identity, rendering retry and send gating.


### Local image import preparation (images round 2)

External image bytes from file panels, pasteboards and drag operations are snapshotted as bounded owned data and decoded on the service before UI publication. PDF-only paste uses bounded service-side CoreGraphics page rendering with transparent pixels, native crop/rotation/rounded geometry and extended-range source colors; `LocalImageImportTests` covers service-only bitmap publication, geometry/output limits and unavailable-service failure; `testPoisonedPDFImportNeverFallsBackToHostRendering` covers poison rejection through the local helpers. File I/O and cold decode run on workers; callbacks publish validated pixels on main. Avatar modal construction requires decoded pixels, and its asynchronous factory loads the same temporary file that the editor later exports. Canvas callbacks check owner/window/close state. Wallpaper import subscriptions are replaced per selection and disposed when the modal disappears or deinitializes. Preview editor completion checks its original attachment and deferred chat action before presentation.

Avatar video preparation serializes `.start` and `.complete` image requests ahead of their following progress events. Disposal invalidates queued results and releases its pending subscription; replacement cannot publish the previous preview. Profile acquisition owns the pending file decode and rejects superseded selections. Auth signup headers reject prior generations; reused thumbnail rows check item identity. Avatar paste installs its outer subscription before starting a potentially synchronous clipboard signal, so a new decode subscription cannot be overwritten when the clipboard emits inline.

Validation: `LocalImageImportTests`, [image-import-editors](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/image-import-editors), [avatar-image-import-preparation](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/avatar-image-import-preparation), [preview-editor-identity](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/preview-editor-identity), and [poll-image-import](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/poll-image-import).

Compose picture preparation has one disposable per controller, retained across group-controller restarts. Selection, removal, cancellation and teardown invalidate the previous request; editor presentation and result callbacks check that request. Compression is allowed to finish after cancellation only so its temporary file can be removed. [compose-image-import](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/compose-image-import) extracts both channel/group callbacks and covers supersession, cancellation, cleanup and successful publication.


### Image Lockdown policy and clipboard imports (images round 4)

The app forwards successful startup/settings activation of its ImageIO allowlist into a process-sticky image request policy. On macOS 14.2+, the helper applies the same native allowlist before creating an ImageIO source. Every request and cache lookup includes the policy; cache insertion uses the exact options sent for that request, so an unrestricted response delayed across enablement cannot populate a restricted cache entry. Reconnection and dedicated image clients retain the policy. `ImageDecodeLockdownTests` exercises native BMP rejection, permitted formats, warm-cache separation, delayed replies, incremental/probe requests and reconnects in subprocesses because ImageIO restriction is irreversible within a process.

`InputPasteboardParser` checks image representation types without materializing an `NSImage`, snapshots bounded opaque bytes, and sends raster images through the existing service-backed temporary encoder before publishing chat/avatar imports. PDF-only chat paste preserves the original PDF attachment bytes. Uncompressed raster output preserves the selected type and alpha; extended-range float output uses TIFF to retain its components. Acquisition, encoder and local-import tests cover these routes; existing replacement and subscription owners are unchanged.

Clipboard image preparation maps a path to success and an empty completion to a single failure, delivered on main. Chat preview and media replacement show the normal import error and finish their preparation journey on failure; avatar URL acquisition shows the same error and emits an empty list. Success suppresses the trailing failure sentinel, and subscription disposal suppresses late publication. [media-paste-acquisition](https://github.com/TelegramMessenger/telegram-macos/tree/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/media-paste-acquisition) covers success, delayed failure and cancellation with real SwiftSignalKit operators; `ClipboardImportFailureTests` exercises the production import wrapper and clipboard caller against an attributed XPC probe, including reused poison and ordinary original-byte fallback.

## November 16 beta follow-up

This pass traced private-call launch, profile media and section paging, and App Store transaction redelivery from their macOS entry points. The working baseline was local beta `518c218a0`. The fetched GitLab tips were beta `cf52d0f78` and master `5d04298f3`. The fixes apply to the existing checkout and its shared Core code.

### Fixed findings by impact

| Impact | Reachable failure | Regression |
| --- | --- | --- |
| Medium | StoreKit redelivers a purchased transaction after a new buyer has registered for the same product. The old ID completes the new buyer's signal, even when receipt assignment already recognizes the ID. | `InAppPurchaseManagerTests.testOlderPurchaseRedeliveryCannotCompleteNewBuyerOfSameProduct` |
| Medium | An incoming call takes the private-call slot while the outgoing request is queued. The outgoing acknowledgment replaces the incoming session. A disposed outgoing subscription can also leave a request with no owner. | [Outgoing launch fixture](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/tools/tests/outgoing-phone-call/OutgoingCallTests.swift) |
| Medium | A media swipe ends while its destination is still loading. Selecting the visible tab or a third tab cancels or supersedes readiness, but leaves the pages offset and blocks other swipes. | `testReselectingVisibleTabUnblocksSwipesWhileDestinationLoads`, `testAnotherPendingTabDiscardsTheSwipePresentation` |
| Low–Medium | The last tab disappears from a pinned profile media pane. Its view detaches with the pinned flag still set, so a later attachment can skip its appearance callbacks. | `testLastTabLeavingResetsEmbeddedProfileVisibilityBeforeReattachment` |
| Low | A horizontal gesture crosses the threshold and AppKit cancels it. Both the profile media and generic section pager treat cancellation as release and switch pages. | `testCancelledMediaSwipeRestoresOriginalTab`, `testCancelledSectionSwipeKeepsSelectedPage` |

### Private call launch and acknowledgment

The outgoing launch signal starts with no request ID. It reads settings and local peer data before asking for confirmation. The call manager serializes request registration and dropping by internal ID. SharedAccountContext owns the app's published call slot. Confirmation belongs to the session or group call visible when the prompt was created. A queued attempt may publish when the slot is free or still belongs to the exact same call being redialed. [Outgoing launch](../packages/CallsUI/Sources/CallsUI/PCallLaunch.swift), [call manager](../submodules/telegram-ios/submodules/TelegramCore/Sources/State/CallSessionManager.swift), [shared account context](../Telegram-Mac/account/SharedAccountContext.swift).

| From state | Event | Guard | To state | Effects |
| --- | --- | --- | --- | --- |
| Preparing | Initial data arrives | Launch subscription still active | Checking the slot | Capture the current call identities on main and request confirmation if needed. |
| Checking the slot | Confirmation rejected or captured owner replaced | Original request still active | Abandoned | Leave the current owner in place. |
| Checking the slot | Accept or same-call redial | Slot free, original call ended, or exact redial owner still present | Request queued | Start one core request with a known internal ID. |
| Request queued | Queue acknowledges the ID | Slot available or exact redial owner still present, request still owned | Published | Construct and register one session synchronously on main. Transfer ownership before emitting success. [PCallSession](../packages/TelegramCallsCore/Sources/TelegramCallsCore/PCallSession.swift). |
| Request queued | Acknowledgment with a newer owner, or disposal | Request has yet to transfer ownership | Abandoned | Drop the queued request by its own ID once. Leave the published session in place. |
| Published | Original session becomes removable | Registry still holds that session | Free | Remove that session through the existing identity guard. |

An incoming or group call that publishes while the call manager processes the outgoing request keeps its slot. The macOS fixture controls data, confirmation and acknowledgment ordering. It checks same-call redial, stale confirmation, cancellation before and after request creation, and transfer to a published session.

### Profile media and generic section paging

`PeerMediaLoomProfileBlock` (replacing the deleted `PeerMediaController`) and `PeerMediaLoomPage` own the applied media mode and embedded tabs. `SectionViewController` owns the selected index and its page-settle generation. The applied page stays selected during an unfinished gesture. A pending swipe may keep its interactive geometry while it still owns the requested tab. The profile media row pins the pane when it crosses its scroll threshold. [Profile media block](../packages/PeerInfoUI/Sources/PeerInfoUI/PeerMediaLoomProfileBlock.swift), [section pager](https://github.com/TelegramMessenger/telegram-macos/blob/9a404110bc87975a38ad11dca176aff56005938f/packages/LoomNative/Sources/LoomNative/Navigation/SectionViewController.swift), [profile media row](../packages/PeerInfoUI/Sources/PeerInfoUI/PeerMediaBlockRowItem.swift).

| From state | Event | Guard | To state | Effects |
| --- | --- | --- | --- | --- |
| Selected page | Horizontal drag begins | Valid paging area and gesture | Dragging | Track offset and show the adjacent page. |
| Dragging | Cancelled phase | Horizontal paging owns the gesture | Selected page | Settle back to the applied page and restore the selector. |
| Dragging | Ended phase | Valid neighboring page and speed or distance threshold met | Destination selected or awaiting readiness | Section pager settles immediately. Media pager preserves the offset until the selected child is ready. |
| Media destination awaiting readiness | Different tab requested or tabs change | Requested tab differs from interactive target | Ordinary selection | Clear the interactive target and settle the old geometry before waiting for the requested child. |
| Media destination awaiting readiness | Child becomes ready | Readiness belongs to the current request | Destination applied | Install the child and release the swipe target. |
| Pinned media pane | Last tab disappears | Embedded profile | Detached and unpinned | Run disappearance callbacks and reset pinned state before removing the view. A returning tab can pin and appear again. |

The pager fixture replays AppKit phase values and controlled readiness through the extracted production handlers. It checks both cancellation and normal release. [Pager fixture](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/peer-media-tabs/PeerMediaTabTests.swift).

### Profile subtitle

The profile view uses the embedded media pane's pin distance to choose a subtitle. The current label stays visible until the pane pins. The return threshold is four points back from the pin. The identity policy document decides when a subtitle fades or slides and keeps the serials; the header document plays the 240 ms two-curve fade and the 400 ms slide as keyframes and shows only one label at a time. [Policy](../packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.identity-policy.loom), [header](../packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.header.loom), [profile view](../packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoController.swift).

| Event | Transition |
| --- | --- |
| Pane pins or returns past the unpin threshold | Animate towards the new label from the current frame. Further scroll samples on the same side of the threshold do not restart the animation. |
| Transition finishes or Reduce Motion applies | Settle on the target label and release the display link. Identical text stays fully visible. |
| Media pane detaches or profile stops owning the title | Reset to the profile subtitle and release the display link. |
| Tab switches while the pane subtitle is settled | Slide the two labels in tab order and hold the outgoing label at zero opacity until it detaches. Pinning transitions and later tab switches clear the previous slide. |

### StoreKit purchase redelivery

The purchase manager owns buyer subscriptions and pending purposes by product ID. Its assignment tracker owns in-progress and finished status by transaction ID. A buyer receives the first purchased notification for a new transaction. [Purchase manager](../packages/TelegramHelpers/Sources/TelegramHelpers/InAppPurchaseManager/InAppPurchaseManager.swift), [assignment tracker](../packages/TelegramHelpers/Sources/TelegramHelpers/InAppPurchaseManager/TransactionAssignments.swift).

| From state | Event | Guard | To state | Effects |
| --- | --- | --- | --- | --- |
| New transaction | Purchased callback | Account matches and transaction has no assignment | In progress | Notify the current buyer and start receipt assignment. |
| In progress | Purchased redelivery | Same transaction ID | In progress | Retain the existing assignment. |
| In progress | Assignment completes | Matching transaction ID | Finished | Clear the stored purpose if the buyer has not been superseded, then finish the StoreKit transaction. |
| Finished | Purchased redelivery | Same transaction ID | Finished | Ask StoreKit to finish the delivery. Leave any newer buyer subscribed. |

The existing fake queue test drives both assignment states, then delivers the new purchase and checks that only its ID reaches the buyer. The early StoreKit success timing in APP-B10 remains open.

### Verification and open coverage

The focused regressions reproduced the original failures. The final checks passed all 12 pager cases, seven outgoing launch cases, 64 call core cases and 14 purchase-manager cases. The arm64 Debug workspace build and strict signature verification passed. The purchase-manager bundle ran directly with XCTest after Xcode's test launcher stalled. Live calls, trackpad delivery and App Store transactions were outside the test environment.

Call-state observation can still start after TelegramCore has removed a short-lived call context. The late-observer path in `CallSessionManagerContext.callState` waits for a future context by ID. The terminal-before-subscribe interleaving has not been replayed in the running app. Group-call creation and live receipt assignment were also outside this pass.

## Isolated media

Rounds 2–3 migrate the main MediaPlayer source, chunk readers, direct resource playback, scrub previews, WebM renderer, software GIF frame manager, and downloaded-media thumbnail callers.

The client serial queue owns connection generation, pending operations, and stable stream tokens. Input preparation and public stream callbacks use independent queues. Each service item owns a serial execution lane; hardware codec calls also enter one process-wide attributed lane. Decoded frames have bounded prefetch and retained IOSurface leases. Audio uses a bounded SPSC ring before entering the existing renderer and master clock.

| State | Event | Transition and effects |
|---|---|---|
| Idle | File open admitted | Reserve admission, validate descriptor, read bounded fingerprint and stat identity off main; check exact poison candidates |
| Idle | Resource open admitted | Retain bounded asynchronous range provider and authoritative resource identity; owner retains cancellation across initial open |
| Resource range pending | Network interruption | Keep the range subscription and fetch until data or explicit cancellation; network delay has no parser deadline |
| Resource range pending | Owner cancellation/service close | Finish pending reads once, release fetches and resource pin, unblock service worker before cleanup |
| Resource range pending | Helper interruption | Drain stale callbacks once per shared provider before reopen; retain the reusable input and resource pin |
| Disconnected | Prepared request/prewarm | Create fixed board and connection; start sandbox handshake |
| Starting | Current accepted handshake | Issue queued opens; recover healthy retained streams |
| Open, idle | Read/seek | Admit one operation; overlapping work reports busy |
| Reading | Valid frame/audio reply | Validate fixed metadata, retain immutable surface lease or copy declared PCM from shared ring; audio duration and recovery position use decoded sample count/rate |
| Reading | Pool pressure | Return busy without consuming pending native output; retry after lease release |
| Prefetching | Capacity reached | Stop reads until consumption returns a credit; temporary emptiness is not EOF |
| Prefetching | Seek/close | Advance generation, discard old decoded frames, ignore late reads; serialize seek after an outstanding read |
| Reading | Per-track EOF | Finish only that track after queued output drains |
| Open/reading | Helper loss, attributed marker | Persist culprit identity, clear terminal recovery state, invalidate native generation; retained duplicates of that identity cannot reopen |
| Open/reading/idle | Helper loss, unmarked stream | Keep logical token and input, notify recovering, reopen/seek, replay pending operation within bounded recovery window |
| Recovering | Valid reopen/seek | Notify ready and resume at last delivered timestamp; old-generation leases/replies remain inert |
| Recovering | Deadline/refusal | Finish callbacks once, notify failed, release admissions on close |
| Service native work | Range I/O/hardware-lane wait | Suspend native watchdog accounting; network/queue delay is not poison evidence |
| Service native work | Thread-local fatal signal | Mark the exact thread-local item as terminal and terminate the helper; only this marker persists poison |
| Service native work | Decode watchdog / anonymous worker signal | Mark transient failure and terminate the helper; process-wide activity is insufficient for durable attribution |
| WebM rendering | Prefetch temporarily empty | Preserve current frame, cached prefix and loop state; retry without wrapping or consuming play counts |
| WebM rendering | Confirmed EOF | Detect end frame, wrap and complete the decoded loop once |
| WebM initializing | Complete cached frames | Defer ready callback until renderer ownership is installed; open no decoder |
| Direct video | Construct isolated player | Carry the authoritative resource size into the asynchronous range source even when resource metadata has no size |
| Direct video | Change sound mode and play | Set sound mode, resume playback, preserve the current timestamp unless a start/timecode seek was requested; empty players retain the requested sound mode |
| Player seeking | Initial service open fails | Release current seek, pause audio, flush stale video, publish paused placeholder state; late old errors cannot replace a newer seek |
| WebM exporting | Background synchronous frame request | Wait only on the export worker for ready output; main returns immediately and terminal initialization/EOF ends the wait |
| WebM initializing | Transient failure | Retry with existing bounded backoff; known poison never re-enters native parsing |
| Chunk opening | Valid current open/seek | Start bounded decoded prefetch; keep renderer waiting until frames arrive, then rearm without starvation backoff |
| Chunk waiting | Frame/EOF/failure arrives | Wake renderer once; preserve original sample timing, drain before EOF, close terminal streams |
| Direct resource playback | Open/control/seek | Delegate to isolated MediaPlayer with authoritative resource size, sound mode, requested seek behavior, and end action; create no host lookahead parser |
| Preview idle | Seek requested | Serialize helper seek/read; emit waiting while unavailable and convert only returned pixels |
| Preview active | Cancel/replacement request | Suppress cancelled delivery, drain active operation, then issue latest pending seek without overlapping helper operations |
| Preview opening/active | Owner released | Cancel range provider, close stream, ignore late open/read results |

| Video-message view idle | New file path | Start asynchronous attributed video open; data construction performs no media parsing |
| Video-message view opening | Reset or replacement | Retain latest requested clock; invalidate replaced generation and close any late stream |
| Video-message view reading | Reset | Defer seek until outstanding read completes, discard its frame, then seek once with latest clock |
| Video-message view ready | Display readiness | Enqueue decoded pixel buffer, request the next bounded frame; no host parser or synchronous IPC |
| Video-message view at EOF | Timebase reaches last frame end | Invalidate owned timer, seek to zero and restart the loop; paused external clocks keep the last picture |
| Video-message view active | Stop, deinit, or terminal stream failure | Stop layer requests, close stream, remove timer using its retained timebase, flush image; failed data may be explicitly retried through poison policy |
| Received HLS/broadcast part | Temp file ready | Submit descriptor to attributed helper timing probe; HLS fragment parsing and FFmpeg fallback execute only in helper; reply is a success flag plus exactly seven values in the fixed shared board |
| Received HLS/broadcast timing pending | Cancellation or stale generation | Suppress delivery and dispose temporary file when the bounded helper callback completes |
| Player seek opening | Track open/seek accepted | Read and retain its first decoded output asynchronously; use the actual PTS for the player clock, preserving the frame for delivery |
| Player seek priming | Cancellation, replacement, or busy response | Ignore obsolete generations; retry busy on the source queue without completing the seek early |
| Decoded playback buffering | PTS exceeds container duration | Continue until explicit per-track decoder EOF; duration is not an absolute timestamp |
| Audio read | First packet or subsequent batch | Return first packet immediately; later descriptor and range reads carry up to 32 separate PCM records in the shared ring, bounded to its capacity |
| Range audio batch | Decoder needs another input range | Publish any ready PCM before requesting bytes; retain the next decoded packet for the following read, and deliver terminal status only after ready packets. One reply per read; cancellation releases the waiting worker and its flush closure |
| Audio cache populated | Read, seek, or helper loss | Deliver one original packet at a time and update recovery to that packet's end; successful seek and helper loss discard all remaining cached packets |
| Shared video lease | Final frame release | Release the owner's surface charge; duplicate live leases retain their charge and historical allocation sizes consume no quota |

Invariants: no main-thread synchronous IPC wait; playback remains asynchronous, while offline export/waveform workers may use bounded waits; only current generation delivers; healthy streams retain tokens across service loss; bounded pending callbacks and frames; final close disposes providers and timers; only explicit culprit attribution persists poison. Tests: MediaDecodeClientTests, MediaDecodePrefetchTests, MediaDecodeHelperTests, MediaDecodeMessagesTests, media-decoded-buffer, and media-production harnesses (including run-webm-starvation.py, run-input.py and run-input-wait.py), MediaDecodeTimingTests, gif-player-lifecycle, and media-lab/test_service_batch.py. Signed multi-stream/worker-crash, rendering, and pacing validation remains required.

Helper priority: between requests the helper runs throttled (task priority 4), like every XPC service an app embeds. Unlike the calls audio worker, MediaDecode has no work outside requests. Decode, the post-reply read-ahead, audio batch prefetch and input range waits all run in lane blocks dispatched from a read, open or seek, and each incoming request boosts the whole task. A probe measured this on 2026-11-17 with the real service, ad-hoc signed and sandboxed: 16–32 VP9/H.264 software streams at 60 fps, client prefetch of 1 and 3 frames, and 36 or 72 busy threads on 18 cores. A held reply kept the task at priority 31, but playback was the same: 0 stalls and read round-trip p95 1.8–2.5 ms either way. The hold only cost energy. An idle helper woke 13 times a second without it and 99 with it, because its 10 ms watchdog timer is no longer coalesced. The client therefore keeps no playback hold. Add one only for work that runs outside requests, the way calls do.


### Media decoding on the isolated transport

Since [#760](https://github.com/TelegramMessenger/telegram-macos/issues/760), `MediaDecodeClient` and both media helpers use `IsolatedService`. The shared board, its slots and markers, the audio ring, the request lanes, the asset reader and the old watchdog no longer exist; where an earlier or later note names them or their tests, this section replaces it.

| State | Event | Transition and effects |
|---|---|---|
| Stream (helper) | Open, read, seek or first frame | Run one step on the stream's own thread. The request waits for it under the 8 s time limit, and a crash is blamed on that request. |
| Step running | The decoder needs bytes | Park the thread and answer with the range (at most 512 KiB). Audio that is already decoded travels with that answer. A parked stream holds no request and no time limit. |
| Step parked | `supply` with the same offset and no more bytes than asked | Continue where the decoder stopped. Another offset or a longer reply is refused; missing bytes are a failed read. |
| Step parked | `close` | Wake the thread with a failed read, wait for it, and return the decoder's memory and place. |
| Stream (helper) | 16 frames not released | Answer `busy`. Releases travel with the next read or seek, or alone after 50 ms without one. |
| Film (FFmpeg helper) | The next picture needs more memory than is free | Close the decoder, give back everything it reserved, keep the picture's time and place in the file, and answer `busy`. The next read reserves the full amount in one step, opens the decoder at the key picture before that place and goes on with that picture; one read skips at most 16 large pictures. A film whose place a seek can't find again keeps its decoder and its memory while it waits: an MPEG transport stream, an MP4 of several pieces out of order, a film that begins before zero. |
| Film (FFmpeg helper) | A film whose pictures were converted to 4:2:0 ends | Close the decoder and give back everything it reserved. A seek and a read open it again. Any other film and a transport stream keep their memory until they are closed. |
| Film (FFmpeg helper, not on the Mac) | A film that the graphics card can decode asks for memory | Reserve what it takes there, also before its header is read to the end: aligned pixels × 4, × 16 above 8 bits, + 2 MiB. On a chip that shares the memory of the computer the pictures count too, pixels × 16 more, at most what the film takes without the card. |
| Film (FFmpeg helper, not on the Mac) | A film opens on the graphics card | Hold as many pictures as its header allows at this size and three more, not as many as the format allows. A card that can't go on with that opens the film once more with all of them; if it fails again, the film goes on without the card. |
| Film (FFmpeg helper, not on the Mac) | A film on the graphics card is closed, gives its place back or leaves the card | Flush the device, so that the driver frees the memory of its pictures now and not with some later film. |
| Film (FFmpeg helper, not on the Mac) | A film of more than 1280 × 720 in H.264, HEVC, VP9 or AV1 opens | Decode on as many threads as there are processors, up to four. The memory of the threads is reserved with the film's. A film gives up threads, down to one, until it and its output fit into 390 MiB and into what is free, so there is still room for another 720p film. |
| Stream (client) | A step is running | No second one starts. Closing waits for its answer, then sends `close`; the stream's place is free once that is acknowledged. |
| Stream (client) | A read was delivered | Decode one answer ahead, for video and for sound files up to 64 KiB. A seek or a lost helper discards it. |
| Stream (client) | Its request crashed the helper or exceeded the time limit | Fail as poisoned, record the file and stop every other stream of the same file from reopening. |
| Stream (client) | The helper was lost while it was idle, or because of another request | Reopen under a new random ID, check that size, rate and format are the same, and seek to the end of the last delivered frame. Three attempts in 15 s without progress. An open that is answered `busy` is asked again after 100 ms and is no attempt. |
| Stream (client) | An open or a reopen is answered `busy` | The film that nobody has read for the longest time gives its decoder and its memory back: at least half a second, and longer than its longest picture. Its last picture stays where it is shown. Its next read or seek opens it again at the end of that picture and waits for a place like any other. |
| Client | The active helper is lost and the standby is warm | Swap them, move the streams over and warm the other one. |
| Client | A reply has a wrong shape, an unknown status, an invalid surface or values out of range | Fail that stream as an invalid reply and close its decoder. |

Tests: MediaDecodeClientTests (scripted and hostile helpers), MediaDecodeHelperTests (the real decoder over the transport), MediaDecodeFilmsTogetherTests (films that share the helper's memory), MediaDecodeMessagesTests, and the signed harness in `packages/PlatformMac/Harness/IsolatedXPC`, which kills both helpers while a video plays.


### Media-c round 2 review follow-up

| State | Event | Transition and effects |
|---|---|---|
| Resource read | Automatic fetch requested | Maintain an independent 4 MiB window, advancing with 2 MiB remaining; replies release only their own subscriptions, preserving download parallelism. |
| Resource read-ahead | Seek moves window | Retain individual fetches for outstanding ranges outside the new window before replacing the window; no pending read loses its fetch. |
| Resource range pending | Fetch terminates | Recheck the requested bytes in MediaBox. A completed fetch can be reported before its data callback, and a separate cache write can leave that callback pending. Serve readable bytes, or retry the exact missing range once. A terminal retry without bytes replies with an input error. |
| Resource range pending | Fetch remains active or the data subscription completes without bytes | Keep waiting through network interruptions while the fetch is active. Complete an exhausted data subscription with an input error. Only the current window and outstanding request can resolve a read. |
| Resource read-ahead | Helper interruption / owner cancellation | Interruption drains stale reads and preserves the reusable window. Final cancellation/deinit disposes window, individual fetches and pin. |
| Editor media opening | Downloaded WebM/video selected | Open the attributed helper on a background worker; unknown duration uses bounded decoded-frame counting. Main-thread requests schedule work and return the current image. |
| Editor media opening | Transient failure / attributed poison | Retry initial transient opens after 1/2/4/8 seconds; retain a terminal placeholder for known poison and malformed inputs. |
| Editor media active | Loop/EOF/terminal failure | Backward index seeks to zero; EOF keeps the final picture; terminal decode failure closes the stream and returns the existing placeholder. |
| Assistant attachment stored | Video detected | Append immediately and queue metadata work, with at most four active opens; helper output updates only the matching retained record on main. |
| Assistant metadata pending | Transient open/read failure | Retain one of four slots and retry after 1/2/4/8 seconds; attributed poison is terminal and never requeued. |
| Assistant metadata pending | Removal, replacement, failure or owner release | Ignore stale results, release the stream, and advance queued work; weak ownership prevents retaining the history. |
| Thumbnail request | Unprotected video | Run AVFoundation through a bounded descriptor resource loader under native/worker attribution; return only bounded IOSurface pixels and a whitelisted color-space tag. |
| Metadata/frame reply | Extreme duration or timestamp | Reject values outside the downstream integer range before publishing a stream or decoded output. |

Regressions: MediaDecodeValidationTests, MediaDecodeAudioBatchTests, MediaDecodeClientTests.testExtremeDurationReplyNeverPublishesAStream, MediaDecodeThumbnailTests, media-production/run-input.py, run-editor.py and run-assistant.py. The signed lab now gates native-fault attribution, healthy concurrent render queues, poison persistence and forward/backward seek timestamps; restricted unsigned execution cannot establish its result.


### Media-c round 3 review follow-up

| State | Event | Transition and effects |
|---|---|---|
| WebM prefetch empty | Asynchronous frame pending | Preserve frame/loop state, clear failure backoff, and retry refill after 1 ms; refill never consumes a presentation frame. Cancellation and an already active refill suppress duplicate work. |
| WebM first presentation pending | Empty render pass | Keep first-presentation state until a frame exists; the display clock resumes through the ordinary render timer. |
| Avatar WebM export | First or subsequent frame requested | The export worker uses `renderWaiting`; sequence FPS/end metadata are read after the first frame opens the decoder. |
| Audio cache populated | Default-queue consumer reads | Take at most one validated cached PCM packet under its lock, update resume position, and complete directly on the consumer thread. Explicit callback queues retain queued delivery. |
| Audio cache | Seek, close, interruption | Invalidate cached packets; close permanently disables delivery. Batch insertion disables the fast path until the first response has established trim/resume state. |
| Persisted poison loaded | List of another build, or the text journal of an older version | Start with an empty `FailureLedger` and remove the journal; a clip that one build could not decode is tried once by the next, inside the sandbox. |
| Metadata requested | Worker / main caller | Worker submits a descriptor and bounded board reply. Main only consumes a stat-keyed cache entry and never waits for IPC. The cache holds at most 32 entries; file replacement invalidates its key. A cold main-thread collage check defers video grouping. |
| Metadata queued | Service disconnect | Skip parsing after invalidation; complete failure once through existing request timeout/generation handling. |
| Offline reader opening | Export or imported waveform | Helper creates AVAssetReader through descriptor-backed loading. Video returns IOSurface pixels; PCM uses the shared audio ring. Trimmed samples are rebased to the original composition timeline. |
| Offline reader active | EOF / terminal failure / close | Drain through EOF; failure finishes the item and idempotently closes streams. Worker waits have deadlines; main requests return without issuing work. AVAssetReader seek recovery remains unsupported. |
| Sending passthrough pending | Remux requested | Helper owns input composition, export session and temporary output; at most four exports including preparation are active. Successful output returns an unlinked descriptor for host copying. |
| Sending passthrough active | Owner cancellation / disconnect / timeout | Host suppresses cancelled delivery; helper disconnect cancels owned exporters. Client timeout is 120 seconds. Host cancellation currently does not immediately cancel helper work. |
| Thumbnail decoded | Color profile and surface creation | Preserve a whitelisted profile or convert to sRGB; allocate a CVPixelBuffer-backed IOSurface. Failure diagnostics identify helper progress versus host validation. |

Regressions: `MediaDecodeAudioBatchTests`, `MediaDecodeMetadataTests`, `MediaDecodeAssetTests`, `MediaDecodeWatchdogTests`, `MediaDecodeValidationTests`, `MediaDecodeThumbnailTests`, `avatar-conversion`, `media-production/run-webm-starvation.py`, `run-export.py`, `run-sender.py`, and `run-story-audio.py`. Signed recovery, native decode parity and end-to-end latency gates remain mandatory; unsigned tests do not establish acceptance.


### Media-c round 4 review follow-up

| State | Event | Transition and effects |
|---|---|---|
| Recovering stream | Open and seek accepted | Retain the original 15-second deadline and restart count; permit at most three restarts without decoded progress. |
| Recovered stream | Valid delivered output advances PTS/end | Clear the recovery budget. Replayed, discarded and invalid timestamps do not renew it. |
| Recovering stream | Retry/deadline exhausted | Fail the item once with unavailable, stop reopening it, and preserve durable poison for explicit attribution only. |
| Sticker/GIF polling | Terminal source failure | Release source and queued frames, reset loop clock, flush the picture, and schedule no new poll. Temporary waiting and EOF continue normally. |
| Sticker/GIF poll queued | Source replaced | Read only the captured source; reject stale completion before changing or clearing the replacement. |
| Gallery size unknown | Resource incomplete/complete | Return the current placeholder immediately; one owned subscription waits for completion, then requests attributed metadata. Release the subscription on owner teardown. |
| Editor loading | Metadata ready | Configure the scrubber and open isolated audio/video streams asynchronously; metadata failure retains the placeholder. |
| Editor seeking | Existing seek/read completes | Discard obsolete output and issue only the latest seek; both decoded tracks prime before the shared render clock advances. |
| Editor playing | Trim boundary | Stop at the registered media-time boundary, then notify UI for pause/loop behavior. Periodic UI updates do not control the endpoint. |
| Editor renderer | Backpressure/terminal failure | Retry busy while playing; paused backpressure waits for play. Terminal failures close both tracks, stop observers and clear the picture. |
| Editor still/thumbnail | Request/cancel | Seek an isolated stream to the requested time, skip preroll, and return pixels; cancellation closes the stream and suppresses late delivery. |
| AVFoundation export | Sample has unspecified duration | Preserve its duration flags/value/timebase in fixed metadata; accept unspecified duration only for asset video outputs, with numeric bounded PTS. |
| Waveform reader | Native PCM ready | Read the original audio track without composition clipping and subtract source start for waveform placement; retain the original samples. |
| Helper native asset | Descriptor received | Prefer an owned copy-on-write file snapshot; remove it at teardown. Unsupported cloning retains the descriptor-loader route. |
| Audio batch | First/subsequent/last reply | First packet is immediate; later batches hold at most 64 packets within 1 MiB. Final EOF is cached after all packets; seek, close and interruption invalidate it. |

Regressions: `MediaDecodeClientTests`, `MediaDecodeAssetTests`, `MediaDecodeAudioBatchTests`, `media-production/run-terminal-video.py`, `run-editor-preview.py`, `run-export.py`, `run-audio-timing.py`, and parser-boundary tests. Native trim/thumbnail/waveform parity, shared-process crash recovery, editor rendering and signed timing budgets still require driver/app validation. The immediate cold-start gate remains unresolved.

### Media phase 1 scope correction

This scope supersedes the media-c editor, avatar, sending/remux, story-import and protected gallery-dimension transitions above. Those callers preserve `night-base-media` behavior; their original lifecycles apply. Unprotected received gallery dimensions use service metadata. Received display uses the isolated player path. Synchronous WebM export initialization retains the beta renderer, while `PlayerRenderer.startInitialization` constructs the asynchronous isolated WebM renderer directly.

| State | Event | Transition and effects |
|---|---|---|
| App starting | Prewarm requested | Enqueue connection setup off-main; main continues immediately. |
| Prewarm pending | Sandbox handshake accepted | Prepare one shared PCM ring if the reuse pool is empty, then complete prewarm. |
| Prewarm pending | Handshake rejected | Complete failure without allocating shared PCM storage. |
| Ready | Repeated prewarm | Reuse existing idle ring; retain bounded storage. |
| Audio stream closing | Remote close acknowledged | Recycle its ring only after acknowledgement; interruption clears idle rings. |
| Sticker display opening | WebM input | Use asynchronous isolated renderer and existing transient/terminal failure handling. |
| Synchronous export opening | WebM input | Use the beta in-process renderer and preserve immediate frame/FPS semantics. |
| Service request | Upload remux | No remux operation is exposed in the phase 1 protocol. |

Regression coverage: `test_phase1_scope.py`, `run-preview-contract.py` (2 cases), `run-sender.py` (12 cases), `run-reviewed-callers.py` (4 protection-aware gallery cases), `avatar-conversion`, `MediaDecodeClientTests`, and `media-lab/test_regressions.py`. The lab records launch/handshake separately and waits for prewarm before its first steady-state decode. Signed throughput, first-frame latency, thumbnail parity and native service recovery remain required.


### Media phase 1 round 2 failure and local-preview corrections

| State | Event | Transition and effects |
|---|---|---|
| Local recording preview | Seek/open | `MediaPlayerContext.seek` opens every resource, local recordings included, through `IsolatedMediaFrameSource`. The FFmpeg source inside the app and `LocalMediaFrameSource` are gone. |
| Native playback opening | Descriptor or range input | The service uses option-bearing unscoped constructors inside its existing watchdog/crash guard. Scoped native APIs still require paired callbacks; the helper no longer passes nil callbacks to them. |
| Received playback active | Read failure, invalid frame or terminal stream state | `IsolatedMediaFrameSource.fail` advances generation, closes both streams, cancels input/fetch and emits `decodedFailure`. Buffers discard queued output; late replies are ignored. Failure never emits EOF. |
| Received player loaded | Failed buffer notification | `MediaPlayerContext.failPlayback` stops audio requests and clocks, clears renderers and extra video frames, releases the loaded state and publishes paused placeholder state. It does not invoke completion or loop actions. |
| WebM display active | Poison or invalid decoded pixels | `WebmRenderer` releases its source and returns `failed`, including subsequent requests for cached prefix frames. Renderer state discards queued/cached frames and cancels. |
| WebM render task failed | Owner callback | Verify container identity, cancel polling/render work, remove the display exactly once and publish `failed`. Stale failures cannot remove a replacement renderer. Waiting and successful EOF keep their existing behavior. |
| Received thumbnail requested | Input setup | Use the bounded descriptor loader directly, avoiding snapshot creation/rename/removal. Other native asset consumers retain their existing owned snapshots. |
| Thumbnail displayed | Image creation/release | The image's data provider retains and read-locks the pixel buffer; its final release unlocks/releases it. Pixels and the bounded color-space identity remain unchanged without another host bitmap copy. |

Regressions: `ffmpeg-player-seek` (source routing and renderer teardown), `media-production/run-frame-source.py` (buffer identity, read/state failure and late replies), `run-webm-starvation.py` (failure, cleanup, waiting and EOF), native backend service-constructor checks, and `MediaDecodeThumbnailTests` (descriptor metadata, pixel/color parity and shared-memory lifetime). The signed lab retains the unchanged beta comparator and strict 1.10× / +2 ms budgets; unsigned tests do not establish signed thumbnail latency or end-to-end recovery.

### Media phase 1 media-p1-h round 2

These rows replace the earlier blanket local-reference exemption and blanket gallery-dimension exclusion. Only callers with explicit local-preview provenance retain the beta in-process source. Protected gallery dimension discovery retains its original synchronous asset path.

| State | Event | Transition and effects |
|---|---|---|
| MediaPlayer opening | Local path without preview provenance | Use the isolated source, including downloaded notification tones wrapped as local references. Only RecordingPreviewPlayer explicitly selects the beta source. |
| Gallery dimensions absent | Unprotected resource | Return the placeholder, own one completion subscription, then request service metadata and publish size on main. Teardown disposes the subscription; weak callbacks ignore released items. Transient metadata failure retries at most three times; poison retains the placeholder without repeated requests. |
| Service startup | Accept XPC connection | Reinstall fatal signal handlers after listener initialization. Keep the stack key and thread-local markers; active marker 1 remains insufficient for durable poison. |
| Chunk reader opening | Valid container has no requested track | Return explicit missingTrack, expose no audio/video for that reader and drain to EOF. Malformed, poisoned and exhausted streams still return error. |
| Chunk playback | Any track returns error | Mark the shared segment set terminal on the data queue, release all readers and seek frames, then stop the synchronizer and both renderers, remove the image, dispose updates and publish paused state. Generation checks reject stale failures. Playback controls cannot restart that failed item. |
| Native video opened/read | Reply sent | Decode at most one following frame on the same attributed lane while the reply travels. Do not write reply metadata during read-ahead. Pool and outstanding leases allow 16 frames for presentation plus prefetch. |
| Native read-ahead | Seek/close/backpressure | Release undelivered pixels on seek/close; retry backpressure on demand. Cached EOF/error is consumed once, with no autonomous loop. |
| Descriptor-backed asset | Content information requested | Advertise the entire local length as available on demand on macOS 13+, preserving the bounded range loader on older systems. |

Regressions: ffmpeg-player-seek, media-production/run-reviewed-callers.py, run-chunk-failure.py, run-direct-controls.py, media-chunk-reader, MediaDecodeClientTests.testMissingTrackReplyIsDistinctFromMalformedMedia, MediaDecodeReadAheadTests, media-transport, media-lab/test_pipeline_capacity.py and native backend/fault tests. Signed recovery, pacing and latency acceptance remain mandatory; unsigned CPU parity excludes IPC.

### Media phase 1 media-p1-h round 3

These rows supersede the descriptor-only thumbnail route and partial-success opening behavior above. Excluded sending, upload, avatar, local-preview and protected-dimension paths retain beta behavior.

| State | Event | Transition and effects |
|---|---|---|
| Native operation entering | Worker inherits blocked fatal signals | Prepare the alternate stack, unblock fatal signals, then install the thread's culprit pointer. A pending signal predating entry cannot acquire the new culprit pointer. Native faults mark only that operation as poison; active and timeout markers remain insufficient. |
| A/V opening | One track is admitted, the other is busy/interrupted/unavailable | Keep the admitted track, retry the other off-main with bounded backoff, and publish neither until both are resolved. Only missingTrack is optional; terminal open/seek/prime failures fail the item. Cancellation invalidates queued retries and closes admitted tracks. |
| Audio opening | First PCM packet decoded | Publish exactly one original packet in the shared ring with its byte count in open metadata. Validate and consume it before exposing the stream, eliminating a separate read RPC. No batch accumulation delays first output. |
| Audio reopening | Initial packet received | Drain and validate the new initial packet; retain it only when resuming at the beginning. A successful resume seek discards it before subsequent reads. Initial cached delivery updates the same resume position as other cached packets. |
| Video prefetch | Temporary surface backpressure | Keep the buffer waiting, with one delayed retry. Seek still waits for the outstanding operation; close disables the retry and releases queued frames. Terminal errors retain their existing failure behavior. |
| Received thumbnail | Descriptor can be cloned | Decode a temporary owned clone using the unchanged AVAssetImageGenerator options. Remove it on input teardown. If cloning is unavailable, retain bounded descriptor loading. Avoid renaming an already correctly suffixed clone. |

Playback lanes and client delivery use userInteractive priority. Identity hashing retains the exact SHA-256 poison keys while replacing per-byte Foundation formatting with UTF-8 hex conversion. Decoded pixels, PCM packet boundaries and presentation timestamps retain their existing contracts.

Regressions: native-fault blocked-worker case, FrameSourceTests mixed admission/terminal prime/cancellation, MediaDecodeAudioBatchTests initial-packet bounds, MediaDecodeClientTests initial packet/seek, MediaDecodePrefetchTests backpressure/cancellation, MediaDecodeResourceTests sixteen playback lanes, MediaDecodeThumbnailTests clone ownership/fallback/pixel parity, ChatHLSFragmentTimingTests against the isolated service timing probe, and media-lab identity-cost regression. Signed crash recovery, zero stalls and all end-to-end budgets remain acceptance gates.

### Media phase 1 media-p1-h round 4

| State | Event | Transition and effects |
|---|---|---|
| Native operation entering | A runtime replaced a fatal-signal handler | Check and restore handlers before installing the current thread's culprit marker. Ambiguous active markers still cannot persist poison. The fault-enabled lab now uses a synchronous invalid-memory access: the previous raised signal can return without faulting on a dispatch worker. |
| Native audio decoding | Resampler consumes a frame without producing samples | Release that input frame and continue feeding the decoder; only a negative conversion result is terminal. Preserve supplied timestamps and PCM. If an audio frame omits its timestamp, continue from the preceding decoded input frame's end; reset this cursor on seek and reject an unknown initial timestamp. |
| Native stream opening | A single Opus/Ogg or AV1/MPEG-4/MP4 track has complete header information | Use the validated header duration and parameters without probing decoded packets again. Missing dimensions, duration, aspect, frame rate or extradata retain the full probe. |
| Video opening | First native frame decoded | Lease its IOSurface and return bounded frame metadata with the open reply. The client validates and retains it until the first read, without another read RPC. |
| Initial video retained | Seek, interruption, close or failed recovery | Release the initial frame; a resumed seek cannot deliver the opening frame again. Existing generation and poison checks still govern recovery. |
| Audio reply sent | File descriptor, or a complete range input of at most 64 KiB | Prepare at most one additional batch, bounded by 64 packets and 1 MiB. Keep its data and EOF flag private until the next read; never overwrite an unconsumed shared ring or board reply. |
| Audio batch prepared | Read, seek or close | Read publishes the prepared batch once. Seek clears it with pending audio and EOF state; close releases the entry. Larger and incomplete range inputs retain demand-driven network reads. |
| Received thumbnail requested | Descriptor available | Prefer an owned temporary `.mp4` symlink to the retained `/dev/fd` descriptor, allowing ordinary AVFoundation loading without cloning or the resource-loader delay. Remove the link at teardown. Decode failure retains the clone/loader route and existing FFmpeg fallback. |

Regressions: media-transport handler replacement, native-fault pthread and dispatch workers with production exclusion, backend short-block 192 kHz FLAC and header/probe metadata controls, unchanged-beta PCM and supplied-timestamp comparisons through EOF before and after seeking the short-block FLAC fixture, including continuity for its untimestamped final frame, MediaDecodeClientTests first-video/seek and invalid bootstrap metadata, MediaDecodeThumbnailTests descriptor-link lifetime and beta geometry, and service-batch tests for unread replies, EOF/error order, cancellation and bounded range caching. Signed first-frame/throughput budgets, thumbnail pixel parity and concurrent recovery/A/V assertions remain mandatory.


### Received video/GIF thumbnail slice, media-p2 round 3

These rows supersede the historical thumbnail routing below. Playback, sending/conversion, local resources and audio retain current beta.

| State | Event | Transition and effects |
|---|---|---|
| Received first-frame representation | Available resource bytes | Validate dimensions and use the stable MediaResource identity across range updates. Clone the file on the input worker, open its normal MediaBox reader and unlink the temporary name. No full-file hashing or decryption precedes the request. If cloning is unavailable, verify inode, size, mtime and ctime around every range read; reject changed input. |
| Thumbnail preparation or request pending | Disposal/replacement | Check cancellation before preparation, before/after every bounded read, before submission, on replies and before retries. Suppress late output. |
| Service thumbnail admitted | Validate and decode | Four process-wide concurrent slots admit work. A bounded ISO BMFF snapshot validates box/table/descriptor counts before FFmpeg, masks unrelated boxes and caches 64 KiB of ranges. Metadata is capped at 4 MiB, declared index storage at 16 MiB and packets at 16 MiB; unsupported/over-budget inputs return the placeholder. Partial final media data remains readable. FFmpeg skips probing, discards other tracks and drains the first packet. |
| Thumbnail frame ready | Render and reply | Attach decoded color metadata to hardware pixels and reduce through a temporary VideoToolbox transfer session before creating an RGB image. Invalidate that session, close the decoder and release the raw frame before replying. Thumbnail requests never create streaming entries, prefetch frames or deferred surface leases. |
| Thumbnail request | Busy | Retry the same immutable input with jittered exponential backoff from 10 ms to 160 ms without emitting a placeholder. Disposal cancels the scheduled retry. |
| Thumbnail request | Success or terminal failure | Validate the bounded BGRA surface and its color-space identifier; success encodes the existing cached JPEG/PNG. Failure completes with the existing placeholder/error path. No host decoder fallback exists. |
| Thumbnail input | Attributed native fault | Persist the resource key through the shared attribution board. Later ranges, encryption changes and client restart cannot reopen that resource. Completed file-only callers use a bounded head/tail plaintext fingerprint; the signed lab checks redownload equivalence. Unrelated subsequent requests reconnect. |
| Local thumbnail resource | Requested | Keep the original beta AVFoundation/cache implementation, including sending previews. |

Regression coverage: `media-thumbnails/run-lifecycle.py` (busy, cancellation, placeholders and routing), `test_input.py` (1 GiB bounded preparation, immutable clone and guarded fallback), `test_geometry.py` (rounding, rotation, reflection and unscaled geometry), `test_admission.py` (64 simultaneous requests; at most four decoders live; per-request destruction before reply), `test_backend.py` (metadata bombs rejected before parsing, no probe, one-packet drain, bounded range calls, hardware color and partial input), `test_render_budget.py` (4K reduction before RGB creation), real MediaBox encrypted-input controls and current-beta scope checks. The signed lab gates five pixel/latency pairs, 64 concurrent 4K thumbnails, growing-resource crash quarantine and combined helper RSS. Pixel tolerance and the no-slowdown budget are unchanged. Signed acceptance remains pending.

### Received video/GIF thumbnails, media-p2 round 4

These transitions supersede the round-3 first-packet drain, four-slot admission and fractional-axis scaling above. Playback, audio, sending and conversion retain their beta callers and openers.

| State | Event | Transition and effects |
|---|---|---|
| One-shot first frame | Helper disconnects with watchdog marker `3` | Attribute the resource identity before removing the entry, persist terminal poison and complete with the placeholder. Marker `2` remains terminal for all operations. Streaming watchdog recovery retains its existing bounded retry policy. |
| Thumbnail container opened | Edit list marks preroll packets for discard | Feed discard packets until the first displayable packet before draining. The existing packet, metadata, attempt and watchdog limits remain in force. |
| Received ProRes MOV | Bounded sample description and high-depth frame | Preserve ProRes sample descriptions and decode using the production ProRes decoder. Pack 10/12-bit 4:2:2 or 4:4:4 planes into native high-depth pixel buffers without chroma downsampling; preserve alpha when present. This conversion applies only to thumbnails. |
| First-frame request admitted | Up to 64 outstanding requests | Queue FIFO behind at most eight active workers without rejection/retry delay within that bound. Overflow retains the existing asynchronous busy retry. Invalidation cancels active readers; queued work checks invalidation before creating a decoder. |
| First frame decoded | Render begins or decoding fails | Destroy the native decoder before rasterization while the returned pixel buffer retains its storage. Release frame, reader and per-work-item autoreleased objects on completion. |
| First frame resized | Fractional output dimension truncates | Keep the uniform display scale and crop to the existing integral canvas dimensions, avoiding a second axis squeeze. RGB materialization remains limited to the reduced image. |
| Signed recovery fixture | Native crash or watchdog hang injected | Accept the exact 17-byte lab trailer only in the fault build, observe the attributed marker, require terminal replay/growing-resource rejection and restart persistence, then require unrelated healthy recovery. |

Regressions: `media-thumbnails/test_round4.py`, native `test_backend.py` (edit-list preroll and high-depth ProRes planes), `test_admission.py`, `MediaDecodeClientTests.testThumbnailWatchdogIsTerminalAcrossGrowthAndRestart`, and `media-lab/test_native_fault.py` (actual thumbnail constructor on pthread and dispatch workers). The signed lab adds trimmed H.264 and ProRes to its paired unchanged-beta comparisons and gates both crash and watchdog recovery. Limits remain MAE ≤2, maximum component error ≤32, PSNR ≥40 dB, thumbnail time ≤1.00× baseline and combined helper RSS ≤512 MiB. Unsigned controls do not establish signed parity, speed or RSS acceptance.

### Received video/GIF thumbnails, media-p2 round 5

These rows supersede round 4's unweighted workers, preroll decoding and reduction before RGB conversion. Playback and audio codec options and their IOSurface pools remain unchanged.

| State | Event | Transition and effects |
|---|---|---|
| Thumbnail metadata validated | Before FFmpeg parser or decoder allocation | Derive a working reservation from padded sample dimensions, codec storage, metadata/index charges, maximum compressed packets and requested output. Reserve against the same 256 MiB budget as streaming surfaces. Up to eight workers can retain bounded 4 MiB metadata snapshots while awaiting capacity. Oversized reservations fail with the placeholder. |
| Thumbnail awaits memory | Surface/work reservation released or connection invalidated | Wake waiting workers; cancelled readers stop without opening FFmpeg. Suspend watchdog accounting during the wait and restore it before native parsing. Only helper workers wait. Release the reservation after decoder destruction and rendering on every exit. |
| Thumbnail decoder opened | First packet is edit-list preroll | Seek to the first available sync sample in the displayed interval, avoiding unnecessary reference-frame decoding. If none is available, retain the preroll sync sample under the baseline's nonzero time tolerance. Only the thumbnail opener uses this policy; playback still handles edit-list preroll as before. |
| Thumbnail native frame ready | Convert and resize | Decode in software without starting a VideoToolbox decoder session. Store private intermediate pixels in ordinary CVPixelBuffers; preserve chroma position, explicit color tags and existing native attachments. Convert to RGB once, retain its bytes through the image provider and perform one CoreGraphics resize/transform. The working reservation includes the full RGB storage. |
| ProRes sample description | QuickTime four-byte zero terminator | Accept the terminator while retaining metadata, sample, nesting and packet bounds. Decode the actual MOV through the production allocator and render path. |
| Thumbnail file identity prepared | Head/tail fingerprint and subsequent reads | Reuse the immutable prefix; files no larger than 64 KiB are read once while preserving the previous head-plus-tail fingerprint. Cancellation and guarded fallback identity checks still precede cached replies. |

Regressions: `media-thumbnails/test_round5.py` covers exact single-draw RGB resampling, surface/work competition, cancellation and wakeup. `test_backend.py` covers the real ProRes MOV through allocation/decode/RGB transfer, reservation rejection before parsing, software startup, first available sync samples and unchanged ordinary decoder bytes. The previous FFmpeg first-displayable-frame oracle is replaced by sync-selection controls; actual parity remains gated against unchanged AVFoundation in the signed lab, including trimmed H.264. `test_input.py` checks one-read preparation and cache reuse. The signed runner retains all seven paired cases, strict pixel/time/RSS budgets and recovery gates, and saves both measured previews plus AVFoundation's selected timestamp for diagnosis. Signed acceptance is pending.

### Received video/GIF thumbnails, media-p2 round 6

These rows supersede the resource-only thumbnail quarantine and index accounting above. Playback, audio, sending and conversion retain beta behavior.

| State | Event | Transition and effects |
|---|---|---|
| Received thumbnail preparation | Resource ID present or absent | Always hash the same bounded plaintext head/tail snapshot. Retain a separate resource alias when available. New IDs and encryption envelopes cannot change the content key; cached prefix reads, cancellation and immutable snapshot checks remain in force. |
| Thumbnail request | Content or resource alias is poisoned | Reject before connecting or decoding, propagate the terminal failure to both keys and release admission. On an attributed crash/watchdog, persist both keys. A redownload acquires its own terminal resource alias, so later growth cannot replay it. |
| Thumbnail metadata | Video and non-video tracks | Mask non-video tracks before FFmpeg builds their sample indexes. Charge sample-size storage and both original/rebuilt video index/timing arrays once against a 32 MiB bound. Timing tables charge their stored entries without charging the expanded sample arrays again. Metadata remains limited to 4 MiB and packets to 16 MiB; the complete estimate still reserves from the shared 256 MiB working/surface budget before native parsing. |
| YUV thumbnail conversion | Missing color primaries or transfer metadata | Supply the native SD/HD defaults, preserve explicit source attachments and retain the source composite color space on RGB output instead of relying on stripped destination attachments. |
| Signed memory sampling | Workload changes or a new RSS peak | Record the workload and contributing helper PIDs at each peak, retaining the combined 512 MiB gate. The marker write precedes each timed workload. |

Regressions: `media-thumbnails/test_round6.py` fails on the original resource-ID bypass, missing YUV composite profile and 270,000-sample video rejection. Existing input/encrypted controls now check content equality across resource IDs and separate growth aliases. `MediaDecodeClientTests.testThumbnailWatchdogIsTerminalAcrossResourcesGrowthAndRestart` covers terminal alias propagation and healthy recovery. The signed recovery evaluator requires exactly one attributed crash/watchdog across redownloads. The color-profile correction alone does not establish pixel parity: comparisons with saved round-5 signed baselines still fail maximum-error or PSNR limits in five of six native fixtures. Signed memory and no-slowdown acceptance also remain unresolved; no gate was relaxed.

### Received thumbnails and shared helper memory, media-p2b round 1

| State | Event | Transition and effects |
|---|---|---|
| Stream opening | Admission | Reserve header work before queuing the native open. Before opening the codec, resize that reservation for aligned frame dimensions, reference buffers and pending work. Reject requests exceeding the shared byte budget and release both stream and working reservations on failure. |
| Native pixel pool | New surface | Charge the pool's ownership of each distinct surface before returning it. Reuse does not add a charge. A client lease adds an owner reference to the same reservation, so it cannot double-count bytes. |
| Client releases a frame | Pool retains storage | Remove only the client lease. Keep cached storage charged until the pool is dropped or the decoder closes. |
| Native pool exceeds budget | A decoded frame awaits conversion | Drop the pool and release its charges while retaining live client leases. Return backpressure with the decoded frame retained; retry does not skip its timestamp. Each native output frame carries a separate reference to its surface reservation until frame release, including prefetched/deferred frames that outlive the pool. |
| Stream/thumbnail finishes | Final working reservation released | Free native state first, release reservations, then request allocator reclamation when no reserved work remains. This occurs on helper worker queues. |
| Thumbnail 8-bit YUV ready | Orthogonal display transform | Reconstruct chroma and sample into bounded output-sized YUV pixels before RGB conversion. Preserve the composite color profile and existing BGRA/high-depth paths. MPEG-4 Part 2 carries its native horizontal-chroma reconstruction hint only on one-shot thumbnail buffers. |

The inclusive reservation is 432 MiB; the signed shipping limit remains 512 MiB across helpers. `test_stream_memory.py` covers working-memory resize and pool/lease ownership. Native `test_backend.py` covers admission rejection, cached-pool reuse, release, pressure retry and capacity for the 30-stream VP9 grid with six output buffers per stream. `test_visual_parity.py` compares the six plain fixtures against saved references from the same signed run; encrypted parity remains in the main lab. Current unsigned saved-reference comparisons pass five fixtures, but trimmed H.264 remains outside the unchanged maximum-error/PSNR limits. Signed RSS and performance acceptance are pending.

### Received thumbnails and shared helper memory, media-p2b round 2

| State | Event | Transition and effects |
|---|---|---|
| Gallery document preview | Dimensions missing | Use supplied preview geometry or the pager placeholder synchronously. Await complete resource bytes, request the same quarantined FFmpeg first-frame path and update size/image from safe returned pixels on main. Release/replacement/deinit disposes the request; the size getter never opens the video. |
| Thumbnail request | Submit or dispose | Mark the entry as a thumbnail before arming its ten-second client deadline. Disposal sets an atomic cancellation word in its existing attribution slot; the slot remains owned until reply or disconnect, and a late cancellation cannot write a reused slot. Completion drops the cancellation closure. |
| Thumbnail worker | Metadata preparation or decoder memory pressure | Reserve 4 MiB before parsing the bounded snapshot, then grow the same reservation for decoding/rendering. Wait at most 50 ms for each reservation and observe cancellation. Return busy on temporary pressure and release the worker/metadata charge; retries remain asynchronous. |
| Thumbnail range read | Cancellation or missing reply | Observe the shared cancellation word while waiting. A missing range reply fails within five seconds; ordinary streaming range waits retain their previous behavior. Decode watchdog attribution and terminal content/resource quarantine remain unchanged. |
| Sticker opening | Working reservation or first native output cannot fit | Return explicit busy through the client and retry off-main for up to ten seconds without publishing a temporary nil source. Rejected/poisoned inputs remain terminal. Retain the existing four-frame source queue without stacking a second four-frame client queue. |
| Shared helper admission | Working storage grows or a new surface appears | Preserve the 432 MiB reservation ceiling and additionally check measured process RSS against 448 MiB, retaining 64 MiB of combined-budget headroom. Reuse of an already charged surface does not repeat the RSS syscall. Reclaim idle allocator storage after thumbnail autorelease pools drain and after stream teardown leaves its execution lane. |
| Received MJPEG QuickTime | Bounded sample description | Preserve jpeg/mjpa/mjpb descriptions and enable the matching production FFmpeg decoders. Retain existing metadata/packet/pixel limits; no app-side decoder fallback is added. |

Regressions: `media-thumbnails/test_round2_review.py` covers eight blocked workers, cancellation of an unanswered service read, reservation growth, resident-memory admission, busy sticker retry and gallery routing. `run-gallery.py` runs four extracted production lifecycle cases and a macOS 10.13 x86_64 typecheck. `MediaDecodeRequestTests` covers cancellation ownership; native-open pressure is covered by `media-lab/test_surface_pressure.py`. The native grid diagnostic decodes all 720 frames with six retained frames per stream. The signed lab additionally requires MJPEG parity and unchanged same-run baseline budgets. Trimmed H.264 remains outside the unchanged maximum-error/PSNR limits; no experimental resampling or tolerance relaxation was applied. Combined signed RSS, new MJPEG pixel parity and no-slowdown acceptance remain pending.

### Received thumbnail review, media-p2b round 3

These rows supersede the round 2 gallery-size, WebM queue and resident-admission rows.

| State | Event | Transition and effects |
|---|---|---|
| Gallery document preview | Thumbnail arrives without declared dimensions | Receive original transformed dimensions separately from the bounded pixel surface. Validate finite positive dimensions in the helper and client, carry them with the image to main, and use them in both production gallery sizing getters. Missing metadata retains the placeholder. |
| Sticker opening | First frame ready or output allocation is busy | Keep an opened decoder and its pending native frame when only output storage is busy; publish the stream and retry reads through the client buffer instead of discarding and reopening it. Preserve the beta client's four-frame buffered read path and use a one-frame outer handoff queue. Busy retries, poison handling, seek and teardown remain asynchronous. |
| Shared helper admission | Decoder or surface allocation is pending | Include pending reservations alongside sampled RSS, and include the initial resident overhead alongside total reservations. Materialize decoder reservations when the first native output reaches surface admission; release all pending charges on teardown. |
| Software output pool | Frame needs storage | First attempt reuse with a zero-allocation threshold. If no reusable buffer exists, reserve a padded format-specific allocation before CoreVideo may allocate. Atomically replace that pending charge with actual surface bytes. Failed allocation rolls back; existing leases retain their charges. Preserve the sixteen-buffer playback capacity. |

Regressions: `media-thumbnails/test_round3_review.py` covers delayed allocations, concurrent resident growth, allocation conversion/rollback and validated source dimensions. Native `test_backend.py` checks rejection before output allocation and pool reuse at a full budget. `run-gallery.py` extracts both production sizing getters and covers landscape, portrait, missing metadata, known dimensions and cancellation. Generated lab input and WebM render sources remain synchronized. Trimmed H.264 parity remains unresolved; signed performance and combined RSS acceptance remain required with the unchanged thresholds and same-run in-process comparator.

### Received thumbnail release review, media-p3 round 1

These rows supersede the thumbnail sizing, pending decoder reservation and YUV sampling details above. This round changes the four reviewed thumbnail/shared-memory findings; playback routing is unchanged.

| State | Event | Transition and effects |
|---|---|---|
| Thumbnail first frame decoded | Container dimensions were unknown before decoding | Derive source dimensions from the decoded pixel buffer, then apply aspect and display transform and validate the result. Destroy the decoder before rasterization. Valid MPEG-4 pixels no longer become a placeholder because opening metadata was zero. |
| Stream codec or thumbnail working memory admitted | Native allocation begins | Materialize the pending charge before native allocation begins, retaining the full working reservation until teardown. Total reservations plus initial resident overhead remain bounded; measured resident memory and pending output allocations retain their separate bound. Concurrent codec allocations cannot be counted both as pending and as resident. |
| Thumbnail work finishes | Other admitted previews remain | Drain the work item's autorelease pool and schedule queued previews. Request idle allocator reclamation only after the admission queue drains, with the existing shared-reservation check. |
| YUV thumbnail sampled | Unscaled or reduced output dimensions | Use the same unscaled chroma reconstruction regardless of display rotation. For reduced 8-bit video-range YUV, use native pixel transfer to resize and convert directly to output-sized RGB before applying orientation. MPEG-4 chroma hints and high-depth/BGRA paths remain unchanged. |

Regressions: `media-thumbnails/test_release_review.py` covers thirty sticker codec opens with 180 retained surfaces, queue-drain reclamation and rotation-independent unscaled chroma. `ThumbnailReleaseTests.swift` uses zero opening dimensions and valid decoded dimensions. `run-pixels.py` now executes the production service renderer before comparing pixels, including MPEG-4 source-size publication. The lab records PSNR and RGB SSIM over 8×8 windows and gates the requested 35 dB / 0.97 tolerance; maximum error and MAE remain diagnostics. Thumbnail microbenchmarks retain the paired unchanged baseline and fail above 1.25×. Signed RSS, actual service scheduling, recovery and visible scenario performance require the driver's fresh signed run.

### Media phase 1a media-p1-h round 5

This slice supersedes the earlier production-routing rows: only received WebM/VP9 animated stickers/custom emoji and their WebM previews use MediaDecodeService. Ordinary video/GIF/gallery/player, video thumbnails, voice/round/audio, waveform, sending/conversion and avatar routes use the unchanged beta implementations. The shared player buffers also match beta. Deferred service APIs and isolated adapter unit tests remain available without production callers.

| State | Event | Transition and effects |
|---|---|---|
| Client stream open | Explicit close, then another close or deinit | Set `closing` on the client queue once, cancel pending delivery, send one remote close. Keep the entry, payload identity and attribution slot until the matching teardown acknowledgement or disconnect. |
| Service stream open | Close request | Mark the entry closing under the session lock. Stop new reads and cancel input; queue native destruction on the stream's lane. Keep the ID registered throughout destruction. |
| Service stream closing | Duplicate close | Queue its acknowledgement on the same lane after the first teardown; never acknowledge an absent ID while its decoder is alive. Remove the ID only after destruction. Failure cleanup uses the same destruction-before-removal ordering. |
| Closing stream | Native decoder fault | The old marker still names the old payload. Disconnect records poison before removing the closed client entry. A replacement cannot inherit that slot until teardown or a new connection/board. |
| VP9 WebM opening | Complete single-video header | Use validated duration, dimensions, time base, frame rate and aspect from the header; avoid decoding probe packets a second time. Incomplete headers and other formats retain the existing probe policy. |

Regression evidence: `media-lab/test_close.py` executes both production close methods with delayed teardown and duplicate requests; both old methods fail. `MediaDecodeClientTests.testAudioRingIsReusedOnlyAfterRemoteCloseAcknowledgement` now explicitly closes twice then deallocates before acknowledgement. `test_phase1_scope.py` compares restored callers/shared buffers to beta. Native backend checks verify WebM header metadata against the fully probed control and fallback for incomplete headers. `test_slice.py` pins the 30/20 workloads, WebM prewarm first use, p50/p95 gates, dedicated lab threads, zero stalls and informational deferred cases. Signed performance and real compositor capture remain driver validation.

### Media phase 1a media-p1-h round 6

| State | Event | Transition and effects |
|---|---|---|
| Protected WebM input opening | Cache touch, replacement download or another encryption envelope | Hash decrypted bytes on the input worker using bounded scratch memory. The same content retains its quarantine key across timestamp, inode and path changes; changed content has a different key. |
| Service prewarming | Ping | Decode one built-in 16×16 VP9 keyframe and initialize IOSurface mapping once. Host prewarm initializes WebM pixel conversion before its callback. No received payload is parsed in the host. |
| WebM stream open | Client read-ahead enabled | Keep at most four decoded frames and one outstanding read. Deliver cached values without another reply-queue hop, while the next read overlaps consumption. Deferred clients retain demand-driven reads. |
| Buffered WebM | Seek | Advance buffer generation, discard queued values, wait asynchronously for the outstanding read to finish, discard its old reply, then seek and resume buffering. |
| Buffered WebM | Healthy service interruption | Preserve received IOSurfaces while the client reopens from the end of its last received frame. Existing generation checks reject replies from the old connection. |
| Buffered WebM | Attributed fault, terminal recovery failure or close | Discard cached frames, complete a waiting consumer once and reject late results. Native teardown retains the round-5 attribution slot until acknowledgement. |

Regressions: `InputTests.testFileQuarantineSurvivesCacheTouchAndRedownload` includes poison-journal reload, timestamp changes, replacement files, copies and changed-middle controls. `MediaDecodeBufferedReaderTests` covers bounds, immediate return, seek, EOF, terminal faults and owner release. Buffered client tests cover frame dimensions/timing and faults during reopen/seek. The native backend exercises prewarm; the prewarm harness verifies off-main ordering. The macOS app AV1 selector explicitly retains beta's libdav1d choice, tested with the service codecs linked by `media-lab/test_app_av1.py`. The signed lab retains the same workloads, unchanged comparator and strict budgets; round-6 performance acceptance requires the driver's run.

### Media phase 1a media-p1-h round 7

| State | Event | Transition and effects |
|---|---|---|
| Recovery reopen pending | Owner closes or deallocates | Stop delivery and recovery, retaining the input, identity and attribution slot until the open replies and its decoder teardown is acknowledged, or the connection disconnects. A missing acknowledgement triggers an asynchronous disconnect. |
| Recovery seek pending | Owner closes | Send one remote close and retain the remote ID and slot through teardown. Late seek replies cannot restart playback or send another close. |
| Recovery failed | Invalid reopen metadata or resume failure | Publish terminal failure and tear down the remote decoder without clearing its ID early. Explicit close shares the pending teardown. After acknowledgement, timers retain neither the input nor its entry. |
| Cancelled recovery | Native decoder fault | Disconnect reads the retained marker before releasing the cancelled entry. Quarantine names the original payload; a replacement cannot reuse its slot while native work remains. |
| Video opening or reading | Shared surface budget exhausted | Retain one undelivered native frame. Open may return metadata without a bootstrap frame; reads return retryable busy without destroying the decoder. Retry publishes the same frame after capacity is released. |
| Deferred native video frame | Seek or teardown | Release the retained frame once, alongside native read-ahead. Invalid surfaces remain terminal. |

Regressions: `media-lab/test_recovery_close.py` executes production recovery and close methods with delayed reopen/seek/teardown, late replies and owner-release checks. `MediaDecodeClientTests.testCancelledReopenRetainsNativeFaultAttribution` and `testCancelledResumeSeekRetainsNativeFaultAttribution` verify marker-to-payload quarantine and replacement isolation with XPC. `test_surface_pressure.py` executes production open/read/seek/teardown methods against a saturated surface budget and verifies timestamps, retry and release counts. The slice evaluator now gates video-only recovery with two WebM streams, zero stalls, matching scheduled frame counts and paired beta p95 lateness at 1.10×. Signed evidence remains required.


### Media phase 1a media-p1-h round 8

| State | Event | Transition and effects |
|---|---|---|
| Service exits after attributed native fault | Launch requested by recovery | The helper requests a zero `_ThrottleInterval` in its XPC service configuration; signed lab helpers inherit the production dictionary. Quarantine, bounded client retries and teardown attribution remain unchanged. This XPC key is not a public SDK contract; signed recovery must establish its behavior on the target OS. |
| Client frame callback completing | Queue stays busy with other WebM streams | Drain autoreleased objects after each client and default reply-queue work item so native surface leases can return before the next item. Explicit caller queues retain their caller-defined behavior. |
| WebM thumbnail awaiting first frame | Retryable surface pressure | Enable the existing bounded video reader. Keep one pending consumer and retry asynchronously until the retained frame is available; terminal errors still complete with the placeholder. |
| Thumbnail open races subscription disposal | Stream becomes available | Install the stream, then recheck cancellation and close it immediately if disposal already happened. Closing the buffered reader completes its pending consumer and cancels future retries. |

Regressions: `test_round8.py`, `test_lease_lifetime.py`, `MediaDecodeBufferedReaderTests.testFirstReadWaitsThroughSurfacePressureAndReturnsRetainedFrame`, and `testClosingFirstReadUnderPressureCancelsRetryAndCompletesOnce`. The signed grid/chat lab now compiles verified extracts of `WebmRenderer`, `WebmExportRenderer`, `RenderedWebmFrame`, `RendererState`, the production refill loop, `IsolatedVideoSource` and the pixel wrapper. It uses the unchanged beta decoder for the paired control and gates rendered first-frame/p50/p95 times in addition to zero stalls and the existing decode budgets. The lab fixes the display profile to device RGB and retains an AVSampleBuffer display sink; it does not claim full app Metal/compositor coverage.

### Media phase 1a, media-p1-h-s round 2: prewarmed recovery service

The four-frame WebM reserve did not cover a cold helper restart: the previous signed run recorded 32 healthy-stream stalls and 561.9 ms p95 lateness. A second embedded copy of the same sandboxed decoder now prewarms without receiving media. The normal path still uses one decoder per stream and four retained frames. Both helpers use app-sandbox only, release `-O` and reflection `none`.

| State | Event | Transition and effects |
|---|---|---|
| Primary connected | Prewarm | Initialize host pixels and prepare a separate standby connection and empty board. Explicit prewarm completes off-main only after both sandbox handshakes succeed. |
| Standby preparing | Ping, rejection, disconnect or timeout | Complete bounded waiters once. Failure invalidates the standby and discards its board. Late callbacks cannot change a replacement. |
| Service session connected | Idle standby or active decoding | Retain one XPC transaction so idle-exit cannot remove the warm process. Invalidation releases it after any queued native teardown; duplicate invalidation and deallocation balance it once. |
| Healthy WebM interrupted | Standby ready | Attribute the old board first, retaining terminal poison. Transfer the already resumed standby connection and its fresh board immediately, without the 50 ms relaunch timer or a second ping. Reopen and seek healthy streams while retained frames drain. |
| Standby adopted | Healthy reopen submitted | Swap primary/standby factories and prepare the vacated service in the background. Only the active helper receives media. |
| Healthy WebM interrupted | Standby absent or still preparing | Keep the existing bounded asynchronous reconnect policy and three-restart/15-second recovery budget. |
| Standby transferred or released | Late ping, invalidation or timer | Ignore callbacks for the old connection; invalidate only owned connections. Timers retain neither the standby nor its connection. |

Regressions: `media-lab/test_warm_recovery.py` executes production scheduling, connection handoff and standby lifecycle with controlled replies, including two successive handoffs, fresh boards, expiry, stale callbacks, bounded waiters and owner release. The ready-standby scheduling regression fails on the previous source. `MediaDecodeClientTests.testPrewarmedStandbyRecoversHealthyStreamsBeforeColdRelaunchCompletes` covers two healthy tokens, exact resume positions and terminal culprit attribution through XPC. The signed lab embeds matching production and fault-injection standby helpers and retains the unchanged beta comparator, zero-stall gates and 1.10×/+2 ms budgets. Signed recovery pacing and the additional idle process remain driver validation.


### Media phase 1a, media-p1-h-s round 4: cache preparation and stream FPS

| State | Event | Transition and effects |
|---|---|---|
| WebM player initializing | Empty or finished frame cache | Prepare the production cache and renderer on the bounded lottie initialization queue. Main and animation scheduling queues enqueue work without waiting. A dispatch-group notification publishes only after the renderer holder is installed, including synchronous finished-cache readiness. |
| WebM initialization pending | Owner released | Weak ownership prevents publication and queued preparation skips released players. Pending service callbacks release their temporary renderer holder on completion. |
| Video stream opening or reopening | Metadata reply | Validate finite stream FPS in the existing bounded open slot; video uses the final word for FPS and skips audio-bootstrap validation, while audio retains its initial packet byte count and validation. Preserve beta's integer truncation instead of deriving FPS from a frame duration. |
| Healthy video reopening | FPS differs from original metadata | Reject the changed stream through existing terminal recovery cleanup. Attribution and teardown acknowledgement remain unchanged. |

Regressions: `test_webm_initialization.py` runs actual cache loading/decoding with a blocked metadata read, `test_webm_fps.py` covers fractional and variable-first-frame playback rates, native backend and unchanged-beta controls use fractional WebM fixtures, and `MediaDecodeValidationTests` validates FPS without changing audio bootstrap semantics. The signed lab measures empty and finished caches for both grid/chat workloads. Corrected GIF/local-round teardown and all deferred route diagnostics remain recorded but informational; slice and shared infrastructure checks still gate.

Round 5 review regression: `test_client_open.py` executes the production open/reopen, audio-bootstrap and metadata validation methods with a controlled transport. Nonzero video FPS must survive both paths without reading audio metadata or the PCM ring; audio bootstrap, resume seek, invalid FPS/packet rejection and changed-FPS recovery rejection remain covered. `MediaDecodeClientTests.testFirstVideoArrivesWithOpenAndSeekDiscardsIt` and `testHealthyIdleStreamReopensAfterHelperInterruption` additionally use nonzero FPS with real XPC/IOSurface when available. The signed runner gates the controlled regression before building.


### Media phase 1a, media-p1-h-s round 6: encryption migration and cache playback

| State | Event | Transition and effects |
|---|---|---|
| Received WebM file opening | Plaintext or protected cache file | Use the same bounded MediaBox reader and full-content SHA-256 identity on the input worker before submitting native work. Encryption migration cannot switch from file identity to a different resource identity. |
| Attributed WebM payload quarantined | Plaintext file encrypted, decrypted copy downloaded, or client restarted | The same input bytes retain the same durable terminal key. Changed content keeps its own key. Descriptor APIs for deferred service clients remain available. |
| WebM preparing in background | Finished cache metadata loaded | Snapshot FPS with end-frame metadata. Publication and `play()` on main or the animation queue read the snapshot without synchronizing with cache I/O. |
| WebM decoder ready | Open callback, then cache completion | Publish decoder FPS before readiness. Releasing the decoder after cache completion preserves that FPS snapshot. |

Regressions: `media-lab/test_encrypted_input.py` uses the unchanged MediaBox cipher, the production input wrapper and persisted failure policy across plaintext/encrypted migration, redownload and changed-content controls. `test_webm_initialization.py` runs production initialization and `play()` metadata setup with a blocked shared cache on main and animation queues, plus decoder-to-cache FPS continuity. The signed native-fault gate now requires both encryption-migration rejection with a clean journal and plaintext redownload rejection. `test_playback_pacing.py` replaces lab millisecond polling with deadline waits and one-shot renderer readiness, while confirming real input/renderer delays still count as stalls. The same-run beta comparator, 1.10×/+2 ms and zero-stall acceptance gates remain unchanged; signed acceptance is pending the driver.

### Media phase 1a, media-p1-h-s round 7: lab display publication

| State | Event | Transition and effects |
|---|---|---|
| Lab display layers created on a worker | Transfer to main for window attachment | Flush the worker's implicit Core Animation transaction before handing over layer ownership or waiting. |
| Lab window and layers attached | Release playback workers | Flush main's pending layer changes before signaling readiness. Main does not wait for workers. |
| Lab video sample enqueued on a dedicated thread | Next pacing/readiness wait | Flush pending layer updates before the thread can block; publication cannot rely on a worker run loop. |

These are lab-only transitions shared by the unchanged beta and isolated inputs. Production playback, deferred routes, timing budgets and stall accounting are unchanged. `media-lab/test_playback_pacing.py` adds three failing-before-fix regressions covering 30/20 cached tracks and setup, alongside genuine lateness, readiness and audio controls. The previous signed cached-grid failure remains acceptance evidence until the driver reruns the signed lab; controlled transaction tests cannot establish compositor timing.

### Media admission, memory and busy-retry review

| State | Event | Transition and effects |
|---|---|---|
| Native video opening | `avformat_open_input` reports dimensions for the requested track | Reserve the software working estimate plus output headroom (six output surfaces at the track's dimensions and format) before `avformat_find_stream_info`; a refusal fails the open as `busy` without probing. Unknown dimensions keep the post-probe reservation. Audio reserves its fixed 8 MiB working estimate the same way, without headroom. |
| Native video opened | Codec opened with a VideoToolbox device and 4:2:0 (or unknown) chroma | Shrink the working reservation to the hardware estimate (aligned pixels × 4, × 8 above 8 bits, + 2 MiB); the output headroom is unchanged. |
| Hardware-charged video reading | Decoded frame is not a VideoToolbox frame | Grow back to the software estimate before converting. A refusal keeps the decoded frame pending and returns backpressure; the next read retries the same frame. |
| Owner reserves output surfaces | Pool allocation or frame lease | Draw on the owner's headroom first; the owner is charged max(headroom, surfaces in use). Only surfaces beyond the headroom compete for the shared budget, so every admitted stream can always hold six frames. Unused headroom counts as pending for the resident-memory check. Releasing working memory releases the headroom. |
| Stream admission | Client prepare or service open | Both the client admissions and the service stream budget keep 4 of the 64 slots for audio; video and thumbnails stop at 60. |
| Client read | Service or reader reports `busy` | Prefetch, read-ahead, frame-source tracks and chunk readers retry with jittered exponential backoff (1–2 ms doubling to 32 ms), resetting on the next non-busy result. Generation, close and failure checks are unchanged. |
| `IsolatedVideoSource.open` | Open requested | Build the file input (identity included) once on a worker, then retry `busy` opens and a `busy` first read with jittered backoff from 10 ms to 200 ms for at most 10 s together. The owner's cancellation check (GIF generation, frame manager deinit, released WebM renderer) runs before every attempt and after open and first read; a cancelled open closes its stream and completes once with nil. |
| File input identity | Same file opened again | Reuse the content SHA-256 identity from a 64-entry LRU keyed by device, inode, size, mtime and ctime. The identity is stored only when the file's stat signature is unchanged after hashing; any change misses the cache and rehashes. |

Measurements with the review harnesses (Apple Silicon, H.264 fixtures, six streams holding six frames): hardware working reservation per stream 720p 32.0 → 5.8 MiB, 1080p 65.8 → 10.0 MiB, against measured helper footprints of 5.6 and 10.3 MiB including output frames; software reservations are unchanged. A refused open costs 0.06–0.07 ms CPU and 2 input reads instead of 0.8–3.4 ms and 3 reads (480p–1080p). The budget simulation now admits 27 hardware 720p streams and grants 135 of 135 output surfaces, instead of 13 streams with 1 of 65 surfaces. Regressions: `MediaDecodeResourcesTests` (headroom, shrink/growth refusal, audio slots) and `MediaDecodeAdmissionTests` (backoff bounds, starved prefetch and read-ahead retry counts, pre-probe refusal and hardware shrink on the H.264 fixture). Hardware-to-software runtime fallback growth has no fixture; it is covered only by the budget refusal test.

### Media rows: recovery, idle release and preview bounds

| State | Event | Transition and effects |
|---|---|---|
| GIF/video-sticker frame manager | Open fails (busy for 10 s, poisoned, unavailable) or a read fails (recovery refused, poisoned) | Drop the source and the queued frames; if a frame was shown, flush the layer and restore the view's thumbnail. While the manager lives, reopen the latest path with jittered backoff 0.25 s → 30 s; the backoff resets after a full loop. Results of an older open or poll are ignored. |
| GIF/video-sticker frame manager | Source is open but has no frame yet | Re-poll with jittered backoff 1/60 → 1/15 s (was a fixed 1/120 s), reset on the next frame. |
| `GifPlayerBufferView` | In a window but not ticking (Lite hover-only, non-key window, locked content) | Open no decode stream. Ticking starts the manager; 5 s after ticking stops the manager is released and the thumbnail restored. `onRender`/`onFailure` from a replaced manager are ignored. |
| `GIFPlayerView` (round videos, instant-page and storage GIFs) | Playback of some data failed | `set(data:)` with the same data reopens only after jittered backoff 1 s → 30 s, also across nil → data toggles; other data opens at once. Attaching to a window allows one immediate retry. |
| WebM sticker thumbnail | Open or read returns `busy` | Retry through `IsolatedVideoSource` with jittered backoff 10 → 200 ms while subscribed (was: deliver nil). |
| Scrub/frame-step preview | Frame decoded | Convert at most 1280 px on the longest side (was 8192): the hover tile is 150 pt, while the live drag overlay and HLS frame step show it at player size. |
| Scrub/frame-step preview | Read returns `busy` | Retry with jittered backoff 2 → 32 ms (was every 2 ms), reset on the next non-busy reply. |
| Scrub/frame-step preview | Open fails, or a read fails with anything but `busy` | Close the stream. The next request reopens after jittered backoff 0.5 s → 30 s and waits for that open; `poisoned`, `rejected` and `missingTrack` are terminal. Requests in the backoff window finish with no image. |

Not changed: a paused off-screen autoplay video in `ChatInteractiveContentView` still keeps its isolated player until its media changes. The player is created inside the fetch-status callback together with its status subscription, accessory timer and attach state, so releasing and recreating it needs that path refactored first.

Evidence (scratch harnesses compiled from the production sources, HEAD vs working tree): busy preview reads in 0.3 s 109 → 13; preview conversion size 8192 → 1280 px; failed preview open reopened on a later request 1 → 2 opens; webm thumbnail opens across three busy replies 1 → 4, and none after cancellation. `run-preview.py`, `run-input.py` and `run-webm-starvation.py` pass; `run-frame-source.py` keeps its one known failure.

## Isolated document parsing

### Active phase 1a

Only received PDF previews/thumbnails and automatic received-image QR/text recognition use the service in this phase. All other caller migrations described in the historical table below have been restored to beta `8c4109ea0`; dormant package APIs and their unit tests remain. SVG/gzip handling, local imports, rich text/Markdown, phones, Passport, artwork/icons and story import are outside the shipped service boundary.

| State | Event | Transition and effects |
|---|---|---|
| Document helper bootstrap | First connection or restart | Use `XPCService.RunLoopType = NSRunLoop` so Foundation/CoreFoundation callbacks are serviced on the helper's main thread during cold Vision initialization. Parsing and synthetic prewarm remain on the existing worker queue; no app wait or compute-device override is added. Signed first-use-after-prewarm and warm latency remain acceptance requirements |
| Received scaled cache | Resource bytes available | Detect `%PDF` at AppKit probe offsets 0–3, including arbitrary bytes, vertical tab and UTF BOMs, without invoking a document decoder; retain the prior bounded leading-whitespace check. Local file/reference resources and non-PDF bytes retain beta `NSImage(data:)` on the cache worker; received PDF bytes enter cancellable `renderReceivedPDFPreview` |
| Received PDF active | Helper reply | The helper draws the page into one fresh IOSurface and answers with bounded scalar metadata beside it. The client checks the exact shape and capacity, native dimensions, row layout and trusted profile, and strips whatever values the surface carries before it builds an image over it. Each image keeps its own surface; nothing is pooled or reused, so a later page can't change an earlier one |
| Document helpers stopped or idle | Launch plus one second, chat becomes visible, or explicit prewarm | `DocumentWarmth` sends one `warmUp` request with the parts its lane needs: native PDF rendering for `DocumentClient.shared`, rich text and a synthetic vCard for `DocumentClient.fast`, the retained Vision pair for recognition (first gallery OCR use). It is an ordinary request with the time limit of its operation, so real requests never wait for it. Unknown or empty masks are refused. Failure answers false and blames no input. `DocumentWarmthTests` cover parts, coalescing, failures and requests beside a warmup |
| Visible chat warm lease | Idle, failure, disappearance, occlusion, minimisation, app hide or deinit | `ChatController.updateImageDecodeVisibility()` owns the PDF and contact leases with the same predicate as the image-decode consumer, so a hidden or occluded chat holds none. While any `keepWarm` hold is alive the client keeps one `IsolatedLease`, which stops the transport from ending an idle helper. The last hold to end drops the lease and starts the idle clock. `DocumentWarmthTests` cover holds, loss and release |
| Warm lease | Helper lost while held | Take a new lease and warm again after 1, 2, 4 … s, at most 60 s; a finished warmup or a valid reply resets the delay. Requests never wait for it. Losses and warmup failures are logged |
| Warm lease | Sixth warmup failure in the process (`DocumentLossBudget.process`, shared by the PDF, recognition and fast lanes) | Stop warming for the process: no new lease, warmup or retry, and prewarm completions return false at once. Requests still start a helper and run cold |
| Document lane idle | 90 s with no lease and no request | The transport ends the helper; the next request or lease starts a new one. Memory pressure (`DocumentMemoryPressure`, warning or critical) ends idle helpers at once (`endIfIdle`) and leaves busy and leased ones alone |
| Retained Vision requests | Next recognition, failure or cancellation | Reuse one helper-owned text/QR pair; install progress only for the current request and remove its closure afterward. Throwing framework failures and cancelled sessions discard the pair. Read only modes that successfully ran, preventing previous-image QR observations from escaping after a failed QR operation. No parsed result cache is added |
| Received PDF profile resolution | Native raster profile or validated reply fingerprint | Reuse the single immutable trusted local profile only on an exact color-space/fingerprint match; otherwise refresh from the local display. Retain the matching original profile of an in-flight raster across display changes. Never parse remote ICC data. `DocumentReceivedPDFSurfaceTests` covers known, unknown and forged profiles |
| Received PDF active | Structurally valid reply with an unknown display profile | Return a transient placeholder without poisoning the PDF, permitting a later explicit request to recover. Malformed metadata, pixel layout or framing remain terminal. `DocumentReceivedPDFSurfaceTests` and `DocumentClientTests` cover both outcomes |
| Received PDF active | Failure or disposal | Complete with no cache path or suppress cancelled delivery; never parse the received PDF in-process as fallback |
| Poison journal | First request | Loaded on the lane's worker queue before the request is sent, never on the main thread. A request whose bytes are in it completes with nil and never reaches the helper |
| Received PDF active | Marked crash, another consumer or restart | Persist original PDF-byte culprit identity shared with other PDF APIs; suppress that payload permanently while allowing unrelated input to reconnect |
| Received image recognition | Image ready, replacement or teardown | `DocumentRecognitionService` runs recognition and subject lifting side by side, one request of each (`maximumConcurrentRequests` 2, a lane per kind), so neither waits for the other and OCR never delays a PDF. The image is drawn off-main into one surface, at most one per lane at a time, and checked against the poison journal before it is sent. Request configuration, cancellation and late-delivery suppression are unchanged. Progress frames are coalesced to at most about 60 per second, and only the newest one waits |
| Received image recognition | QR and text requested together | On the service worker, run the unchanged QR and text requests concurrently on separate Vision handlers over the same retained pixels. Keep both registered for cancellation and retain the active crash marker, watchdog and input until both finish, including text failure. QR framework failure remains optional; text failure remains transient. The additional QR worker carries the crash marker of its request (`BoardCrashMarker.carrying`), so a crash there names that request. Single modes use one handler. Direct main-thread parser calls retain the previous batch path without joining a worker. Output ordering and request configuration remain unchanged. `DocumentRecognizerTests` covers overlap, distinct sessions, completion/error joining, main-thread and single-mode controls, and `DocumentConcurrentRecognitionTests` the fatal-signal stack and culprit attribution; the existing scheduling/recovery/poison suites remain passing. Actual latency and parity require the signed lab |
| Received image recognition | Both framework attempts unavailable | Send nil through the real session without converting it to empty data. Emit an uncached placeholder and retain no poison digest, allowing the same image to retry in the current client or after restart. `DocumentRecognizerTests.testTheSecondPictureIsReadWhenTheFirstFailsOrIsInvalid` covers the two attempts |
| Received image recognition | Invalid observations or attributed crash | Send explicit rejection for invalid observations or persist the marked crash identity; both remain terminal across client restart. Framework errors stay distinct from rejection. `DocumentRecognizerTests` and existing lane/poison tests cover these outcomes |
| Local Gallery image or explicit assistant recognition | Recognition starts | Use the unchanged beta Vision implementation through `recognizeLocal`; no document-service request is created |

Regression coverage: `DocumentClientTests` (routing, admission, cancellation, blame, recovery), `DocumentWarmthTests`, `DocumentHostileMessageTests` (requests and replies), `DocumentReceivedPDFSurfaceTests` and the Vision and lifecycle suites in `packages/DocumentXPC/Tests`; the signed harness `packages/PlatformMac/Harness/IsolatedXPC` runs the three real services in their sandboxes and kills each one mid-request.

### Received vCard contact preview

`ChatCardActions.openContact` (ChatUI, the drawn contact card) sends received vCard strings through `DocumentClient.fast.parseContact`; the existing sandboxed DocumentFastService runs `DocumentImporter.contact`, which reads the card with `DocumentVCardParser` and formats its numbers with `PhoneNumbers`, the same on macOS, Linux and Windows. The app never parses a card itself. Input admission precedes UTF-8 Data construction in `DocumentNativeParsing.swift`, and the service checks the byte cap before parsing in `DocumentVCardParser.swift`. The reply is one bounded plain contact record, preserving the existing first-contact behavior, with a versioned binary schema and no framework objects. Successful string requests retain validated records for at most 60 seconds since access, with at most 16 records and 1 MiB of input keys. Pending string requests also share one transport for identical admitted bytes, across row prefetch and modal opening, with at most 32 observers and 1 MiB of distinct input. Each observer cancels independently; the last cancellation cancels the transport. Success or failure removes the pending entry before delivery, and late replies cannot replace a new entry. Raw Data requests retain their existing transport behavior.

Row initialization also starts `DocumentContactPrefetcher` off-main. In-flight identity combines account/message identity with SHA-256 of admitted vCard bytes. At most two requests run, with 32 outstanding observers/jobs, 32 awaiting admission and 1 MiB of job input. Matching pending requests coalesce; successful records remain on their owning rows and in the existing bounded cache. Observers hold rows weakly. A row-owned `keepWarm(prewarm: false)` lease connects and retains the fast helper without PDF/Vision prewarming; reconnect preserves that mode. The launch prewarm of `DocumentClient.fast` warms text import and parses a synthetic vCard, so the first received contact skips the cold contact/phone initialization. Default PDF/recognition warm leases preserve their parser warmup behavior.

| State | Event | Transition and effects |
|---|---|---|
| Row initialized | Received contact with details | Show message name/phone immediately; enqueue cancellable, bounded prefetch and lightweight helper warming (`ChatCardActions.swift`, formerly `ChatContactRowItem.swift:73`, `DocumentContactPrefetch.swift`) |
| Prefetch queued/active | Valid reply | Populate only that message/payload's live row record, release the request slot and start the next job. Invalid/failing replies leave the row unavailable and release the slot |
| Prefetch queued/active/delivered | Row deinitializes | Cancel that observer and its warm lease. Cancel the transport only when its last observer leaves. Late replies cannot populate a replacement job |
| Row record ready or validated record cached | Preview click | Immediately present complete validated details through the existing promise without a helper request (`ChatCardActions.swift`, formerly `ChatContactRowItem.swift:203`) |
| Prefetch not ready and cache miss | Preview click | Immediately show bounded plain-text phone data and attach an independently cancellable modal observer to the pending parse, or start a parse if none exists. Reject strings exceeding 256 KiB before request Data; the service repeats admission before parsing |
| Contact preview and document work | OCR or PDF already active | Contacts use DocumentFastService, recognition uses DocumentRecognitionService, and PDF uses DocumentService. Neither contact opening nor PDF delivery waits for recognition. `DocumentService` and `DocumentFastService` run one request at a time, in the order the transport sends them. Production process separation is covered by [vcard-wiring.py](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/vcard-wiring.py) and the signed contention lab |
| Pending | Another preview click | Each visible modal retains its own request and open flag. A second preview cannot cancel the first modal's request |
| Pending, modal visible | Valid reply | Validate names, bounded fields, date scalars, unique row identifiers, exact framing and aggregate text; cache the validated record and update the existing modal's promise without reopening it. Unknown kinds/flags, truncation and trailing bytes fail closed (`DocumentContactWire.swift:39`, `DocumentNativeParsing.swift:228`) |
| Pending, modal visible | Rejection, oversize, timeout or helper loss | Retain the message's bounded plain-text phone record. Failures do not enter the result cache. No app-side native parse or retry fallback is permitted (`ChatCardActions.swift`, formerly `ChatContactRowItem.swift:201`) |
| Pending or delivered | Modal disappears or deinitializes | Clear this preview's open flag and dispose its request, suppressing already queued main-thread replies. Closing an older modal cannot cancel or invalidate another preview (`ChatContactRowItem.swift`, `VCardModalController.swift`) |
| Pending or delivered, modal visible | Row deinitializes or history replaces the row | Keep the modal's request alive and deliver its validated details. Neither the request callback nor the modal's close callback retains the row |

Regression coverage: `DocumentContactPrefetchTests`, `DocumentContactBoundaryTests`, `DocumentClientTests`, [vcard-callers tests](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/vcard-callers/run.py), and [vcard-wiring.py](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/vcard-wiring.py). The caller regression covers complete prefetched opening, row cancellation, delivery after row destruction, independent visible modals, dismissal cancellation and modal release. Signed sandbox/crash and performance acceptance belong to [signed-run.sh](https://github.com/TelegramMessenger/telegram-macos/blob/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/vcard-lab/signed-run.sh); unsigned tests are not acceptance evidence. Per fixture, the lab gates 50 repeated and 50 fresh unprepared complete-delivery pairs at 1.00× median/p95. Cold complete delivery is also gated at 1.00×; prefetched results cannot hide startup latency. It also requires 51 fresh displayed-row samples both idle and during active OCR, with at least 300 ms dwell, immediately complete details, and first/median/p95 opening cost at most 1.05× the unchanged in-process baseline. Recognition must remain inside its guarded native operation throughout preparation and opening, then return valid fixture text. Uncached contact delivery must also complete while PDF work holds the other helper. Each connection confirms its sandbox handshake; native failures record PID, board state and transport errors before intentional teardown, and cannot pass the gate. A request still pending after five seconds triggers a stack sample; completion waits through the production watchdog window plus five seconds for transport delivery. PDF independence runs even when recognition fails, and partial success cannot hide a contention error. Lab-only native-entry holds are compiled out of production. The parser-entry SIGABRT test separately requires retained plain text, same-payload rejection without another dispatch and unrelated recovery through the reconnected client.

### Historical broader integration

`packages/DocumentXPC/Sources/DocumentXPC/DocumentClient.swift` admits requests, prepares and validates messages off the main thread, and sends them through `IsolatedService` ([transport and lifecycle](START_HERE.md#10-untrusted-data-and-xpc-services)). PDFKit, AppKit rich-text and received-Markdown import, Vision, vCard, native passport OCR and contact phone formatting run in `DocumentServer`. `DocumentService` handles documents and PDF, `DocumentRecognitionService` handles Vision; `DocumentFastService` uses the same implementation in a separate sandboxed process for rich-text imports and contact cards, so cold Vision cannot hold rich paste or contact transitions.

| State | Event | Transition and effects |
|---|---|---|
| Waiting | Admitted request | At most 32 requests and a bounded number of bytes are admitted, Markdown for messages in a budget of its own; a refused one completes with nil. Look the input up in the poison journal by source and request digest, then hand it to the transport |
| Running | Valid reply | Check plain fields, ranges, dimensions and surfaces on the transport queue, copy a surface or bulk reply once and validate the copy, then deliver on the callback queue and release the admission. Immutable rich-text values keep their validation result. Passport replies carry UTC civil days; the app applies its time zone |
| Running | Malformed reply, or the helper refuses the input | Persist the request digest (page and render parameters included), so the same request is not sent again; other requests for the same bytes still run |
| Running | `crashed` or `timeLimitExceeded` | Persist the source digest, which covers the bytes across pages, sizes and advertised formats. A helper that several requests shared blames only the one whose thread crashed |
| Running | `connectionLost`, a helper that fails to start, a full queue or a cancel | Complete with nil and blame nothing; the same input may run again |
| Any request | Cancellation | Suppress callbacks at once. Recognition and lifting stop in the helper; a PDF, text or contact request that already runs finishes there, so a cancel never costs a warm helper |
| Service parsing | Fatal signal | Record the marker of the request whose thread crashed and end; no in-process fallback |
| Poison list full | New culprit | `FailureLedger` (`poison-v1.bin.keys`, one digest after the other, at most 1 MB) retains the newest 32,767 digests; a memory miss reads the list again when its file version changes, which keeps live clients and running copies of the app coherent; every reader and writer locks the directory, so a check waits for a crash that is written at that moment; migrate legacy `poison-v1.bin` entries once and delete that file after they persist (it stays only while the store is unavailable), so the per-build reset also forgets them; retry transient failed writes |
| Poison store unavailable, including initialization | Cache miss or failed write | Leave the list alone and read it again on the next access. Until then the input is unknown-but-allowed. Process-local poison, keys already loaded into memory and failed writes kept as volatile poison remain terminal |
| Poison store damaged | A cut list, foreign bytes, or a symlink at the store path | Replace it with a new list in one step (a symlink is replaced, never followed). The SQLite database of older versions is removed at the first start. `DocumentPoisonCoherenceTests`, `FailureLedgerTests` and `DocumentPoisonRecoveryTests` cover a corrupt, cut, blocked and symlinked store on macOS, Linux and Windows |
| Gallery recognition | Helper failure | Emit uncached no-recognition placeholder; later unrelated requests remain usable |
| Gallery recognition | Success versus disposal | Accept completion or cancellation once before cache write; suppress late work when cancellation wins |
| Contact history transition | Uncached received phone | Await exact formatting in fast service before constructing rows; deduplicate numbers, cache successful values with count/TTL bounds, cancel with subscription |
| Contact history transition | All phone values cached | Construct rows directly; retain formatting through row copies |
| TIFF-labelled drag | Drop chosen | Decode bitmap representations off-main; send other bytes through natural-PDF service; failure terminates preparation and never falls back to NSImage document sniffing; late results retain edit/deferred-send guards |
| Image editor paste/drop, group-avatar drop or chat-list TIFF drop | Input accepted | Snapshot advertised bytes/file URL on the event thread, admit at most sixteen pending/active/delivering imports and 512 MiB before enqueueing, decode bitmaps off-main and send other bytes through image-only natural XPC rendering, including SVG; preserve FIFO callback order. Avatar hover checks advertised types/file metadata without fetching image bytes; delivery requires the same row and current edit permission |
| Image importer owner | Close, detach, row rebind or deinit | Invalidate the lifetime token immediately, cancel active XPC, release queued admission charges, and suppress stale main-queue callbacks; a later lifetime can accept new input |
| RTFD image attachment | Non-bitmap bytes with an image filename | Retain original upload bytes/name and rasterize a separate bounded RGBA preview within the guarded rich-text helper operation. Extraction registers preview pixels against the original file identity. Sender metadata, thumbnails, media conversion and editing use these pixels or bitmap-only decoding. Missing previews preserve opaque uploads and never fall back to general document decoding |
| Extracted attachment preview | File replaced/deleted, fifteen-minute expiry or count/byte eviction | Discard the cache association; retain original upload bytes. The cache holds at most 128 entries / 64 MiB, purges idle expiry once per minute, and owns no views/controllers. The send-preview controller snapshots available validated CGImages when URLs enter the draft, releases removed URLs and clears them on disappearance. First Paint/Crop prefers that snapshot before any file lookup; cache expiry/eviction cannot remove it. EditedImageData separately retains the source for later edits/exports |
| Avatar editor file-URL paste | Batch accepted | Import one file at a time off-main through the bounded image importer; retain source order, apply successful images as one undo step, and skip failed files. Close, disappearance or a new paste cancels the importer and suppresses late callbacks |
| Image crop/paint editor | Open with safe raster, export or editor-state copy | Retain the same source CGImage in EditedImageData for still/animated export and subsequent edits. Release with the editor/draft state; no cache entry is pinned and no controller is retained by the image |
| Mini-app story sharing | Remote media download completes | Import off-main through the bounded image owner; non-bitmaps use attributed natural XPC rendering. Encode only validated raster pixels as uncompressed TIFF before story handoff. A nil image must pass asynchronous AVFoundation video-track validation to retain the video route; failed documents produce no story. Replacement, disappearance and deinit dispose download/import/video work and suppress stale delivery |
| Wallet icon | Download completes | Keep the existing MIME/2 MiB admission checks, then import through the cancellable image owner. Store safe rasters for prompt/list/details display; nil keeps the existing fallback. Dispose cancels; attributed non-bitmap poison remains terminal |
| Group avatar file panel | Menu/direct selection completes | Cancel the previous selection and import the selected file off-main. Deliver only while the arguments owner exists; successful rasters enter the existing editor. Photo failure leaves the avatar unchanged; video extensions retain the existing video selection path. New selection and deinit cancel |
| Ordinary chat/story image paste | Native image type available and no file URL/PDF scan takes precedence | Snapshot bytes and decode bitmap or request natural helper rendering off-main. Deliver on main only if the deferred-send token remains current. A nil image is consumed without AppKit fallback |
| Remote favicon | HTTP bytes arrive | Decode bitmaps off-main; submit non-bitmaps to the attributed helper operation, including native image parsing and legacy SVG fallback. Validate bounded binary pixel replies before constructing an app image. Dispose cancels; failure publishes an uncached placeholder |
| Remote favicon | Attributed crash followed by changed presentation hints or client restart | Persist the digest of the original input bytes, independent of size, scale and SVG hints. Suppress that input; unrelated bytes can reconnect and recover |
| Peer info, saved-messages or contact-bearing admin-log transition | Received phone not cached | Await cancellable bounded formatting before rows; carry formatted strings through entry equality and copy actions |
| Contact row without preflight | View attaches | Use cache or start one weakly held formatting request; update table or embedded display/copy on main, cancel on deinit, and preserve only completed formatting when rows are copied |
| Composer rich paste | One or more imports pending | Retain ordered operations, track UTF-16 insertion/replacement ranges through observed edits, preserve later typing/caret, and dispose the observer after draining |
| Composer rich paste | Send, reset, chat/topic/reply/edit context change or owner disposal | Invalidate paste tokens and cancel queued imports; ordinary typing does not invalidate paste tokens |
| Natural PDF queued | Multiple requests or slow callback delivery | Charge queued input bytes; allow one bounded natural raster reply awaiting callback delivery before starting another, rather than reserving maximum-sized surfaces for every queued PDF |
| Payment receipt or checkout state changes | Received requested phone field available | Await bounded cancellable fast-service formatting before constructing rows; preserve masks/cache hits, raw-text failure fallback and presentation origin; replacing state disposes stale work |
| Received Markdown open | Parse or embedded PDF preparation pending | Read/preflight off-main, send native Markdown parsing to the fast service, validate bounded scalar runs/intent components and reconstruct attributes without parsing source; deduplicate data URLs, accept bounded bitmap bytes or request sandboxed natural-PDF render and retain only PNG raster bytes. Dispose on repeated open/rebind/deinit and accept a result only for the current generation/message/media before showing the existing confirmation |
| Map snapshot requested | Nonfinite/out-of-range coordinates or invalid size | Complete without starting MapKit; valid polar coordinates clamp to Mercator bounds before integer conversion, with bounded zoom shifts |
| Collectible-phone details | Resolved phone available | Await cancellable fast-service formatting before building rows; share the result across header, description and copy. Masks/cache hits remain immediate; failure uses plain text; replacing state or disposing the controller cancels pending work |
| Reset-confirmation link | Description/success phone available | Await one bounded cancellable fast-service request; reuse exact formatted output in the description and success alert, with plain-text fallback and teardown disposal |
| Update appcast loaded | Descriptions available | Convert HTML sequentially before publishing appcast; abort/disposal cancels pending import; failure uses existing plain description fallback |
| Article image picker | Single image or collage selected | Prepare image file previews sequentially off-main before media generation; documents enter the attributed helper operation. The existing media disposable cancels replacement/owner teardown; movies retain their route |
| Send preview | Initial URLs or added file URLs | Complete safe image preparation before option selection/publication; coalesce pending additions without losing URLs, retain validated rasters for draft editing, and reject stale file identities |
| Send preview | Send while added images are preparing | Hold the pending send until both file preparation and media generation finish; closing cancels both initial and additional preparation and suppresses delivery |
| Received sticker preview | WebP/bitmap decode misses | Keep gzip on the existing Lottie route; submit other bytes to natural rendering in the document service. Return safe pixels on the existing worker pool for cache encoding; nil completes with the placeholder, disposal cancels, and fatal payload identity remains terminal across static/animated previews and restart |
| Received scaled-photo thumbnail | Resource bytes become available, including secret-chat photo data | Decode bitmaps through the shared bitmap-only boundary; send other bytes through cancellable image-only natural rendering in DocumentService. Return safe images to the cache worker pool before the existing scaling/JPEG write. Nil or unreadable data completes without a cache path, disposal cancels, and attributed PDF poison remains terminal; unrelated resources can recover |
| Received wallpaper | Blur, pattern fallback or unblurred cache preparation | Decode bitmaps off-main; send other bytes through cancellable natural rendering in DocumentService. Continue cache encoding on a serial worker after the reply. Only validated bitmap bytes or encoded returned pixels may enter the light cache; repair existing vector cache files before publication. Failure completes without a cache path, disposal cancels the request, and subsequent healthy payloads recover under the existing poison policy. [document-wallpaper-import](https://github.com/TelegramMessenger/telegram-macos/tree/a6ab30fdccb9dd88a64a322d0909c1e82b7c95bc/tools/tests/document-wallpaper-import) covers all three routes, bitmap preservation, pattern routing, cancellation and failure/recovery |
| Received SVG wallpaper | Expanded XML ready for pattern render or gift metadata | Send bounded XML and optional raw pattern pixels to the guarded native operation in DocumentService. The helper alone calls NSXMLParser/NanoSVG; return a bounded raster or validated scalar slot metadata. The raw XML identity is terminal across render/metadata, size changes and restart. Disposal cancels and prevents cache writes; unrelated XML can reconnect |
| Wallpaper Apply | Original file/image or legacy pattern cache selected for cropping | Read bytes off-main, prepare bitmap or helper-rendered pixels, and return to the resource queue before crop/thumbnail/write. Nil completes without publishing a wallpaper; upstream disposal cancels the import |
| Settings account/edit rows | Account peer or edit state changes | Await mask/cache/fast-service phone formatting before building rows that use the synchronous cache-only fallback. Replacement and controller disposal cancel pending work; failures preserve plain text |
| Add Contact input | Number changes, panel closes or controller dies | Cancel prior formatting, retain the raw current input, and apply the mask/cache/service result only to that input. Deliver on main; cancel on disappearance and deinit; late results cannot overwrite newer typing |
| Natural PDF/SVG request | Helper returns native raster | Encode bounded sRGB BGRA pixels and scalar PDF metadata in a binary reply without helper IOSurface allocation. Host validates dimensions and byte count before constructing a bitmap; no document bytes enter AppKit. Vector sources (SVG and other non-PDF, non-bitmap representations) whose raster at 2× would exceed 16 Mpx (`DocumentLimits.maximumVectorPixels`, 64 MiB) are rendered at a reduced scale chosen before allocation, keeping logical size and aspect ratio; a 114-byte SVG declaring 4096×4096 now replies 4096×4096 pixels instead of 8192×8192 (`DocumentSVGBoundsTests`). Existing serialized natural delivery and poison/cancellation policy remain in force |
| Vision request | Prepare transport pixels | Preserve native RGBA/BGRA channel order when staging pixels and use a retained IOSurface-backed CGImage with the original Vision CGImage handler. Pass progress subscription explicitly; install the Vision progress handler and send helper progress events only for subscribed requests. Keep the original input image and canonical RGBA scratch context for existing poison identities; helper failure attribution, cancellation and terminal replay rejection remain unchanged. `DocumentClientTests` cover progress and cancellation |

| Assistant Markdown reply/attachment | New source or document URL | Queue one cancellable native import at a time through the fast helper, reconstruct attributes and safely prepare embedded images off-main. Cache reply and attachment results separately; retain the existing text/file placeholder while pending or failed |
| Assistant Markdown pending | Source replacement, history removal or owner deinit | Cancel superseded work and remove its token. Accept on main only for the still-active queue token; update the matching cache, bump the record version, publish and advance the queue. Caption and attachment work cannot cancel one another |
| Generic phone formatting | Auth state or phone action changes | Prepare distinct bounded phone strings sequentially through the fast helper before consuming cached formatting in rows or matching. Replacement disposes prior work; failures keep the existing plain-string fallback |
| Auth phone field | Edit, country change, detach or deinit | Cancel replacement/detached work. Apply exact helper output on main only if both code and national-number snapshots still match; weak callbacks cannot retain the view |
| Vision/passport staging storage | Valid completed reply | Recycle at most one compatible surface for subsequent input. Overwrite active pixels and clear row/tail padding before dispatch. Drop on mismatch, loss, non-pixel work or one second idle; cancelled/lost requests cannot contribute storage |
| Contact/passport/phone native reply | Bounded reply arrives | Decode and validate once on the client queue, then retain that per-request plain value until ordered asynchronous callback delivery. Malformed fields still poison the request before the next dispatch; cancellation suppresses delivery and successful phone values alone enter the bounded formatting cache |
| Settings downloaded bot icons | Resource becomes available or bot list changes | Import bytes off-main through the bitmap/document boundary, retain the safe image with its bot entry, and render rows without reopening the resource. Initial Settings rows publish before icon imports finish. Replacing the list or disposing the controller's apply subscription cancels the old imports; failures publish the existing bot-cap placeholder |
| Music artwork, including secret-chat thumbnail bytes | Complete resource available | Read through the media-store decryption reader inside bounded off-main import work. Decode bitmaps there; route other bytes through attributed natural rendering. Deliver on main only for the active owner, artwork generation and resource. Resource replacement/reset/deinit cancels the import; nil preserves absent artwork and unrelated resources can recover |
| Downloaded Dock preview | Resource becomes local | Read through the media-store reader off-main. Preserve bitmap ICNS representations; non-bitmaps use bounded native rendering at the existing preview size in DocumentService. Rows consume safe pixels and cancel on rebind/progress/deinit; no encoded bytes are reopened in the row |
| Downloaded Dock selection/restoration | New path, reset or import completion | Cancel the previous import and increment generation. A duplicate pending path is coalesced; reset clears the icon and suppresses late results. Only the current generation can install/persist a safe image. Failure keeps the existing icon and permits a later selection to recover |
| Sized image and favicon rendering | Attributed crash, size change or consumer change | Use original document bytes for terminal crash identity, shared with natural rendering. Restart, preview size and switching between favicon/artwork/preview/selected icon cannot replay the culprit. Unrelated inputs remain usable. `DocumentClientTests` covers the shared identity |
| Natural PDF/SVG binary reply | Render, validate and reconstruct | Render directly into the bounded reply pixel region. Validate framing, metadata and exact byte count before creating the host image. The image provider retains immutable reply storage until release, so callbacks can release their Data without invalidating pixels; no extra pixel slice is allocated |

Invariants: transport/copying/parsing remains off app main; helper HTML import alone uses helper main; no attributed archives, framework observations, parsed contact objects or attachment decoders cross the boundary. Attachment reconstruction exposes unchanged bounded regular-file bytes for upload and separately validated raw preview pixels. Sender paint/crop and still/animated rendering do not reopen those originals through the general image importer. Unavailable vector previews preserve the original file with a placeholder. Received-Markdown reconstruction accepts only bounded scalar strings, ranges, flags and presentation components. Pixel staging overwrites all active pixels with copy blending and explicitly clears padding/tail bytes before dispatch, preserving the prior poison identity without an extra full-image clear. PDF invalid-page rejection cannot suppress a valid page, while attributed PDF and rich-text crashes remain terminal across request variants. Rich imports use the fast helper, independently of Vision/passport work. Persistence I/O failure retains process-local poison but cannot promise recovery after restart. Tests cover client lifecycle, parser parity, native fields, phone preflight, paste/updater callers, target wiring and the driver-only signed lab.

## docs-p2 strict external text import

The docs-p2 callers use the existing fast document service and its canonical text-payload crash identity. The legacy attachment-preserving operations remain available for historical tests; production rich paste and native Markdown document import select the strict profile.

| State / event | Transition and invariant | Coverage |
|---|---|---|
| Rich paste or rich-text drop | Snapshot clipboard bytes and optional bounded plain fallback; import asynchronously. An empty/failed import with no nonempty fallback completes without emitting an insertion, preserving the selected draft and selection. Strip attachments and unsafe link schemes inside the helper. Validate the strict profile again before rebuilding AppKit attributes. No native fallback may import the original RTF/RTFD. | `DocumentSanitizedTextTests`; extracted `RichPasteFailureTests`; `docs-p2-lab/tests/test_routes.py` |
| Rich paste pending / typing, second paste, send or owner teardown | The paste coordinator transforms pending selections with edits, preserves paste order and cancels invalidated actions. Completion removes its observer and disposables. | `docs-p2-lab/callers.py`: `PasteOrderTests` |
| Received Markdown open / replacement or failure | Increment generation and dispose the previous import. On macOS 12+, send original bytes to helper preflight, formula/fence preparation and native parsing. Accept only the same message/media/generation; failure keeps the file placeholder. Older systems use the bounded inline Markdown helper and generated bitmap preview, never the original Quick Look URL. | `DocumentExternalPreviewTests`; `docs-p2-lab/callers.py`: `MarkdownOpenTests` |
| Assistant Markdown source changes | Separate reply and attachment keys; one active import, at most 64 queued. Cancel superseded work, accept only its current token, and retain failed results as placeholders. | `docs-p2-lab/callers.py`: `AssistantMarkdownTests` |
| Explicit SVG clipboard import / native SVG favicon fallback | Request document-service pixels; cancellation suppresses delivery. Encode or display returned pixels without reopening SVG bytes in the app. | `docs-p2-lab/callers.py`: `SVGPasteTests`; `docs-p2-lab/tests/test_routes.py` |
| Strict service crash / replay / healthy request | Attribute the active source bytes, persist terminal failure across strict and legacy text formats, return the placeholder, and reconnect for unrelated bytes. | `DocumentPoisonRecoveryTests.testStrictCrashIsTerminalAcrossFormatsAndHealthyInputRecovers`; signed `docs-p2-lab` |
| Story reply submitted while paste is pending | Invalidate document-paste revision before capturing the submitted draft token. A late paste cannot change that draft or prevent successful send from clearing it. | `docs-p2-lab/tests/test_round2.py`; extracted paste lifecycle tests |
| Inline assistant reply / streaming update | Retain a bounded plain placeholder, keep one active import per owner and pending record ids referencing the current source cache. Replace superseded work; after success or failure advance the queue. Accept only the current record/source/arriving token. Remove active and pending work on record removal; cancel on teardown. | `docs-p2-lab/callers.py`: `InlineMarkdownTests` |
| SVG/RTF/RTFD/Markdown file preview or staged thumbnail | Route by extension or known MIME before generic image/Quick Look paths. Read bounded regular-file bytes off-main without following the final symlink; directory RTFD transfers only TXT.rtf. Receive sanitized text or pixels and expose only generated PNG/placeholder files to Quick Look. SVG uses the bounded `boundedImage` native route: the helper fits the image into the requested pixel box (Quick Look 2048×2048, staged thumbnails their own box, at most 2048 per side) at no more than 2× density, so the PNG never exceeds 2048 pixels on its longest side; the original bytes share the natural/sized/favicon poison identity. Replacement, dismissal and teardown cancel requests; stale completions delete their temporary output. | `DocumentExternalPreviewTests`; `DocumentSVGBoundsTests`; `docs-p2-lab/tests/test_round2.py` |
| SVG wallpaper render / gift metadata / prepared vector | Request asynchronous helper rendering or validated scalar metadata. Inflate gzip in the helper. Cancellation suppresses cache publication. Original payload identity is shared across wallpaper, natural, sized and favicon operations, including after restart. | `DocumentExternalPreviewTests` |
| Named peer values in localized Markdown | Parse the trusted template before inserting bounded peer/title/invite strings as literal attributed text. External Markdown cannot introduce parser callbacks or override template links. | `docs-p2-lab/callers.py`: `MarkdownTemplateTests` |
| Inline import / all 16 admission slots occupied | Wait in a separate bounded queue (256 requests, 16 MiB). Release capacity before callbacks, admit waiting work in order, and remove cancelled waiters without dispatch. Ordinary saturation does not become a failed formatting cache entry. | `DocumentClientTests` |
| Assistant command or forward / source ready | Commands import on their existing worker and refuse service waits on main. Forwarding prepares all assistant bodies sequentially before any send; failure produces no sendable plan and disposal cancels the current import. Continue UI-owned forwarding setup on main after preparation. | `docs-p2-lab/callers.py`: `AgentMarkdownTests` |
| Assistant preview / pending or replaced text | Publish bounded literal text immediately; the contents owner shares the cancellable inline import cache and republishes the sanitized preview only for the current source token. | `docs-p2-lab/tests/test_round3.py`; inline ownership tests |
| Received Markdown formula / preparation | Parse and render with SwiftMath inside DocumentServer under the original document crash identity. Return bounded validated pixels plus font/ascent/descent metrics. Store a registered custom media value; inline and block layout tint its alpha pixels and scale its metrics using the current reader style, without parsing LaTeX again. Invalid raster data falls back to literal text. | extracted `FormulaMediaTests`; signed formula presentation gate |
| Full text Quick Look preview / sanitized text received | Paginate the complete bounded attributed payload into a locally generated PDF. Reject overflow instead of truncating; thumbnails retain their fixed raster. Existing generation and cancellation guards govern temporary files. | `DocumentNightThreeTests`; signed pagination smoke gate |
| SVG preview / wallpaper raster | Ordinary documents use native helper pixels with original aspect ratio and colours. Wallpaper requests carry the host display scale explicitly, independent of helper display state; original-byte poison identity is unchanged across scale variants. | `DocumentNightThreeTests`; favicon poison tests and signed SVG gates |

| Assistant Lockdown reply / preview / policy change | Preserve original source bytes. Both render and preview use the same source/streaming/localized-policy cache key; a policy change replaces pending work. The helper applies bounded image/site-label preprocessing inside the request watchdog, then returns scalar text without links or page promotion. A successful callback republishes once; rerender and preview reuse it. Failure retains the bounded literal placeholder. Original-byte poison survives policy, streaming and service restart changes. | Extracted `InlineMarkdownTests.testLockdownPublishRendersMessageAndPreviewWithoutResubmission`, `testLockdownMainCallerSubmitsBracketStormWithoutPreprocessing`; `DocumentPoisonRecoveryTests.testLockdownCrashIsTerminalAcrossPolicyAndStreamingChangesAndRestart` |
| Assistant task/automation Markdown row / creation | Publish bounded literal text and start a cancellable strict inline import. Successful current-row callbacks rebuild scalar attributes on main and invalidate row geometry; failure retains the placeholder. Row teardown cancels and weak callbacks cannot update a replacement. Prepared layouts bypass the generic Markdown parser entirely. | Extracted `MarkdownRowTests`; `docs-p2-lab/tests/test_round4.py` |
| Assistant display entities / service reply | Reapply the existing LocalAgent security-link policy before installing scalar link entities. Login, proxy, Passport, wallet and security-setting links remain title-only; translated peer navigation and ordinary web links retain their existing handling. | Extracted filter handoff test; `AIAssistantMarkdownTests.testDocumentServiceEntitiesKeepExistingDisplaySecurityPolicy` |
| Signed lab / bundle assembly | Place SwiftMath resources under helper `Contents/Resources`, remove stale root-level copies, sign and verify the bundles, then require the packaged resource probe and same-run runtime budgets. Resource lookup checks the packaged location before SwiftPM's build fallback. The proxy forwards the optional Lockdown importer and completes with nil if unavailable. Source audit failures retain a failing exit status while allowing runtime budgets to be collected; either gate fails the run. | Unsigned packaged helper probe; extracted `LabProxyTests`; `SignedRunnerTests` and budget regressions |

Received Markdown keeps inline HTML runs as before. Block HTML runs (intent bit 0x200) are converted in the helper to plain text: tags are stripped, entities decoded and whitespace collapsed, block tags (`p`, `div`, `summary`, `tr`, `li`, `br`, …) start new paragraphs, table cells are joined with spaces and `pre` becomes a code block, while comments, `img`, `script` and `style` (with their content) are dropped. Each block gets a fresh paragraph identity nested under the run's containers, within the validator's identity, node and run limits, so no run keeps an inline intent above 0x1ff. Scanning is linear (`DocumentMarkdownFidelityTests`).

Strict text input is bounded to 2 MiB, 400,000 UTF-16 units and 20,000 runs. Plain clipboard fallbacks use UTF-16 limits, including combining sequences. Links allow only HTTP, HTTPS and TG; Markdown image attributes and RTFD attachments do not cross this boundary. Prepared formula pixels have a 16 MiB aggregate budget. This table does not claim that every SVG or custom Markdown parser is isolated.
