# Dictator state machines

Every explicit state type (an enum) and implicit one (flags, optional fields, files on disk) in Dictator, with
its states, invariants and transitions, and the invalid states or transitions the code can actually reach.

Conventions:
- **Guarded by** names the lock, queue or thread every write happens on.
- Transition rows are `from → to | trigger | where`.
- A **bug** row is confirmed: a test fails without its fix. An **open** row has a trace but no fix yet.

## Inventory

| Machine | Kind | State type |
|---|---|---|
| VM lifecycle | explicit | `HarnessPhase` (Harness.swift) |
| Agent update | explicit + marker file | `AgentUpdateStep` (AgentUpdates.swift) |
| Image download | explicit | `ImageStore.Stage` |
| Setup card | explicit | `SetupProgress.State`, `SetupProgress.Step` |
| Plugin install | explicit | `PluginInstallProgress.Stage` |
| Live turn | explicit | `LiveTurns.State` |
| Pending request | implicit | `PendingRequests` entries |
| Background task | explicit, persisted | `BackgroundTasks.Status` |
| Chat goal | explicit, persisted | `ChatGoals.Status` |
| Mission | explicit, persisted | `Missions.Status` |
| Chat loop | implicit, persisted | `ChatLoops` |
| Automation | implicit, persisted | `Automations` |
| Chat timer | implicit, persisted | `ChatTimers` |
| App hook run | implicit | `AppHooks` |
| Agent link, group turn | implicit | `AgentLink`, `GroupTurns` |
| Broker request, outbox | implicit | `ActionBroker`, `BackgroundTasks` outbox |
| App update | explicit | `HarnessAppUpdates.State` |
| CLI sign-in | explicit | `CLISignIn.State` |
| MCP server | implicit | `MacMCP`, `MCPRemote` |
| Token renewal | implicit | `ChatGPTAccount`, `GoogleAccount` |
| Dictation session | explicit | `DictationSession.Phase` |
| Dictation gesture | explicit | `DictationGesture.State` |
| Dictation job, microphone, paster, indicator | explicit + implicit | `DictationSession.Phase` (job), `DictationAudio`, `DictationPaster`, `DictationIndicatorPhase` |
| Desktop pointer gate | implicit | `DesktopPointerGate` |
| Settings window | implicit | `SettingsWindow.section`, `computerTab` |
| Claude Code job | implicit | `ClaudeCode.Job` |
| Settings file | implicit, persisted | `HarnessConfig` in `config.json` |
| Permission files | implicit, persisted | `TelegramPermissions`, `MacPermissions` |
| Phone call | implicit, persisted | `PhoneCallRecord.status`, `PhoneCalls.active`, `PhoneCalls.placing` |
| Pairing | implicit + Keychain | `pairingRequested`, `paired` + `pairingSeal`, `PairingKeyStore` |
| Remote control bot | explicit + Keychain + file | `TelegramBotMachine.State` (TelegramBot/TelegramBotRules.swift), `TelegramBotPairing`, `TelegramBotReplyStream.Phase` |
| Duck render host | implicit | `DuckRenderHost` connections, `engine`, `releaseTimer` (DuckRender/DuckRenderHost.swift) |
| Bot Mini App | implicit + Telegram + file | `Integrations.declined`, `TelegramBotRunner.conflictExplained`, the owner chat's menu button and the bot's webhook at Telegram (TelegramBot/TelegramBotMiniApp.swift, Tools/MiniAppTools.swift) |

## VM lifecycle (`HarnessPhase`)

`HarnessPhase` (Harness.swift:4): notProvisioned, stopped, provisioning, installingPlugin, starting, ready, failed.
`idlePhase` is `stopped` or `notProvisioned`.

Guarded by `stateLock`, inside `setPhase` (Harness.swift). Writers: main (VZ callbacks, HarnessController), the boot
waiter and `watchTick` (background), `credentialsDidChange` (client threads), `removeVM`. Never read `phase` while
holding `stateLock`: it takes the lock itself.

Invariants:
- `.starting`/`.ready` ⇒ `machine` is the agent VM; `.stopped`/`.failed` ⇒ `machine == nil`. A failure that stops the VM keeps `.failed` after the stop (`stopFailure`). A VM whose
  `start()` throws is never left in `machine`.
- `.provisioning`/`.installingPlugin` ⇒ a provisioning or maintenance VM, or the gap between two steps.
- One VM-changing operation at a time: boot, provision, plugin install, storage move, agent update, VM removal.
  A stop requested through `Harness.stop()` ends the start it interrupts. Nothing starts the agent while its disk is
  being moved, or while an agent update makes its restore point.

| From | To | Trigger | Where |
|---|---|---|---|
| idle | provisioning | `provision` | Harness+Lifecycle.swift `provision` |
| provisioning | idle / failed | provisioning VM stops; retried up to `provisionAttempts` | `provision` `onStop` |
| idle | installingPlugin | `install(plugin:)`, `install(together:)`, disk plugins in `run()` | Harness+Lifecycle.swift |
| installingPlugin | idle / failed | maintenance VM stops with or without an outcome | `install(plugin:)` completion |
| idle | starting | `boot` | Harness+Lifecycle.swift `boot` |
| starting | ready | first healthy probe, still the current link | boot waiter |
| starting | starting / failed (VM stopped) | boot timeout: restart, then give up after `bootTimeoutRestarts` | `bootTimedOut` |
| ready | starting | disk error, kernel panic, unresponsive agent, credentials changed | `watchTick`, `credentialsDidChange` (L3) |
| starting | ready | probe recovered | `watchTick` |
| any | idle / failed | agent VM `onStop`; failed when it stopped with an error or a `stopFailure` | `boot` `onStop`, `phaseAfterStop` |
| any | failed | storage problem | `run`, `provision`, Harness+Storage.swift |
| any | idle | `removeVM`, drive came back | Harness+Storage.swift |

Related implicit state:
- **VM handles**: `machine` (no lock, L9), `currentMachine`, `currentLink`, `currentProxy` (under `stateLock`).
  `isCurrent(link)` is the generation check background loops use.
- **Controller run control** (main actor, HarnessController.swift): `restartAfterStop`, `stopWaiters`, `bootRetry`,
  `quitting`. `stopWaiters` is drained by `start()`/`provision` completions, not by `installPlugin`'s, so a quit during
  a manual plugin install waits its full 30 s.
- **Exclusivity flags**: `storageMoving`, `updateRunning` (under `stateLock`), checked only on entry to
  `run`/`provision` (L2).
- **Boot marker** (`runningMarker`): absent / `booting N kept|clean` / `ready`; `recovery()` reads it as none,
  keepDisk or cleanSnapshot at the next boot.

## Agent update (`AgentUpdateStep`)

`AgentUpdateStep` (AgentUpdates.swift), `updateRunning` (`stateLock`), the `agent-update-in-progress` marker and
`disk-before-update`. Steps: stop the VM → restore point (APFS clone of `disk`) → boot → install → verify → done, or
roll back from the restore point. `run()` calls `recoverInterruptedUpdate()` when the marker survives a crash, and
skips it while `updateRunning`. While the step is `.restorePoint` only the update itself starts the agent
(`HarnessController.holdsVM`).

## Image download (`ImageStore.Stage`)

`ImageStore.Stage` (ImageStore.swift:10): cached, downloading, extracting. A progress report, not a stored state: one
`prepare` call emits downloading → extracting, or nothing when the image is cached. A partial download resumes
(206 accepted); a rebuild keeps `disk-before-reset.raw` until the new disk is in place.

## Setup card (`SetupProgress`)

`SetupProgress.State`/`Step` (SetupProgress.swift). Per step: pending → active → done / failed / skipped; on top,
`failure` and `finishedAt`. Guarded by `stateLock` through `updateSetup`/`setPhase`.

| From | To | Trigger | Where |
|---|---|---|---|
| — | steps pending | `provision` (a retry rebuilds it) | Harness+Lifecycle.swift |
| pending | active / done / skipped | guest log lines, `begin`/`finish`/`skip` | SetupProgress.swift, Harness.swift `updateSetup` |
| any | failed | phase `.failed` while the card isn't finished | Harness.swift `setPhase` → `failSetup` |
| start active | complete | phase `.ready` | Harness.swift `setPhase` |
| failed | complete | phase `.ready` (the agent came up after all) | `setPhase` → `recover` + `complete` |
| failed (at Start) | start active | Try Again on a provisioned, current VM | `resumeSetup`, `HarnessController.retrySetup` |

Invariant: the card shows failed only while setup has actually failed. "Set Up VM" without start still creeps toward 99 %
until the user presses Start (open, cosmetic).

## Plugin install (`PluginInstallProgress.Stage`)

Stages (PluginInstallProgress.swift): waiting / stopping → preparing → booting → network / installing / env / pip /
model / service → restarting → done / failed / cancelled. The last three absorb every later event (`apply`).
Held in `Harness.pluginInstallValue` with `pluginInstallCancelled`, under `stateLock`. One record at a time: a
`beginPluginInstall` for another plugin replaces it.

Related: `PluginStore` (`plugins.json`, written on main), `defaultPluginFailures` (3 strikes skip a signature for an
hour, then for good), `defaultBatchFailed`, `pendingDiskPlugins`. Weak spots: L1, L7, L9.

## Live turn (`LiveTurns.State`)

`LiveTurns.State` (LiveTurns.swift:4): running (initial), queued, done, failed, stopped, saved; `Delivery`: unset,
stream, attach, message, none. Guarded by `lock` (NSCondition) for every field and `writeLock` to order stream writes.

Invariants: once `final` is set the state never changes and `emit` does nothing; a second `finish` is ignored.

| From | To | Trigger | Where |
|---|---|---|---|
| running ↔ queued | | emit `queued` / `started` | `emit` |
| running / queued | done / failed / stopped / saved | `finish` | ClientServer.swift turn end |
| delivery none | message | `markPosted` | ClientServer.swift |
| final | compacted / dropped | 15 min / 24 h | `prune` |

A reattach sends the stored events newer than the client's count (each event keeps the sequence number of its latest
emission). Weak spot: T6 (attach between `finish` and `markPosted`).

## Pending request (`PendingRequests`)

Implicit: `entries`, `live`, `replaying`, `attempts`, `retryAt`, all under `lock`. ClientServer saves an entry for
every turn while it runs, for crash safety.

States: answering (in `live`), free, replaying, postponed, spent.

| From | To | Trigger | Where |
|---|---|---|---|
| — | answering | turn starts (`add(answering:)`) | ClientServer.swift |
| answering | free | turn interrupted (`release`, noting the link it was cut off on) | ClientServer.swift |
| answering | — | turn ends (`remove`) | ClientServer.swift |
| free | replaying | `claim` (boot, watch tick, reconnect) | PendingRequests.swift |
| replaying | postponed | agent not ready (`postpone`, `retryAt`) | PendingRequests.swift |
| replaying | — | answered (`onAnswered`) or dropped (`onDropped`) | PendingRequests.run |
| spent | — | `takeStale` posts a resend note | PendingRequests.swift |

Invariant: an answering or replaying entry is never claimed (`isFree`). Weak spots: T2, T3.

## Agent link per chat key (`AgentLink`)

Implicit: `ChatLocks`, `activeTurns`, `running`, `stopped`, `stopEpochs`, `agentAlive`, `suspendedForRestart`,
`probeWanted`, under `link.lock` and the ChatLocks lock. Stop stops the running turn and every turn already queued for
that chat (`stopEpochs`); readiness changes only through the watchdog's probes and the turn's own failures. States per key: idle → queued (in ChatLocks) → preparing → sending → after-send, plus
stop-requested. One `deliver` per key at a time (ChatLocks); `runDetached` is outside ChatLocks. The stop flag is
read before sending and cleared when the turn leaves. `ready = healthy && !suspendedForRestart` (L3). Weak spots: T5,
T7.

## Group turn (`GroupTurns`)

ClientServer+GroupTurn.swift. Per member: queued → begun / stopped; per group turn: halted. Guarded by `lock`.
A group Stop uses `busyKeys` (preparing plus running); a member still waiting in ChatLocks is stopped only at its
first output line.

## Question between agents (`CustomAgents.ask`)

TaskTools.swift `answer` and CustomAgents.swift `ask`. One question: asked → answered, failed, stopped with its asker,
or stopped at its deadline (`askTimeout`, 5 minutes, shorter than the bridge's own 320 s so the asker hears why).
State: `TaskToolHandler.chains` (session of the question → ids of the agents on the way to it, under the handler's
lock) and `CustomAgents.asked` (asking session → sessions it is waiting for, under the agents' lock).

One question (`AskDeadline`, its own lock): waiting (placed, its turn not begun) → running (`begin`, called by
`AgentLink` once the turn holds its chat) → answered, expired or stopped (`finish` reads which). `expire` and `stop`
close it once and say what they found: `.running` (cancel the session's turn), `.waiting` (nothing to cancel; `begin`
then refuses, so the turn is never sent) or `.tooLate` (already closed or finished; nothing is cancelled, because the
turn now in that session is someone else's).

Invariants: the session is chosen once, in `answer`, and the question runs in exactly the key its chain is recorded
under; a chain entry and an `asked` entry live only while `ask` is on the stack; a Stop of the asker (`/v1/cancel`, a
group cancel, `BackgroundTasks.stop`) closes every question in `asked` below it, depth first, and so does the deadline
of a question for the questions its agent asked; both go down only through questions that were running, since a
question still waiting has no turn and the questions recorded under its session belong to the turn in front of it; a
Stop is also remembered per session for `stopMemory` (60 s) and compared with the time the tool call arrived, so a
question placed just before the Stop and registered just after it is refused before anything is shown; a late answer
that arrives with the deadline is kept; at most `maximumOpenAsks` questions wait at once (checked under the lock that
records the chain, so questions arriving together can't pass it together), three levels deep.

A caller Dictator can't name (several sessions, no matching step) is held to the deepest open chain for the depth
limit, or, when it names itself in `from`, to the chain that ends with it; never to all chains together. A name that
ends no open chain starts a chain of its own but counts as deep as the deepest open one, so naming an agent can't make
the caller shallower than naming nobody. It may not ask an agent that is in any open chain, since that could be a
loop. The name in `from` is used for the wording of the question only; the sender shown in Telegram is the agent the
calling session belongs to, and a caller without a known session shows nothing.

**Tool step** (AgentLink.swift `toolStarts`, under `link.lock`): open (a `running` progress event, by call id) →
claimed (a tool request matched it, `ToolCallScope`) → ended (a `completed` event, or the turn ends). A request takes
the best open step that no other request claimed: an exact tool name before a label that contains it before a step
that names no tool; among equals, a step that began in the last `toolCallInFlight` (5 s) and is unclaimed goes first,
oldest first (calls arrive in the order their steps began), and otherwise the newest. A step that names the tool is
one call and is claimed; a step that names none may stand for several and is not. The request of the only running
chat claims its step too, and when the request arrives before its step, the claim waits for the step
(`awaitedClaims`, at most `awaitedClaimLifetime`, dropped when the request ends), so a chat that starts later can't
have its call taken for that open one.

**One request, one chat** (`ToolCallScope`): the chat a request was placed in is kept for every later lookup of that
request, also after that chat's turn ended, and a request nobody could place (no step within the wait) keeps that
answer and is not placed by a step that arrives later. A step more than `toolBatchWindow` older than its chat's
newest one is passed over: the model takes a new step only after the last one's calls returned, so its end was
missed.

## Action broker and outbox

**Broker request** (ActionBroker.swift, under `condition`): queued → taken by Telegram (`next`) → completed, timed out
(30 s) or app stopped (no poll for 40 s). A `complete` for a request that already timed out is answered 404 and
nothing records that the action ran.

**Waiting for Telegram** (`awaitReconnectLocked`, `reconnectDeadline`, under `condition`): connected → gone (no poll
for `connectionGrace`) → waited for → given up → connected again (any poll clears `reconnectDeadline`). The first call
after Telegram went away waits `reconnectWait` (90 s) and sets the deadline; calls that arrive meanwhile wait for the
same deadline; once it passed, a call waits `laterReconnectWait` (5 s) only, and so does the first call when the last
poll is older than `restartWindow` (5 minutes), because no restart takes that long. `waitForReconnect` (files and
widgets) uses the same deadline and also waits for a Telegram that has not connected yet.

**Outbox** (BackgroundTasks.swift `drainOutbox`, under `condition`): queued → delivering → delivered, or dropped after
12 refusals while connected (an exchange between agents after the first: nobody waits for it, and the reports behind
it do). A message Telegram took and then polled again after (`.unconfirmed`, `takenAt` vs
`lastPoll`) counts as delivered even without its answer: Telegram's loop takes, handles, answers, then polls. For a take
with no poll since, the broker waits past the deadline until Telegram polls (delivered) or drops (`.appStopped`: it quit
or crashed, most likely before posting). Those and a message it never took are not refusals and are retried every
5–30 s.

## Background task (`BackgroundTasks.Status`)

`Status` (BackgroundTasks.swift:4): running, finished, failed, stopped. Guarded by `condition` (also `outbox`,
`interrupted`, `wakeDepth`, `delivering`). `nextId` is a persisted counter that only goes up.

Invariants: a finished, failed or stopped task never runs again (`stop`, the end of `run` and `resumeInterrupted`
re-check `.running` under the lock); running tasks are never pruned; `interrupted` holds only running tasks; only the
current attempt (`attempts`) of a task can park or finish it.

| From | To | Trigger | Where |
|---|---|---|---|
| — | running | `start` | BackgroundTasks.swift `start` |
| running | stopped | `stop` | `stop` |
| running | finished / failed | the run ends | end of `run` |
| running | running (next attempt) | `resumeInterrupted` after a restart, up to 3 | `resumeInterrupted` |
| running | failed | a 4th interruption | `resumeInterrupted` |
| running | interrupted | load after a crash, `prepareForRestart`, a run cut off by a restart or a dead agent | load, `prepareForRestart`, end of `run` |
| interrupted | running (next attempt) | the next boot, or the watchdog's first good probe | `resumeInterrupted` |
| finished / failed / stopped | (new task) | `retry` (a delegated job keeps its agent, wake and asker) | `retry` |
| — | running (external) | an owner command from a guest mention starts | `track` |
| running (external) | finished / failed | its bot turn ends | `finishTracked` |
| running (external) | stopped | Stop in the list: the bot turn is cancelled and the group message says “Stopped by the owner.” | `stop` → the stored stopper |
| running (external) | (removed) | the command starts a background task from its own session: that task takes its row | `start` |
| running (external) | failed | load after a restart (never resumed) | load |

A job started from inside a job (`chat` is a run key) reports to the session the first job reports to, one level
deeper, and remembers who passed it on (`relay`); a job that has ended starts nothing. `wakeDepth` holds one level per
wake in progress, so a wake that ends doesn't reset the level of another still running in that session.

External tasks (`external`, `source`): an owner command from a guest mention is listed like any task (title from the request,
`source` = the chat's title, `chat` = the chat's id in the Telegram tools' form, its tool steps in the transcript, its answer as
the result, the duration from `seconds`). Dictator doesn't run it (no `run`, no delivery, no resume); the bot turn does, and the
runner reports back through `trackCommand`, `commandProgress` and `finishTracked`. Stop calls the stopper the runner left
(memory only); `retry` refuses; Clear (`remove`) works once it has ended. If the command starts a background task, the new
task replaces the external row, so the list shows one row for the work.

Weak spot: J5.

## Chat goal (`ChatGoals.Status`)

`Status` (ChatGoals.swift:124): active, paused, achieved, impossible, exhausted, stopped, failed. Guarded by `lock`;
`working`/`again` keep one worker per chat. Finished goals move to `finished` and never start again.

| From | To | Trigger | Where |
|---|---|---|---|
| — | active | `/goal` (`set`, replaces the chat's goal) | `set` |
| active | paused | Lockdown, retries spent, user pause | `pause` |
| paused | active | `resume`, a user message | `resume`, `userMessage` |
| active | achieved / impossible | the judge's verdict | `judge` → `finish` |
| active | exhausted | out of turns or time | `step`, `waitForBackground` |
| active | failed | a turn error that clears | `handle` |
| active / paused | stopped | `/goal clear`, Stop | `clear`, `handle(.stop)` |

Invariant: a step's verdict, continuation, pause, retry and failure apply only to the goal it judged (each step carries
the goal's id).

## Mission (`Missions.Status`)

`Status` (Missions.swift:4): active, waiting, needs_user, done, cancelled. Guarded by `lock` plus a `busy` set (one
wake per mission). `update` can set any status (no transition rules); closing a mission clears its follow-ups.
Contact follow-up: due → cleared and counted (wake succeeded) or due again in 30 min (wake failed). Deadline:
passed → noted (`deadlineNoted`, only if the deadline is still the one that woke it) or retried in 30 min
(`deadlineRetryAt`). After `maximumFailedWakes` (3) failed wakes in a row, follow-ups pause (cleared, the deadline marked
handled) until the agent sets one again, which also restarts the count.

## Chat loop, automation, chat timer, app hook

None has a status type; the state is the stored item plus in-memory maps, each under its store's `lock`.

- **Chat loop** (ChatLoops.swift): due → running (`tick`, `running[id]`) → rescheduled (`perform`), or removed on a
  stop decision, the 7-day expiry, 3 failures in a row or two runs without `loop_next`. `remove` deletes the item but
  doesn't cancel its run.
- **Automation** (Automations.swift): due → busy (`tick`) → next run set (`perform`); a one-off is removed after it
  runs, or retried in 5 min up to 3 runs; paused ↔ active. A reschedule made mid-run is kept.
- **Chat timer** (ChatTimers.swift, lock plus a serial queue): pending → delivered (`ring`), or retried every 5 s and
  handed to the outbox after 60 s; pending → cancelled (`cancel`).
- **App hook batch** (AppHooks.swift, lock plus `inFlight`): open → in flight (`flush`) → done, retried with backoff
  and dropped after 5 tries, or waits 30 s while Telegram or the agent is down. One run per hook and chat.

Invariant for all five (and custom agents): work in flight belongs to the item it started for: ids come from `IdCounter`
(`<store>.last-id`) and are never reused. Open: an app hook batch already queued from a chat that `update(chats:)`
later removed still runs (`flush` doesn't re-check `applies(to:)`).

## App update (`HarnessAppUpdates.State`)

`State` (Updates/AppUpdates.swift:220): idle, available, verifying, ready, installing, failed. Each field under
`lock`. Most writers read a precondition and write later; `archive` ends with a compare-and-set
(`set(_:ifVerifying:)`), so a check overtaken by a newer offer doesn't publish. A build that failed to install twice
(the persisted count) is never offered or installed again on its own.

| From | To | Trigger | Where |
|---|---|---|---|
| idle / available / failed | available | appcast with a newer build | `appcast` |
| available | idle | empty appcast | `appcast` |
| available | failed | download failed | `progress` |
| matching build | verifying | Telegram hands over the archive | `archive` |
| verifying | ready / failed | signature, unzip, codesign | `archive` |
| idle | ready / failed | relaunch finds a staged app | `restoreReady` |
| ready | installing | `markInstalling` | `markInstalling` |
| ready / installing | failed | the swap failed | `installFailed` |

Weak spot: A8.

## CLI sign-in (`CLISignIn.State`)

`State` (CLISignIn.swift:168): installing, starting, waiting, finishing, connected, failed, cancelled. Guarded by
`lock`; after `cancel()` every state but `.cancelled` is ignored. starting → installing → waiting (code shown) →
finishing (token saved, account read) → connected; any → failed; before `.finishing` → cancelled. `cancel()` works
only before `.finishing`; from `.finishing` on the sign-in completes, and a login that ends after a cancel is signed
out again. Invariant: a cancelled sign-in saves nothing; the UI shows an account signed out only after its logout
worked.

## MCP servers

Implicit (MacMCP.swift): `clients`, `startFailures` (15 s doubling to 600 s, cleared on success), `signingIn`,
`lastChallenge`, `refreshedAt`/`refreshFailedAt`, under `lock`, plus a refresh lock per server. Tokens live in
`MCPTokenStore` (MCPRemote.swift) with an `unsaved` overlay for failed Keychain writes. Two concurrent starts: the
loser stops itself. Only `invalid_grant`, `invalid_client` and `unauthorized_client` sign out, and only if the refresh
token is unchanged.

Invariants:
- Tokens belong to a server's id and address; a new address drops them.
- A started client is stored only if the server's generation (per-id counter plus a global epoch, bumped by `save`,
  `remove`, `stopAll`, `shutdown`) is unchanged since its start began.
- A 401 renews or signs out only the token that was refused.

A token that couldn't be saved is written with the next successful save of any server.

## Token renewal (ChatGPT, Google)

Implicit: the stored credentials and `renewalFailedAt`. One renewal per account (`renewing` lock); a renewal's result
is written back only if the refresh token is unchanged; 60 s backoff after a failure, with or without a usable token.

## Claude Code job

Implicit (ClaudeCode.swift): `Job.finished`, `error`, `process`, under `condition`; 3 h limit. The folder check
is repeated under the lock. A job stopped by the user or the 3 h limit reports `stopped`.

## Dictation

Every machine below is in Sources/HarnessCore/Dictation unless noted. The microphone is never stopped or rebuilt under a recording: such changes wait for the session to end.

**Capture** (`DictationSession.Phase`, DictationSession.swift:125): nil / armed / recording / finishing. Guarded by
the driver's serial queue (`dispatchPrecondition`); readers elsewhere use `queue.sync`.

| From | To | Trigger | Where |
|---|---|---|---|
| nil | armed | gesture `.start` / `.menuStart` | `begin` |
| armed | recording | intent timer, `.menuStart`, a warm finish ≥ 300 ms | DictationSession.swift |
| armed | nil | short finish, discard, cancel, audio failed | `finish`, `cancel`, `audioFailed` |
| recording | finishing | finish with the mic open | `finish` |
| recording | nil | finish without audio, cancel, audio failed | `finish`, `cancel`, `audioFailed` |
| finishing | nil | `.captured` (tail plus an expiry timer) | `captured` |

Gestures during finishing are deferred and replayed. Invariants: one capture at a time; a cancelled capture never
makes a job, even one cancelled during its release tail; late transcripts are filtered. Weak spots: D3, D4.

**Job** (`DictationSession.Phase`, :148): transcribing → ready → inserting → removed, in order (`flushInserts`);
transcribing → removed on discard or failure; transcribing → transcribing on a retry to Whisper. Each paste calls its
completion once.

**Gesture** (`DictationGesture.State`, DictationGesture.swift:80), on the event tap's serial queue: idle → recording
(`.start`) → idle (`.finish`) or locked (double tap) → dirty (`.finish`); any → dirty with `.cancel` on `tapDisabled`;
dirty → idle; `suspend` → idle; the stale-key poll → idle (a locked gesture stays locked).

**Microphone** (DictationAudio.swift, mic queue): `wanted`, `engine`, `restartPending`/`restartGeneration`,
`failures`, `gaveUp`. Gives up after 20 failures while capturing; `rebuild` and a 1 s settle reset the count. Weak
spots: D4, D5.

**Controller** (Sources/AgentHarnessApp/Dictation/DictationController.swift, main actor): `isRecording`,
`micWarm`/`micCold`/`micRetryAt`, `rebuildPending`, `tapsRunning`/`tapsLive`. `applyMicrophone` follows settings and
readiness.

**Paster** (Sources/AgentHarnessApp/Dictation/DictationPaster.swift, its own queue): `restore{generation, original,
lastChangeCount}`, `prepared`, `live[session]`. Back-to-back pastes keep the user's original clipboard; a clipboard the
user changed is not restored; quit flushes the restore.

**Indicator** (`DictationIndicatorPhase`, `jobs`, `capturing`; main): weak spot D1.

**Speech assets** (`DictationAssets.State`, actor): acquiring(refs, task, generation) → reserved(refs) →
releasing(refs, task). `release()` is never called in the app, so `.releasing` is unreachable and reference counts
only grow; harmless, since the assets stay installed anyway.

Derived values, not machines: `DictationPermissionState`, `DictationEngineStatus`, `DictationReadiness`,
`DictationMenuStatus` are pure functions of a snapshot.

## Duck render host

`DuckRenderHost` (Sources/HarnessCore/DuckRender) draws Telegram's floating duck. Started by `DuckRenderHost.startForApp` next to the client servers (`duck.sock` in the AgentHarness folder, `agent-duck.sock` in the Telegram app group, shorter than `agent-harness.sock` so it fits wherever that one does), stopped in `stopForQuit`. Listeners, clients and `stopped` under `lock`: a client fd is removed and closed under the lock, and `stop` shuts down only fds still in the set, so a reused fd number is never touched. The renderer (`engine`, `lastUse`, `releaseTimer`, `loadFailure`, `renderStopped`) under `renderLock`, which every draw holds.

Per connection (its own thread): refused peer (`ClientPeer.refusal`, same rules as the agent socket) → closed; any descriptor from the client or a malformed control message → closed (all received descriptors closed); hello with a version in `DuckWire.oldestVersion...version` → welcome echoing that version with a fresh unlinked POSIX shared-memory region (slots × page-rounded width × height × 4) passed with `SCM_RIGHTS`, otherwise a welcome with the host's range and `unsupportedVersion`, `badConfiguration` or `unavailable` (no rig) and close; render → validate slot, size, finite inputs (`badRequest` otherwise) → draw into the slot (through a vImage sRGB → Display P3 converter when the hello asked for P3) → reply with sequence, slot, status, beak anchor. Info.plist `TGDuckRendererOldest`/`TGDuckRenderer` advertise the same range to Telegram.

Renderer: none → loaded on the first frame → released 30 s after the last frame → loaded again on the next frame. A failed load is remembered per rig stamp (size + mtime) and retried after 5 s doubling to 5 min, or at once when the rig changes; requests meanwhile answer `noModel` without loading. After `stop`, a request still being served answers `noModel` without loading or arming the release timer. The accept loop ends once `stopped` is set, also after `ECONNABORTED`. At most 8 connections.

## Desktop pointer gate

`DesktopPointerGate` (DesktopPointerGate.swift): `inside`, `controlling`, `forwarded`, a pure value on the main actor.
`forwarded` follows `inside && controlling`; each change returns at most one `.enter`/`.exit`, so the VM never sees two
enters in a row. `detach` clears both inputs.

## Settings window sections

`SettingsWindow` (Settings/SettingsWindow.swift) is a TGUIKit window with one `TableView` for the sidebar and one for
the page. `section` is the page shown; every way in goes through `select` (sidebar, search results, ⌘[ history of 20,
`SettingsWindow.route` for menu items, `agent-harness://open/<section>`, the agent's show-window requests, secret
requests and dictation onboarding). `.activity` becomes `.computer` with `computerTab = .activity`; Computer's Desktop
tab hosts the SwiftUI desktop and its Activity tab an AppKit log under the page's header rows, and the full-screen
desktop is `DesktopWindowHost`'s own window, which clears `desktopDetached` when it closes.
Each page is a list of `SettingsEntry` (stable id, hashable content, row factory) built from the controller under
`withObservationTracking`; a change rebuilds the list and merges only rows whose content changed, so a row's content
key must include everything it shows, and input rows keep a fixed key so typing keeps focus. Home and Plugins tick
once a second while setup or an install runs, Computer's Overview polls the VM every 5 seconds, and both stop when
the window is hidden, minimised or closed. A switch selects, merges and draws the page in the same turn and logs
`[ui] <section> shown in N ms`, from the click (or the request) to the end of that run loop pass.
The app runs with `MallocSpaceEfficient=1` (Info.plist `LSEnvironment`, cleared in `init` so the processes it starts
don't inherit it).

## Settings file (`config.json`)

`HarnessConfig` (HarnessConfig.swift) is the persisted state behind most toggles. Its interesting sub-machine is
Lockdown:

| From | To | Trigger | Where |
|---|---|---|---|
| off (`lockdown == false`, `lockdownRestore == nil`) | on (`lockdown`, `internet == false`, `autoApprove == false`, `lockdownRestore` = previous values) | `setLockdown(true)` | `HarnessConfig.applyLockdown` |
| on | off (previous `internet`/`autoApprove` restored) | `setLockdown(false)` | same |
| on | on | `setInternet(true)`/`setAutoApprove(true)` | refused while `lockdown` |

Guarded by: `changeConfig` holds `configWriteLock` from load through save; every write to `config.json` goes through
it. `configLock` only guards the read cache. `lockdownValue` (the in-memory copy `isLockdown` reads) is set by
`changeConfig`'s `afterSave`, only once the save succeeded and still under the write lock, so it always matches the
file; the first lazy read never overwrites a value `setLockdown` stored.

Invariants:
- A change is never lost: two writers that change different fields both land.
- `lockdown == true` ⇒ `internet == false && autoApprove == false && lockdownRestore != nil`.
- `isLockdown` equals the file's `lockdown`.
- No network call and no Keychain write except the settings seal (non-interactive, only when a sealed field changed) runs inside `changeConfig`: key checks run first; a new custom endpoint
  reserves its id under the lock, its key is written outside it, then the endpoint is switched to (and the reserved
  id dropped again if the key couldn't be saved).

## Pairing

`pairingRequested` (memory, `stateLock`), `paired` + `pairingSeal` in `config.json` (through `changeConfig`), and the
pairing secret in the Keychain (`PairingKeyStore`, cached in memory).

| From | To | Trigger | Where |
|---|---|---|---|
| unpaired | requested | Connect in Dictator, `POST /v1/setup/connect` | `HarnessController.connect`, `Harness.requestPairingForSetup` |
| requested | unpaired (declined) | `POST /v1/pair {"accept": false}` | `Harness.pair` |
| requested | paired | `POST /v1/pair {"accept": true}` from a trusted peer | `Harness.pair` → `acceptPairing` / `applyCredentials(pairing:)` |
| unpaired | unpaired (`409`) | an accept without a request | `Harness.pair` |
| paired | unpaired | `POST /v1/disconnect`; the secret is replaced | `Harness.disconnect` |
| — | secret created (and an old `paired` sealed) | first `startControl` of a sealing build | `Harness.migratePairingSeal` |
| paired / unpaired | unverified | the Keychain read fails with anything but `errSecItemNotFound` | `Harness.pairingState` |
| unverified | paired / unpaired | the next read succeeds (or finds no secret) | `Harness.pairingState`, every request |
| — (old unsealed flag) | unpaired, requested | first sealing launch, or the Keychain opening after one that couldn't tell | `askToRenewPairing` (once; never adopts the flag) |
| paired | paired (`503`) | disconnect while the key can't be replaced | `Harness.disconnect`, `endPairingKey` |
| requested | unpaired, cooldown | a decline in Telegram; setup connect waits 60 s, doubling | `notePairingDeclined`, `setupPairingWait` |

Invariants:
- Paired means `paired && HMAC(secret, label) == pairingSeal`; `/v1/status`, the setup report, the app and the
  status text all read `isPaired`, never the raw flag.
- Every accept consumes the request it answers.
- The secret exists from the first launch of a sealing build on, so a later `paired: true` written into the file is
  never adopted by the migration. A disconnect replaces it rather than deleting it for the same reason.
- No Keychain write runs inside `changeConfig`: `pair` makes the secret first and the change only reads the cache.
- Unverified is never unpaired: nothing is written, no secret is created over an unreadable one, `/v1/status` keeps
  the cached `paired` and adds `pairing: "unverified"`, and routes that need pairing refuse until a read succeeds.

Open: anything that can write the Keychain before Dictator's first sealing launch could plant a secret it knows; the
secret is a generic password readable only by the app that created it, so another app reading it would prompt.

## Permission files

`telegram-permissions.json` (`TelegramPermissions`) and `mac-permissions.json` (`MacPermissions`) hold the rules
Telegram and the Mac scripts enforce: Full Access, per-action rules, blocked chats, script rules. Three writers: the
Permissions pages in the app, the agent's tools (`set_telegram_permission`, `block_chat`, `set_full_access`,
`set_mac_script_rule`) and the `agent-harness permissions|mac` command line.

Guarded by: `TelegramPermissions.change(at:)` / `MacPermissions.change(at:)` hold one lock per type from load to
save. The app and the tools both go through them, and each applies only the field it changes. The command line sends
its changes to the running app (`POST /v1/permissions/apply`), which applies them under the same lock and asks on the
Mac before loosening; with no app running it writes only tightening changes itself (another process, not covered by
the lock, but nothing for a stale copy to loosen).

Sealing (`StateSeal`, StateSeal.swift; config guards through `ConfigGuards` in `Harness.loadConfig`/`changeConfig`):
the sealed state of each file lives in one Keychain item (`state-seal`), cached in memory. Per file, **trusted** (this
process wrote or verified the content: used as is), **sealed** (equals its Keychain entry), **edited** (anything else:
the tightest of the edit and the sealed state, or of the edit and the strictest settings when there is no entry; a
loosening edit is copied aside, written back and reported once), **unverified** (Keychain unreadable: the strictest
settings or this process's trusted state, nothing written, nothing cached) and **pending** (the Keychain refused a
write: trusted in memory, sealed at the next chance). While unverified, `changeConfig` saves only changes that leave
the sealed fields alone (and writes those fields back as they are on disk), and the permission files refuse changes
with "unlock the Keychain first". Guarded by the seal's recursive lock. The only Keychain write
that can run inside `changeConfig` is this one, non-interactive, and only when a sealed field changed.

Invariants:
- A rule or block the user sets is never undone by a later write of a different rule.
- A tool asks the user (a Mac dialog that can stay open for minutes) before it takes the lock, never while holding it.
- No edit outside Dictator makes the agent's permissions looser than the last state Dictator sealed.
- Nothing loosens a rule without the user on the Mac: the pages are the user, the tools and the command line ask, and
  the setup scope can't reach any of them.

## Phone call

`Sources/HarnessCore/Phone/PhoneCalls.swift`. A record's `status` is the provider's own string; Dictator only
cares whether it is final (`PhoneCallState.isFinal`).

States: **placing** (counted in `placing`, waiting for the user's OK or the provider) → **active** (`id` in `active`,
`ended == nil`) → **ended** (`ended` set). Guarded by `lock`; `active` and `placing` are memory only, `settings.calls`
is saved to `phone.json`.

Invariants:
- `active.count + placing ≤ concurrentLimit`.
- calls started today `+ placing ≤ dailyLimit` (0 means no limit).
- `ended` is set once, the first time the provider reports a final state.

| From | To | Trigger | Where |
|---|---|---|---|
| — | placing | `place` passes the limits | `place` |
| placing | — | the user says no, or the provider refuses | `place` (`defer`) |
| placing | active | the provider returns an id | `place` |
| active | ended | `state`/`wait` sees a final state | `record` |
| active | — (not counted) | 40 min without a final state | `place` (stale filter) |

After a relaunch `active` is empty, so a call still ringing then is not counted toward the concurrent limit.

## Remote control bot (`TelegramBotMachine`)

`TelegramBotMachine.State`: off, validating, polling, backoff(until), failed(reason). The runner
(`TelegramBotRunner`, TelegramBot/TelegramBotRunner.swift) owns it with the token and owner (Keychain,
`KeychainTelegramBotSecrets`), `telegram-bot.json` (`enabled`, `offset`), the pairing code (memory only, 10 minutes)
and `generation`. Guarded by the runner's `condition`; no Bot API call runs while it is held.

Invariants:
- At most one loop thread (`looping`), so at most one `getUpdates` at a time. A start while the thread is alive only
  bumps `generation`, cancels the in-flight call (`transport.cancelAll`) and wakes it; the thread drops any result
  whose generation is stale.
- Polling starts only after `getMe` accepted the current token. Offsets are saved before updates are handled, so a
  crash skips a message rather than running it twice.
- Owner messages run one at a time (`turns` queue); a reply is sent or edited only if the bot is still running, the
  owner is unchanged and the generation is the one the message arrived in. Unpair, a new token and Remove also stop a
  running bot turn (`stopTurn`, outside the lock), so instructions from an account that was just unpaired don't keep
  running tools that need no confirmation. A turn starts in one locked step that checks the bot, owner and generation
  and sets `turnRunning` (`beginTurn`), right before `ask`; until the first event of its stream, `upcomingChat` names
  its chat key and the harness's stop cancels that key with `upcoming: true`, so a request that hasn't reached the
  link yet is refused when it gets there. Every 0.3 s tick of a running turn checks `isCurrent`, so switching the bot
  off or any other change stops it too. A turn is stopped at most once (`halted`). If saving a new token fails after
  the Keychain already forgot the owner, the same revocation runs.
- Nothing runs while `enabled` is false or there is no token.
- An album (`album`, one open media group) collects its parts and runs as one turn when 0.8 s pass after its last part
  or any other owner message or command arrives, so it keeps its place; while one is open, polls wait 1 s instead of
  25 s. A start or stop drops it. Files are downloaded in the turn, before `ask`, and live only in that request.

| From | To | Trigger | Where |
|---|---|---|---|
| off / failed | validating | switch on with a token, a new token while on, `startIfEnabled` at launch | `startLocked` |
| validating | polling | `getMe` ok | `loop` |
| validating / polling | backoff | network error, 5xx, 409, 429 (`retry_after`); 1 s doubling to 60 s; a 409 also sets `conflictAt`, which the status keeps (“Another program used this bot's token at …”) for `conflictMemory` (3 h) after polls succeed again, until a new token or Remove | `report` |
| backoff | validating / polling | the wait ends (back to where it was) | `loop` |
| validating / polling | failed | 401/404 or another permanent refusal; no retry until the token or switch changes | `report` |
| any | off | switch off, Remove, quit (`shutdown`) | `stopLocked` |

### Strangers and pairing (`TelegramBotRunner.effectsLocked`, `TelegramBotPairing`, `TelegramBotRefusals`)

The owner is the Telegram user id saved at pairing (`TelegramBotOwner.userId`, Keychain), and identity is always the
update's `from.id`: never the chat id, a forward origin, `via_bot`, `sender_chat` or a replied-to message's author. A
private message counts only when `from.id` = owner, the chat is that user's own private chat (`chat.id` = `from.id` =
`owner.chatId`), `from` is not a bot and there is no `sender_chat`; a group command or guest mention only when `from.id` =
owner, not a bot, no `sender_chat` (anonymous admins post as `GroupAnonymousBot` with the group as `sender_chat`, channel
posts and automatic forwards carry the channel). A message with `sender_business_bot` (a Business chatbot writing for the
account, which other people can steer) or `is_from_offline` (an away or greeting message) is never the owner's: a
private message or group command with either is ignored and a guest mention is dropped (`TelegramBotInbox.isAutomated`).
Everyone else, and everyone before pairing, is a stranger.

Invariants:
- A stranger gets total silence: no `sendMessage`, ephemeral reply, `answerCallbackQuery` (not even an empty one),
  `answerInlineQuery`, `answerGuestQuery`, `sendChatAction`, reaction, `leaveChat` or any other call. A stranger's callback
  isn't answered at all, so the client's spinner times out by itself: an empty answer would still tell the sender, at
  once, that this bot is online and reads presses, and the user asked for no reply. The one exception: while an owner is
  paired, a press on a guest button (`g:` data, which only the owner's guest messages carry, in front of everyone in that
  chat) gets the toast “Only the bot's owner can confirm this.”, as the owner asked, and nothing else happens; at most once per
  person per `TelegramBotRefusals.interval` (`pressRefusals`), sent from the outbox so the poll thread never waits on it.
- A stranger costs a dictionary lookup: no model call, agent turn, `getFile`/download, Mac Vision, chat read or file
  write besides the saved `offset`. A stranger's update never touches the owner's open album, and callbacks from
  strangers are dropped in `effectsLocked` before any handler runs (the handlers check again, for an unpair in between).
- The journal never gets a stranger's text: one line per sender per `TelegramBotRefusals.interval` (10 min) naming the
  user id and the kind (`refusals` for messages, group commands, presses and pairing attempts; `inlineRefusals`,
  `guestRefusals` as before), one line per kind of ignored update per interval (`ignored`), and each limiter keeps at most
  `TelegramBotRefusals.capacity` (500) entries and stops logging new senders when they are all recent.
- `allowed_updates` is only `message`, `callback_query`, `inline_query`, `chosen_inline_result`, `guest_message`; any other
  type that still arrives (Telegram may send unwanted types for a while after the list changes) is ignored by `classify`.

Pairing: the Mac shows an 8-character code (alphabet of 32 without 0/O/1/I, `SecRandomCopyBytes` without modulo bias, so
40 bits) for `TelegramBotPairing.lifetime` (10 min), in memory only. The owner sends `/pair <code>` or opens
`t.me/<bot>?start=<code>` (`/start <code>`); dashes, spaces and case are ignored and the comparison is constant-time
over the expected length. Only an argument that normalizes to 8 characters of the alphabet is a guess
(`TelegramBotPairing.isWellFormed`); anything else (`/start x`, a referral link, a typo with O or 1) is `.malformed` and
counts toward neither limit, so stray deep links can't burn the code. If `SecRandomCopyBytes` fails, the draw comes from
`SystemRandomNumberGenerator` instead of a fixed value. Only an unforwarded, non-via-bot private message from a person
while nobody is paired can pair. Each sender gets `attemptsPerSender` (5) wrong codes per `window` (10 min), after which
even the right code is `limited`; 20 wrong codes in all (`attemptsPerCode`) burn the code (`burned`: Settings says too
many wrong codes came and to press Pair again, until Pair or Cancel), so at most 20 guesses are ever checked against one
code (about 2⁻³⁶). The failure table only grows on a wrong code while a code is shown, so it gains at most 20 entries
per code and forgets them after the window. Wrong, expired, limited and missing codes get silence; only the right code
gets `pairedReply`, in that chat. A code works once; while paired, `/pair` and `/start <code>` from anyone else are
ordinary stranger messages, and `beginPairing` refuses, so a replayed or leaked code can't take the bot over. Unpair, a
new token and Remove forget the owner in the Keychain and in memory, cancel the code and drop `asks`, `answers`, `holds`
and `escalations`, so every button the old owner holds is a stranger's press, stop a running bot turn and close waiting
questions (see Remote confirmation); a turn or reply already running checks `isCurrent` before every write and sends
nothing more. If saving the owner in the Keychain fails, the code is used up, nothing is sent and the journal says to
press Pair again.

| Update | Owner (paired) | Stranger | Owner's text relayed by a stranger, or in a group with strangers | Before pairing |
|---|---|---|---|---|
| `message`, private | runs (text, media, album); `/start` `/help` hello, `/stop`, `/pair` "already paired"; forwarded, via-bot, stale, unsupported (`web_app_data` too) get a notice to the owner | silence | a stranger forwarding the owner's message: silence (sender is the stranger) | silence, except `/pair <code>` and `/start <code>`: the right code pairs and gets `pairedReply`, anything else silence |
| `message`, group or supergroup, ephemeral `/ask` `/tldr` `/draft` or text | thinking reply to the owner only, then the answer; stale (60 s), forwarded, via-bot, unknown command: ignored | silence | another member's command: silence; the owner's command as anonymous admin (`sender_chat`): ignored | silence |
| `message`, group, not ephemeral (chatter, replies to the owner, the bot added by a stranger with `new_chat_members`) | ignored | ignored; the bot doesn't leave (leaving would post a service message) | ignored | ignored |
| `inline_query` | one personal, uncached placeholder article | no call | n/a (inline queries come only from their sender) | no call |
| `chosen_inline_result` | fresh and issued here: runs, fills the inline message | ignored | n/a | ignored |
| `callback_query` (`y:`/`n:`, `g:i:`/`g:y:`/`g:n:`/`g:v:`/`g:p:`/`g:k:`, `a:s:`/`a:k:`/`a:-`, forged or stale data) | counts only on its own message, chat and live token; otherwise “isn't waiting” or “no longer available” | not answered, nothing changes; a `g:` press (`g:i:`/`g:y:`/`g:n:`/`g:v:`/`g:p:`/`g:k:`) gets only “Only the bot's owner can confirm this.” | a stranger pressing a button on the owner's guest message: that toast only; on an inline message: not answered | not answered |
| `guest_message` | the owner's own mention runs (by design, also in chats with strangers); stale, forwarded or via-bot, or empty: dropped | no call, no download | a stranger replying to the owner's message or to the bot's guest answer, or forwarding the owner's message: no call; the owner's mention with `sender_chat`: dropped | no call |
| `edited_message`, `channel_post`, `edited_channel_post`, `my_chat_member`, `chat_member`, `chat_join_request` | not requested; ignored if it arrives | same | a stranger editing a message after the owner reacted: never seen | same |
| `business_connection`, `business_message`, `edited_business_message`, `deleted_business_messages` | not requested; ignored | same | same | same |
| `pre_checkout_query`, `shipping_query`, `purchased_paid_media` | not requested (the bot sends no invoices); ignored | same | same | same |
| `message_reaction`, `message_reaction_count`, `poll`, `poll_answer`, `chat_boost`, `removed_chat_boost` | not requested; ignored | same | same | same |

### Streamed reply (`TelegramBotReplyStream.Phase`)

streaming, halted, done. One stream per owner turn (TelegramBot/TelegramBotStream.swift), confined to the runner's
`replies` queue: deltas from the `/v1/message` stream and a 0.3 s tick reach it there, and `finish`/`stop` run there
after `ask` returns, so the last delta lands before the final text. `messages` are the posted Bot API messages;
`messages[..<sealed]` are complete, a message after them is the live one being edited, `pending` is the text after the
last cut.

Invariants:
- The first message goes out once the text is non-blank and either 40 characters long or 0.6 s old. After that at
  most one write per 1.2 s, none before a 429's `retry_after`, and an edit only when the trimmed text changed;
  "message is not modified" counts as success.
- Past the 4000-character limit the live message ends at `TelegramBotReply.cut` (paragraph, line, word), the same
  cut `split` makes, so a final text equal to the streamed one needs no extra writes.
- The final text wins: `finish` edits each posted message to its part of the final split, sends the parts left over,
  deletes streamed messages it no longer needs, and retries a 429 twice. A refused final edit sends that part and the
  rest as new messages.
- `stop` keeps the complete messages and ends the live one with the text so far plus the note (stopped, error, late).
- Text is Markdown rendered to `MessageEntity` arrays (`TelegramBotMarkdown.render`, UTF-16 offsets, never
  `parse_mode`): an inline span counts only once it is closed on its line, an unclosed fence is a `pre` to the end,
  emphasis is split around code and code inside a link is dropped, so every streamed write is valid. The source cut
  closes an open fence and reopens it (with its language) in the next message; `TelegramBotFormatted.split` slices
  entities into each part. A send or edit refused for its formatting (400 "can't parse"/"entit…") goes once more as
  plain text (`withPlainFallback`) and doesn't halt the stream.
- Thinking (runner streams only, `thinking: true`): while no answer text shows, `think` sends at once
  `sendRichMessageDraft` (Bot API 10.1) with `rich_message: {blocks: [{type: "thinking", text}]}`
  (`InputRichBlockThinking`), `text` being the last 3 tool or status steps from the stream's `progress` lines, one per
  line, or "Thinking" before any step. Never an empty draft (iPhone shows an empty bubble) and never our own "…" in a
  draft (the client animates dots after it). A changed draft at most every 1.2 s, the same one again every 20 s
  (drafts expire after 30 s), nothing before a 429's `retry_after`; a network or server error just waits for the
  next try. The first answer message replaces it. `drafts` steps down rich → plain → off on any other refusal, at
  once in the same tick: a plain `sendMessageDraft` (9.3) with italic "Thinking" and the last 6 steps in a quote,
  then the first message with "Thinking…" (one ellipsis) and the steps, which the answer then edits.
- Rich answer (`rich: true`): a final answer with a table, or one needing more than one message that has headings,
  lists, code or quotes, goes as one `sendRichMessage` (Bot API 10.1) with the Markdown, `<` escaped and `![` made a
  link outside code (no HTML tags, buttons or URL media), at most 30000 UTF-8 bytes and 400 lines; then the streamed
  messages are deleted. A refused rich message falls back to the ordinary final messages.
- Every write first checks `allowed` (bot running, same owner, same generation); a failed check ends the stream with
  nothing more sent. What already shows stays as it is.

| From | To | Trigger | Where |
|---|---|---|---|
| streaming | halted | a streaming send or edit refused (4xx other than 429 and "not modified", 401) | `show` |
| streaming / halted | done | the turn ended (`finish`, `stop`), the bot was stopped or unpaired (`allowed`, `drop`) | `settle`, `show`, `drop` |

### Remote confirmation (`TelegramBotRunner.asks`, `TelegramBotConfirm.Outcome`)

waiting, settled (approved here, declined here, approved on the Mac, declined on the Mac, expired), removed. One entry
per question (TelegramBot/TelegramBotConfirm.swift, runner under `condition`), keyed by a 128-bit `SecRandomCopyBytes`
token that is the whole `callback_data` (`y:`/`n:` + token) and never logged.

Invariants:
- `ask` posts only for a kind in `TelegramBotConfirm.remoteKinds`, while a bot turn runs, the bot runs, an owner
  is paired and Dictator's Lockdown is off; otherwise it returns nil and the caller keeps the Mac-only path (plus the "waiting on your Mac" note).
- A button press counts only from the owner's user id in the owner's chat, on the message that carries the question,
  for a waiting entry before `expires`; anything else changes nothing. Every press of the owner's is answered (an
  uncounted one with "isn't waiting"); a press from anyone else is never answered (see Strangers below).
- First answer wins: a tap counts only when the asker's latch (`onAnswer` returns true; `TelegramBotFirstAnswer` in
  Dictator's panels, the desk entry for the app) takes it, so a tap that lost to the Mac is answered "isn't waiting"
  and never shows "here". A tap marks the entry `answering` while `onAnswer` runs, so a second tap is refused.
- A report from the asker (`answeredOnMac`, `expired`, the desk's `report`) is authoritative: it settles a waiting
  entry and also corrects "here" or "expired" (the app's latch took the Mac's answer, or the Mac answered after the
  timeout); an "on the Mac" outcome is final. `show` runs on the outbox, edits only when the outcome differs from the
  one shown, and a settled entry is kept `TelegramBotConfirm.keep` (600 s) after `expires` so a late report can edit it.
- Never posts buttons for a settled entry; if the Mac answered while the post was in flight, the post edits it right
  after sending. A refused post (or a bot that stopped or changed owner) drops the entry and calls `onUnposted`.
  Unpairing, a new token or Remove drops every entry: each one still waiting gets `onUnposted` at once (the desk
  answers `none`, so the app shows its own alert instead of waiting 170 s), and each posted question is edited, through
  the bot that posted it, to “No answer in time” without buttons; a question whose post was in flight is edited the same
  way when the post returns.
- `TelegramBotConfirmDesk` (`POST /v1/confirm`, `/v1/confirm/resolve`) holds the app's request until the bot answers
  (`approved`/`declined`), the app reports the Mac answer (`mac`), or 170 s pass (`expired`, and the question shows
  "No answer in time"); `none` means the bot didn't take the question (Lockdown, Mac-only kind, no bot turn, or the
  post failed), and the app then shows its own alert. A resolve that arrives before its confirm is kept
  (`early`, 170 s, at most 256), so the late confirm answers `mac` at once and never asks the bot; a resolve during
  registration is reported to the handle as soon as it exists; a resolve after the request ended (`finished`) still
  corrects the question. `/v1/confirm/resolve` takes `outcome: "expired"` for a card that timed out on the Mac.

| From | To | Trigger | Where |
|---|---|---|---|
| — | waiting | a remote-allowed confirmation during a bot turn | `ask` |
| waiting | removed | the post was refused, or the bot stopped or changed owner first (`onUnposted`) | `post` |
| waiting | settled | owner's counted button, Mac answer (`answeredOnMac`), timeout (`expired`) | `answer`, `settleAsk` |
| settled (here, expired) | settled (on the Mac) | a later authoritative Mac report | `settleAsk` |
| waiting / settled | removed | unpaired, a new token or Remove, or pruned 600 s after it expired | `unpair`, `setToken`, `removeToken`, `ask` |

### Group commands, guest mentions and inline answers (`TelegramBotSingleReply`, `TelegramBotRunner.answers`)

Ephemeral group commands (Bot API 10.2+), Guest Mode and inline mode reach the same owner-only runner (TelegramBot/TelegramBotEphemeral.swift,
the extension at the end of TelegramBotRunner.swift). `getMe` success registers `/ask`, `/tldr`, `/draft` with `is_ephemeral` for
`all_group_chats` (default plus ru, uk, es, it, fa descriptions); the private chat's commands are not touched. `getUpdates` also asks
for `inline_query`, `chosen_inline_result` and `guest_message`. Guest Mode is the primary way to ask from other chats; inline mode
stays as the fallback for bots that don't have Guest Mode on (it is switched on in @BotFather's Mini App, never through the Bot API).

- **Group command**: an ephemeral message (`ephemeral_message_id` ≠ 0) in a group or supergroup. From anyone but the owner: no agent
  run and no reply of any kind (see Strangers below). From the owner, older than
  `ephemeralStale` (60 s): ignored. Otherwise the “Thinking…” reply (`reply_parameters.ephemeral_message_id` +
  `ephemeral_message_parameters.receiver_user_id`) goes out from the poll thread before every other call of the batch and before the
  turn queues, so neither a busy agent nor other calls of the batch can push it past Telegram's 15 s window; a refused reply means the command
  doesn't run. The turn runs in the bot chat's session (`TelegramBotRunner.chat`, same `turns` queue, `turnRunning`, `/stop`). The
  prompt names the group only by its id in the Telegram tools' format (`TelegramBotChatId.agentChat`), never by its title, which
  others write.
- **Single reply** (`TelegramBotSingleReply.Phase` = `TelegramBotReplyStream.Phase`): streaming → halted → done, confined to `replies`.
  One existing message is edited (`editEphemeralMessageText` or `editMessageText` with `inline_message_id`); no second message can be
  sent. The placeholder counts as the first write: then at most one edit per 1.2 s, thinking steps until 40 characters or 0.6 s of
  text, nothing before a 429's `retry_after`. With `streams: false` (inline and guest) nothing is written until the turn ends. `finish` sends a
  table, a structured long answer or anything past 4000 characters as one `rich_message`; if that is refused, the text is clipped
  with a note and the whole answer goes to the owner's bot chat. `replace` ends it with one fixed line. Every write checks `allowed`
  like the private stream.
- **Answer buttons** (`answers`, under `condition`): a finished group answer gets `a:s:<token>` (Send to chat) and `a:k:<token>` (Save
  to bot chat), 128-bit tokens, kept `TelegramBotPostedAnswer.lifetime` (1 h), at most 64, dropped on unpair and token change. A press
  counts only from the owner, for the chat and ephemeral message the token was posted under; the owner's other presses get “no
  longer available”, anyone else's get no answer at all. Save copies the text to the bot chat once. Send: `send` ready → sending → sent (or back to ready with the error in the
  bot chat); on the `turns` queue, with `turnRunning` set, `sendToChat` calls Telegram's `send_message` through the broker with the
  stored chat id and text and `_account` = the bot chat (`Harness.sendFromTelegramBot`): no model, nothing added to the owner's own
  words; Lockdown refuses it, and Telegram's per-action rule and confirmation apply, so the question can come to the bot chat. Each
  change updates the keyboard with `editEphemeralMessageReplyMarkup`.
- **Inline**: only the owner's queries are answered: one article (`cache_time` 0, `is_personal`) whose id is
  `<issue time>-<token>` and whose placeholder carries a keyboard, so the chosen result has an `inline_message_id`; strangers' queries
  get no call at all and at most one log line per person per interval. A chosen result from the owner whose id is older than
  `TelegramBotInbox.staleAfter`, or wasn't issued here, is dropped. Otherwise the query runs in its own chat key
  (`TelegramBotRunner.inlineChat`), `temporary` (no history, memory or records) and `fresh` (the session and its injection-guard
  record are reset first), told that the answer is public. Nothing streams into the message. At the end the answer is published only
  if the turn used no tool outside `TelegramBotInline.publicTools` (web search and fetch) and the guard didn't record private reads
  for the session (`exposed`); otherwise the message gets “The answer went to the bot chat.” and the answer goes to the owner's bot
  chat. A failure publishes only a generic line (or “Stopped”); its details go to the bot chat. The first owner's chosen result sets
  `inlineFeedback` in `telegram-bot.json` (cleared with a new token); any inline query marks `bot.supportsInline`.
- **Guest mention** (`TelegramBotGuestMessage`): a `guest_message` update, sent when someone mentions the bot in a chat it isn't in
  or replies to its guest answer. Only the owner's mentions (`from.id` = owner, a person, no `sender_chat`) run; strangers get no
  call at all (no reply in their chat, no download) and at most one log line per person per interval (`guestRefusals`); a
  `guest_message` that doesn't parse (a bot or `sender_chat` sender, no `guest_query_id`) is dropped the same way, keyed on its
  sender, and never reaches `TelegramBotInbox.classify` or the album. The owner's mention is dropped when older than
  `TelegramBotInbox.staleAfter`, forwarded or via a bot, or empty once `@bot` is cut out and nothing was replied to. Otherwise
  `answerGuestQuery` posts one article whose content is the “Thinking…” placeholder, from the poll thread like the group
  placeholder, and returns `inline_message_id`; a refused call means the mention doesn't run. No agent turn runs for it. The
  answer is made on the Mac (`answerGuest`) in up to three tiers, and the first model call picks the tier. Dictator reads the summoning chat itself (`readChat`: the app's `read_messages` through the broker with `audience: "public"`, `limit` 50, only
  when `readableChat` gives an id; the result must name that chat with type user, bot or group, and `sending` entries are
  dropped), takes the replied-to message and the images (Telegram photos, or JPEG/PNG documents by their bytes, under the 40 MP
  header cap) described on the Mac (`describeImage`, Mac Vision), and asks the configured model once through the proxy
  (`complete` → `quickCompletion`) with a fixed system prompt, no tools, no plugins, skills or memory, and everything from the chat
  inside one `untrusted_messages_<nonce>` fence (fake tags defused). The model answers (tier 0), writes `NEEDS_WEB` with up to
  three `OPEN: <address>` lines and at most one `SEARCH: <query>` line (tier 1), or writes `NEEDS_OWNER: <reason>` (tier 2, the owner command below). Any
  occurrence of a marker counts (`TelegramBotGuestHost.parse`), so marked text is never posted, and `NEEDS_OWNER` wins over
  `NEEDS_WEB`. Whatever the replied text talks the model into, no tier reaches the owner's data without the owner's own press: tier 0
  and tier 1 have nothing private, and tier 2 runs only because the owner's own message asked for it. A plain answer loses invisible
  characters (format and default-ignorable code points, zero-width, variation selectors, tag characters, bidi controls:
  `TelegramBotGuest.visibleOnly`) and is posted as plain text (`finishPlain`: no markdown, so no link hides its target; `@` becomes
  a fullwidth `＠`, so nobody is pinged; clipped at 4,000 UTF-16 units; previews off; a refused edit is only logged). An
  answer with nothing visible posts “This one stays unanswered.”; so does any guest publication whose text is only invisible
  characters. A model failure posts the generic line; its details go only to the journal. Image descriptions are cached by the bytes' SHA-256,
  never by an id. **Nothing about a guest mention ever goes to the bot's private chat**: no question, approval, copy, overflow,
  failure detail or undelivered answer, and the remote confirmation (`ask`) refuses while an owner command from a guest mention runs, so
  the Mac asks instead.
  - **Whose links** (`TelegramBotGuestMessage.ownLinks`/`otherLinks`, `TelegramBotGuestHost.historyLinks`): links (bare URLs and
    `text_link` targets) in the owner's mention, in a replied message the owner wrote (`from.id` = owner, a person, no
    `sender_chat`, not forwarded, not via a bot, not automated) are the owner's everywhere. The owner's own messages in the chat
    history (`outgoing`, no `forwarded_from`, no `via_bot`) are the owner's for tier 1 only. LocalAgent's message JSON marks
    `via_bot` for inline-bot results (Dictator's own inline answers included), Business-bot replies and guest-bot answers
    (`InlineBotMessageAttribute`, `InlineBusinessBotMessageAttribute`, `GuestChatMessageAttribute`); a guest answer is sent by the bot
    with the caller in `guestchat_via_from`, so it isn't the owner's outgoing text either way. Messages the agent sent from the owner's
    account carry no marker Telegram keeps, so they still count as the owner's in tier 1's history (nothing private is in tier 1).
    Everything else is someone else's: other people's messages, the bot's own guest answers, anything the owner forwarded. Links are
    kept as written and compared by one key (`InjectionGuard.key`: the address after `WebToolHandler.url`, so `t.me/<chan>/<n>`
    gets its `?embed=1`, then `strict`); the model's copy only selects a link, and the link as the chat wrote it is what opens.
  - **Tier 1, public web** (`TelegramBotGuestWeb`, `Runner.guestWeb`): no confirmation and no agent turn. Dictator itself opens at most
    three addresses and runs at most one search with the Mac-side `WebToolHandler`, in a fresh guard session that is restricted and
    reset afterwards. Only addresses the model copied from the owner's or other people's links can open (a made-up address is
    ignored; with no pick and no search, the mention's and the replied message's links are tried). The owner's links are
    `trusted` (`InjectionGuard.trust`); anyone else's opens only when `InjectionGuard.opensQuietly` finds it in the search index and
    it can't carry data (`carriesData`), and otherwise stays closed with a note to the model. The search's own top two results
    open. `opensQuietly` never asks. Every page opens behind a redirect gate: a hop stays on the same host or goes only where
    `opensQuietly` would open without asking. Lockdown refuses the web tools here as everywhere. The pages and results go inside a new fence
    to a second tool-less call (`webSystem`), whose answer is posted like tier 0; `NEEDS_OWNER` there goes to tier 2, another
    `NEEDS_WEB` leaves the unanswered line. Tier 1 holds nothing private, so even hostile text in the chat can only steer which
    public pages are read. **Bounded leak, accepted:** which pages the model picks, and its search query, depend on the request
    context (the question, the replied message, the last 50 messages, image descriptions). Someone who planted several indexed
    pages and an instruction in the chat can learn a few bits of that context per mention from which of their pages were fetched
    (at most three picks and one query, all from addresses already in the chat or search results), plus the Mac's IP address.
    That context is what the chat already shows, except messages from before a new member joined. A stranger can't start tier 1.
  - **Its own chat** (`readableChat`): the Bot API chat id becomes the Telegram tools' id with `TelegramBotChatId.agentChat`
    (supergroup `-100…` → channel peer, basic group `-…` → group peer, private chat → user peer). A private chat counts only when
    its id is neither the owner's (that id would be Saved Messages, and the Bot API doesn't say whose id a guest's private chat
    carries) nor the bot's; channels, a channel's direct messages and a type that doesn't match the id's form are never readable.
  - **Owner command** (`ownerCommandRequest`, `commands`, `TelegramBotCommandTurn`): a guest mention runs only when `from.id` is the
    owner's, so it is the owner's own command, the same as typing it in their chat with the agent; the owner asked for this after
    a press-to-answer step and a restricted turn kept refusing what they asked. On `NEEDS_OWNER` there is no button: the guest
    message shows “⏳ Working on it…” and the owner's full agent turn starts at once in a single-use session
    (`TelegramBotRunner.singleUseChat()`, 18 digits starting `-26827`, so `/v1/message` accepts it; `temporary` and `fresh`: no
    memory card, related memories, recording, daily review or pending replay; its Hermes session is deleted when the server-side
    turn ends). It is not restricted: every tool runs, Claude Code, Mac tools, Telegram actions, the VM, skills and memory included.
    Its power comes from the owner's own words: `own` carries the question, the owner's replied text and the links in those two.
    Everything else from the chat (the replied message when someone else wrote it, the history, image descriptions) is outside text:
    `noteOutside(privateData: false)` marks it before any tool runs, so persisting tools ask from the start. The session is an
    owner command in the guard (`beginCommand`, cleared by `reset`): every MCP tool (`check`) and Hermes built-in (`builtin`)
    outside a short public list (`commandPublicTools`: web search, fetch and download; `commandPublicBuiltins`: web search, web
    extract, clarify, todo) marks it as having read private data before it runs, because many reads have no class of their own
    (`mac/today_events`, sub-agent answers, automation and hook lists, Hermes file reads and code outside the private folders,
    `skill_view`, Hermes-side MCP tools). The reviewer's probe, an unclassified read and then a web fetch of an address composed
    from it, so asks in place for the address and the answer goes to review. Once the turn reads
    private data, the session is tainted and egress and web addresses ask as in any tainted session. The replied message's and the
    mention's attachments (photos, GIFs, videos, documents, up to `UploadStore.maximumFiles` and the 40 MB room) go with the turn;
    files from someone else's message are marked `files_from: others`. Tier 0 and tier 1 stay as they are, for speed.
  - **Guard questions in place** (`questions`, `TelegramBotQuestion`, `askInPlace`, under `condition`, memory only): while an owner
    command runs, every injection-guard approval for its session (`GuardApproval.session` is the command's key; `Harness` asks the
    runner before the Mac or AI-chat card) is asked in the same guest message: the fixed “🔐 The bot needs the owner's OK to go on.”
    with `g:i:<token>` (Details), `g:y:<token>` (Allow) and `g:n:<token>` (Deny). The question's title and text can name the very
    address or data the guard is holding back, so they never go into the chat: Details shows them to the owner alone, as paged
    alerts like Preview below. A VM connection by Hermes's own process (the relay's label is `hermes …`, `hermes-…` or
    `python… hermes`, `InjectionGuard.isHermesProcess`) says first that it is Hermes's own background request (update or catalog
    check), not the owner's task. One question shows at a time per guest message (others wait); each waits up to
    `questionLifetime` (170 s, under the guard hook's 210 s); no answer, a refused edit, the end of the turn, unpair or a token
    change count as no. Afterwards the message goes back to “⏳ Working on it…”. Press rules: the owner only, on that message, in
    the same bot generation, one answer per question; anyone else gets the owner-only toast. The agent's clarify questions end up
    in its reply, so the owner answers them by replying to the bot's message, which is a new owner command with that context.
    Confirmations the Telegram app asks for itself (sending as the owner, …) don't go to the bot's private chat during an owner
    command: the remote `ask` refuses for single-use sessions, so the app asks on the Mac.
  - **Progress** (`TelegramBotCommandProgress`, `showProgress` on the `replies` queue with the stream's tick): while the command
    runs, the guest message becomes “⏳ Working on it… m:ss · steps: N · <phase>” at most every `progressInterval` (12 s) and only
    when the step count or phase changed (or after `progressRefresh`, 60 s, for the clock); a 429 holds edits until its
    `retry_after`. The phase comes from a fixed, localized list keyed by the kind of the last tool (`TelegramBotGuest.phase(of:)`:
    Claude Code, web, reading the chat, Telegram, code, files, memory, media, thinking). Tool arguments, file paths, commands,
    addresses, message text and the agent's own step lines never reach the group; they stay in the task's transcript on the Mac.
    No progress edit happens while a guard question is shown (the question's edits go through the same queue), after Stop, or
    once the turn has ended, so the question and the final answer or review are never overwritten.
  - **Task list** (`trackCommand`): the command is a Background tasks row (see Background task above) while it runs and after
    it ends. Stop there cancels only that command's own session (`stopChat`, after checking under the lock that the command still runs in
    the same bot generation; never the global `stopTurn`, which would also cut the owner's next bot-chat turn), answers any waiting question with no and edits the group message to
    “Stopped by the owner.”; nothing is posted after that.
  - **Posting** (`runSingle`, `command: true`): the answer is posted directly with the safe guest formatting only when the turn
    used nothing but public tools (web search, fetch and extract) and the guard recorded no private read (`exposed` is false and
    `privateReason` finds no other tool). Anything else (memory, other chats, Mac tools, Claude Code, sub-agents, reading the chat
    itself, files, code, …) sends the answer to the review below: review, not refusal, so the owner's command still does what
    they asked. A long task that keeps running reports its completion
    where tasks started from the bot report; the chat gets only the turn's own reply.
  - **Owner review in place** (`holds`, `TelegramBotHeldAnswer`, under `condition`, memory only): the answer of an owner command that read private data is held.
    What Post would publish is fixed first (`TelegramBotHeldContent`): the rendered answer if it is at most 4,000 UTF-16 units, else
    its rich-message markdown (an answer too long for both leaves the unanswered line). The guest message becomes the fixed
    “🔐 The answer is ready. The owner checks it before it is posted…” with `g:v:<token>` (Preview), `g:p:<token>` (Post in the chat)
    and `g:k:<token>` (Keep private). Preview answers the owner's press with an alert (`answerCallbackQuery` `show_alert`, which only
    the presser sees) holding the next page of the fixed content, then every link it would publish (text links, markdown link
    targets and reference definitions, bare URLs) and every private source (tool names, eight shown plus “+N more”, and the
    conversation's own earlier private reads when `exposed`), in pages of at most 190 UTF-16 units numbered `i/n`; the pages
    cycle. Nothing private is in the public line or the button texts. States: asking → waiting → posted, failed, kept or expired;
    each leaves `holds` exactly once under the lock (a press, the wall-clock expiry timer after `holdLifetime`, 15 minutes, a later
    hold that finds it past its time and concludes it, or `unpair`, a new or removed token), so double taps, a tap after expiry and
    a tap racing the timer find nothing and get “no longer available”. A press counts only from the owner, on that guest message
    (`pressed`: the same `inline_message_id`, or, if Telegram ever sends the message instead, the same Bot API chat), before expiry, in
    the same bot generation; a tap while the buttons are still being put up waits up to 5 s; anyone else's press on a `g:` button gets
    only the toast “Only the bot's owner can confirm this.” and changes nothing. Guest messages are inline messages
    (`answerGuestQuery` returns `SentGuestMessage.inline_message_id`; `editMessageText` with `inline_message_id` takes an inline
    keyboard), so presses arrive as `callback_query` with `inline_message_id`. Post edits
    the guest message with exactly the fixed content and no buttons (no clipping, no rich fallback; a refused edit is `failed`
    and the message gets the not-approved line); Keep private and expiry put “The owner kept this answer private.” or “This
    answer wasn't approved, so it stays private.” there. If the review buttons can't be put up, the message gets the
    not-approved line and the answer goes nowhere. A restart forgets every held answer: its message keeps the review line and its
    buttons answer “no longer available”.
  Security notes: the owner command's power comes from the owner's own words (`from.id`); others' text in the chat is outside text
  that taints the session; the public post is the only new exposure, and the private-read review covers it. A stranger's mention
  still gets no call at all, and a stranger can't press any of these buttons.
  The public guest message only ever shows the placeholder, a posted answer, the fixed working, question or review line with its buttons, or one
  of the fixed lines. Telegram allows one reply per guest message, so nothing else is ever sent into that chat. Any guest message
  marks `bot.supportsGuest`. The public-scope API in `InjectionGuard` (`beginScope`, `publicAllowed`, sticky `Exposure.guest`) stays
  but nothing starts a scope now; it only acts if a request carries `publicScope`.
- **Injection guard, all sessions**: persisting tools (memory writes and `forget`, hooks, schedules, timers, automations, missions,
  agents, groups, background tasks and delegation, plugin installs, VM servers, package installs and settings changes) ask as soon
  as a session has read text written by others, not only when it is tainted. The `harness-guard` Hermes plugin
  (`GuestGuardPlugin`, installed with or without internet; checked against Hermes v0.23.2) sends every built-in call and every
  MCP tool that isn't exactly one of Dictator's own tool names (`ownToolNames`, `mcp__<service>__<tool>`, the only form v0.23.2
  produces; a VM server id that has two `-`/`_` in a row is refused, so it can't spell one) to `/harness/builtin` before it
  runs, with Hermes's `session_id`, `task_id`, `conversation_id` and `turn_id`. Legacy names are normalized (`cronjob` →
  `cronjob_manage`, `process` → `process_manage`, `todo` → `todo_list`). Only `readOnlyBuiltins` (web search and extract, file
  reads and searches, vision, skill listing and viewing, todo, session search, clarify, kanban reads) run freely; every other
  name is side-effecting. `session_search` marks its session as having read private data and others' text: v0.23.2 returns raw
  `state.db` rows, which hold hook prompts with incoming messages verbatim, seeded Telegram history and tool results. Any
  other non-web built-in (file reads and searches, `vision_analyze`, `video_analyze`, terminal, code, …) marks private data
  when its arguments name a private path. Paths are normalized first (`normalizedPath`): `~`, `~hermes`, `$HOME`, `${HOME}`
  and `/root` become `/home/hermes`; a relative path is resolved against both home and `~/work` (the terminal's folder),
  and one that climbs out with `..` is also looked up as if it climbed to home; `.`, `..` and `//` collapse. Arguments
  whose key names a path, file, URL, image, video, audio or folder are taken whole; other text is split into tokens (glob
  characters kept), and a token counts as a path when it has a `/`, starts with `~` or `$HOME`, ends in `.env`, or is a
  secret, profile, `auth.json` or `state.db` name. Private (`isPrivatePath`), kept narrow so ordinary coding doesn't count:
  `/proc/<pid>/{environ,cmdline,fd,fdinfo,cwd,root,mem,maps,smaps,map_files}` of another process and `/proc/self/environ`
  (`/proc/self/cwd/<x>` and `/root/<x>` are resolved and judged as `<x>`; `/proc/self/cgroup` and the like aren't
  private); a component `.ssh`, `.gnupg` or `.aws`, or `.config/gh`, anywhere; a last component `.netrc`,
  `.git-credentials`, `*.env`, `secrets.env`, `auth.json` or `state.db*`; under home `uploads`, `downloads`, `mac-files`,
  `.hermes/.env`, `.hermes/auth.json`, `.hermes/state.db*`, `.hermes/sessions/`, `.hermes/memories/` and
  `.harness/secrets.env`; a folder below home that contains one of those (`grep -r KEY ~/.hermes`); and a glob that could
  reach one (`~/.h*/x`, `~/.*`). `search_files` is private when its path (default `.`) normalizes to home or above. Ordinary project files (`webpack.config.js`, `.env.example`, `~/work/…`, `/tmp/…`) don't
  count: what the agent wrote itself isn't a secret. Matching inside terminal commands and code is best effort (quoting,
  globs, variables and computed paths get past it); for those the egress gate and the web check are the protection, not
  this rule. A page that asks the agent to read a secret and fetch a URL with it hits the tainted web check. Every hook or watch run notes its triggering message as others' text (`noteRunStarted`), so each firing raises the
  outside-read generation of its reused `hook-<id>-<chat>` key. In a session that has read others' text (or is tainted) the
  built-ins are split three ways (`builtinClass`). Run-class tools never ask: `terminal`, `execute_code`,
  `process_manage`, `computer_use`, every `browser_*`, `write_file`, `patch` and `delegate_task` (the VM is isolated;
  what could carry data out is network egress, which stays gated below, and what could stay behind is caught by the
  integrity watch below). Persisting tools ask once per tool per conversation (`skill_manage`, `memory`,
  `cronjob_manage`, `manage_connections`, and one question for all `kanban_*` writes), with the title naming what will
  happen ("Let the agent schedule a job that runs later on its own?") and the body showing `builtinSummary` (the command,
  path, name or schedule, not the raw argument dict). Any other side-effecting name asks once per tool. A yes records the
  session's outside-read generation (`Exposure.outsideGeneration`, raised by every `noteOutside`); when others' text
  arrives after it, the next call of that tool asks once more, and after that the yes holds. Startup commands no longer
  ask at all (the old `touchesStartup` regex is gone): the integrity watch undoes them after the turn. A no lasts until
  the owner's next message in that session (`noteUser`, which also drops the matching cached declines) or 10 minutes. No
  answer (an expired card) is never stored as a decision: calls that waited on the same question get the same
  non-answer, and the tool isn't asked again for 60 s (`unansweredLifetime`). Refusals tell the model the tool wasn't
  allowed and to answer from what it already has (count, compare, work it out) before telling the user what it wanted to
  do. Clean sessions are never asked. Dictator's own persisting tools (`persistingTools`: memory writes, hooks, schedules,
  tasks, plugins, VM servers, packages, settings) ask once per tool per conversation in the same way (`router:` keys),
  show what the first call wants, and are asked again on an immediate retry after a non-answer once the owner writes.
  Cards never cascade: one card per session is on screen at a time (`showing`); questions that arrive meanwhile wait
  (`waiting`) and, when the card is answered yes, are shown together as one combined card ("Allow everything the agent
  asked for (N)?" listing each title with its detail line: the command, skill content, memory text or page). A yes allows
  all of them and a no none. Exact-address web questions and VM network questions are never batched (`alone`); each gets
  its own card showing the whole address. After a no or no answer, what waited behind the card is not shown and gets the
  "not asked" refusal; an unanswered card also silences the session as before.
  Watch windows and tainted programs: a window is opened for a session that is tainted (private data and others' text,
  a hook or watch, or a guest) or that read untrusted outside text through a tool (`Exposure.untrusted`: web fetch and
  search, browser, Telegram, attachments), since a program started after such a read could be the page's and read
  private files itself. A connection the agent's own programs make (curl, npm) notes others' text for a single clean
  running chat but is not untrusted, so a clean coding chat opens no window and never asks. The guard keeps a window per session (`turnBegan`/`turnEnded`, opened when a turn
  starts watched or first reads others' text mid-turn, closed when the session's last running turn ends, 15 minutes later
  when the turn called `delegate_task` so detached helpers stay covered; `turnEnded` returns the id of the window it
  closed, and that id, not the session's newest window, is what the integrity watch sweeps). Each window has a random id, is saved to `guard-windows.json` so it
  survives a Dictator restart (open windows are closed on load), is kept 6 hours, and is reported to the root guardian
  (`onWindow` → guardian job `window`; the close is sent when the linger ends). The guardian keeps a cgroup per window
  (`/sys/fs/cgroup/harness-taint/w<id>`, with a `-helpers` sibling) and records the window in the guest's own boottime,
  with 2 s of slack before it, so the Mac's clock (and a Mac sleep) never matters. As the kernel reports each fork
  (proc connector, `PROC_EVENT_FORK`), a new hermes process whose parent is in a taint cgroup joins its parent's
  cgroup; one whose parent is untainted joins the newest open window when no clean turn is running, and the
  `harness-taint/ambiguous` cgroup when one is (Dictator sends the guardian the count of running clean turns as a
  `clean` job): ambiguous programs are tainted for egress but never frozen or killed, so a clean chat's program is never
  swept with a tainted window. Service starts are never tainted: a fork whose parent is PID 1 or a `systemd --user`
  manager, the gateway's main PID, and anything outside `hermes-gateway.service`'s cgroup. A 1 s scan catches what the
  events missed (a hermes process inside the gateway's cgroup whose boottime start falls in a window goes to `ambiguous`;
  the gateway's main PID is re-read before a process with parent 1 is judged, so a restarted gateway is never moved). The
  uid is read from the `Uid:` line of `/proc/<pid>/status` (non-dumpable processes included). Children
  inherit the cgroup through fork, re-forking and reparenting, so a re-fork loop can't escape. The egress relay (root)
  maps each connection and DNS query to its program before it reads a byte (socket inode from `/proc/net/tcp`/`tcp6`/
  `udp`, hermes uid only; the owner from a `/proc/*/fd` scan cached for 1 s and rescanned at most every 0.1 s) and sends
  `process: {window, known, label}` with `/harness/egress`, where `window` comes from `/proc/<pid>/cgroup`. A program in a
  taint cgroup asks in that window's conversation no matter which chat is running (a cgroup Dictator no longer knows
  counts as tainted too), its lookups are refused and asked about in the background, and only owner-typed hosts (and
  names under them), exact VM approvals of that session and download hosts are free. A connection or lookup whose program can't be
  found (a short-lived resolver that already exited) or that sits in the `ambiguous` cgroup counts as tainted only when
  the relay reports live members in some window cgroup (`live`, read from the `w<id>` cgroups, helpers and `ambiguous`
  excluded, cached for half a second); otherwise it is judged by the running sessions, so with only clean chats running
  nothing asks. Programs outside every taint cgroup are judged by
  the running sessions as before. The relay and the guardian talk to Dictator over AF_VSOCK from a reserved port (≤ 1023,
  which needs CAP_NET_BIND_SERVICE); the host reads `VZVirtioSocketConnection.sourcePort` and serves `/harness/egress`
  and `/harness/guardian/*` only to such connections (`HTTPRequest.privileged`), so the socat bridge, and with it every
  agent process, gets 403. There is no token to race for. A window open the guardian doesn't acknowledge marks the check broken (fail closed). Every boot sets `kernel.yama.ptrace_scope = 1` and, when
  systemd-resolved is installed, disables and masks it, writes a static `/etc/resolv.conf` with its upstream (or the
  default gateway) and drops `resolve` from nsswitch, so every lookup goes through the relay.
  Integrity watch (`IntegrityWatch`, the persistence check that replaces the run and startup questions): `AgentLink`
  reports every chat turn and detached run (`onTurnBegan`/`onTurnEnded`; a background task's run key is mapped to the
  chat that started it with `guardSession(forRunKey:)`). A turn is watched when its session has read others' text, is a
  hook or watch, or is tainted (`InjectionGuard.watched`): at its start, or at the
  moment the guard first notes outside text in it (`onWatch`, before the reading tool's result reaches the agent),
  Dictator fingerprints the persistence surface. The check runs in the root guardian (`GuestGuardian`,
  `harness-guardian.service`, installed by every boot's maintenance script before `hermes-gateway` starts, with or
  without internet), which long-polls `/harness/guardian/next` over the reserved vsock port and runs
  `/opt/harness-guardian/integrity.py` (root 0700) with its object store in `/var/lib/harness-guardian` (root 0700). The
  walk and every file read run in a forked child that has dropped to the hermes uid (it returns small files' contents to
  the root parent, which stores them), and so do restores, so a swapped symlink can't make root read or write
  elsewhere; crontab (`-u hermes`), `atrm` and `systemctl --machine=hermes@ --user … -- <unit>` run as root. The surface,
  high-value trees first with a cap each: pseudo-entries for the crontab, at jobs (`@atq`) and user units (`@units`,
  `list-units --all`); shell profiles, `.gitconfig` and `.config/git/config`; `~/.harness/*.py`, `~/widgets/*/handler`,
  `*.pth` and `*customize.py` in the user site-packages and the Hermes venv (a glob over 200 matches counts as capped);
  `~/.local/bin` (3,000), `~/.config/systemd/user` (500), `~/.config/autostart` (300) and all of `~/.hermes` (9,000)
  except data (`sessions`, `logs`, `cron/output`, `skills/.hub`, caches, checkpoints, sandboxes, `*.db*`, `*.log`,
  `*.lock`, top-level `*.json` state, and Hermes's own `installs` and `tools`). Hermes's own code is three stat
  digests (path, mode, size, mtime, ctime and inode of every file, hashed only): `@hermes-agent`, the checkout and its
  venv without compiled Python; `@hermes-bytecode`, their `.pyc` and `__pycache__`; and `@hermes-toolchains`,
  `~/.hermes/installs` and `~/.hermes/tools` (about 60,000 files of node, python, npm, pnpm and ffmpeg on a real VM),
  which would overflow the per-file cap. Files up to 512 KB are
  hashed and copied into the content-addressed store; bigger ones are hashed by size, mtime, ctime and inode plus their
  first and last 64 KB and can't be restored. Dictator keeps the last verified manifest (`lastGood`): every
  before-snapshot is compared with it, and changes that no clean turn, allowed persisting call or `hostCommand` explains
  are undone and reported like a turn's own. A clean turn's end refreshes it only while no watched turn runs; when the
  guardian reports live members in a window cgroup (`live` job; `-helpers` and `ambiguous` don't count, so long-lived
  helpers never block it), only the paths that turn's own allowed persisting calls
  touched are adopted, so a tainted program's edits during a clean turn are still caught. Every snapshot
  failure or capped tree marks the check broken (`isBroken`): the owner is told once
  (`injectionGuard.integrity.unchecked`) and run and persist built-ins are refused in sessions that read others' text
  (`integrityBroken`) until a snapshot succeeds, which then catches up against the last good manifest. A capped
  after-snapshot still undoes what it covers outside the capped trees, and the sweep still runs. When the turn ends
  (after the delegation linger), the check fingerprints again and keeps only changes exempted for this session since the
  snapshot: each allowed persisting call (`onPersist`, also from the session's own clean calls) exempts only what it
  named (a skill folder by name, `cron/jobs.json`, a plugin folder by id, `memories`, `config.yaml`, `.local` for
  packages), and once the call finishes (`toolEnded` for built-ins, recorded asynchronously off the stream thread;
  `persistFinished` for Dictator's tools, before the tool returns) the exempted paths' hashes are recorded, so a later
  edit still counts. Everything else is reverted: added entries are removed (deepest first), changed or deleted ones
  written back atomically, hashed again after the write, the crontab reloaded, at jobs that weren't there removed, and
  user units that were added, changed or newly active are stopped and disabled after a `daemon-reload`. A changed Hermes
  checkout can't be put back: the guardian writes `/var/lib/harness-guardian/gateway-blocked`, which a gateway drop-in
  checks, so the gateway doesn't start onto the changed code, even after a VM restart, until the agent is updated or
  reinstalled from Dictator (`recordAgentUpdate` sends `unblock_gateway`), and the owner is told
  (`injectionGuard.integrity.install`); Hermes never changes its own checkout during a turn, so this has no false
  alarms. Changed compiled Python is cleared without a notice (every `__pycache__` and `.pyc` under the checkout, as the
  hermes user): a planted `.pyc` could run code without touching a source file, Python legitimately writes new ones
  when it imports a module for the first time, and clearing them is always safe because Python compiles them again from
  source. Toolchains are one digest per folder (`@toolchain:.hermes/tools/<name>`, `@toolchain:.hermes/installs/<id>`): a
  folder that appeared during a tainted turn (a lazy download of ffmpeg, a browser, vision or TTS) is removed without a
  notice, and one that existed and changed is removed and reported; either way Hermes downloads it again from upstream
  the next time a tool needs it, so a tampered toolchain never outlives the turn, at the cost of a fresh download after
  every tainted turn that needed one. Neither bytecode nor toolchains count in the between-turns catch-up check.
  `.hermes` is covered as a hybrid (`IntegrityWatch.reverts`): changes to the known vectors (`config.yaml`, `.env`,
  `SOUL.md`, `auth.json`, `cron/jobs.json`, and everything under `plugins/`, `hooks/`, `skills/` (except dot files),
  `memories/`, `pairing/`, `platforms/`, `plugin-data/`, `profiles/` and `backups/`) and to any code anywhere under
  `.hermes` (`*.py`, `*.sh`, `*.js`, `*.so`, executables, `plugin.yaml`, `HOOK.yaml`, `SKILL.md`) are put back; every
  other fingerprinted change is logged and kept. `processes.json` and `spawn-ledger.json` are fingerprinted and logged,
  not reverted: whether Hermes re-spawns from them couldn't be checked without its source, and they record what it runs. Other turns still running learn the reverted entries. The owner is told once in
  plain words what was put back and what couldn't be (file names stripped of control and format characters); when every
  undone change has a stored copy the message is a "Keep the agent's change?" card. Then, once the session's window has closed
  (never while another of its turns runs), the sweep first stops Hermes's code kernel (`hermes_kernel_runner.py`, SIGTERM,
  silently; Hermes starts a fresh one on the next `execute_code`), since code from the turn could live on in it as a
  thread; when no clean turn runs it also takes the `ambiguous` cgroup's programs into the window. It covers only that
  window's cgroup: known helpers are moved to the
  `-helpers` cgroup, still tainted but never frozen or killed. A helper is recognised by its executable, its parent and
  its exact argv, never by a substring: the gateway's main PID; `systemd --user` and its PAM child (`(sd-pam)`: the
  systemd executable with exactly that argv, under a user manager or PID 1); `dbus-daemon`, `dbus-broker` or
  `gpg-agent` from `/usr` whose parent is PID 1 or a user manager; `/usr/bin/python3` running exactly
  `~/.harness/harness_widgets.py` or `harness_mcp.py` under the gateway or PID 1; a VM server whose argv equals its
  configured command and arguments (`integrity.helpers`, from `config.vmServers`) under the gateway; and the browser
  daemon under `~/.hermes` with `agent-browser` in its first arguments, under the gateway; nothing that runs the agent's
  code is ever a helper. What the user manager starts while a window cgroup has live members goes to `ambiguous`, so
  `systemd-run --user` can't start untainted deputies. If anything else is left, the
  cgroup is frozen (`cgroup.freeze`) and the owner gets one card "Keep the programs the agent left running?" with short
  labels. Keep thaws them, still tainted; no kills the cgroup (`cgroup.kill`) at once; no answer leaves them frozen and
  kills them 30 minutes later. An Always answer to this card (`guard-programs`) is applied to later sweeps without a card. Dictator's own VM work (`vmRun`, plugin setup) is
  wrapped in `hostCommand`, which fingerprints before and after and folds only that diff into running turns' snapshots
  and the last good manifest.
  Every built-in call is tied to a session Dictator knows. Chat turns send `X-Hermes-Session-Id` from the first turn (a minted
  `dictator-<uuid>` until the chat has one). Detached runs (background tasks, automations, hooks, memory review) send no id:
  with an explicit id Hermes sets `session_history_delivery` and a top-level `delegate_task` runs detached, keeping its result
  for the next client turn, which a detached run never sends, so the result was lost and the children kept asking. Without an
  id Hermes falls back to running the batch in the same turn, and names the session `api-<first 16 hex of SHA-256("\n" +
  message)>` (no system message, default profile, text capped at 65 536 characters); Dictator registers that id before sending
  and the id Hermes echoes on the stream head when it arrives (a deleted session with the same opening gets another id, which
  then falls back as below until the head arrives). The id → key map (`AgentSessions.register`) is saved next to
  `sessions.json` as `sessions.ids.json`, last 2048 ids, emptied with a new agent generation, so attribution survives a
  Dictator restart, and so do exposures: `guard-exposures.json` next to `guard-windows.json` keeps each session's
  private and outside reads, guest and restricted marks, outside-read generation, owner-typed and approved VM hosts for 6
  hours, and its trusted, granted and per-host web approvals for an hour (saved half a second after a change; links, page
  links and the owner's words are not saved). There is no launch grace: a session tainted before a restart is tainted
  after it, and one with nothing saved is clean at once and never asks. Hermes
  v0.23.2 accepts a client-chosen id when an API key is configured, echoes it back, and resolves it to the live tip after
  compression; the hook's `session_id` is then the rotated tip, so `/harness/builtin` looks up `session_id`, then
  `conversation_id` (the lineage root, which is the id Dictator sent) and learns the rotated id. A background task's run key
  maps to the chat that started it. An unknown id (Hermes's own cron jobs, sub-agents whose root isn't Dictator's) falls back
  to the running sessions: a restricted one first, then the only one, then the strictest; with nothing running it is
  unattributed, strict while something is tainted or others' text was read in the last 15 minutes.
  Answers for an attributed call are kept under the chat key; for an unknown id under `hermes:<id>`, never in a shared
  bucket; nothing is ever noted on the unattributed key.
  Restricted sessions get only web search and extract, todo and clarify. A single-use key stays restricted after its turn
  until the entry ages out (6 hours), since late calls such as Hermes's skill-review fork inherit its conversation id. When the
  turn ends, however it ends (answered, stopped, timed out, failed), every Hermes id registered for the key is queued for
  `DELETE /api/sessions/{id}` (`AgentLink.discard`), first 5 s later so it doesn't race Hermes's last writes, then on a 409,
  another error or no answer again after 10, 20, 40, 80 and 160 s. The queue is saved (`sessions.deletes.json`, with the
  last 2048 finished ids); when the agent is ready after a boot it is retried and every single-use id not yet deleted is
  swept (`sweepSessions`). The ids stay registered for late calls. With Dictator unreachable, or the hook failing, the plugin refuses everything that isn't
  read-only.
  Guard-off watch: every streamed `hermes.tool.progress` with status `running` for a run or change built-in must follow an
  allowed `/harness/builtin` request for that call. The plugin forwards Hermes's `tool_call_id` (the same id the progress
  event carries), so a start is matched by id; a refused call leaves no record; only a request without an id (an older
  plugin) is matched by tool name, each covering one start. Records last 10 minutes and the same id counts once.
  Hermes v0.23.2 calls `pre_tool_call` before `tool_start_callback`, so a start without a request means the hook didn't run.
  Dictator then latches "guard looks off": it stops every running turn, logs it, tells the chat once, refuses every built-in
  that isn't read-only and stops any turn that starts one, until the next boot's agent is ready (`noteGuardVerified` from
  `noteBootReady`, after the boot re-fetched the plugin and rewrote its settings). It sees only streamed turns and doesn't check
  read-only tools, which the plugin lets through when Dictator can't be reached.
  Every boot writes `plugins.enabled` and
  `plugins.hook_callback_timeout` with the `hermes` binary at `~/.local/bin/hermes` (outside the reuse wrapper, so a forged
  `~/.harness/configured` stamp can't skip them), re-fetches the plugin and logs if its files don't match their SHA-256. This is
  not a re-pin against a compromised agent: `~/.hermes` (config and plugins), `~/.local/bin/hermes` and the Hermes checkout are
  all writable by the `hermes` user the agent runs as, so the agent can turn the guard off until the next boot, and the boot
  itself runs that same binary. Making it hold would take a root-owned install: the Hermes checkout, its venv and the launcher
  owned by root and read-only for `hermes`; the guard plugin in a root-owned plugin directory Hermes loads without `~/.hermes`
  (or Hermes refusing to start without it); `plugins.enabled` and `plugins.hook_callback_timeout` coming from a root-owned
  source the user config can't override (the systemd unit's environment or a system config layer, if Hermes reads one); the
  gateway run by a root-owned systemd unit as `hermes`, without sudo; and the boot check run as root against the root-owned
  copies. Until then the watch above is the detector. A tainted session's web fetch sends a redirect to another host
  through `redirect` (`RedirectGates`, a host-only parameter on the call, given the origin and the target): a target on
  the same host or a parent or child domain of the origin, a host the owner typed or allowed, a VM host they allowed or
  an address from the owner's messages or this session's search results follows; anything else asks once for that host. Tainted VM egress allows only exact download hosts
  (`downloadOnly`: codeload.github.com, objects.githubusercontent.com, files.pythonhosted.org, pypi.org, the Debian mirrors,
  static.rust-lang.org); everything else asks. A connection nobody can claim (no conversation is running, and a session that isn't
  running read others' text in the last 15 minutes or anything was tainted in the last 6 hours, `taintedAnywhere`) asks
  too, and an approval holds for that host for 6 hours. VM approvals in a tainted conversation cover that host only, not
  names under it. A connection a single clean running conversation makes notes others' text for it, and so does any
  `browser_*` call. A gated web fetch waits up to 195 s, so a late
  redirect approval still completes. Every load of the Mac-side web tools (fetch, download, search, the index check) is also
  checked after the fact against the address it really connected to (`URLSessionTaskMetrics` `remoteAddress` of every
  transaction, `WebToolHandler.reachedPrivately`): a private, loopback, link-local or this Mac's own address fails the call even
  when the name looked public at `resolvesPublicly` time (DNS rebinding), and so does a load whose metrics never arrive within
  3 s, or whose transaction has no remote address. A transaction through the user's own proxy (`isProxyConnection`) isn't judged.
  The local-use NAT64 prefix `64:ff9b:1::/48` counts as private like the rest of the non-public ranges. The request itself has already reached that
  address by then; only its answer is withheld. Restricted sessions may call only Telegram reads, web search and fetch, and media analysis
  through the router; everything else is refused, `inherit` passes the restriction on, and it ages out 6 hours after
  the single-use key was restricted. A web fetch (`web_fetch`, `web_download`, and Hermes's
  `web_extract` through the `harness-web` plugin) from a tainted session opens without asking on a host the user typed,
  on an address that appeared verbatim (normalized) in the owner's messages or in this session's `web_search` results
  (`Exposure.trusted`, filled by `noteUser` and `noteSearchResults`): an address built before the agent saw private
  data can't carry it. An address the agent built itself, including links from others' text, asks once per host per
  conversation ("Open example.com/article?", `Exposure.grantedHosts`). It asks for exactly that address and shows it
  whole (`Exposure.granted`) when it carries data (`carriesData`: user info in it, path and query together over 80
  characters, more than 8 path segments, or a query or segment over 64), unless a page fetched from that host linked to
  it (`Exposure.pageLinks`, from `notePageLinks`). Restricted and unattributed sessions keep exact-address approvals
  only and trust neither search results nor the question's hosts. Domain-like words in the owner's text count as hosts
  they typed only outside paths (not after `/`, `~` or a backslash) and not with a file-extension ending (`screen.mov`,
  `notes.zip`, `setup.sh`). The DNS relay refuses a query whose name it can't parse, whose QDCOUNT isn't 1 or whose
  labels have bytes of 0x80 or more. VM egress treats only `localhost`, `::1` and real 127.0.0.0/8
  addresses as local; hosts approved for the VM go to `Exposure.network` of a non-guest session. With no conversation running and
  others' text read within 15 minutes (`outsideRecently`), VM connections are asked about as a program left running (their own
  wording), and harness calls that can't be tied to a running turn are ambiguous instead of falling back to the last chat. The
  VM relay fails closed when Dictator can't be asked; it peeks until a whole TLS record or HTTP header block arrives (16 KB, 3 s),
  refuses TLS or HTTP that shows no name, names `localhost` or a loopback address, connects by the name it decided on (an
  address name must equal the destination), and decides other protocols on the destination address alone. If nftables or the
  rules can't load, boot blocks the agent's traffic with iptables or stops the gateway; a relay that isn't listening leaves the
  rules in place, so connections fail instead of going out unguarded.
- Ephemeral messages may never arrive or may vanish; nothing retries them. `GET /v1/telegram-bot` reports `username`, `user_id`,
  `inline`, `guest`, `paired` and `running`; `inline` and `guest` are false unless the bot is on and polling with an accepted token.

### Mini App for the bot (`TelegramBotMiniApp`, `MiniAppTools`, the `telegram-miniapp` plugin)

The agent builds the owner a Mini App on Telegram Serverless with the VM plugin `plugins/telegram-miniapp.md` (`tgapp`):
a public loader plus endpoints that run on Telegram's servers, served at `https://app<id>.tgcloud.ai/`. Dictator gets the
bot's updates by `getUpdates`, so the plugin never deploys `tgcloud/handlers/`. Telegram's answer on delivery: Serverless
handles updates itself and every deploy takes the bot's webhook back, even without handlers; the webhook can be removed
by hand afterwards and polling works until the next deploy.

State and where it lives:
- Default install (`Integrations.defaults`, `integrations.json`): pending → installed (`markInstalled`) → declined (the user
  removed it, `declined` lists the id) → installed again only by hand, which clears `declined`. `installDefaultIntegrations`
  runs once per boot after the agent is ready, only with VM internet, outside Lockdown and with a paired bot; a failed
  install is logged and retried on the next boot.
- Owner: `TelegramBotRunner.miniAppAccess` exists only with a token and an owner whose chat is their own private chat
  (`chatId == userId`). `tgapp new` and every `tgapp deploy` write `tgcloud/lib/owner.js` from `bot_mini_app`, so an edited
  or stale owner id never ships. Every template endpoint calls `requireOwner(ctx)` first; `ctx.initData` is verified by the
  platform, input never names the caller.
- What is public: the static folder holds only `index.html` (empty body and title) and `loader.js`, under 4 KB, which tgapp
  enforces. The loader calls the `app` endpoint once; only after `requireOwner` does it return the page (`tgcloud/lib/ui.js`,
  which tgapp bundles from `ui/` on every deploy) with its data, and the loader injects the style and runs the scripts as
  blob URLs (CSP `script-src 'self' https://telegram.org blob:`). Anyone else, or a page without initData, stays blank.
  Nothing is cached in the browser.
- Deploy proxy (`ServerlessDeployProxy`, `/harness/tgcloud/...` on the VM proxy): the Serverless token
  (`TGCLOUD_TOKEN`, `SecretVault.macOnly`) never leaves the Mac; `secrets.env`, every `env` reply and Mac MCP server
  environments leave it out. The VM's CLI gets `TG_CLOUD_API_URL` pointing here and the placeholder `app<id>:vm`;
  Dictator replaces it with the real token, never follows redirects with it (`NoRedirects`; a 3xx becomes a 502), and
  forwards only `GET /capabilities`, `GET /get`, `POST /static/prepare`, `PUT /static/blob/<sha256>`, `GET /migrate`,
  `POST /migrate` and `POST /deploy`, for the app id of the stored token only. `/run`, `/webhook`, `/webhook/sync` and
  anything else are refused. Every JSON body is parsed by `StrictJSON` (a repeated key, trailing text, a lone surrogate or
  nesting deeper than 32 is refused), checked for exact keys and types (no nulls, no booleans for numbers), and what goes
  upstream is rebuilt from the checked values, never the raw bytes: prepare sends `{manifest, config}`, migrate sends
  `{"dry_run": true}` with an optional schema or `{"apply": [ids]}` with only changes `GET /migrate` lists as good, and
  deploy sends Dictator's own module set.
- Server code (`MiniAppTemplate`, `MiniAppSpec`): Dictator owns all of it. The code modules (`lib/guard`, `lib/data`,
  `lib/tables`, the endpoints `app`, `load`, `saveProfile`, `saveCommands`, `tableList`, `tableGet`, `tableInsert`,
  `tableUpdate`, `tableDelete`) are read from the built-in recipe; `lib/owner` is written for the paired owner; `schema`
  and `lib/spec` are generated from the agent's `tables.json`, which `MiniAppSpec.validate` checks (1-20 tables of 1-30
  columns, names `^[a-z][a-z0-9_]{0,31}$` but not `id` or `updated_at`, types text with max 1-20000, integer and real with
  optional min and max, boolean, optional `required`, nothing else); `lib/ui` is a data module `export const UI =
  {"css", "scripts"};` that the proxy parses strictly and re-serializes. tgapp gets the files from `mini_app_files`,
  deletes everything else under `tgcloud/` and `web/`, and pushes. A deploy (with or without a manifest; changed sources
  only with one) must resolve, over the deployed modules from `GET /get`, to exactly Dictator's module names, every code
  module byte for byte (trailing whitespace aside) what Dictator generates for that spec and owner, and a page with no
  stored secret or token shape; the full generated set is forwarded, which also deletes deployed modules that aren't
  Dictator's.
- Custom server logic (not built): the only door for agent-written server code is a per-deploy owner approval that
  shows the diff of every module that differs from Dictator's generated set, asked every time whatever the session's
  taint and never remembered; until that exists, any module that isn't Dictator's is refused.
- Data tables: a deploy whose spec drops a table or column, or changes a column's type or `required`, against the
  deployed `lib/spec` asks the owner (`miniApp.migrate.*`) with the changes listed; a yes is kept for an hour and, after
  the deploy, Dictator itself applies the matching `warning` changes from `GET /migrate`. The VM can only apply `good`
  ones. Other publishes ask the owner only in a conversation that read others' text (a running tainted session, or
  others' text in the last 15 minutes); since the server code is Dictator's whatever the timing, a publish that waits
  that out changes only the page and additive tables. A successful deploy schedules the webhook reclaim (1, 3 and 8 s
  after, while the bot runner is enabled and the confirmation is on file). Replies that echo the token are redacted. The
  VM's own connections to `cloud.telegram.org`, `tgcloud.ai` and `*.tgcloud.ai` are refused before the guard.
- Serverless confirmation (`miniapp.json` in the harness folder, keyed by the bot id from the token and the owner's id):
  unconfirmed → confirmed by `confirm_serverless_ready`, which refuses a non-Serverless webhook, needs clean polling when
  no webhook is set, and asks the owner once; the text says every deploy takes the webhook and messages sent in the few
  seconds after a deploy may be lost. A Serverless webhook present at that moment is removed right after the approval. A new
  token or owner starts unconfirmed; nothing withdraws a confirmation. `tgapp deploy` exits with 4 until it exists and
  prints "This publishes your Mini App to app<id>.tgcloud.ai" before every push.
- Menu button (Telegram, per chat): default → web_app(url) via `set_bot_menu_app`, back via `reset_bot_menu_app`. Every
  call targets `chat_id = owner.userId`; no tool takes a chat, and nothing sets the default button or Main Mini App.
  Setting a different url or text asks the owner once (`controls.confirm`, on the Mac or in the bot); the same url and text
  already set is a no-op without asking. Reset never asks.
- Update delivery (Telegram, per bot): every push sets Serverless's webhook, and `getUpdates` fails with 409. Right after a
  successful push tgapp calls `restore_bot_polling`: a webhook on `cloud.telegram.org` or `*.tgcloud.ai` with the owner's
  confirmation on file is removed without asking (`deleteWebhook`, pending updates kept), then `getWebhookInfo` must be
  empty and the runner must poll again (`retryNow` ends the backoff; `pollingVerified(since:)` is a successful poll or a
  long poll still open after 2 s, both started after the removal, waited for up to 15 s). Any other webhook, or one without
  the confirmation, asks the owner. tgapp exits with 3 when polling isn't verified.
- Self-heal: the first 409 of an outage (`conflictExplained`, reset by the next successful poll) reads `getWebhookInfo` on
  the outbox. A Serverless host with this bot's and owner's confirmation on file is removed once and journaled once
  (`reclaimNote`), then `retryNow`; anything else is only journaled (`updates stopped arriving: …`). Updates Telegram
  delivered to Serverless between the push and the removal are lost.

| From | To | Trigger | Where |
|---|---|---|---|
| plugin pending | installed | boot with internet, no Lockdown, paired bot; or `install_plugin` | `Harness.installDefaultIntegrations`, `installIntegration` |
| plugin installed | declined | the user removes it | `Integrations.remove` |
| Serverless unconfirmed | confirmed | `confirm_serverless_ready`: no foreign webhook, clean polling or a Serverless webhook, owner approves | `MiniAppTools.call`, `TelegramBotServerlessConsent` |
| deployed tables | tables with a dropped table or column, or a changed type or required | the owner approves `miniApp.migrate`; Dictator then applies the matching warning changes | `ServerlessDeployProxy.deploy`, `applyApproved` |
| menu default | web_app | `set_bot_menu_app` approved (or already that url and text) | `MiniAppTools.call` |
| menu web_app | default | `reset_bot_menu_app` | `MiniAppTools.call` |
| polling | webhook (409, backoff) | every `tgcloud push` | Telegram |
| webhook (Serverless, confirmed) | polling | `restore_bot_polling` after the push, or the runner's first 409, no prompt | `MiniAppTools.reclaim`, `TelegramBotRunner.explainConflict` |
| webhook (other, or unconfirmed) | polling | `restore_bot_polling` approved by the owner | `MiniAppTools.call` |

Invariants:
- No agent-written code runs on the server: every module the proxy forwards is Dictator's, generated from its recipe,
  the paired owner and a validated tables spec; the agent's page is data inside `lib/ui` and runs only in the owner's
  webview. tgapp also refuses symbolic links, a static folder outside the project, anything in it but `index.html` and
  `loader.js` or more than 4 KB there, files other than .css and .js in `ui/`, files over 2 MB, keys and token shapes
  in `ui/`, `tables.json` and the config, web fonts, outside scripts and more than 60 KB gzipped in all; those checks only
  fail early.
- The VM never holds the Serverless token. tgapp gives the CLI only the proxy URL and `app<id>:vm` and strips
  `TGCLOUD_TOKEN`, `TGCLOUD_BETA`, `TGCLOUD_DEBUG`, `NODE_OPTIONS`, `NODE_PATH` and every stored secret.
- Dictator removes a webhook without asking only when its host is `cloud.telegram.org` or `*.tgcloud.ai` and the owner
  confirmed Serverless for this bot token and owner.
- A deploy from a conversation that read others' text asks the owner on every publish, through the proxy; clean
  conversations deploy without a prompt.
- The no-prompt webhook reclaim (`restore_bot_polling`, the post-deploy reclaim and the runner's self-heal) runs only
  while Dictator's bot runner is enabled.
- `set_bot_menu_app` accepts a Serverless address only for the app id of the stored token; another https site is named
  in the approval as one that receives the owner's sign-in.
- The Mini App tools are refused in Lockdown, in conversations others started, in guest and restricted answers.

## Issues

Confirmed bugs, most harmful first: rows from S1 to J5 could lose data, weaken Lockdown, leak a token or leave the agent wrongly running or stopped; S2 to D1 broke a feature for the user; the rest are rarer or cosmetic. Each row names a regression test that fails without its fix, or says why there can't be one. "Review fix" notes are regressions in these fixes that a reviewer pass found, fixed in later commits.

| # | Machine | Invalid transition | Fix | Test |
|---|---|---|---|---|
| S1 | Settings file | Every writer loaded `config.json`, changed it and saved the whole snapshot, so concurrent writers lost each other's changes. Connecting a provider kept its snapshot across a network key check of seconds: Lockdown turned on meanwhile was written back off, the VM restarted with internet and its old approval setting while `isLockdown` still said on, and the restore point was lost | `Harness.changeConfig` serializes load → change → save; key checks run before it. Review fix (R4): the first version set the Lockdown copy before the save, so a failed save left it out of step with the file; it is now set after the save. Review 2 fix: switching to a new custom endpoint re-checks it wasn't removed since its id was reserved | `SettingsTests.testLockdownTurnedOnWhileAKeyIsCheckedStaysOn`, `testLockdownThatCouldNotBeSavedIsNotEnforcedOrLiftedInMemory` |
| L6 | VM lifecycle | `machine` (and for a boot `currentLink`/`currentMachine`/`currentProxy`) were set before `try machine.start()` and kept when it threw (bad configuration, a full disk), so `isRunning` stayed true until relaunch: no Start, no boot retry, no install, and Stop did nothing; provisioning also left its 30 s watchdog running | each attempt remembers the VM it created; `abandonUnstarted` clears the handles only if they still point at it; the maintenance disk copy, the provisioning watchdog and both timeout timers are cleaned up too. Review 2 fix: with the VM dropped, boot retries now ran, and each throw left the "booting N" marker, so the retries escalated to a clean-snapshot reset and the second one deleted the backup of the agent's disk; a throw now restores the marker it overwrote (or removes it after a reset already done), since a guest that never ran isn't a crashed boot. Review 3 fixes: the same restore now also follows a start that Virtualization refuses asynchronously (`neverStarted`), and a boot that had already reset the disk (fresh start, or a missing disk) removes the marker instead of restoring "kept" | `VMServerTests.testAVMThatCannotStartLeavesNothingRunning`, `testABootThatCannotStartDoesNotCountAsACrashedBoot` |
| J1 | Chat goal | A goal check that finished after `/goal` set a new goal applied its verdict to the new goal: filed it achieved or impossible with the old reason, or wrote the old reason into it and started an extra turn | every step carries the id of the goal it checked; `finish`, `continueGoal`, `run`, `handle`, `pause`, `clear`, `waitForBackground`, `clearWaiting` and scheduled kicks act only while that goal is still the chat's goal | `ChatGoalsTests.testACheckOfAReplacedGoalNeverTouchesTheNewGoal` |
| L1 | VM lifecycle | Stopping the maintenance VM of the default plugin install `run()` does before boot (Quit, a volume eject, storage Change…, Install of another plugin) failed that install: `run()` recorded a default-plugin failure (3 strikes skip it for good) and went on to boot the agent during the quit, or ahead of the user's own install, which then waited for the agent to stop | `Harness.stop()` marks the VM (`stopRequested`); a marked maintenance stop ends as `VMStopRequested`, which ends the start with nothing recorded (`Harness.endsStart`). Stops by the install timeout or by Cancel keep their meaning. The VZ path itself has no xctest; the decision and the mark are tested | `VMServerTests.testStoppingTheVMDuringAPluginInstallEndsTheStartInsteadOfFailingThePlugin` |
| T1 | Broker request, outbox | A message Telegram had already taken (its handler queues the post, then answers) whose answer came late was `.timedOut`/`.appStopped`, which the outbox treats as unanswered: it re-sent the message with a new id every 5–35 s, with no limit while the answer path stayed slow, posting it again each time | Outbox delivery uses `ActionBroker.notifyOnce`: a request Telegram took and didn't confirm in time while still polling is `.unconfirmed` and counts as delivered; one it took before it stopped polling (`.appStopped`), or never took, is sent again. Other actions keep `.timedOut`. Review fix (R1): the first version also counted a take followed by a Telegram crash as delivered, losing that message. Review 2 fix: R1 compared against the 30 s deadline, which always comes before the 40 s connection grace, so it never fired; now Telegram polling again after the take (its loop takes, handles, answers, then polls) counts as handled, and the broker waits past the deadline for that or for the connection to drop (re-checking after every wake: the first version only checked when its wait timed out, and Telegram's polls kept waking it, so it hung while Telegram polled; the full suite caught it) | `BackgroundTasksTests.testAMessageTelegramTookIsNeverSentTwiceButARefusalIsDropped`, `ActionBrokerTests.testADeliveryTelegramTookIsReportedAsTakenNotTimedOut` |
| A3 | MCP servers | A remote server's OAuth tokens were keyed by id only, so saving it with a new URL (`add_mac_server` with an existing id) sent the old and renewed Bearer tokens to the new host | `MacMCP.save` drops the tokens, `refreshedAt`/`refreshFailedAt` and `lastChallenge` when the URL changes | `MCPRemoteTests.testASignInNeverFollowsAServerToAnotherAddress` |
| L2 | VM lifecycle | A storage move could copy the disk while a restart booted from it: an `ensureRunning(restart:)` (idle restart, unresponsive agent, settings change) during the move's stop set `restartAfterStop`, `start()` ran right after the move's `perform` was dispatched, `run()` passed `isMovingStorage` before `moveStorage` set the flag, and the move later deleted the old `vm/` under the running guest | while `storageProgress` is set (from the user's confirmation to the end of the move) the controller neither starts, restarts nor provisions (`HarnessController.mayStart`, `restartsWhenAsked`); the move starts the agent again itself. Review 2 fix: a boot retry that fires during the move is put off, not dropped | `BackgroundSetupTests.testNothingStartsTheAgentWhileItsDiskIsBeingMoved` |
| J5 | Background task | A task whose VM died on its own (not through `stop()`) was marked failed and reported "Background task failed" when its transport error arrived while the link was still current; one whose error arrived after the next boot had already resumed tasks sat `.running` in `interrupted` until the boot after, holding a slot and keeping its chat's goal waiting | a transport failure on the current link whose `/health` is dead too (`Harness.agentWasDown`) counts as an interruption; a task parked after a newer link is up resumes at once. A dropped connection with the agent still answering stays a failure. Review 3 fixes: a gateway that restarted inside the same VM left the task parked until the next VM boot, so the watchdog's good probe now resumes parked tasks (`hasInterrupted`); an old attempt ending after a newer one began started a third run beside it, so only the current attempt parks or finishes the task | `PendingRequestsTests.testABackgroundTaskWhoseVMDiedOnItsOwnWaitsForTheAgentInsteadOfFailing`, `BackgroundTasksTests.testRunningTasksAreLimited`, `PendingRequestsTests.testAnOldAttemptEndingLateNeitherFailsNorRestartsTheTask` |
| S2 | Permission files | The app's pages saved their whole in-memory copy, read only when the page appeared, so a chat the agent blocked while the page was open came back unblocked at the user's next toggle; the agent's tools held a copy across the Mac approval dialog, so a rule the user tightened meanwhile was saved back looser | `change(at:)` reloads under a lock and applies one field; pages and tools use it | `VMServerTests.testAChangeMadeWhileTheMacAsksIsKept` |
| P1 | Phone call | Limits were checked under the lock, then released across the user's OK and `provider.start`, so two parallel `call` tools both passed a limit of 1 (two real calls, or past the daily limit) | the slot is reserved as `placing` before the lock is released | `PhoneCallsTests.testACallWaitingForTheUsersOKHoldsItsSlot`, `testARefusedCallGivesItsSlotBack` |
| J2 | Loops, automations, hooks, timers, missions, custom agents | A new item took `max(ids)+1`, so after removing the newest item the next one reused its id, and work still in flight for the removed item landed on the new one (an old loop run posted under the new loop and could end it, an automation's write-back, a hook's queued batches, a timer's retry) | `IdCounter` keeps the last id in `<store>.last-id` and gives `max(saved, max(ids)) + 1`, so ids stay unique across restarts and existing files keep counting; a cancelled timer drops `firstTry`. Review follow-up: custom agents had the same `max+1` ids, referenced from missions, groups and chat ties; they use `IdCounter` too | `ItemIdsTests.testARemovedItemsIdIsNeverGivenToANewOne`, `testIdsContinueAfterTheExistingOnes` |
| L3 | VM lifecycle | Signing out of ChatGPT while the agent ran suspended its link and set `.starting` "Switching model provider", but the controller doesn't start without a model, so the phase stayed Starting and every chat failed until another provider was chosen | With no model left, `credentialsDidChange` stops the VM (its tasks are marked interrupted and resume after the next sign-in); a switch to another model still restarts | `ChatGPTConnectTests.testSigningOutOfTheModelWhileTheAgentRunsStopsItInsteadOfStartingForever` |
| T2 | Pending request | Stop on a message being answered again after a restart called `onDropped` → `goals.kickNow`, so in a goal chat the Stop made the agent start working on the goal again at once, where Stop on a live turn clears the goal | a stopped replay calls `onStopped`, wired to `goals.turnFailed(.cancelled)` like a live Stop; `onDropped` stays for a message given up on | `PendingRequestsTests.testStoppingAReplayedMessageEndsItWithoutAskingToSendItAgain` |
| A4 | MCP servers | `client(for:)` started a server from the caller's copy, which could be minutes old after the confirm dialog, and stored it unconditionally; a server changed or removed meanwhile kept a process or connection with old settings or secrets, and an old start failure blocked the new config | `client(for:)` re-reads the saved, enabled server under the lock and captures `(epoch, generations[id])`; `save` (on a client-affecting change), `remove`, `stopAll` and `shutdown` bump it; a start that finishes on a changed generation is stopped, not stored, and its failure isn't recorded | `MCPRemoteTests.testAServerChangedWhileItStartsIsNotKeptWithItsOldSettings`, `testAServerRemovedWhileItStartsLeavesNothingRunning` |
| A1 | CLI sign-in | A cancel clicked before the UI showed `.finishing` cancelled a session that had already saved its token and was reading the account, leaving the token in the vault and the CLI logged in while the UI showed signed out; a cancel that landed as the login exited 0 left the CLI logged in | `cancel()` does nothing on `.finishing`/`.connected`/`.failed`; the move to `.finishing` and the cancel check happen under one lock; a login that ends already cancelled runs the CLI's logout. Residual: a cancel between the login's exit and the next poll returns without a logout, since the session can't prove that login was its own | `CLISignInTests.testACancelAfterTheTokenWasSavedDoesNotLeaveASavedButCancelledSignIn`, `testALoginThatEndsAsItIsCancelledIsSignedOutAgain` |
| A2 | CLI sign-in | Disconnect ignored the VM logout's result (and `disconnect` ignored its exit code) and always said "signed out", even with the VM off; the CLI's own credentials in the VM survived, so the agent kept access while the UI said it hadn't | `disconnect` fails when the logout exits non-zero and the CLI still reports an account; the app then keeps the account shown and says to start the agent and disconnect again (the token is removed either way) | `CLISignInTests.testADisconnectWhoseLogoutFailedIsNotReportedAsSignedOut` |
| L8 | Setup card | The card froze on "Setup stopped" after any `.failed` past provisioning (a default plugin install, a failed boot) even when the agent then reached `.ready`; Try Again then rebuilt the provisioned VM from scratch (download and agent install, 10+ minutes) | `.ready` recovers a failed card (`SetupProgress.recover`, then `complete`); Try Again on a provisioned, current VM resumes the card and starts the agent (`HarnessController.retrySetup`); an outdated or unprovisioned VM is still set up again. Review 2 fix: only a failure at the Start step resumes; after a failed Rebuild the disk is raw Debian while the old snapshot still says set up, so that is set up again; Try Again that can't start says why; `recover` reopens only the Start step, so steps that failed earlier ("Installs later") keep their state | `VMServerTests.testASetupThatFailedAfterProvisioningRecoversWhenTheAgentComesUp`, `BackgroundSetupTests.testTryAgainAfterAFailedStartStartsTheAgentInsteadOfRebuildingIt` |
| D1 | Dictation indicator | Turning the indicator Off during a session dropped the HUD's later events: the recording pill stayed up, or a job id was never removed and every later session ended showing "transcribing" until relaunch | the settings delta flags `hudTurnedOff` and the controller sends the HUD `.reset` then | `DictationControllerRulesTests.testTurningTheIndicatorOffClearsWhatItWasShowing` |
| L2b | Agent update | Between an agent update's stop and its restore point (an APFS clone of `disk`), an idle restart, a boot retry or a mount event could `start()` the agent on that disk; on a non-APFS drive the restore point could be torn and a later rollback wrote it back | while the step is `.restorePoint` the controller doesn't start the agent, except for the update's own start (`startingForUpdate`) | `BackgroundSetupTests.testOnlyTheUpdateItselfStartsTheAgentWhileItMakesItsRestorePoint` |
| L4 | VM lifecycle | The boot-timeout give-up set `.failed` "press Start" but left the VM running, so the UI offered Stop, not Start, and nothing watched the link any more | the give-up stops the VM with `stopFailure` set; `onStop` keeps `.failed` with that reason and completes without a boot retry. Review 2 fix: the give-up sets `stopFailure` and stops on the main queue | `VMServerTests.testAFailureThatStopsTheVMIsStillShownAfterTheStop` |
| J3 | Mission | A deadline the agent moved during the deadline wake was marked noted, so the new deadline never woke the mission | `settle` marks the deadline noted only if it is unchanged since `takeDue`; `update(deadline:)` clears `deadlineRetryAt` | `MissionsTests.testADeadlineMovedDuringItsWakeStillWakesTheMission` |
| J4 | Mission | A follow-up that kept failing posted "I'll try again in 30 minutes" every 30 minutes forever | `failedWakes` (persisted) counts failures in a row: the first posts, the second is quiet, the third stops re-arming and posts once that follow-ups are paused; a wake that runs clears the count. Review fix (R3): the count also restarts when the agent sets a follow-up or deadline again, or the next single failure paused the mission at once | `MissionsTests.testFollowUpsThatKeepFailingPauseInsteadOfPostingForever`, `testAMissionPickedUpAgainGetsItsRetriesBack` |
| A5 | MCP servers | A 401 retry asked for a renewed token without naming the refused one, so a fresh sign-in stored meanwhile with no refresh token was taken for the refused token and deleted | `MCPHTTPClient` passes the refused bearer to `accessToken(_:refresh:rejected:)`; a stored token that differs from it and hasn't expired is used as is | `MCPRemoteTests.testARefusedOldTokenDoesNotSignOutASignInThatJustReplacedIt` |
| A6 | MCP servers | `MCPTokenStore.set` for one server wrote the cached copy of the others, so another server's rotated refresh token that had failed to save (kept only in `unsaved`) was dropped from the Keychain; after a restart that server used its spent token and was signed out | `set` writes the `unsaved` overlay along with its own change and clears it on success; the store takes read/write closures so a failing Keychain can be tested | `MCPRemoteTests.testATokenThatCouldNotBeSavedIsWrittenWithTheNextSave` |
| L7 | Plugin install | `pluginInstallCancelled` was reset only by `beginPluginInstall`; after any Cancel the batch default install stopped after the base disk and reported cancelled (then every plugin installed again one at a time), and a disk-plugin failure was reported as a cancel and never counted | the batch install and the disk-plugin install, which have no progress record to cancel, clear the flag when they begin | none: the flag is read only after a VM boots, which xctest can't do |
| L14 | Plugin install | A batch or disk install clearing a stale cancel also cleared the cancel of a user's install still waiting for the agent to go idle, so that install went ahead | `clearPluginInstallCancel` leaves the flag while a tracked install is active | `VMServerTests.testABatchInstallKeepsACancelForAnInstallStillWaiting` |
| D2 | Dictation capture, gesture | The 15-minute cap stopped through `.menuStop` without `.releaseGesture`, so a locked shortcut stayed `.locked` and the next press only finished a capture that no longer existed | the cap releases the gesture after stopping | `DictationSessionDriverTests.testARecordingLeftOnStopsItselfAfterFifteenMinutes` |
| D3 | Dictation microphone | A warm mic start that failed only set `micWarm = false`; a session in the 10 s retry window assumed the mic was open, played the start tone, recorded nothing and ended "silent" with no error, and a recording in progress just went quiet | a failed warm start fails the current capture through `driver.microphoneFailed` and turns `warm` off in the session options (`warmMicFailed`), so new sessions open the mic themselves and report a failure; a warm start that works turns it back on. Review 4 fixes: a session closing its own mic as the warm mic came back could leave dictation "warm" with the mic off, so a session never closes the mic while the controller wants it warm (`link.microphoneWarm`); a retry failing in fallback mode no longer fails a capture that hadn't opened the mic yet; a deferred rebuild runs at once if the recording already ended | none: `DictationController` (app target) has no unit-test harness; dictation and app suites pass |
| D4 | Dictation microphone | A settings or readiness change (release while idle, dictation off, engine unusable) stopped the mic on its queue in the middle of a recording, without telling the session; the rest of the recording was lost silently | `applyMicrophone` defers a change that would stop the mic while a session records (`microphonePending`) and applies it when the session ends | none: app target |
| D5 | Dictation microphone | A mic rebuild checked for a recording on the driver queue, then hopped to main and the mic queue; a cold session starting in between had its freshly opened mic stopped by the rebuild | the mic queue checks for a recording again right before rebuilding and defers the rebuild (`rebuildPending`) if one started | none: app target |
| A9 | App update | The two-install cap was checked only in `restoreReady`; an appcast before it finished (its codesign check takes seconds), or a staged app that vanished, let the same build be offered and installed a third time, bringing back the relaunch loop | `appcast` and `markInstalling` read the persisted attempt count and block the build there too (`blockAfterAttempts`) | `AppUpdatesTests.testABuildThatFailedToInstallTwiceIsNotOfferedOrInstalledAgainEvenBeforeTheRestartCheck` |
| A7 | App update | A late `archive(N)` set `.ready(N)`/`.failed(N)` over a newer `.available(N+1)`, so the older build installed (one extra restart) and the newer one's progress and handover were refused | `archive` publishes its result only while the state is still `.verifying(N)` (`set(_:ifVerifying:)`, under the lock); a superseded check drops its staged copy | `AppUpdatesTests.testAnOlderBuildCheckedLateDoesNotReplaceANewerOffer` |
| A12 | App update | An appcast arriving while the app quit for the second install attempt turned `.installing` into "failed after 2 tries", though the swap still went ahead | the two-try check runs after the "already installing this build" early return | `AppUpdatesTests.testABuildThatFailedToInstallTwiceIsNotOfferedOrInstalledAgainEvenBeforeTheRestartCheck` |
| T4 | Live turn | Repeated `tool_progress` lines for one tool are stored as one event but counted one by one by Telegram, so a reattach's `after_events` skipped stored events the client had never seen (their progress lines vanished after a reconnect) | each stored event carries the sequence number of its latest emission; a reattach sends the events newer than the client's count (also covers events trimmed past `maxEvents`) | `LiveTurnsTests.testAReattachAfterRepeatedProgressForOneToolMissesNothing` |
| T5 | Agent link per chat key | Stop pressed while the agent was sending the files its reply printed (`sendMedia`, after the last stop check) answered `stopped`, yet the turn ended `.done` and its text was posted | the stop flag is checked again after `sendMedia`; a stopped turn ends `.cancelled` | `StopBeforeSendTests.testAStopWhileTheAgentSendsTheRepliesFilesEndsTheTurnAsStopped` |
| T3 | Pending request | A stall followed by one failed `/health` made a turn `.transport`, and its message was replayed with "you were restarted" although the VM wasn't, while the agent might still run the first copy (tools and messages twice) | decided with the user: an interrupted entry remembers the link it was cut off on (`interruptedLink`, `AgentLink.identity`); replayed on the same link, it carries `reconnectedNote` (check recent messages and tool results, don't repeat what went through); after a restart the old note stays. Review fix: only a transport failure (the message reached the agent) records the link, and the note no longer claims the agent wasn't restarted, since its gateway can restart inside the same VM | `PendingRequestsTests.testAReplayWithoutARestartAsksTheAgentToCheckBeforeRedoing` |
| T7 | Agent link per chat key | Stop while the user's message waited in ChatLocks cancelled the turn holding the key (a replay, a /goal step or a /loop run), and then the user's message ran anyway | decided with the user: Stop stops everything in the chat. Each turn notes a per-chat stop counter before it queues; Stop bumps it, and a turn that gets the lock after a Stop ends as stopped without reaching the agent; messages sent after Stop run. Review fix: only the user's Stop (`cancel(chat:dropQueued: true)`: `/v1/cancel`, group Stop) drops queued turns; `/goal clear` stops the goal's step and leaves the user's waiting message alone | `StopBeforeSendTests.testStopEndsTheRunningTurnAndTheMessageQueuedBehindIt`, `testClearingAGoalStopsItsStepButNotTheMessageWaitingBehindIt` |
| T9 | Agent link per chat key | A background task's transport error ran a health probe that, on failure, marked the link not ready, so every other chat got "the agent is still starting" for 15–60 s on one task's check | decided with the user: the task's check (`probe(updatesReadiness: false)`) only decides whether the task waits for a restart; readiness stays the watchdog's, and a failed task check makes the watchdog probe at its next 15 s tick (`wantsProbe`) | `PendingRequestsTests.testABackgroundTaskWhoseVMDiedOnItsOwnWaitsForTheAgentInsteadOfFailing` |
| D6 | Dictation capture | Cancel (menu or shortcut) during the 200–300 ms release tail hit `cancel()`'s `phase != .finishing` guard and was dropped, though the menu still offered it, and the text was pasted | a cancel during the tail marks the capture `cancelled` (cancel tone once); `captured` then ends it as cancelled instead of making a job | `DictationSessionTests.testACancelDuringTheReleaseTailCancelsInsteadOfPasting` |
| L5 | VM lifecycle | The Mac-full `.failed` was overwritten by `.stopped` when the stop it asked for landed (`onStop` with no error), so the reason vanished from the status | the Mac-full stop sets `stopFailure`; `Harness.phaseAfterStop` keeps `.failed` with it | `VMServerTests.testAFailureThatStopsTheVMIsStillShownAfterTheStop` |
| L9 | Plugin install | `defaultPluginFailures` (a struct) was mutated on main (`record`, `skips`) and from a detached task and the proxy's tool thread (`clear`) with no lock | every access goes through `stateLock` (`pluginFailureSkips`, `recordPluginFailure`, `clearPluginFailures`) | none: a data race isn't reproducible in a test |
| L9b | Plugin install | `installIntegration` blocks up to 660 s and then marked the plugin installed even if the user removed it meanwhile, so it came back as installed | `remove` notes when it ran; an install's completion marks the plugin installed only if it wasn't removed after the install began (the guest's own `plugin_installed` report isn't covered). Review 4 fix: that install also reports failure, so the app no longer says the removed plugin is installed | `IntegrationsTests.testAPluginRemovedWhileItInstallsStaysRemoved` |
| L10 | VM lifecycle | `HarnessVirtualMachine.stop` called Virtualization off the VM's queue from background threads (the boot-timeout give-up, the Mac-full stop in `watchTick`, and now the sign-out stop), while `setMemoryTarget` and `connectToGuest` already hop to main | `stop(graceful:)` hops to main when called elsewhere. Review fix (R5): `Harness.stop()` itself also read `machine` and wrote its marks off main (sign-out, Mac full); it now hops to main too, carrying the failure reason (`stop(failing:)`) | none: Virtualization doesn't run under xctest |
| L11 | Controller run control | The controller's `install()` completion never called `finishStopping()`, so a quit during a manual plugin install waited its full 30 s fallback, and a storage move queued behind the install waited for the next stop | the completion drains `stopWaiters` like the start and provision completions | none: `HarnessController` isn't built in tests |
| L12 | Settings file | `removeModelAccount` checked "in use" on a copy read before `changeConfig` and removed the key first, so removing an endpoint at the moment another request switched to it removed the active endpoint and its key | the check runs inside `changeConfig`; the key is removed only after the config no longer uses it | none for the race; the refusal itself is covered by `PairingTests` |
| L13 | Background task | `prepareForRestart`, run by every stop on the main thread, posted one "restarting" note per running task through the broker and waited for each, up to 30 s apiece if Telegram was slow, freezing the app's UI | the notes are posted from one background block, in order. Review 4 fix: each note checks, when it's sent, that its task still waits to resume, so a late note can't follow the task's "resumed" or "done" | `PendingRequestsTests.testAStopDoesNotWaitForTelegramToTakeTheRestartNotes`, `testARestartNoteForATaskAlreadyResumedIsNotSentLate` |
| A10 | Token renewal | The 60 s backoff after a failed renewal applied only while the old token still worked; with no usable token (expired, or dropped after a 401) every model or Gmail call hit the token endpoint again | inside the backoff with no usable token, `accessToken` fails at once with a retryable error | `ChatGPTTests.testAFailedRenewalWithNoUsableTokenWaitsBeforeTheNextTry`, `GoogleRenewalTests.testAFailedRenewalWithNoUsableTokenWaitsBeforeTheNextTry` |
| A11 | Claude Code job | A job stopped at its 3 h limit set `error` to "stopped: …", which `result` read as failed (only the exact "stopped" counted), and a summary that arrived in the 5 s grace was hidden | `result` treats "stopped: …" as stopped and shows a summary a stopped job has | `ClaudeCodeJobTests.testTwoChatsCantStartJobsInOneFolderAndAJobThatNeverEndsIsStopped` |
| J11 | Mission contact | Each wake tells the agent to set the next follow-up, which changed `followUpAt`, so `settle` skipped the contact: `followUps` stayed 0 and "stop chasing them" after 3 follow-ups never came | every successful wake counts for a contact who hasn't answered; an answering status resets the count | MissionsTests.testFollowUpsTheAgentReArmsDuringTheWakeStillCountTowardTheCap |
| J12 | Chat goal | `step` scanned the agent's last reply for "rate limit", "quota", "unauthorized", "http 401", so a goal about rate limiting paused itself and `/goal resume` paused it again from the same reply | the reply must carry one of Hermes's or Dictator's own error phrases ("retrying won't help", "rejected the model key"…) first (`replyPauseReason`), and `resume` records the reply it paused on (`resumedPast`) so the next step doesn't pause on it again | ChatGoalsTests.testAGoalAboutRateLimitsOrHTTP401IsNotPausedByItsOwnReply |
| Q1 | Agent question | The `tasks` bridge ran one call at a time, so an asked agent's own task call (or its question to a third agent) waited behind its asker's still-open `ask_agent` until the bridge gave up after 320 s | asks, delegations and the list tools are `parallelTools`; tools that change something keep their order | `TaskBridgeTests.testAnAskedAgentCanUseTheTaskToolsWhileItsAskerWaits` |
| Q2 | Agent question | Stop in the asking chat, group or delegated job left the asked agent's turn running, and a question nobody answered ended only when the bridge timed out, with no reason | `CustomAgents.stopAsks` cancels the sessions in `asked`, nested ones too; `AskDeadline` stops the question after `askTimeout` and says so | `AgentAskStopTests.testStoppingTheAskingChatStopsTheAgentItAsked`, `testStoppingReachesAnAgentAskedByTheAskedAgent`, `testAnAgentThatDoesNotAnswerInTimeIsStoppedAndTheCallerIsTold` |
| Q3 | Agent question | The session was chosen twice (in `answer`, then again in `ask`), so a chat that became busy in between ran the question in a side session while its chain was recorded under the chat key, and the asked agent's own questions lost their loop guard | chosen once and passed down | `AgentAskStopTests.testTheQuestionRunsInTheSessionItsChainWasRecordedUnder` |
| Q4 | Tool step | `toolStarts` kept each chat's last step until its turn ended: a chat whose `ask_agent` had returned still took another chat's `ask_agent`, and an asked agent's call that arrived before its own step event was given to its asker, whose open call matched; the wrong chat then got the report, the loop guard and the account | steps are kept per call id and dropped when they complete; a tool request claims the step it matched and other requests pass over it | `ToolAttributionTests.testAFinishedCallNoLongerAttractsAnotherChatsCall`, `testAnAskedAgentsCallIsNotTakenForItsAskersOpenCall` |
| Q5 | Agent question | A caller without a known session was held to the union of every open chain, so three chats each asking one agent made a fourth question fail as "3 levels deep" | the deepest single chain (or the one ending with the agent named in `from`), plus a cap on open questions | `AgentAskStopTests.testACallerNobodyCanNameIsHeldToTheDeepestChainNotToAllOfThemTogether` |
| Q6 | Agent question | The deadline cancelled the asked agent's turn but not the questions that agent had asked, which ran on to deadlines of their own | the deadline calls `stopAsks` for the question's session | `AgentAskStopTests.testAnAgentStoppedAtItsDeadlineTakesTheAgentItAskedWithIt` |
| Q7 | Agent question | Stop and the deadline cancelled by session key: a question still queued behind another turn in that session got that turn cancelled instead, and a question that had just finished got the next turn cancelled | `AskDeadline` knows whether the question's own turn runs; a waiting one is refused at `begins`, a finished one is left alone | `AgentAskStopTests.testAQuestionStillWaitingForItsTurnIsRefusedAndTheTurnBeforeItIsLeftAlone`, `testAQuestionIsStoppedOnceAndOnlyWhileItRuns` |
| Q8 | Agent question | A Stop that arrived between the tool call and the moment the question was registered found nothing to stop, and the question ran | the Stop is remembered for 60 s and compared with the time of the call | `AgentAskStopTests.testAStopThatArrivesWhileTheQuestionIsBeingPlacedStillStopsIt` |
| Q9 | Agent question | The name in `from` became the sender shown in Telegram, so any caller could sign a question with another agent's name | the sender is the calling session's agent; no known session shows nothing | `AgentExchangeTests.testANameThatCameWithTheCallNeverBecomesTheVisibleSender`, `testAnAskerNobodyCanNameShowsNoCaption` |
| Q10 | Agent question | A question asked from inside a delegated job named the job's run key as the caller's chat, which no Telegram chat matches, so it was shown only when the asked agent's chat had been opened before | the run key is mapped to the chat the job reports to | `AgentExchangeTests.testAQuestionFromADelegatedJobIsShownForTheChatTheJobReportsTo` |
| Q11 | Agent question | With several questions open, the 32-call gate of the tool bridge could fill with questions waiting on each other | `maximumOpenAsks` is 12 | `AgentAskStopTests.testOnlySoManyQuestionsBetweenAgentsWaitAtOnce` |
| T13 | Outbox | Exchanges between agents were saved in `outbox` beside reports: an older build read them back as the assistant's own messages; one Telegram refused was offered 12 times, holding the reports behind it; one was dropped as "too old a Telegram" when Telegram disconnected between the two checks | saved under `exchanges` with their place among the reports; dropped on the first answered refusal; dropped for missing features only while Telegram is still connected | `AgentExchangeTests.testAWaitingExchangeIsSavedWhereABuildThatCantShowItWontReadIt`, `testAnExchangeTelegramRefusesIsNotOfferedAgain`, `testAnExchangeIsKeptWhenTelegramLeavesBeforeItSaysWhatItUnderstands` |
| T14 | Broker request | Every call waited its own 90 s for a Telegram that was closed, so a turn with five Telegram calls waited 450 s before it could say Telegram isn't open | one shared deadline per absence, 5 s afterwards and when Telegram left more than 5 minutes ago | `ActionBrokerTests.testOnlyTheFirstCallWaitsLongForATelegramThatIsGone`, `testCallsThatArriveWhileOneWaitsShareItsDeadline`, `testATelegramThatLeftLongAgoIsNotWaitedForLikeOneThatIsRestarting` |
| J13 | Background task | A job delegated from inside a delegated job took the first job's run key as its chat: its report couldn't be delivered and its wake ran a turn in the first job's finished session | the run key is mapped to the session the first job reports to; a job that ended starts nothing; work isn't handed back to the agent waiting for it | `AgentDelegationTests.testAJobHandedOnByADelegatedJobReportsToTheChatThatStartedTheFirst`, `testAJobThatEndedCannotStartNewOnes` |
| J14 | Background task | Retry restarted a delegated job as a plain task: no role, no lane, no wake | `retry` rebuilds the delegation from the task; an agent that was removed is an error | `AgentDelegationTests.testRetryingADelegatedJobKeepsItsAgentAndHowItReports` |
| J15 | Background task | `wakeDepth` held one value per session and the first of two overlapping wakes cleared it, so jobs started from the second wake began again at depth 0 and the delegation depth limit never came | one level per wake in progress | `AgentDelegationTests.testAWakeThatEndsDoesNotResetTheDepthOfOneStillRunning` |
| Q12 | Tool step | The request of the only running chat chose that chat without claiming its step, so when a second chat started (the agent it asked) and called the same tool before its own step event, the open unclaimed step took that call: wrong caller, chain `[C]` instead of `[B, C]`, wrong sender and account | the single-chat path claims the step, or leaves a claim that the step takes when it arrives | `ToolAttributionTests.testACallFromTheOnlyChatMarksItsStepSoALaterChatsCallIsNotTakenForIt`, `testACallThatArrivesBeforeItsStepTakesTheStepWhenItComes`, `testAStepThatNeverComesIsForgottenWhenTheRequestEnds` |
| Q13 | Tool step | Of two chats calling the same tool together, the first request took the newer step and claimed it, so the second got the older: both wrong, where before claims one was | fresh unclaimed steps are taken oldest first | `ToolAttributionTests.testTwoChatsCallingTheSameToolTogetherEachGetTheirOwnCall` |
| Q14 | Tool step | A step that names no tool (`tool_call` without a label) was claimed by the request that guessed it, so the chat's next call under it was passed to another chat | only steps that name the tool are claimed | `ToolAttributionTests.testAnUnnamedStepIsNotKeptByTheCallThatGuessedIt` |
| Q15 | Tool step | A request nobody could place was placed by a later lookup when a step arrived meanwhile, and a request whose chat's turn ended mid-call was handed to the chat still running, so one request could name two chats (the question recorded under one, shown in the other) | the first answer of a request is kept for all its lookups | `ToolAttributionTests.testARequestNobodyCouldPlaceKeepsItsAnswerWhenAStepComesLater`, `testARequestKeepsItsChatAfterThatChatsTurnEnds` |
| Q16 | Agent question | A question stopped or timed out while it still waited for its turn stopped the questions recorded under its session, which belong to the turn in front of it, and marked that session as stopped | Stop and the deadline go down only through questions that were running | `AgentAskStopTests.testAQuestionStoppedWhileItWaitedTakesNobodyElsesQuestionsWithIt`, `testAQuestionThatRanOutOfTimeWhileItWaitedTakesNobodyElsesQuestionsWithIt` |
| Q17 | Agent question | `maximumOpenAsks` was read before the chain was recorded, so questions arriving together all passed it; a caller without a known session that named an agent in no open chain started at depth 1 beside a chain three deep | the limit is checked where the chain is recorded; an unmatched name counts as deep as the deepest open chain | `AgentAskStopTests.testQuestionsAskedAtTheSameMomentCannotPassTheLimitTogether`, `testANameThatEndsNoChainDoesNotGetAroundTheDepthLimit` |
| J16 | Background task | `start_background_task` called by a job that had ended (its run still open in the agent) dropped the ended run from the callers and started the task for another chat | the raw caller is looked up first; a run key with no running task is refused as `endedParent` | `AgentDelegationTests.testACallFromAJobThatEndedDoesNotStartATaskForAnotherChat` |
| T15 | Outbox | An exchange was counted as refused when Telegram reconnected between the look that skipped the offer and the look that counted the refusal, and dropped unseen | a refusal counts only for an item that was offered | `AgentExchangeTests.testAnExchangeIsNotCountedAsRefusedWhenItWasNeverOffered` |
| Q20 | Tool step | A chat that called `start_background_task` while a job of its own was running, with no step naming the tool, was refused with "no chat to report back to": the kept answer held the raw keys, and the second lookup didn't see that the chat and its job are one caller | kept keys that all resolve to one session are that session | `AgentDelegationTests.testAChatWithAJobOfItsOwnCanStartAnotherWhenNoStepSaysWhoCalled` |
| Q21 | Tool step | A request placed with a job whose task ended before the request did was placed again, with the chat still running; a request that came when nobody was answering was given to a chat that began afterwards, and took its step | a chosen job that no longer runs answers nobody (`start` says `endedParent`); "nobody is answering" is kept like any other first answer | `ToolAttributionTests.testACallOfAJobThatEndedMeanwhileIsNotGivenToTheChatThatIsLeft`, `testACallThatCameWhenNobodyWasAnsweringIsNotGivenToAChatThatBeginsLater` |
| Q22 | Tool step | A claim left for a step that never came outlived the turn it waited on (up to 10 s, while its request was still served), so the next turn's step of the same tool went to the old request | the claims of a chat are dropped when its turn ends | `ToolAttributionTests.testAStepAwaitedByACallOfAnEndedTurnIsLeftForTheNextTurn` |
| Q23 | Agent question | A question let through at the depth of the deepest open chain recorded only its own two names, so the agent it reached could ask one level deeper than `maximumAskDepth` | the depth the asker was held to is recorded with the chain and carried to the questions under it | `AgentAskStopTests.testAnAgentAskedUnderANameThatEndsNoChainIsHeldToTheDepthItsAskerWasHeldTo` |
| Q24 | Tool step | A call with no step saying whose it is was given to the only chat still answering (or to the last chat, when nobody was), although a job or turn the user had just stopped could still be the one calling: its request stays open for up to about 4 s, and a call it had already made can arrive just after; so a write of a stopped run could go out as another chat's, without asking under Full Access | "the only one left" names the caller only when nobody else could be calling. Somebody else is: a job that no longer resolves, a turn or job that was stopped and whose request is still open (`stopped`; it is no longer a candidate itself), and a turn that was stopped or whose request broke off in the last 2 s or during the wait (`abruptEnds`, `abruptEndGrace`; a turn that ended with an answer, also an error the agent answered with, has no call on its way and doesn't count, and neither does a request that was stopped before anything of it was sent). They are compared with the ones answering by `kin`: the chat the answer goes to (`origin`, then `deliver`), so members of one group and a chat with its own job are one caller, with a run whose writes are capped (a hook's or an automation's) kept apart from the chat it reports to. When somebody else could be calling, only a step that names the tool gives the call to a chat (a generic step decides nothing); a call for which a stopped run has such a step is refused whichever chat started it, and its step is taken only when no chat answering has one too (otherwise neither is, so the two calls can't be swapped); anything else is refused as ambiguous, and the request keeps that answer, also when the chat it was first taken for is stopped before a later lookup. The lookup that starts a job compares the same way, and when the only requests still open are stopped ones and a job is among them, a job is not started for the last chat (`onlyStoppedRuns`, `endedParent`) and the task tools are given an ambiguous caller, so the stopped job hands no job to an agent and asks none as the chat's assistant | `ToolAttributionTests.testACallWhileAStoppedJobIsWindingDownIsNotGivenToTheChatThatIsLeft`, `testACallWhenOnlyAStoppedJobIsLeftIsNotGivenToTheLastChat`, `testACallIsNotGivenToTheChatThatIsLeftWhenAnotherStoppedWhileItWaited`, `testACallJustAfterAnotherChatWasStoppedIsNotGivenToTheChatThatIsLeft`, `testAStoppedTurnThatIsStillWindingDownIsNotTakenForACaller`, `testAChatStoppedInTheMiddleOfARequestIsNotNamedByItsLaterLookups`, `testAChatThatFinishedItsAnswerWhileACallWaitedLeavesTheCallWithTheOther`, `testAChatsOwnJobEndingWhileACallWaitsLeavesTheCallWithTheChat`, `testACallIsNotGivenToTheChatThatIsLeftWhenAnothersRequestBrokeOffWhileItWaited`, `testARequestStoppedBeforeItWasSentLeavesNoDoubtAboutTheChatsThatAnswer`, `BackgroundTasksTests.testAStoppedJobThatIsStillWindingDownStartsNothingNew`, `GroupAttributionTests.testAHookRunAndTheChatItReportsToAreNeverOneCaller`, `testACallThatMatchesAStepOfAStoppedJobDoesNotRun`, `testACallThatAStoppedJobAndAChatBothHaveAStepForIsRefusedWithoutTakingEither`, `testAStepThatNamesNoToolDecidesNothingWhileAStoppedJobMayBeCalling`, `testARunWhoseWritesAreCappedIsNotOneCallerWithTheChatItReportsTo`, `GroupAttributionTests.testAMemberStoppedWhileAnotherMembersCallWaitsLeavesTheCallWithTheGroup`, `testAnActionWhileAnotherChatsStoppedJobWindsDownDoesNotRun` |
| Q25 | Tool step | A claim for a step still to come could be left after its turn had ended: the turn ended between the look at who is answering and the claim, after the turn's cleanup had run | a claim is left only for a chat that is answering | `ToolAttributionTests.testACallWhoseTurnEndedBeforeItsClaimLeavesNothingForTheNextTurn` |
| Q28 | Agent question | A caller that couldn't be told apart (Q24) reached `ask_agent`, `ask_agents` and `delegate_to_agent` as an unknown one, because `callingSession` dropped the flag: the question went to the agent as the main assistant's own, without the automatic-run warning even when the caller might be a hook's or an automation's run, and a delegated job was started for the chat that spoke last | the task tools get the whole answer (`callingCaller`), and the three tools refuse an ambiguous caller with the same text as actions, before anything is asked or started; a hook's or an automation's run and the chat it reports to, both answering with no step for the call, are such a caller for these tools (an action is still carried out for that chat with its writes capped) | `AgentExchangeTests.testAQuestionFromACallerThatCannotBeToldApartIsNotPassedOn`, `AgentDelegationTests.testAJobFromACallerThatCannotBeToldApartIsNotStarted`, `GroupAttributionTests.testAMemberAndAnotherChatThatCantBeToldApartFailTheAction`, `testAHookRunAndTheChatItReportsToAreNeverOneCaller` |
| Q30 | Task | A job stopped before its request had reached the agent was never stopped: `cancel` found nothing running under its key and forgot the stop, so the run went on to its end, its result discarded; for all that time it was a job that no longer resolves, which under Q24 refuses every other chat's call that has no step | the stop of a job is kept for a request that is about to begin (`cancel(upcoming:)`), which ends as cancelled as soon as it registers, before anything is sent; the mark is dropped when the run returns (a stop that comes between two requests of a job, while its report is being reviewed, leaves the mark behind: run keys are never used twice, so it costs a string) | `BackgroundTasksTests.testAJobStoppedBeforeItsRequestBeganDoesNotRun` |
| Q32 | Tool step | A call the guard can't give to any session (no caller, or one that can't be told apart (Q24), with nothing running: `unattributed-call`) always counted as one that had read private data and others' text, so every Telegram send it made carried `_tainted` with no typed words and Telegram asked before each one, also under Full Access or an allow rule | such a call counts as tainted only while Dictator knows of a reason, within `lifetime`: a session in `exposures` has read both (calls nobody could be tied to included) or is a hook's or a watch's, or a hook or a watch was working (`noteActive`, at the start and end of its run in `runAgent` and on every tool call while it runs). Nothing the VM sends is trusted for this. Otherwise its sends carry no marks; `check` still asks before it opens a new address or sets up later work | `InjectionGuardTests.testCallsNobodyCanBeTiedToAreTreatedStrictlyOnlyWhileSomethingIsTainted`, `testTheRouterMarksASendNobodyCanBeTiedToOnlyWhileSomethingIsTainted` |
| A14 | ChatGPT sockets | Connects that failed at the same moment could each count as a failure (the count and the pause were two steps), turning one blink of the network into the 2-minute or 10-minute pause; and the count was never forgotten, so a blink days after an earlier one got the longer pause | the count and the pause are one step under the lock; a failure more than 30 minutes after the last one starts the count again | `ChatGPTSocketTests.testConnectsThatFailAtTheSameMomentCountAsOneFailure`, `testAFailedConnectLongAfterTheLastOneStartsTheCountAgain` |
| T16 | Gmail bridge | With reads running beside each other the bridge got `wait=10`, so the second of two changes in one step (`send` + `send`, `send` + `modify`) was refused as late once the user took more than 10 s to answer the first one's confirmation | the Gmail timeout is 400 s, so a change may wait out one confirmation (210 s) and still has 190 s for its own | `GmailTests.testAGmailChangeQueuedBehindAConfirmationIsNotRefusedForWaiting` |
| T12 | Chat timer | Timers used `notify`, so a reminder Telegram took but answered after 30 s was `.timedOut`, rang again 5 s later and could reach the outbox as "Telegram wasn't open" | `notifyOnce`, with `.unconfirmed` counted as delivered (as for background tasks, T1) | ActionBrokerTests.testATimerTelegramTookButAnsweredLateIsNotPostedAgain |
| T17 | Remote control bot | A stranger's ephemeral group command went through the album flush before its refusal, so an owner's album with a stranger's command between its parts ran as two turns; and strangers were answered (“This bot is private.” in private chats and as an ephemeral group reply, callback alerts, a reply to every wrong pairing code) | stranger updates and pairing attempts never touch the album, and strangers get no Bot API call at all (see Strangers and pairing) | `TelegramBotStrangerTests.testAStrangerCanNotSplitTheOwnersAlbum`, `testStrangersGetNoAnswerOfAnyKindAndNothingRuns` |
| T18 | Remote control bot | Unpair, a new token and Remove left a running bot turn going: only the owner's /stop called `stopTurn`, so instructions from an account that had just been unpaired (say, a stolen one) kept running tools that need no confirmation until the turn ended | revoking stops a running turn outside the lock (`finishRevoking`). Review fix: a turn checked `isCurrent` and set `turnRunning` in separate steps with no check before `ask`, and the stop didn't reach a request that hadn't registered with the link yet; the start is one locked step, the stop cancels the upcoming key, ticks stop a turn that is no longer current, and a token save that failed after forgetting the owner revokes too | `TelegramBotStrangerTests.testUnpairStopsTheRunningTurn`, `testANewTokenStopsTheRunningTurn`, `testRemovingTheTokenStopsTheRunningTurn`, `testAnUnpairBeforeTheMessageReachesTheAgentCancelsItThere` (and the group and inline variants), `testSwitchingTheBotOffStopsTheRunningTurnOnce`, `testAFailedTokenSaveThatAlreadyForgotTheOwnerStillRevokes` |
| T19 | Remote confirmation | Questions dropped by Unpair, a new token or Remove never told their asker, so the app's confirmation waited the full 170 s, and posted questions kept live buttons | `onUnposted` for each waiting entry, posted ones edited to “No answer in time” through the bot that posted them, a post that returns after the wipe edited too | `TelegramBotConfirmationTests.testUnpairClosesAWaitingQuestionAtOnce`, `testANewTokenClosesWaitingQuestionsWithTheOldBot` |
| T20 | Remote control bot | A message a Business chatbot sent for the owner's account (`sender_business_bot`, steerable by whoever writes to that business) or an away message (`is_from_offline`) carried the owner's `from.id`, so it could run as the owner in a private chat, a group command or a guest mention | `TelegramBotInbox.isAutomated` excludes both everywhere | `TelegramBotStrangerTests.testABusinessBotOrAnAwayMessageNeverSpeaksForTheOwner`, `TelegramBotStrangerRulesTests.testBusinessBotAndAwayMessagesAreNeverAPersonsOwn` |
| T21 | Remote control bot | Any argument of `/start` counted as a pairing guess, so a few accounts opening `t.me/<bot>?start=x` burned the shown code, and the Mac only showed the code vanishing; wrong guesses also stopped refreshing Settings once they got no reply | only well-formed codes count, a burnt code shows in Settings, and a batch that changed the pairing state notifies | `TelegramBotStrangerTests.testDeepLinksThatCanNotBeACodeNeverBurnIt`, `testGuessingTheCodeIsSilentAndBurnsItLongBeforeItCouldWork` |

## Open

Traces found by the audit and not fixed. **conf.** means every line of the trace was read; **susp.** means one link
wasn't verified. Each row ends with why it stays open: *design* (a behaviour choice to make first), *Telegram* (needs a
change in the Telegram app, outside Dictator), *unverified* (the trace depends on something not visible here),
*rare* (a window of milliseconds or a multi-instance setup), or *app-only* (dictation microphone code in the app
target, which has no unit-test harness).

### VM lifecycle and setup
| Id | | Invalid state or transition | Impact |
|---|---|---|---|

### Long-lived jobs
| Id | | Invalid state or transition | Impact |
|---|---|---|---|
| J6 | conf. | A self-paced /loop whose first run fails is never told about loop_next (the intro goes only when `runs == 0`, and runs is counted on failure), so it doesn't pick its next time and ends about 40 minutes later as "the agent didn't choose when to run it again" | med; design: count successful runs (or a briefed flag) for the intro |
| J7 | conf. | /goal in a custom agent's chat runs without the agent's role: the directive replaces the agent-wrapped text, and continuations and check-ins aren't wrapped or given the agent's lane (loops, automations and missions all wrap) | med; design: wrap the directive and every goal turn with the agent's prompt and lane |
| J8 | conf. | Time a goal spends paused (provider limit, Lockdown, the Mac asleep) counts against its time budget, so a goal resumed after the wait the pause message asked for can stop at once as "used the 3 h budget" | low-med; design: subtract paused time |
| J9 | susp. | One 4xx from the goal checker's model call (quickCompletion marks only 5xx retryable) ends the goal as failed, although the agent's work didn't fail | low-med; unverified: which provider 4xx bodies reach `.clear` |
| J10 | susp. | Two delegated jobs waking the same session: after the first one's NO_REPLY wake clears `unreported`, stopping the second (or giving it up after restarts) never wakes the caller, so the first report isn't delivered | low; rare |

### Chat turns
| Id | | Invalid state or transition | Impact |
|---|---|---|---|
| Q18 | conf. | A question still waiting for its turn (`ChatLocks`) when its deadline passes is closed, but `ask` returns only when the turn in front of it ends, so the bridge's 320 s timeout can answer first with its generic late-call text instead of the deadline's. It needs the wait in `ChatLocks.with` to be given up from outside | low; rare: a question waits only when its session became busy between `session(for:busy:)` and the turn, or two questions share a side session |
| Q19 | susp. | Tool steps are matched on the assumption that Hermes reports a step as `running` when the call starts, within `toolBatchWindow` of the request; if a provider path reports steps late or in one batch at the end, calls from two chats at once fall back to the chat that spoke last. The same run would show whether two chats' requests for one tool can reach the proxy in the opposite order of their steps: fresh steps are taken oldest first, so that order would swap the two calls | low-med; unverified: needs a live run with two chats calling tools at once |
| Q26 | conf. | The limit on how deep agents may ask each other (`maximumAskDepth`) can be passed in three ways, each still bounded by `maximumOpenAsks` (12) or `maxDelegations` (5): a caller with no known session names an agent that ends a shallower open chain and is held to that chain's depth; a call whose step wasn't matched (Q19) falls back to the last chat, a known session with no chain, so depth starts again at 0; `delegate_to_agent` has no ask-depth check and the delegated job starts a fresh chain, so ask → delegate → ask never reaches either depth limit | low; design: carry one depth across asks and delegations, and hold a caller without a session to the deepest open chain |
| Q27 | conf. | A write issued by a stopped run's agent can still be sent in three cases, because nothing in the call says which run it came from: the run was started from the chat the call is attributed to and no step was reported for the call under the run (the chat and its own job are one caller); the call arrives more than 2 s (`abruptEndGrace`) after the run's request was gone; or the chat answering has an unclaimed step that names the same tool and the stopped run has none, so the stale call takes the chat's step | low; design: needs the call itself to name its run |
| Q29 | conf. | Timers, automations, hooks, missions and the loop tool answer an ambiguous caller with their own "there is no chat" texts instead of the "several chats" one (Q28 covers questions and delegations). Nothing is created or written for another chat by these paths; only the wording is off | low; give them the same refusal |
| Q31 | conf. | Members of one group are one caller (Q24), so when one member's turn is stopped and another is still answering, a call the stopped member had already made is carried out under the name of the member that is left (`_agent`); while both answer, no member is named. Naming nobody here too needs the lookup to say that a possible caller of the same chat had another session | low; cosmetic: the message goes to the right chat, under the wrong member's name |
| T6 | conf. | An attach between `finish` and `markPosted` writes the reply and the outbox posts it too | low; rare: a window of milliseconds; the reply shows twice once |
| T8 | susp., unlikely | `SSEReply.finished` (`[DONE]` seen) is never checked, so a stream that ends early would count as a complete reply. That needs a close-delimited body: the link sends HTTP/1.1 and Hermes's `api_server` (aiohttp behind a byte-for-byte socat relay) chunks HTTP/1.1 streams without a length, and a cut-off chunked body throws in `readChunks`. Only the fake agent in tests sends close-delimited streams | med if it ever happens; unverified: unlikely with the agent's chunked streams |
| T10 | susp. | A second reconnect to the same reply can repeat a few progress lines: Telegram counts each replayed line once though a replayed tool line stands for several merged updates. A full fix needs Telegram to adopt the harness's event count | low; Telegram: it must adopt the harness's event count |
| T11 | conf. | With two Telegram apps polling one Dictator (multi-instance Debug), the other app's poll counts as the first app having handled a message it took, so that message is counted as delivered | low; rare: needs two Telegram apps on one Dictator |

### Accounts, servers and updates
| Id | | Invalid state or transition | Impact |
|---|---|---|---|
| A8 | conf. | After a failed verification Telegram hands over the same cached archive every 15 minutes, forever | low-med; Telegram: it must drop a cached archive that failed to verify |
| A13 | susp. | Disconnect counts a logout that exited non-zero as signed out whenever the CLI's account check fails, including when it fails for another reason (offline, a timeout) | low; unverified: depends on each CLI's exit codes |
| L15 | susp. | Residual of L14: a cancelled install stays active for up to 1 s (the controller polls every second), and a batch install clearing the flag in that window aborts after the base disk and falls back to one-by-one installs; a single built-in install still resets the user's cancel through `beginPluginInstall` | low; rare: a one-second window, and every path still ends |

### Dictation
| Id | | Invalid state or transition | Impact |
|---|---|---|---|
