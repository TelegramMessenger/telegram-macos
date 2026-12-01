TELEHARNESS DICTATION — CONSOLIDATED IMPLEMENTATION SPEC (v1, 2026-11-02)

TH = /Users/renoir/projects/Telegram/telegrammacos/tools/agent-harness.
HEX = https://github.com/anomalyco/hex, commit 516edfb96b0b9af10df9c9b6071d4d8c2360e91f (MIT, "Copyright (c) 2026 Christopher Langton").
The clone used for this spec lives in a session scratchpad and won't last; re-clone that commit and port the named files line by line. HEX is reference data only: read it, never build or run it.

0. SCOPE, TERMS, RULES
- Goal: a system-wide dictation shortcut in Dictator. In any app, hold the shortcut (or double-tap it), speak, release, and the words are pasted at the cursor. Behaviour, HUD design and motion follow hex.
- "System dictation" means Apple's on-device Speech framework:
  - macOS 26+: SpeechAnalyzer with SpeechTranscriber or DictationTranscriber.
  - macOS 14–15: on-device SFSpeechRecognizer.
  macOS's own Dictation (press Fn or Control twice) can't be started or read by another app through any public API. It is never an engine, and its shortcut must never be simulated.
- "Whisper" means the existing VM plugin (TH Plugins.swift:183-240), called through Harness.transcribe (Harness.swift:614-631). It is the fallback. Whisper running on the Mac itself (WhisperKit, whisper.cpp) is for later.
- Repo rules:
  - No code comments, except //TODOLANG on user-facing strings in HarnessCore (AGENTS.md).
  - Views call controllers, and controllers call HarnessCore (README.md:39-42).
  - HarnessCore is AppKit- and SwiftUI-free. It is also linked into the agent-harness CLI, so nothing in it may start on its own.
  - Keep SwiftUI bodies and large literals simple, so CI type-checking stays fast.
- License: vendor hex's LICENSE as TH/App/Licenses/hex-LICENSE. build.sh copies it to Contents/Resources/hex/LICENSE, the same way it copies agent-desktop's (build.sh:53, 77).

1. DECISIONS
- D1 Shortcut: Option, either side, no key (hotkeys.rs:619-628). Mode: Hold or double-tap. hex's defaults are Hold with double-tap lock on and double-tap-only off (app_settings.rs:911-915).
- D2 Escape:
  - Tap mode: Esc cancels, but only while a toggled recording is running, and only then does the tap swallow it.
  - Hold modes: Esc reaches the app and never ends a dictation (hex #786; dictation.md:1086-1124; suppression.rs:1650-1666).
  - Added: a "Cancel Dictation" item in the menu bar while recording.
- D3 Microphone: cold by default since 2026-11-07 (the user wants the mic used only when the shortcut starts a dictation), with the "Microphone is on: Only while dictating / Always" setting to go back to warm.
  - Cold: the mic opens when the press becomes a dictation (held 300 ms, double-tapped or started from the menu), never on the key-down alone, so ⌥ chords never touch it; no pre-roll, and the start tone waits for the mic to open. The journal logs how long that took ("heard its first audio … ms after the shortcut opened it").
  - Warm: 450 ms of pre-roll; the mic indicator stays on.
- D4 Engines (the user can choose Automatic, Apple only, Whisper only or tinyasr only):
  - tinyasr (VM plugin, 8.5b): in Automatic it comes first when the first wanted language is Russian or Ukrainian and it has a model for every wanted language, with the ready Apple engine (else Whisper) as its backup.
  - macOS 26+: DictationTranscriber, one per candidate language, raced on the same audio (8.8) → Whisper (VM). SpeechTranscriber only for an explicitly chosen language DictationTranscriber lacks.
  - macOS 14–15: SFSpeechRecognizer (on-device only), raced the same way → Whisper (VM).
- D5 Insertion: pasteboard + synthetic ⌘V, hex's only path.
  - Chromium 155–156 get typed text instead. Copy-only is the last fallback.
  - Paste wherever focus is at paste time. Exception: if Dictator itself took focus during the dictation, reactivate the app that was in front at press time.
- D6 HUD: hex "Dot scope" in a click-through, non-activating NSPanel, drawn as one Metal fragment pass.
  - Placement: below the menu bar. Processing look: Flow. Position: Top (dot_scope.rs:84-121; app_settings.rs:501-506).
- D7 Permissions: Microphone and Accessibility only; never Input Monitoring.
  - Speech Recognition: only on the SFSpeechRecognizer path, and on macOS 26 only for recovery (8.6).
  - The first Accessibility request uses hex's guide: open the pane and show a drag tile with its flight. No system prompt; the prompt comes only after "Still grey? Fix it".
- D8 Sounds: hex's "Signature" set, synthesized at runtime, because build.sh ships no resources. On by default, volume 0.5.
- D9 Not in v1, but leave room for:
  - a global paste-last hotkey
  - history saved to disk
  - a vocabulary UI
  - a live-text line
  - mouse bindings
  - second and raw shortcuts
  - Whisper on the Mac

2. PREREQUISITES (blocking)
- Info.plist:
  - Add NSMicrophoneUsageDescription = "Dictator uses your microphone for dictation. Your speech becomes text on this Mac, and the audio isn't kept." Without it, TCC kills the app the first time it uses the mic.
  - Reword NSSpeechRecognitionUsageDescription (L44-45) to "Dictator turns your dictation, and speech in audio and video you share with the assistant, into text on this Mac."
  - Optional: NSAccessibilityUsageDescription = "Dictator uses Accessibility to notice your dictation shortcut in any app and paste your words."
- Entitlements: add com.apple.security.device.audio-input = true, which the hardened runtime needs (build.sh:78). No other entitlement is required: the app isn't sandboxed, so CGEventTap, CGEventPost and AX work.
  - It goes in App/AgentHarnessApp.entitlements, which signs Dictator.app (and the MCP re-exec, the same binary). AgentHarness.entitlements signs the agent-harness CLI, which never records, so it stays without it.
- Signing: sign every shared build with one Developer ID Application identity for team 6N38VWS5BX, passed as CODESIGN_IDENTITY (build.sh:4). Never ship ad hoc. TCC binds a grant to the designated requirement, so changing identities leaves an Accessibility row that is on but does nothing (12.6).
- build.sh: only the LICENSE copy. The shader is embedded in Swift and the tones are synthesized.

3. FILE LAYOUT
- HarnessCore/Dictation/ (Foundation, CoreGraphics, AVFoundation, Speech, Carbon.HIToolbox; no AppKit):
  - DictationSettings, ShortcutBinding, DictationClock, DictationAudio, DictationText, DictationSetup, DictationTones.
  - DictationGesture: a pure port of hex DictationHotkey.
  - DictationEventTap: the tap thread, the taps themselves, the swallow memo, health checks, the chord breaker, HID evidence and the stale-key poll. Key-state readers are injected closures, so tests never touch the real keyboard (suppression.rs:1121-1144).
  - Recognizers: DictationRecognizer, AppleAnalyzerRecognizer (@available 26), LegacySpeechRecognizer, WhisperVMRecognizer, DictationAssets.
  - DictationSession: a pure reducer plus its driver.
  - DotSpring, DotScopeTuning, DotScopeAutoLevel, DotScopeSimulation, DictationIndicatorModel, HUDPlacement: ports of spring.rs, dot_scope.rs, scope.rs, indicator.rs and hud_placement.rs. The model takes time as Double seconds; the controller converts the ns clock.
  - DotScopeShaderSource: the MSL as a Swift string, DotScopeUniforms, and DotScopeRenderer, which draws one frame into any MTLTexture (Metal only, so the offscreen test replays it).
  - DictationClipboard, DictationKeystrokes (with DictationKeyLayout), DictationPasteRules (with DictationChromium and DictationContinuation): the testable part of section 9.
  - DictationPermissions: permission states, the stale tracker, tccutil outcomes, the guide copy, Settings URLs and the symbolic-hotkey mapping (5.10, 12).
- AgentHarnessApp/Dictation/:
  - DictationController: a @MainActor ObservableObject singleton, kept apart from HarnessController. Every page observes HarnessController, so 60–120 Hz HUD state there would re-render the window.
  - DictationPaster (with DictationKeyLayoutCache), DictationHUD, DictationSoundPlayer.
  - DictationSettingsStore: the page's observable store over dictation.json (13.2.1).
  - DotScopeMetalView, which drives HarnessCore's DotScopeRenderer on its CAMetalLayer.
  - PermissionGuide, SystemSettingsOpener.
  - DictationView, DictationOnboardingView, ShortcutRecorder.
  - HUDLabView (#if DEBUG).
- Tests: Tests/HarnessCoreTests (section 16).
- HarnessPaths: add `public var dictation: URL { root.appendingPathComponent("dictation.json") }`; HUD Lab uses root/dot-scope.json. root is ~/Library/Application Support/AgentHarness, or $AGENT_HARNESS_HOME (HarnessPaths.swift:6-17). Save atomically and chmod 600, like MacPermissions.save (MacScripts.swift:259-264); load with StateFile.load.

4. CLOCK AND THREADS
- One clock: UInt64 mach nanoseconds from clock_gettime_nsec_np(CLOCK_UPTIME_RAW). Timers use DispatchTime(uptimeNanoseconds:), which is the same clock.
  - Annotated-session CGEvent.timestamp is already in ns (suppression.rs:638-641).
  - HID-tap timestamps are mach ticks on Apple silicon. Read them both ways and keep the reading that falls within 5 s of now; otherwise use the arrival time (suppression.rs:482-496).
  - AVAudioTime.hostTime is in mach ticks; convert it to ns.
- T1, tap thread: `Thread { CFRunLoopRun() }` at .userInteractive. It owns the taps and the 5 s health timer, keeps every callback O(1), and stops with CFRunLoopStop. Never put taps on main: if main hangs, macOS disables the tap.
- Q1, gesture queue: serial, .userInteractive, events in tap order, actions out to Q2.
- Q2, session queue: serial, .userInitiated. It owns session state, the 40 ms and 300 ms timers, clip bookkeeping and engine calls.
- Audio: the tap block copies samples to a serial audio queue, which downmixes and converts them to 16 kHz and hands them to Q2. Q2 owns the ring and the clips (DictationClipRecorder), so ring writes need no lock; the meter is the only state the audio queue publishes.
- Q3, output queue: FIFO, in submission order. Snapshot, write, ⌘V, settle, typing and restore all run here (hex parakeet.rs:512-550).
- Main: HUD, display link, UI, permission polling, and the keyboard-layout cache.
- Never call Harness.transcribe or any VM code on main. connectToGuest hops to main and waits up to 10 s (HarnessVirtualMachine.swift:53-77).

5. SHORTCUT (port of HEX suppression.rs, suppression/tap.rs, app_settings/hotkeys.rs, keyboard.rs)

5.1 Binding
- Fields: control, option, shift and command, each nil or left | right | either | both; fn: Bool; keyCode: UInt16?; keyLabel.
- Flag bits: Shift 1<<17, Control 1<<18, Option 1<<19, Command 1<<20, Fn 1<<23.
- Side bits: LCtl 0x1, LShift 0x2, RShift 0x4, LCmd 0x8, RCmd 0x10, LOpt 0x20, ROpt 0x40, RCtl 0x2000.
- Ignore CapsLock (0x10000), NumericPad and NonCoalesced.
- Reading a side: left bit only means left, right bit only means right, both bits mean both. The general bit with no side bit means either; this is what synthetic input sends (hotkeys.rs:973-1007).
- exactModifiers: exactly the binding's modifiers are down.
  - Either accepts any side, including both.
  - Left or Right fails if the other side is down too.
  - Both needs both sides.
- requiredModifiersDown: at least the binding's modifiers are down (hotkeys.rs:163-180, 286-303).
- matchesKeyPress(code, flags): the same keyCode, and exactModifiers holds.
  - On the 30 nav/function keycodes (F1–F20, arrows, Home, End, PgUp, PgDn, Forward Delete, Help; hotkeys.rs:916-971), drop the Fn bit before matching unless the binding asks for Fn.
  - Never drop Fn globally.
- overlaps: the same key (or neither has one) and every modifier overlaps. Either overlaps anything; Left doesn't overlap Right; Both overlaps only Both or Either (hotkeys.rs:835-896).
- A Both binding needs both keys down within 80 ms (dictation.rs:44-51).

5.2 Taps
All taps are .headInsertEventTap, added to T1's run loop in .commonModes.
- KEY: .cgAnnotatedSessionEventTap, .defaultTap, keyDown|keyUp. The annotated session location also sees assistive keyboards (suppression.rs:54-55).
- FLAGS: .cgAnnotatedSessionEventTap, .listenOnly, flagsChanged plus left, right and other mouse down.
  - Never filter flagsChanged: even returning the event unchanged breaks Finder's Option menus (tap.rs:278-286).
  - Mouse downs are only chord evidence, so clicks never pass through a filter.
- HID (recommended): .cghidEventTap, .listenOnly, keyDown. It sees keys that another app's Carbon hotkey takes first, such as Spaceman's ⌥1. If it can't be created, just log it.
- Mask: `(CGEventMask(1) << CGEventType.keyDown.rawValue) | …`. The callback is a non-capturing closure literal, with the context passed in Unmanaged userInfo.
- If KEY or FLAGS comes back nil:
  - while AXIsProcessTrusted() is true, it's a listener failure (5.9);
  - while untrusted, poll trust every 1 s and create the taps when it flips. No relaunch is needed.

5.3 Callback order
FLAGS and HID never swallow.
1. .tapDisabledByTimeout or .tapDisabledByUserInput: re-enable every tap, enqueue .tapDisabled (KEY and FLAGS only; a disabled HID tap only loses chord evidence, as in hex), pass the event.
2. .eventSourceUserData == kTeleharnessMarker: swallow only keyDown and keyUp of 0x44 (our chord breaker). Pass everything else without enqueuing (suppression.rs:527-542).
3. Agent filter: if .eventSourceUnixProcessID resolves (proc_pidpath, cached per pid) to a binary inside Bundle.main/Contents/MacOS (the agent-desktop helpers), pass the event without enqueuing. agent-desktop posts unmarked keys at kCGHIDEventTap (third-party/agent-desktop/crates/macos/src/input/keyboard/keyboard_event.rs:118-140).
4. recorderActive: clear the memo and pass.
5. Enqueue .flags(raw, t), .key(code, down, flags, t) or .mouseDown(t) on Q1, with t = event.timestamp.
6. KEY only: return what the memo decides (nil swallows).

5.4 Swallow memo
An OSAllocatedUnfairLock around [UInt16: Bool].
- keyDown, code already present: return the stored decision. This covers autorepeat.
- keyDown, new code: swallow = listenerRunning && (any binding.matchesKeyPress || (takesCancel && cancel.matchesKeyPress)). Store it.
- keyUp: removeValue ?? false (suppression.rs:913-972).
- flagsChanged is never swallowed, so a modifier-only binding always reaches the app; hence the chord breaker. For ⌥Space, the Space down, repeats and up are swallowed while ⌥ passes through.
- Publish one atomic snapshot of the bindings, cancel, takesCancel and recorderActive. Q1 republishes takesCancel after every input: Tap mode with a recording running.

5.5 Gesture machine
A pure port of process_event (suppression.rs:1602-1893). Arm order matters.
- Inputs: flags, key, mouseDown, physicalKeyDown, tapDisabled, each with t in ns.
- Tracked: pressed keys with their down times, modifier history, and Fn evidence (from flagsChanged only).

Derived values:
- triggerPressed:
  - keyed binding: a fresh keyDown (no autorepeat) of the key, with exact modifiers.
  - modifier-only binding: a flags event with exact modifiers and no other key held. For Both, both sides within 80 ms.
- triggerDown = requiredModifiersDown && (no key, or the key is held).
- triggerReleased = any flags-bearing event && !triggerDown.
- extraModifiers = required && !exact.
- chordKeyDown = another key's keyDown, not Escape (53).

States: idle(lastRelease?), firstTapPressed, awaitingSecondTap(r), secondTapPressed(r), recording(s, prev?), locked, dirty.

Arms, in order:
- a. tapDisabled → dirty; emit .cancel if recording or locked.
- b. Tap mode, recording or locked, fresh keyDown that matches cancel → dirty, .cancelShortcut.
- c. In idle or awaitingSecondTap, HID evidence stamped 0–300 ms after a press overtook that press's session event → dirty (1680-1700).
- d. idle, doubleTapOnly, not toggle, triggerPressed → firstTapPressed.
- e. firstTapPressed, released → awaitingSecondTap(t).
- f. awaitingSecondTap(r), pressed, t−r < 300 → secondTapPressed(r).
- g. secondTapPressed(r), released, t−r < 300 → locked, .start. Recording starts at the second release.
- h. secondTapPressed, released → idle.
- i. Any double-tap state plus another key, an extra modifier or a mouse down → dirty.
- j. awaitingSecondTap(r), t−r ≥ 300 → firstTapPressed if pressed, otherwise idle.
- k. locked, pressed → dirty, .finish. This acts on the press.
- l. idle(last), pressed → recording(t, prev: last if lock && t−last < 300, else nil), .start.
- m. recording(s), released, toggle, and (t−s < 300 or !tapOrHold) → locked.
- n. recording(prev r), released, t−r < 300 → locked. This is the hands-free double-tap.
- o. recording, released → idle(lastRelease: t if lock, else nil), .finish.
- p. recording(s), and either a chordKeyDown, mouse down or extra modifier with t−s < 300, or a chordKeyDown on a modifier-only binding outside Tap mode → dirty, .discard(cause). HID evidence stamped before s doesn't count.
- q. dirty, no modifiers and no keys pressed → idle.

Constants:
- MINIMUM_HOLD = DOUBLE_TAP_WINDOW = 300 ms (suppression.rs:21; dictation.rs:39-41).
- A release at 299 ms discards and one at 300 ms keeps. A second release at first release + 299 ms locks; at + 300 ms it doesn't.

Rules:
- While locked, other keys and clicks are ignored.
- If the binding is held at startup, start in dirty (hex starts in recording).
- Menu "Stop Dictation" also ends the gesture (stopRecording: locked → idle, held → dirty), so the next press starts a new dictation instead of finishing again.
- Binding and mode changes apply only while idle or in an unfinished double-tap: a change made during a press is kept and applied once the machine is idle again (hex drops a binding change made then). Double-tap mode needs a binding with a key; without one it runs as Hold or double-tap.

5.6 Modes (toggle, lock, only) and captions (shortcut_mode.rs:48-107)
- Hold or double-tap (default): (false, true, false). "Hold to talk, or double-tap to talk hands-free".
- Hold: (false, false, false). "Hold to talk, let go to paste".
- Tap: (true, true, false). "Tap to talk hands-free, tap again to paste".
- Double-tap: (false, true, true). "Double-tap to talk hands-free, tap again to paste". It needs a key; otherwise it's disabled with "Needs a shortcut with a key, like ⌥Space".

5.7 Chord breaker
Applies to modifier-only bindings without Fn. It stops Raycast and Karabiner modifier-tap hotkeys from firing.
- What: post virtual key 0x44 down then up, with flags = CGEventSource.flagsState(.hidSystemState) and the marker, at .cghidEventTap.
- How often: once per press, and only while exactly the binding's modifiers are physically down.
- When: in Hold mode at press + 300 ms; at a Tap-mode start at press + 40 ms; at once for the press that finishes a lock.
- Never for short taps, discards, double-tap taps, keyed bindings or Fn bindings (suppression.rs:1536-1600; keyboard.rs:298-318).

5.8 Recovery
- Health check every 5 s on T1: recreate a tap whose port is invalid, re-enable a disabled one. An interrupted KEY or FLAGS tap enqueues .tapDisabled (tap.rs:215-218, 379-476).
- App Nap: while the taps exist, hold ProcessInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Dictator listens for its dictation shortcut").
- Stale keys: ⌘Tab and ⌘Q swallow releases.
  - When Q1 is idle, poll combinedSessionState flags and the key state of keys 0..<128.
  - After 100 ms of neutral readings, clear tracking. A locked recording stays locked.
  - A key counts as held only if both combinedSessionState and hidSystemState report it down.
  - A key silent for 5 s counts as released.
  - Also resync on the binding press (suppression.rs:1333-1408, 1908-1997).
- Secure Event Input: when IsSecureEventInputEnabled(), show the hint "A password field is blocking the dictation shortcut". It's diagnostic only.

5.9 Listener failure
If tapCreate fails while the app is trusted, relaunch once (120 s guard, 12.8). If that doesn't fix it, show "Dictator's shortcut didn't start." with "Reopen Dictator" (onboarding.rs:738-808).

5.10 Shortcut recorder (macos_host.rs:160-337)
- The button reads "Change shortcut", then "Press shortcut" while recording, then "Saved" for 1 s.
- While recording:
  - A local monitor for [.keyDown, .flagsChanged] returns nil; keyUp passes.
  - recorderActive is set, so the taps pass everything, the gesture machine is suspended and any recording in progress is cancelled. Pressing the current shortcut then never starts a dictation.
- Input rules:
  - Ignore isARepeat. Esc cancels the recorder.
  - A keyDown with modifiers held records the binding, every modifier as Either and Fn dropped.
  - A bare key gets "Add a modifier", except F1–F20.
  - flagsChanged keeps the peak set (the most keys held; a tie goes to the later set) and shows it live.
  - Releasing everything without a key records the peak. A single modifier keeps its side, which a Left · Either · Right picker can widen; both sides become Both; several different modifiers become Either (hotkeys.rs:132-151).
- Labels: a fixed table, then charactersIgnoringModifiers uppercased, otherwise "Unsupported key".
- Errors: "Already in use"; the cancel shortcut needs a key ("Add a key").
- Added warnings (they never block):
  - "macOS uses this shortcut" when CopySymbolicHotKeys has an enabled entry with the same key, or for ⌘Q, ⌘Tab and ⌘Space.
  - For an Fn binding, suggest "Press 🌐 key to: Do Nothing".

6. SESSION STATE MACHINE (Q2, one session per press)

Readiness is a separate layer:
- off
- needsSetup: the mic, AX, or every engine is missing
- ready: taps are live
- degraded: secure input, or a tap failure

Taps exist only when dictation is enabled, AX is trusted and the mic is authorized.

Per press: idle → armed → recording → finishing → transcribing → inserting → done, or discarded / cancelled / failed (error), then back to idle.
- armed is hex's provisional recording, the first 300 ms after the press.
- recording is the intentional part: held past 300 ms, or locked.
- inserting is hex's output worker.
hex has no armed or inserting states. This mapping keeps the gesture, HUD and output ports in agreement.

idle → armed (gesture .start at t0):
- Capture: warm marks t0 in the ring; cold opens the engine asynchronously.
- With no job pending, snapshot the clipboard and the target (9.1).
- Timers:
  - t0 + revealGrace: start tone (warm only), HUD .started and the menu bar's recording icon. hex shows the HUD at the press itself (recognition.rs:1249-1266). The app sets revealGrace to the 300 ms hold threshold (DictationSessionOptions(settings:)); the machine's default stays 40 ms for hex parity. Measured with real ⌥ events: with 40 ms, every ⌥+← (20–200 ms after ⌥) and every ⌥ tap of 80–250 ms showed the HUD and switched the menu bar icon, then discarded, which reads as the indicator appearing and disappearing; with 300 ms none of them do, and a double-tap reveals once. The pre-roll keeps the first words, so nothing is lost by showing it later.
  - Tap mode: chord breaker at t0 + 40 ms. The shortcut listener on Q1 owns every chord-breaker deadline (DictationGesture.chordBreakDeadline), so the session never posts it.
  - t0 + 300 ms: intentional.

armed → recording (300 ms reached while held, or locked):
- Begin a ProcessInfo activity [.userInitiated, .latencyCritical], reason "Dictating". This also prevents idle sleep.
- Modifier-only Hold: the listener posts the chord breaker at press + 300 ms (5.7).
- Cold mic: play the start tone when the first buffer arrives.
- The engine starts streaming from max(t0 − 450 ms, ring start), then continues live.

armed → discarded (.discard, a release before 300 ms, or a cold mic not ready at release):
- Retract the tone: drop it inside the grace, otherwise fade it over 20 ms.
- HUD .discarded (hidden at once). No stop tone, no engine work.

armed or recording → cancelled (.cancel from a disabled tap, .cancelShortcut, or the menu's Cancel):
- Cancel tone only for .cancelShortcut and the menu.
- HUD .cancelled: an instant fade, no coral, no wipe.
- The engine runs cancelAndFinishNow.

recording → finishing (.finish at t1):
- Stop tone at t1.
- Capture runs until t1 + 200 ms, waiting no more than the tail + 100 ms.
- End the activity.

finishing → transcribing(job):
- HUD .submitted.
- Level gate: if the loudest 30 ms window (480 samples, DC removed, RMS) between start and t1, excluding the tail, is below −50 dBFS, discard quietly (dictation.rs:55-60).

transcribing → inserting, when the text is non-empty:
- Empty text → done, quietly. The HUD runs .jobCompleted with its wipe, but no done tone and no paste (recognition.rs:1743-1752).
- Engine error → fallback (8.6), else failed.

inserting → done:
- HUD .jobCompleted.
- The done tone plays only if the paste lands at least 2 s after the stop tone (feedback.rs:351).
- A copy-only result is also done, shown as "Copied — press ⌘V".

inserting → failed: error tone, HUD .jobFailed (coral for 600 ms).

Concurrency:
- In the HUD, a recording beats pending jobs.
- A press while a job is transcribing starts a new session with its own pre-roll.
- Pastes follow submission order (Q3 FIFO).
- A new press never cancels accepted work.
- A press during the previous clip's tail starts after that clip finishes (dictation.md:580-585).
- Menu "Start Dictation" goes straight to a locked recording; "Stop Dictation" sends .finish.
  - The app calls listener.lock() and sends the session .menuStart, in either order: .menuStart makes an armed capture intentional at once (hex's mark_intentional) or starts an intentional one, and the gesture's own .start is then ignored.
- Gesture events that arrive while a clip is in its tail are queued and replayed in order once that clip is captured, so the press and its release both apply to the next session.

7. AUDIO CAPTURE (AVAudioEngine)
- Tap: installTap(onBus: 0, bufferSize: 1024, format: inputNode.outputFormat(forBus: 0)). It must use the hardware format; check sampleRate > 0 and channelCount > 0.
- Conversion: downmix by averaging the channels, then one long-lived AVAudioConverter to 16 kHz mono Float32, into a 10 s ring of (hostTimeNs, samples).
- Meter:
  - Callbacks can bring about 100 ms each, so split them into 10 ms blocks.
  - Publish RMS and peak in dBFS, with the time, through an atomic. A reading is fresh for 250 ms.
  - The HUD samples it once per frame.
- Clip: starts at max(t0 − 450 ms, ring start) when warm, or at the first buffer when cold. It ends at t1 + 200 ms. When locked, t1 is the finishing press.
- Warm (opt-in): the engine runs while dictation is enabled and setup is ready. The mic indicator stays on, and the settings copy says so.
- Cold (default):
  - prepare() while idle, start() once the press is intentional.
  - A release before the hold threshold never opens the mic; a release before the first buffer discards.
  - A failure before 300 ms reopens once.
  - Stop when no session needs the mic.
- Device: the system default unless the user picked one.
  - avoidBluetoothMicrophone, on by default: if kAudioDevicePropertyTransportType of the default input is Bluetooth or BluetoothLE, use the built-in mic, then another real non-virtual input, then the Bluetooth one.
  - Skip the built-in mic while the lid is closed (IOKit AppleClamshellState).
  - Select the device with kAudioOutputUnitProperty_CurrentDevice on inputNode.audioUnit while the engine is stopped (audio.rs:895-1010).
- Changes (DictationMicrophonePolicy):
  - On AVAudioEngineConfigurationChange: ignore it while the engine still runs with the format and device it started with, or when it comes within 1 s of our own start or restart and the engine still runs.
  - If the engine stopped, restart the same engine in place (tap reinstalled, a new resampler only when the format changed), even mid-session, with backoff of 0, 250 ms, 500 ms, 1 s, then 2 s by the restarts in the last 10 s. Five failed restarts in a row ask for a rebuild.
  - Rebuild (a new AVAudioEngine) only when the chosen input changes: the device list, the default input (CoreAudio listeners) or the picked device in settings. Never during a capture; it waits for the session to end.
  - Set kAudioOutputUnitProperty_CurrentDevice only when the chosen device isn't already the unit's current device.
  - Fill gaps of up to 2 s with silence, so dropouts and restarts don't end the dictation; a longer gap fails it with "The microphone stopped". In the tail after the release, a gap over 250 ms ends the clip with what was recorded.
  - The journal gets a [dictation] line for every microphone start (device, why it was chosen, format), stop (reason), configuration change (running, format, device, decision), rebuild and gap over 50 ms (size, while recording or idle; at most one line per 2 s).
- Never log or keep audio.

8. ENGINES

8.1 Protocol
DictationRecognizer:
- prepare(locale) async throws
- begin()
- append(buffer)
- finish() async throws -> String
- cancel() async
- onUpdate: DictationTranscriptUpdate (committed text that will not change, volatile text, confidence, language, decided), default none
- detectedLanguage: the language code the engine settled on, default none
Streaming engines get audio from the intentional point; Whisper gets the whole clip at finish.

8.2 Choosing the engine
Cache the choice. Recompute at launch, on enable, and when the locale or assets change.

Locale (Media.swift:64-81), first match wins:
1. The setting, matched by language.maximalIdentifier.
2. supportedLocale(equivalentTo: .current), only if it's actually in supportedLocales. macOS 26 names en_US even where nothing is supported.
3. The same language and region.
4. The same language.
5. en-US.

macOS 26+:
- A. DictationTranscriber for every candidate language (8.8) whose AssetInventory.status is .installed. It is the dictation model, and it knows Russian; SpeechTranscriber doesn't (measured on macOS 26.4: SpeechTranscriber has no ru_RU at all).
- B. SpeechTranscriber, only when the Language setting names a locale DictationTranscriber lacks, or when DictationTranscriber supports none of the candidates.
- C. Whisper (VM).

macOS 14–15:
- A. SFSpeechRecognizer for every candidate language: isAvailable && supportsOnDeviceRecognition && authorized && the probe passed.
- B. Whisper.

AssetInventory.status is per app: a locale that is on disk (DictationTranscriber.installedLocales) still reads .supported until this app reserves it, so the survey's normal download path reserves it and returns at once.

The setting picks automatic, apple or whisper. If no engine can be used at press time, show the failed HUD and the error tone right away, and put the reason in the menu.

8.3 Apple, macOS 26+ (streaming)
Checked against MacOSX26.5.sdk Speech.swiftinterface.

Modules:
- SpeechTranscriber(locale:, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: []). .fastResults also exists; measure before enabling it.
- DictationTranscriber(locale:, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [.transcriptionConfidence]). The confidence attribute feeds the language race (8.8). Live typing takes the stable volatile words (9.10), so .frequentFinalization isn't needed (the app doesn't use it either).

Format:
- `await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module], considering: canonical16k)`, plus an AVAudioConverter to it.
- Never feed buffers that haven't been converted. hex's docs say Int16 only, but its code feeds Float32 (apple_speech.swift:129, 277-282); converting to the reported format sidesteps the question.

Analyzer:
- SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .lingering)).
- Vocabulary, optional: `let ctx = AnalysisContext(); ctx.contextualStrings[.general] = terms; try await analyzer.setContext(ctx)`.
- Call prepareToAnalyze(in: format) early and keep one prepared spare. Build a fresh spare after every session: an analyzer can't be reused, and a press may arrive while the previous one is still cancelling (apple_speech.swift:137-178).

Session:
1. `let (inputs, cont) = AsyncStream<AnalyzerInput>.makeStream()`.
2. Results task: `for try await r in module.results { if r.isFinal { committed = join(committed, r.text); volatile = "" } else { volatile = r.text } }`, publishing onUpdate(committed, volatile, the mean ConfidenceAttribute over r.text's runs) after every result.
3. `try await analyzer.start(inputSequence: inputs)`, then yield 100–160 ms converted buffers.
4. Finish: `cont.finish()`; `try await analyzer.finalizeAndFinishThroughEndOfInput()`; await the results task. The text is the joined finals, trimmed. join adds one space only when neither side already has whitespace and the tail doesn't start with closing punctuation (ChatInputDictationText.join in the Telegram app).
5. Cancel: `cont.finish()`, then `await analyzer.cancelAndFinishNow()`.

Deadline: if no final arrives within max(2 s, 0.15 × the clip) after finish:
1. cancelAndFinishNow.
2. Transcribe the whole clip once with a fresh analyzer: analyzeSequence over one buffer, then finalizeAndFinish(through:) (apple_speech.swift:169-236).
3. If that also fails, fall back (8.6).

Assets (in the background, never during a session):
1. Check status.
2. If it is .supported or .downloading: while `(await AssetInventory.reservedLocales).count >= AssetInventory.maximumReservedLocales`, release another locale of ours.
3. `try await AssetInventory.reserve(locale:)`.
4. `try await AssetInventory.assetInstallationRequest(supporting:)?.downloadAndInstall()`, publishing progress.fractionCompleted every 1 s.
5. Reservations are reference-counted (apple_speech.swift:16-98) and released when the locale changes.

8.4 SFSpeechRecognizer (macOS 14–15, also the last Apple resort)
- Create SFSpeechRecognizer(locale:) with queue = OperationQueue().
- SFSpeechAudioBufferRecognitionRequest:
  - requiresOnDeviceRecognition = true
  - shouldReportPartialResults = true
  - addsPunctuation = true
  - taskHint = .dictation
  - contextualStrings = terms
- Audio: convert buffers to request.nativeAudioFormat (SFSpeechRecognitionRequest.h:155). At finish, call endAudio(), wait up to 10 s for isFinal, and use bestTranscription.formattedString.
- Partial results go to onUpdate as volatile text with the mean segment confidence (segments with confidence 0 are skipped). SFSpeechRecognizer may revise any word until isFinal, so nothing is committed before it.
- kAFAssistantErrorDomain 1110 means no speech: discard quietly. One task per candidate language (8.8).
- When dictation is turned on, probe by recognizing 0.5 s of silence. If that fails, show "Turn on Dictation in System Settings › Keyboard for transcripts." (Media.swift:205-221).
- Never use server recognition.

8.5 Whisper in the VM (fallback)
- Eligible when harness != nil, the plugin isInstalled("whisper") and the agent is running. Map Harness.transcribe's errors to dictation copy. The agent only starts on its own when paired (AgentHarnessApp.swift:34-36).
- Input: a 16 kHz mono PCM16 LE WAV with a 44-byte RIFF header; the server decodes with PyAV (Plugins.swift:128), which rejects raw PCM. At most 25 MB, about 13 min (Plugins.swift:101).
- Call it from a background Task.
- Languages: the Apple locale's language plus whisperLanguages. One language is forced; with several, the server picks the most likely (Plugins.swift:108-124). The model is faster-whisper base int8 with vad_filter.
- Timeout: today it is a fixed 180 s SO_RCVTIMEO (Plugins.swift:525). Add a parameter and pass max(20 s, 0.5 × the clip).
- No live text. Requests queue behind voice messages on the server's lock (Plugins.swift:170).

8.5b tinyasr in the VM (optional plugin)
- Source: github.com/dkaraush/tinyasr, a Rust recognizer with no dependencies. It has no licence, neither for the code nor for the weights, so Dictator ships none of it: the plugin fetches and builds it on the user's machine, inside the VM.
- Plugin "tinyasr" (TinyAsrPlugin.swift). Install is a maintenance boot: apt cargo/git/socat, a sparse fetch of one commit (source, silero_vad.onnx and the en-ru-uk model), checks that the source has no build script, dependencies or links, sha256 of every file against the pinned list, an offline locked build as nobody, a model check and a smoke run on a second port, then the switch of /opt/tinyasr/current. The previous build is kept and comes back if the new one doesn't answer.
- "Update to Latest" in Dictation settings runs the same install with the newest upstream commit and no checksum list (there is nothing to pin an unknown commit to); everything else is checked the same way. The pinned commit is HarnessPlugins.tinyasrCommit.
- Service: harness-tinyasr.service (user nobody, no network beyond localhost, 1200 MB) on 127.0.0.1:8644, reached from the host over vsock 8644 through harness-tinyasr-listener.service. At most 4 sessions at once.
- Protocol (TinyAsr.swift): one JSON line, then for a transcription raw float32 LE mono 16 kHz samples, ended by the sample whose bits are 0x7FC0DEAD (audio is clamped to ±1 and non-finite samples become 0, so audio can never contain it).
  - {"op":"info"} → {"ok":true,"commit":…,"models":[…],"langs":[…]}
  - {"op":"transcribe","lang":"ru"} → lines {"committed":…,"volatile":…} while audio arrives (committed is the whole text so far), then {"final":…} (with "truncated":true at 10 minutes) or {"error":…}.
- Exactly one language per session. With two candidate languages the multi-locale recognizer runs one session per language and scores them as it does for Apple (8.8).
- Eligible when the plugin is installed, the agent is running and the service answered info (probed off the main thread every 3 s until it does; "doesn't answer" after 10 tries). The answer's langs decide which locales it can take.
- Live text: its updates feed the indicator and live typing like an Apple engine's.
- Timeout at finish: max(8 s, 0.5 × the clip). A failed or empty tinyasr pass in Automatic is rerun on its backup; chosen by hand it fails with the service's message.

8.6 Fallback rules
- No usable Apple engine (locale, assets, permission): use Whisper if it's eligible.
- Apple throws mid-session: rerun the clip on Whisper if eligible, otherwise fail.
- Apple returns empty text while the clip's loudest window is at least −40 dBFS and it has at least 0.5 s of voice, and the engine is Automatic with Whisper eligible: retry once on Whisper, since the locale is probably wrong. Otherwise discard quietly. Voice (DictationLevels.voicedSeconds) is the time in 30 ms windows at least 8 dB above the clip's own floor (its 20th-percentile window) and above −60 dBFS. Measured: speech through speakers 1.4–2.1 s even in a noisy room, silence 0. Without it, Whisper base turned near-silence into sentences ("voice over press the V key now if you want to"). An Apple error still retries on Whisper regardless.
- macOS 26 Speech Recognition: don't ask up front. Dictator already ships SpeechTranscriber without it (OnDeviceAI.swift:168-213). If analyzer setup throws while the status is .notDetermined, show the row, request once, and send that clip to Whisper.

8.7 Text
- Trim the result. Every engine already punctuates.
- Later, vocabulary: up to 500 terms of up to 64 characters each, each with up to 16 sounds-like spellings; the first 64 terms go with each run. Map spellings back to their terms on whole words, case-insensitively.
- AI clean-up (cleanUp, off by default; DictationCleanup.swift): between the engine's final text and the paste, a small model fixes grammar, punctuation, capitalization and misheard words and drops fillers and false starts. It never answers, follows, shortens or translates the text.
  - Route: SmallModelRouter. This Mac's Apple model first (4 s); when it is missing, slow, wrong or doesn't know the language, the agent's fast lane through the running agent's proxy (harness-fast: the fast model at low effort, 8 s, reply budget max(256, bytes / 2 + 256) tokens). With neither, the text is pasted as heard. After a failure that took 5 s or more, clean-up is skipped for a minute.
  - Not sent to any model: a text of fewer than 3 words or more than 6000 characters, and any text whose target is a secure field or that had secure event input on at the press, at the release or when the clean-up starts.
  - The transcript is data: it goes between <transcript> tags and the instructions say it is never a request.
  - An answer is used only if it is still the same text. Words are split by the system's word breaker (so Chinese, Japanese and Thai count), compared by their first 4 letters with case, diacritics and apostrophes folded. The rules: the word count is between 0.4× (0.6× from 15 words) and 1.3× + 1 of the original; at least 60 % of its words come from the original and at least 40 % of the original's words remain; it starts with a word of the original (or two of its first three are); its last word is one of the original's last three (two letters may differ); it has no run of three words that are not in the original; and its language is the original's. Tags and wrapping quotes are removed first. A rejected answer goes to the next route, then to the text as heard.
  - Every paste goes through one queue in press order, with or without clean-up. The indicator stays in processing until the paste.
  - In a field Dictator can edit in place (9.10), live typing stays on: the words appear as they are heard and the corrected text replaces them in place at the end. Elsewhere live typing is off while clean-up is on (typesLive): the words are pasted once, corrected.

8.8 Language choice
Ported from the Telegram app (ChatInputDictationEngine.swift, ChatDictationSession), which ships and tunes it.

Candidates (DictationLanguageCandidates.build), resolved against the engine's supported locales:
1. The Language setting, if set: that one language only, no race.
2. Otherwise: the last detected language (dictation.json lastDetectedLanguage, a language code), then Locale.preferredLanguages, then the languages of the enabled keyboard input sources (TIS, kTISPropertyInputSourceLanguages).
- Each is mapped with supportedLocale(equivalentTo:) first, then by language and region, the language's primary region, and finally any locale of the language.
- One locale per language. The survey keeps 3; the plan races the first 2 that are ready, in that order. A candidate that isn't ready is downloaded (8.3 Assets) while the others are in use.
- At press time the last detected language moves to the front, since the first candidate gets a small bonus.

The race (DictationMultiLocaleRecognizer + DictationLanguageRace):
- One recognizer per candidate, all prepared at once and fed the same audio. A candidate that fails to prepare drops out; if none prepares, the error is the first candidate's.
- stability: for each update, the share of the previous transcript's words (all but the last) that the new one keeps, averaged; 0.5 before the first comparison.
- confidence: smoothed as 0.6 × old + 0.4 × new. Measured on macOS 26.4: DictationTranscriber attaches confidence only to final results (volatile results carry none), and it separates languages well there: 0.99 for ru-RU on Russian speech, 0.35 for en-GB on the same audio.
- plausibility: NLLanguageRecognizer over the candidate languages only (languageConstraints), the probability of the candidate's own language for its own text; none below 10 letters. It decides English speech at once, because the Russian model writes it as Latin-script words that are implausible Russian; Russian speech, which the English model turns into plausible-looking English, is decided by the final confidence.
- score = 0.4 × stability + 0.3 × confidence + 0.3 × plausibility, each missing signal counting as 0.5, plus 0.02 for the first candidate. (The app's formula, 0.5 × stability + 0.5 × confidence + 0.04, reduces to stability + 0.04 without confidence, so the last language won every tie; that misdetected English after Russian on the user's Mac.)
- The leader is the best-scoring candidate with text; it is what the HUD shows.
- Decision: once 1.5 s have passed since the first words, decide when the leader leads the runner-up by at least 0.12, and always at 6.0 s. The losers are cancelled and get no more audio.
- The journal records each decision: `dictation language race → en (decided from updates): en score=0.85 stability=1.00 confidence=nil plausibility=1.00 chars=32; ru score=0.57 … dropped`.
- If the audio ends first: finish every candidate, prefer those that returned text, and take the best score. A final adopted this way gets its plausibility before scoring. The journal adds the final lengths: `(settled at the end, finals ru=0 en=41)`.
- Each candidate's finish runs as its own Task started by the race, and the race keys the results by candidate itself. An earlier task group whose child tasks returned their own index got the index wrong in the optimized build (every result came back as index 0, measured with the 41-character English final filed under ru), so English after Russian was labelled Russian or failed with "didn't hear any words". Debug test builds didn't show it.
- Before the decision, updates carry the leader's whole text as volatile with nothing committed, so nothing is typed in a language that may lose.
- The status line reads "Automatic: English, Russian" (the raced languages), or the chosen language's name.
- The journal records the detected language as a code only: `lang=ru`. An inserted dictation stores it as lastDetectedLanguage; that write never resurveys.

Results per audio range (DictationRangeTranscript, used by AppleAnalyzerRecognizer):
- Every result carries an audio range. A result replaces the non-final ranges it overlaps; a non-empty final also replaces non-final ranges within 0.3 s of its edges. Final ranges are only replaced by finals.
- A final that is empty, or keeps fewer than half the words its range showed as volatile, keeps the shown words. On room audio (speech at about −45 dBFS) DictationTranscriber's final pass often dropped the first phrase while the volatile results had it.
- A non-final range that only repeats the end of the range before it is not joined.
- The text at finish is every range in order, so a range that never got a final still counts.
- The session keeps the text it showed: the latest decided update that was still moving (had volatile words) or had more words than before. The final publication, all committed, doesn't replace it. When the final ends early, its last words are found in the shown text and the shown words after them are added (the final keeps its corrections; only when the final has as many words as the shown text before that tail): "…Thursday afternoon" + "at three" (journal: `final dropped the last N of the words it had shown; kept them`).
- The session keeps the last decided update it showed. If an Apple engine fails at the end, or its final has two or more words fewer than that update, the shown text is used instead of the final or a Whisper rerun (journal: `kept what it had heard`). frequentFinalization is not used, matching the app.
- A Whisper rerun gets the detected language first, and every candidate language as hints, never just the plan's first locale (with `en` alone, Whisper translated Russian speech into English).

9. INSERTION (Q3, DictationPaster; port of paste.rs and keyboard.rs)

9.1 Target and guards
At press:
- Record the frontmost app (pid, bundle id, URL) and whether it is Dictator.
- Off main, read the focused element's role and subrole through AX, with a 0.25 s messaging timeout on every element.
- Off main, record which app owns the keyboard: the system-wide focused element (AXUIElementCreateSystemWide, kAXFocusedUIElementAttribute) and its pid. A non-activating panel (Spotlight, Raycast, Claude's Quick Entry) owns the keyboard while another app stays frontmost.
- The second press of a double-tap reuses the keyboard owner recorded at the first press (a press within the double-tap window of the last release). Another app's own double-tap ⌥ shortcut opens its panel about 10 ms after that second press, which can beat the AX read.

At paste:
- Dictator is in front now but wasn't at the press: activate the press-time app with activate(options: []), poll every 10 ms for up to 220 ms, then wait 25 ms. If it still isn't in front, copy only. Agent prompts call NSApp.activate (HarnessController.swift:146-166, 800-805).
- Any other app is in front: paste there, as hex does, and reset the continuation.
- The Agent Desktop VM view is key (DesktopView.swift:262-268): copy only, with "The agent's desktop doesn't share this Mac's clipboard".
- The keyboard moved: the keyboard now belongs to an app that is neither the press-time keyboard owner nor the press-time frontmost app. Copy only, with "<App> took the keyboard — copied, press ⌘V" (DictationPasteRules.keyboardMoved). Typing would go into that panel. Measured: Claude's desktop app opens its Quick Entry on a double-tap ⌥ by default, a full-screen non-activating overlay, so the same double-tap that starts a hands-free dictation also opened Claude, and every other attempt typed the words into Claude's composer (the next double-tap closes it). Live typing checks the same rule before every chunk and stops.
- A copied or password-field outcome shows its message in the live text pill for 2.8 s after the indicator closes; the menu bar menu keeps it too. A new dictation clears it. A failed paste plays the error tone and the indicator's failure instead.

Guards:
- Wait up to 350 ms for ⌘⌃⌥⇧ to be released in both combinedSessionState and hidSystemState (capture handoff.rs:292-299).
- Secure field: if the subrole at press or at paste is kAXSecureTextFieldSubrole, don't paste and keep nothing. Show "Password field — not pasted". Never read AXValue or AXStringForRange of a secure field.
- AX untrusted at paste: copy only, with "Copied — press ⌘V".

9.2 Clipboard snapshot
Carbon Pasteboard, as in hex (paste.rs:109-144, 466-556); the API isn't deprecated (Pasteboard.h:355-370).
- Take it at press when no job is pending, keyed by changeCount.
- Reuse it only if changeCount hasn't changed; otherwise recapture. If changeCount changes during capture, fail with "The clipboard changed while Dictator was saving it".
- Reading: PasteboardCreate(general), Synchronize, then for each item (1-based): GetItemIdentifier, CopyItemFlavors, GetItemFlavorFlags, CopyItemFlavorData.
  - Drop SystemTranslated (1<<8) flavors when the item has an authoritative one.
  - Skip -25133.
  - Keep flags & 0x0f.
  - Log any flavor that takes 100 ms or longer.
- Acceptable alternative: NSPasteboardItem, without the "dyn." types.
- Added: a snapshot containing org.nspasteboard.ConcealedType is dropped, never restored.
- Never log clipboard contents.

9.3 Write
- One NSPasteboardItem with the string, plus empty org.nspasteboard.TransientType and org.nspasteboard.AutoGeneratedType.
- clearContents(), then one writeObjects. Record insertedChangeCount.
- Check for cancellation just before writing. If the write fails, restore at once.

9.4 ⌘V
Post four events built with CGEvent(keyboardEventSource: nil, …), each carrying the marker, at .cghidEventTap:
1. Command (0x37) down, .maskCommand
2. V down, .maskCommand
3. V up, .maskCommand
4. Command up, flags []
Then block Q3 for 100 ms to let the paste settle (paste.rs:102, 452-464).

The V key code comes from a cache built on main:
1. Run UCKeyTranslate over codes 0..<128 of the current layout, at modifier states 0 and cmdKey>>8.
2. Prefer the Command layer, so Dvorak–QWERTY ⌘ gives 9.
3. Fill missing a–z from TISCopyCurrentASCIICapableKeyboardLayoutInputSource.
4. Fall back to kVK_ANSI_V = 9.
Rebuild the cache on kTISNotifySelectedKeyboardInputSourceChanged; hex never rebuilds it.

9.5 Restore
- The registry is ported exactly: generation, original, lastChangeCount (paste.rs:48-78).
- 500 ms after posting: if the generation and changeCount still match, restore with PasteboardClear plus PutItemFlavor for each flavor (id = index + 1, skip -25134). Otherwise drop the original.
- Back-to-back dictations keep the first original.
- "Keep dictation on clipboard" writes without the markers and doesn't restore.

9.6 Typing (Chromium 155–156)
These versions drop a ⌘V that races their pasteboard notification; 157 fixes it.
- Detect: Contents/Frameworks/*Framework.framework/Versions/a.b.c.d, major version in 155...156 (paste.rs:103-106, 412-450).
- Events: keycode 0, flags [], keyboardSetUnicodeString with at most 20 UTF-16 units each, never splitting a surrogate pair.
- Newlines: Shift (0x38) down, then Return (0x24) down and up with Shift, then Shift up.
- Every event carries the marker; post them back to back.

9.7 Continuation (paste.rs:237-277, 710-825)
A revision counter goes up on every keyDown that isn't swallowed, every mouseDown and every app activation. If it hasn't changed since the last paste, the new text goes through join(previous, next):
- Uppercase the first letter if previous ends a sentence with . ? or !, ignoring closing quotes and brackets.
- Otherwise lowercase it if the text starts with a, an, and, as, because, but, for, if, nor, or, so, the, then, though, to, when, while or yet.
- Add a space unless previous ends in whitespace or ( [ {, or next starts with whitespace or , . ? ! ; : ) ] }.

9.8 Paste Last Dictation
A menu item, held in memory only. It reruns 9.2–9.5 as a standalone paste.

9.9 Paster contract (what the controller wires)
- HarnessCore: DictationClipboard (Carbon snapshot and restore, the restore registry, commitPrepared and complete), DictationKeystrokes and DictationKeyLayout (⌘V, typing, the layout table), DictationChromium, DictationPasteRules (route and copy), DictationContinuation.
- DictationKeyLayoutCache.shared.start() on main at launch.
- DictationPaster.shared.environment, set before the first press. Every closure runs on Q3, so each must be thread-safe:
  - revision: DictationEventTap.inputRevision.
  - isAgentDesktopKey: backed by a flag the main thread keeps current; Q3 never waits on main.
  - post, flags, trusted, log (metadata only: format names and times, never contents).
- At press, on main: captureTarget() records the front app and reads the AX focus off main (0.25 s). prepareClipboard() when no job is pending.
- At insert: paste(text, target:, mode:, keepOnClipboard:, commit:, completion:) on Q3. mode is .copyOnly when copyOnly is set, otherwise .continue; keepOnClipboard = !restoreClipboard. The completion gets a DictationPasteOutcome (pasted, typed, copied(message), secureField, cancelled, failed).
- pasteLast(keepOnClipboard:completion:) for 9.8, hasLastDictation for the menu.
- Quit: flushRestore() runs a pending restore at once.
- A concealed snapshot (9.2) leaves the transcript on the clipboard: nothing is restored, and its bytes aren't kept even when the write fails.

9.10 Type as you speak (dictation.json typeAsYouSpeak, default on)
Everything heard is typed into the focused field while the user is still speaking, and every later change (a better hypothesis, the final pass, AI clean-up) is made inside the field. Off with "Copy instead of pasting".
- Two modes, chosen once per session at the first update with text (DictationPaster.typeLive):
  - Edit in place (DictationField.editable): the press-time element is a text area, text field or combo box, not a password field, with a settable AXSelectedText and AXSelectedTextRange and a readable selection, and no AXWebArea among its ancestors (web pages and Electron apps update their own model only from key events). Needs Accessibility.
  - Append only: anything else (browsers, Electron, terminals, apps without text AX). Only sure words are typed (below), nothing typed is ever changed, and it is off while clean-up is on.
- Edit in place (DictationLiveEdit, DictationFieldEditor):
  - Source: every .transcript update's shown text (committed + volatile, DictationShownText), also before the language race decides, so a language switch replaces the words.
  - The field's text for a hypothesis is the hypothesis joined to the text before the cursor exactly like a paste (9.7). The planner compares it with what it already put in the field: new words at the end are appended (and fly, 9.11); any other change is one replacement of the differing middle (common prefix and suffix by whole characters, offsets in UTF-16); an empty hypothesis takes the words back.
  - Every change goes through the typist queue in order, appends at their landing times and replacements right after, as AX edits: select the range in the region (an append at the cursor selects nothing; the first append replaces a selection like typing would), set AXSelectedText, put the cursor back after the words when the change was in the middle.
  - Each change is checked before and after: the cursor must sit right after Dictator's words with nothing selected, and AXStringForRange over the region must be exactly the text the previous change left; afterwards the region must read as the new text with the cursor after it. Any mismatch (the user typed, clicked elsewhere, the app rewrote the text or refused the edit) stops editing for the session; nothing the user changed is touched again.
  - The press guards (below) are checked before every update; a failed guard after words were placed stops editing.
  - End of dictation: the final text (after clean-up when it is on) is planned the same way and applied, and the session waits for the queue. When editing stopped, what the field was last confirmed to hold counts as typed, and the rest goes the append-only way.
  - Cancel takes the words back (an empty hypothesis), unless editing had stopped.
  - Updates that arrive after the session was pasted, cancelled or ended are ignored.
- Append only (DictationLiveTyping): .transcript updates, only once decided (after the language race, 8.8): their committed text plus the stable prefix of the volatile text (DictationStableWords: a word that stayed the same, with every word before it, through two updates, and never the last word).
  - It keeps the committed text it consumed and the exact text it typed and types what the new committed text adds; if the engine ever rewrites what was consumed, typing stops for the session. Nothing typed is ever deleted or retyped (synthetic deletes and retyping duplicated words in testing).
  - Spacing and case: the first chunk joins the previous dictation exactly like a paste (9.7); later chunks only get a space where join (8.3) needs one, keeping the engine's own case and punctuation.
  - Events: the 9.6 typing path, keycode 0 with explicit empty flags and the marker, posted without waiting for modifiers, so they type even while ⌥ is held. The taps pass marked events without enqueuing them (5.3), so they neither break the hold nor bump the continuation revision.
  - End of dictation: the remainder is the final text after the consumed text. When the final differs, it is what follows the last one to three typed words found again in the final (a single anchor word needs four letters), then word-wise as a last resort, joined with the same spacing rule; a final with fewer words adds nothing. A final that changed a typed word leaves that word as typed. If the guards still hold it is typed, or pasted through the clipboard when it is longer than 240 characters; otherwise the remainder goes the normal way (9.1–9.5, standalone).
  - Cancel removes nothing that was already typed: the words stay in the field, and only the rest is dropped.
- Guards, checked before every update on Q3 (both modes): the 9.1 route for .continue must be .paste (so never into a secure field at press or now, never under Secure Event Input, never without Accessibility, never into the agent's desktop), the frontmost app must be the app in front at press time, and its focused AX element must be CFEqual to the one captured at press time. A failed guard before anything was typed types nothing for that update.
- Paste Last Dictation keeps the whole text; the continuation records everything typed.

9.11 Words fly into the field (flight after hex's onboarding_kit flight.rs; landing after the app's compact-conversation black-hole bang, ChatBlackHoleView)
- Every word that is typed or pasted flies from its place in the live pill to where it will be typed, and its text is posted the moment it lands. Words leave 40 ms apart, at most 8 per batch; the rest go with the last one.
- Where: the system-wide focused element's caret. With text before it, the right edge of AXBoundsForRange for the previous character; on an empty field, the zero-length rect, moved down by its height when it sits above the field's frame (NSTextView reports the zero-length rect one line high: y 401 against the real 422 in the test app). Each word lands after the ones before it in the batch and after words still in flight, laid out in the field's own font (AXAttributedStringForRange of the previous character, AXFont name and size; else the system font at 0.86 × caret height), with its leading spaces. Measured in the test app: caret 205,539 h 21 for both Dictator and the app's own firstRect, and each landed word covers its typed word.
- From the duck: when Telegram's floating assistant duck is on screen with its chat closed, the words leave from the duck's beak instead of the pill. The pill still dims them as sent. Telegram reports the duck with POST /v1/dictation/duck {pid, shown, open, mouth: [x, y], screen: [x, y, width, height]}, in Cocoa screen points:
  - when it is shown, hidden, opened or closed, at once;
  - while it moves, at most every 0.1 s;
  - as a heartbeat every 5 s, so a restarted Dictator learns it.
  - The beak is placed per pose, from the sprite canvas (256 px drawn at 121 pt, mirrored with the duck): rest 114,148; chat (the speech-bubble loop) 128,136; laptop 75,140; detective 88,143.

  The beak is used only when all of these hold:
  - the report came from a live process and is less than 15 s old;
  - the duck is on the caret's screen;
  - no other Telegram has a more recent report of a shown duck.

  With the chat open, opening or closing, the words fly from the pill as before. The route is answered even before dictation starts.
- The duck talks. Each batch of words leaving the beak is queued as a cue: {kind: "words", count, every: 0.04, at}, with `at` in system uptime, which both apps share. When a dictation from the duck is pasted, a "smile" cue follows.
  - While its duck is shown, Telegram waits on POST /v1/dictation/duck/cues {after, wait ≤ 25}. It starts with after = -1 to learn the current sequence, then waits for newer cues. Cues older than 2 s are dropped. A failed call backs off up to 60 s.
  - The duck opens its beak for every word (`closed` down, `loool`/`shoke`/`u` up): 50 ms open, 40 ms held, 120 ms closing. A smile shows its happy eyes (`closed_h`). The beak doesn't move in the chat pose, where it is the speech bubble's dots.
- The words from the duck take its colours. Telegram adds `tint` to the report: blue duck cyan, clear duck gold, yellow duck warm yellow. The flight's ink, glow and embers then run from that tint to near white instead of the accent blue; the landing keeps its palette.
- The duck itself is drawn live by Telegram (AIDuckRenderer, Metal) from a model that ships inside Dictator.app at Contents/Resources/Duck/duck.rig.xz, about 560 KB. It is exported from the Blender file by tools/duck-sprites/rig.sh, and holds:
  - the meshes subdivided, with every shape key as deltas;
  - every pose's animation, sampled at the old clips' 60 fps frames.

  Telegram's own bundle carries no duck. Without the file, for example with an older Dictator, the assistant shows its plain bubble.
- No plausible caret (an app without text AX, a rect taller than 200 pt), Reduce Motion, or a hidden HUD: no flight and no delay.
- The path (DictationFlightPath): a quadratic curve that bends to alternating sides (0.10–0.24 of the distance), eased out with a small overshoot (ease-out-back), lasting distance / 760–2200 pt/s, clamped to 0.22–0.7 s. Loudness picks the intensity: the mic's RMS from −50 to −15 dBFS maps to 0.12–0.92; louder words fly faster and brighter.
- The sprite: semibold system text at 16–30 pt by intensity, starting at 0.3× and growing within 0.1 s, then shrinking to the field's text size from 15 % to 85 % of the way. It tilts with its velocity (22 %, easing to level). Its colour runs from the text colour to an icy blue as it heats (DictationFlightTint, accent blue to almost white), with a soft blue glow; five light-blue copies 2.5 ms apart trail it as a shutter smear. It cross-fades out over 110 ms after landing.
- The landing is the compact animation's bang, scaled to the word: a radial flash in the text colour (exp(−t/0.09), squashed to 0.62 high), a shockwave made of 26 dots (16 in a crowded batch) racing out on an ellipse 0.4 high (radius 4 + (0.6·width + 40)·w^0.4 over 0.7 s, fading (1−w)^1.6), and 28 dust particles (18 crowded) bursting from the word's centre line with the bang's speeds (140–1240 pt/s scaled by the word's width, 0.22–0.42), flattened to 0.42, speed-dependent drag exp(−(2.4 + 0.011·speed)·dt), stretched along their velocity up to 3.2×, sized 0.35–0.85 pt, fading 1 − t², in the text colours (text, text, grey).
- Keys can reach another window than the focused field: an app can report a field in a window that isn't its key window as focused (Telegram's floating AI Assistant overlay is a full-screen window that can't become key outside its panel's open state; dictation into it typed into the main window's chat input). Before each piece and before ⌘V, if the focused field's window (kAXWindow) isn't the app's focused window (kAXFocusedWindow), the text is set as the field's kAXSelectedText instead; it counts only when kAXNumberOfCharacters grew by the text's length, else the keys are posted as before. The journal says `keys would reach another window of <app>; inserted N characters through Accessibility`.
- Typing is paced by landings without blocking: each piece is posted from a typist queue at its landing time, in order; a final paste waits for that queue to drain, then flies its own words. Measured on a 6.7 s clip: the session ends 7.6 s after it starts (12+ s when each flight blocked the queue).
- The overlay is one click-through panel over the caret's screen, above the HUD, ordered out when the last layer retires.
- Diagnostics: POST /v1/dictation/fly {words, from: [x, y], to: [x, y, height], intensity, speed} launches a flight without typing; {words: [], speed} slows every flight's clock for snapshots (back to 1 when done); the snapshot route also writes the overlay (transparent) as <name>.flight.png while words are flying; GET /v1/dictation/caret returns the raw AX caret rects and the font.

10. HUD (port of indicator.rs, dot_scope.rs, scope.rs, spring.rs, hud_placement.rs, rune_hud.rs, rune_hud.wgsl)

10.1 Panel
- An NSPanel subclass: 320×128, styleMask [.borderless, .nonactivatingPanel], backing .buffered, defer false.
- canBecomeKey and canBecomeMain return false.
- Properties:
  - isFloatingPanel, becomesKeyOnlyIfNeeded, isExcludedFromWindowsMenu
  - hidesOnDeactivate false, isReleasedWhenClosed false
  - ignoresMouseEvents, isOpaque false, clear background
  - hasShadow false (the shader draws its own shadow)
  - animationBehavior .none
- Collection behavior: [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle].
  - .canJoinAllApplications is what lets it show over another app's fullscreen Space (#75; dictation.md:1316-1320).
  - It can't be combined with .primary or .auxiliary (NSWindow.h:94).
- Level: .statusBar (25), or 26 when it sits over the menu bar.
- constrainFrameRect returns the rect unchanged.
- Show only with orderFrontRegardless(). Never make it key or activate the app.
- Create the panel and the Metal pipeline at launch.

10.2 Placement (hud_placement.rs:166-245)
Screen: the one containing the mouse, otherwise main.
- Recompute on every .started and every tuning change (#873).
- While shown, check about every 16 ms and follow the mouse to another screen.

Screen metrics:
- safeTop = safeAreaInsets.top.
- auxL and auxR: the widths of the auxiliary top areas.
- bar = NSStatusBar thickness, or 24 if that reads 0.
- notch: present when safeTop, auxL and auxR are all > 0. Width = frame.w − auxL − auxR, centre x = frame.x + auxL + width/2, height = safeTop.
- barHeight = max(safeTop, bar, min(frame.top − visible.top, bar + 16)).

Below the menu bar (default):
- plateTop = min(visible.top, frame.top − safeTop) − 6.
- The window is centred on (midX, plateTop − 13).
- With position Bottom, the plate centre is at visible.y + 24 + 13 instead.

In the menu bar:
- fit = min((barHeight − 6)/26, 1), which is 0.69 on a 24 pt bar.
- Flat screen: centred, hanging from the screen top, with the plate centre barHeight/2 down.
- Notched screen: the plate's left edge sits 10 pt right of the notch and it grows rightward. The window's left edge is 20 pt further left.

From the notch (flat screens fall back to the menu bar):
- The window hangs from the top, centred on the notch; the plate centre is notch.h + 7 + 13 down.
- Island width = min(notch.w + 2 × 28, 318), which is 241 for a 185 pt notch.
- fillIsland gives 84 columns, 226.2 pt wide, with a 5.2 pt edge. Re-tune only at .started.

Setting the frame: setFrameTopLeftPoint. A centred window's top-left is (x − 160, y + 64); a hanging one's is (x − 160, screenTop).

10.3 Renderer (CAMetalLayer view)
Shader:
- The MSL is a Swift string, compiled at launch with makeLibrary(source:) off main.
- A full-screen triangle drives a fragment shader ported from rune_hud.wgsl:
  - select(a, b, c) becomes c ? b : a.
  - Keep the handwritten sstep.
  - for_target and the linear_target override are dropped: the target is never an sRGB format.
  - Dots are one uint each (brightness low 16 bits, freshness high) in buffer 1; 4096 B is setFragmentBytes' limit, so they can't go as bytes.
  - round becomes rint.
  - [[position]] is y-down.

Layer:
- .bgra8Unorm, because the shader writes premultiplied sRGB-encoded values.
- sRGB colorspace, not opaque, framebufferOnly, maximumDrawableCount 3.
- No blending. Clear to 0.

Uniforms: 192 B as 12 float4 through setFragmentBytes:
1. [resolution.xy, backingScale, width]
2. [height, opacity, scale, softness]
3. [pitch, columns, rows, glow]
4. [grid, live, cool, dark]
5–9. base, core, plate, rim, shadow
10. [centre.xy, fit, isIsland] (centre.x += width·fit/2 when anchored left)
11. [islandHalfW, height, top, radius]
12. [fieldRadius, 0, 0, 0]

Dots: up to 1024 UInt16 pairs (brightness, freshness) in a triple-buffered shared MTLBuffer.

Update contentsScale and drawableSize when the backing properties or the screen change.

10.4 Frame clock
- CAMetalDisplayLink on the view's CAMetalLayer (macOS 14), frame rate range (60, 120, 120), frame latency 2, on main in common modes. It hands each update a drawable it acquired ahead of time, so main never waits in CAMetalLayer.nextDrawable.
- dt = targetPresentationTimestamp delta, clamped to [1/240, 1/20].
- When the HUD goes inactive: present one cleared drawable from the update, pause the link, then orderOut.
- The link starts once the renderer is installed (it needs the layer's device); a start asked for earlier waits for it.
- No frame while the window isn't visible.
- History: a CADisplayLink calling nextDrawable blocked main for up to 1 s when the pool was empty, which once kept a session recording for 72 s; gating it at two frames in flight fixed that but skipped a third of the frames at 120 Hz (a drawable stays held while it is on screen), so the dots moved unevenly. With CAMetalDisplayLink: 1637 drawn, 4 skipped over three dictations on the built-in 120 Hz display; the status route answers in 14 ms median, 23 ms worst, during a dictation.

10.5 Shader (rune_hud.wgsl:132-221)
Setup:
- point = (windowPoint − centre)/(scale·fit), in pt.
- aa = 0.75 px + 0.72·softness.

Plate:
- Shadow: the box moved 3 pt down, α = shadow.a·(0.5 − 0.5·tanh(d/6.5)).
- Fill: coverage(d, aa).
- Rim: coverage(|d| − 0.3).

Glow (only when glow > 0.01):
- reach = 34 + 20·glow, t = |p|/reach.
- strength = (0.3 dark, 0.19 light)·0.55·min(1, glow).
- colour = mix(mid(base, core), base, t), weighted by (1 − t).

Dots: test the 3×3 nearest to the pixel.
- mask = sstep(1.4, 4.6, inside distance).
- unlit = 0.07 (dark) or 0.085 (light); full = 0.96 or 1.0; curve = 0.9 or 0.75.
- presence = 0.5 + 0.5·max(live, cool).
- floor = unlit·(1 − 0.7·sstep(0.35, 0.95, |y|/halfH))·presence·grid.
- α = floor + (full − floor)·p^(curve·mix(1.4, 1, fresh)).
- r = (0.25 + 0.17·p^0.6)·mix(1, mix(0.82, 1, fresh), sstep(0.03, 0.2, p))·pitch, so 0.65–1.09 pt.
- core = clamp(1.1·p², 0, 0.9)·mix(0.3, 1, fresh).
- Halo at 2r, α = 0.132·p², only when p > 0.05.

Output:
- Multiply by opacity.
- In island placement, add solid black island coverage.
- Dither ±1/255·α.

Island shape:
- reveal = (scale − 0.9)/0.1.
- halfW = notchW/2 + (max(w/2 + 7, notchW/2) − notchW/2)·reveal.
- height = notchH + (2·7 + plate height)·reveal, so 40·reveal at the default 26 pt.
- radius = min(8 + 10·min(reveal, 1), height/2).
- Top fillets: min(height/4, 6).
- Field radius: 11 in the island, 13 on the plate.

10.6 Simulation (port scope.rs verbatim; its tests pin the behaviour)
Field:
- 43 × 9 dots at a 2.6 pt pitch.
- Plate: 112 pt wide recording, 76 pt processing, 26 pt tall, radius 13.
- Limits: 96 columns, 15 rows, 1024 dots.

Step:
- Fixed 240 Hz steps, with the accumulator capped at 0.25 s.
- The beam runs every second step, with hb = 2h.
- History 512 × 5; 3 samples per column.

Level:
- dB = 20·log10(rms + 1e-6), and −120 before the first meter reading.
- Auto level starts at peak −30 and room −55.
  - The peak rises within 0.04 s, otherwise relaxes over 3 s toward max(room, floor) + 16.
  - The room falls with τ 0.3 s and rises with τ 6 s.
  - low = max(max(room, floor) + 5, peak − 24), and level = clamp((dB − low)/max(peak − low, 1)).
- Floor −60; then × gain. The level is 0 outside recording.

Motion constants:
- Followers: 35/95 ms. Reservoir: 1.75·level² − r/1.8, with energy = 1 − e^(−1.45r).
- Kick: 1.3 Hz at ζ 0.22, driven by 15·rise + 2.2·level.
- Envelope: 22 ms / 0.15 s. Amplitude spring: 6.5 Hz at ζ 0.52.
- Speeds [0.8, 1.25, 1.85, 2.6] × (0.6 + 1.1·min(1.6·env, 1)). Spatial frequencies [1.4, 2.4, 3.8, 5.6]. Base [0.55, 0.42, 0.3, 0.2].
- History 150 pt/s; helix 1.6; carrier 0.14 + 0.22·energy Hz; breath 5.5 s.
- Phosphor: head 0.15 s, tail 0.6 s.
- Geometry and raster: scope.rs:781-885.

Springs (closed form, ω = 2π/duration, ζ = 1 − bounce):
- fade (0.3, 0): opacity, softness, cool, fail.
- bouncy (0.3, 0.15): width, scale.
- Hidden: width 30, opacity 0, scale 0.9, softness 3.
- Settled when the target is 0 and the value < 0.002.

Reduce Motion:
- Width, scale and softness jump straight to their targets.
- Opacity, cool and fail use (0.16, 0).
- Braid speed 0, breath frozen, a still scan.

Enter:
- The grid fades in over 0.3 s.
- Scanner reach = (w/2 + 12)·(0.5 − 0.5·cos(π·e/0.42)), head = 2.8·(1 − smoothstep(0.08, 0.42, e)), unfold = smoothstep(0, 0.1, e).
- Width 30 → 112 and scale 0.9 → 1 on bouncy; opacity 0 → 1 and softness 3 → 0 on fade.

Flow (processing):
- Width → 76, cool → 1, and live decays with τ 0.55 s.
- Bands bump(d, 7) every 53.2 pt move at 48.4 pt/s, starting from −w/2 − 4.
- The carrier eases (τ 0.25 s) to 48.4·1.6/width Hz.
- The helix grows ×2.6 over 0.35 s.

Other processing looks:
- Pulse: rings every 1.1 s at 32.5 pt/s.
- Sweep: the braid flattens over 0.28 s; a beam sweeps ±29 pt, 0.55 s per pass.

Done:
- A front leaves the middle at 48.7 pt/s and stops at w/2 + 8 after 0.3 s.
- keep = smoothstep(front − 12, front − 2, |x|).
- Fronts at strength 2.8, gone by 0.32 s.
- Phosphor decays 2.5× faster by 0.12 s.

Failed: turns coral over 0.3 s, with a calm braid and the width unchanged.

10.7 Phase timings (indicator.rs:16-23, 139-170, 286-416)
- .started: Recording. The scope restarts but keeps its auto level.
- .submitted, .transcribing, .processing: the processing look, for at least 200 ms.
- Done: shown 100 ms, then the collapse (opacity 0, scale 0.9, softness 3), which ends with the 0.3 s wipe.
- Failed: coral for 600 ms.
- Cancelled: 0 ms.
- Discarded: hidden at once.
- Recording beats pending jobs. Ignore unknown job ids. Stop drawing when inactive.

10.8 Palette (scope.rs:908-952)
Dark:
- you (0.86, 0.83, 0.77), core (0.98, 0.96, 0.92)
- agent (0.70, 0.78, 0.90), core (0.92, 0.95, 1.0)
- coral (1.0, 0.38, 0.31), core (1.0, 0.66, 0.6)
- plate (17, 17, 20)/255 at α 0.94; rim white α 0.11; shadow black α 0.5

Light:
- you (0.62, 0.53, 0.40), core (0.47, 0.38, 0.26)
- agent (0.40, 0.47, 0.58), core (0.24, 0.31, 0.43)
- coral (0.9, 0.27, 0.21), core (0.7, 0.18, 0.13)
- plate (252, 251, 249)/255 at α 0.96; rim black α 0.09; shadow (20, 24, 40)/255 at α 0.2

Rules:
- base = mix(mix(you, agent, cool), coral, fail). Saturation uses Rec.709 luma.
- The island is always dark, with no plate, rim or shadow.
- Read dark mode at each .started. Watch Reduce Motion through NSWorkspace and its notification.

10.9 Added
VoiceOver: post a high-priority announcementRequested on each phase change: "Dictating", "Transcribing", "Pasted", "Copied", "Dictation failed".

10.10 HUD Lab (DEBUG)
- The 22 knobs with hex's ranges (dot_scope.rs:211-255).
- Save writes dot-scope.json. Also Copy values / Copied, and Reset.
- Recording, Transcribing and Processing buttons; the demo voice (scope.rs:37-56); Pretend notch.

10.11 Live text
Words appear under the capsule while the user speaks (above it when the HUD is at the bottom).
- Source: every DictationTranscriptUpdate. The recognizer's onUpdate is set before prepare; the driver turns each update into .transcript(session:update:) on Q2. The machine passes it on as the .transcript effect only while that session's capture has its recognizer started, or while its job is still .transcribing on an Apple engine that hasn't been retried; never after cancel, after recognition, or from a stale stream.
- View: its own click-through, non-activating panel (DictationLiveTextPanel, 460 × 58 pt, room for the pill's shadow) at the HUD's window level, centred on the plate and 2 pt from it, so the Metal panel and its placement stay untouched. One continuous-corner pill, 30 pt tall, in the dot scope's plate, rim and shadow colours (10.8); committed words in the palette's core colour, volatile words in its base colour at 72 %.
- Words: DictationLiveWords keeps one CATextLayer per word, keyed by an id that survives as long as the word at that position is unchanged. Only the last 52 characters are shown; older words slide out under a 12 % left-edge fade.
- Motion: a new or changed word fades in over 0.32 s while rising 5 pt and un-blurring from a 3.5 pt Gaussian blur, staggered 35 ms per word in one update. The pill's width follows the text with a 0.24 s ease-out (0.2, 0.9, 0.25, 1), growing from the centre.
- Reduce Motion: a 0.16 s fade only, and the pill resizes at once.
- Lifetime: a newer session's first update clears the text; older sessions' updates are ignored. Cancel, discard and failure hide it at once; the session's job completing fades it out over 0.22 s; the HUD hiding removes it.

11. SOUNDS (synth.py:68-143)
Synthesis: 48 kHz mono, built from tine(f, dur, τ, amp, index 2.2, indexτ 0.014, ratio 4, tick 0.25):
- mod = index·e^(−t/indexτ)·sin(2π·4f·t)
- x = sin(2πf·t + mod)·e^(−t/τ) + tick·n̂, where n̂ is white noise through scipy's butter(2, [5000, 14000], "band") (two biquads, −3 dB at both edges) × e^(−t/0.0007), normalized to a peak of 1
- The noise is seeded (SplitMix64 from 6, Box–Muller) and drawn in the order start, stop, done, cancel, error. numpy's stream can't be matched, so the peaks land within about 0.1 dB of hex's files instead of on them.
- A 1.5 ms raised-cosine attack.
- Each event ends with a raised-cosine fade over min(len/3, 8 ms).
Note frequencies: D4 293.66, Bb4 466.16, D5 587.33, A5 880, B5 987.77, D6 1174.66 Hz.

Sounds:
- start (116 ms): 0.75·tine(D5, 0.05, 0.02) at 0, then tine(B5, 0.076, 0.026) at 40 ms.
- stop (230 ms): 0.8·tine(B5, 0.07, 0.026), then tine(A5, 0.17, 0.05) at 60 ms.
- done (330 ms): tine(D6, 0.32, 0.08), plus 0.45·tine(A5, 0.32, 0.075, tick 0) at 6 ms.
- cancel (225 ms): 0.8·tine(B5, 0.07, 0.025, index 1.4), then tine(D5, 0.17, 0.045, index 1.2) at 55 ms.
- error (280 ms): 0.8·tine(D4, 0.09, 0.03, index 1, tick 0.15); at 90 ms, tine(D4, 0.19, 0.05, index 1, tick 0.15) together with 0.7·tine(Bb4, 0.19, 0.05, index 1, tick 0).

Finishing (synth.py:527-578), per sound:
- Trim the tail 10 ms after the last sample above −60 dB of the peak, fade the last min(len/4, 6 ms) with a raised cosine, and zero the last sample. Zero the first sample. The five sounds keep their full lengths.
- Loudness is the maximum momentary loudness: K-weighted with synth.py's two biquads (527-528), 400 ms windows every 10 ms, over 400 ms of zero padding on each side, −0.691 + 10·log10(mean square).
- Up to 6 passes: scale to the target (start −25.5 LUFS, stop and done −27, cancel and error −26.5) and stop if the peak is at or below −1.5 dBFS; otherwise soft-limit (knee at 0.7 of that ceiling, tanh above it) and repeat. hex's peaks (−9.5 to −14.5 dBFS) never reach the limiter.
- Then multiply by volume and write 16-bit PCM, rounded half to even, as a 48 kHz mono WAV (DictationTones.wav(_:volume:)).

Playback: AVAudioPlayer(data:) after prepareToPlay().
- start: warm, at press + 40 ms; cold, once the mic is open and the press is intentional.
- Retracting start: drop it inside the grace, otherwise setVolume(0, fadeDuration: 0.02).
- stop: at release, only for clips that will be transcribed.
- done: only if the paste lands at least 2 s after stop.
- error: on failure.
- cancel: for the cancel shortcut and the menu item.
- Release the players after 5 min idle, because coreaudiod holds an idle-sleep assertion while output is open (hex #95).

11.1 Mute other sounds (dictation.json muteOtherAudio, default off)
- While recording, the default output device is muted (kAudioDevicePropertyMute on its output scope) or, when it has no mute, set to volume 0 (VirtualMainVolume), so music and videos go quiet; DictationSilencer.
- It starts 0.35 s after the start tone (with a cold microphone that tone only plays once the microphone is open), or at .started when sounds are off, and ends before the stop and cancel tones and on .submitted, .discarded, .cancelled and .failed. A job's done and error tones don't end it: another dictation may be recording by then.
- An output that is already muted or at volume 0 is left alone. At the end the device is found again by UID and restored only if it is still as Dictator left it, so a change the user made meanwhile stays.
- What was changed is kept in UserDefaults (dictation.silenced) until it is undone; launching Dictator and stopping dictation (also on quit) undo a leftover one and cancel a mute still waiting for its delay. A device that is gone when the sound should come back keeps its record, so it is undone once the device is there again.

12. PERMISSIONS AND ONBOARDING (port of onboarding.rs, permission_guide.rs and native/permission_guide.m)

12.1 States
Poll every 0.25 s while onboarding or permission UI is showing; otherwise rely on the 1.5 s refresh and didBecomeActive.
- Microphone, from AVCaptureDevice.authorizationStatus(for: .audio):
  - notDetermined → needsRequest
  - authorized → ready
  - denied or restricted → needsSettings
- Accessibility: ready if AXIsProcessTrusted() || CGPreflightPostEventAccess().
  - The preflight keeps the answer it had at launch, so it never decides alone (onboarding.rs:1136-1149).
  - Never ask for Input Monitoring (onboarding.rs:983-986).
  - Call CGRequestListenEventAccess only if a listen-only tap fails while trusted (CGEvent.h:398-408).
- Speech Recognition: only on the SFSpeechRecognizer path.
- Engine: ready | downloading(progress) | unsupported(reason) | whisperOnly.
- Setup is ready when the microphone, Accessibility and at least one engine are all ready.

12.2 Requests (never during a dictation)
- Microphone "Allow":
  - notDetermined: requestAccess(for: .audio).
  - Otherwise: open the pane and show a 480×60 "switch on" guide.
  - Never tccutil the microphone.
- Accessibility "Allow": PermissionGuide.show(.accessibility) opens the pane and shows the drag guide and flight, and notes the ask in the stale tracker.
  - No AX prompt at this point (onboarding.rs:551-558); it comes only after a reset (macos_host.rs:575-588).
  - When not running from a .app bundle, prompt instead.
- Speech "Allow": SFSpeechRecognizer.requestAuthorization.
- Optional: the Mac-apps "Turn On…" buttons could use the same guide (`MacSettingsPage` in Settings/PermissionPages.swift, the Mac apps rows in Settings/PluginsPage.swift).

12.3 Settings links
- Use x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility, and likewise ?Privacy_Microphone and ?Privacy_SpeechRecognition.
- If that fails to open, fall back to the legacy com.apple.preference.security?… URL (MacAccess.swift:5).
- Cold launch, when System Settings wasn't running:
  1. Poll every 0.1 s, up to 100 times, for its layer-0 window.
  2. Reopen the URL at +0.35 s and +1.2 s; a cold launch ignores the anchor.
  3. A request counter cancels stale retries.

12.4 Guide panel (permission_guide.m:524-616)
Window:
- NSPanel [.borderless, .nonactivatingPanel, .fullSizeContentView] at .floating, [.canJoinAllSpaces, .fullScreenAuxiliary].
- Clear background, with a shadow; hidesOnDeactivate false.
- 480×116 with the tile, 480×60 without.
- Content layer: controlBackgroundColor, radius 20, 1 pt border in black at 0.10.

Label:
- 13 pt medium at (18, 73, 444, 24), or y 18 without the tile.
- Text: "↑  Drag Dictator into the Accessibility list above" or "↑  Switch on Dictator in the Microphone list above".
- On macOS 27+ the Accessibility list is called "Device Control and Data Access" (permission_guide.m:52-71).

Tile:
- Frame (18, 17, 444, 44), radius 8.
- Fill white at 0.18 (dark) or 0.89 (light); 1 pt stroke at α 0.10.
- 32 pt icon at (10, 6); name in 13 pt semibold at (52, 14).
- openHand cursor.
- A drag of 3 pt or more starts NSDraggingItem(bundleURL as NSURL) with .copy, animate-back on cancel, formation .none.

Placement:
- Find the largest on-screen layer-0 window of "System Settings" or "System Preferences" that is at least 300×200, using CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements]).
- Flip it with screens[0]'s height.
- Origin (maxX − w − 16, minY + 16), clamped to visibleFrame inset by 8.
- Reposition every 0.12 s.

Closing: close on grant, or when the Settings window it saw goes away. Close any previous guide first.

12.5 Flight (permission_guide.m:22-35, 336-485)
Runs only if the click was inside our window and Reduce Motion is off.

Setup:
- A borderless panel at .floating + 1, ignoresMouseEvents, sized to the tile + 40 pt.
- A layer with the tile image, shadow 0.25 / 12 / (0, −6), and a CIGaussianBlur "blur" driven through filters.blur.inputRadius.
- Updated at 120 Hz.

Sequence:
1. Lift: 0.18 s easeOutCubic, up 12 pt, scale 0.7 → 0.8, blur 4 → 0, opacity 0 → 1.
2. Wait up to 4 s for Settings.
3. Fly: 0.62 s easeInOutCubic along a quadratic Bézier whose control point is (mid-x, max(y) + min(160, 0.25·distance)). Scale 0.8 → 1, blur 6·sin(πe).
4. The guide fades in with alpha = easeOutCubic((t − 0.45)/0.55).
5. Unhide the real tile.

12.6 Stale grant
Tracker (onboarding.rs:649-723):
- "Away" means Settings has a window and either Settings is frontmost or we're inactive.
- Stale when back for 2 s and still untrusted, or 6 s after the ask when side by side.
- Any trusted read clears it.

Added: save the designated requirement string while trusted. If it differs at launch and the app is untrusted, the row is stale at once.

"Still grey? Fix it":
1. Run `/usr/bin/tccutil reset Accessibility org.telegram.agent-harness` off main.
   - Exit 0: cleared.
   - Exit 64, "-10814" or "No such bundle identifier": nothing to clear.
   - Anything else: log it.
2. If still untrusted, call AXIsProcessTrustedWithOptions with prompt, then show the guide again.
The copy warns that this also turns off Mac-apps access until it's granted again.

12.7 Onboarding
A sheet of about 640×560 over the main window, also used as the Dictation page's empty state.

1. Intro: hero styled like DesktopView.offer (DesktopView.swift:66-116).
   - "Dictate in any app" / "Hold ⌥ and talk. Let go, and your words appear where you type."
   - A live HUD preview with the demo voice.
   - "Set Up Dictation".
2. Permissions: "Let Dictator hear you and type for you" / "macOS asks once. You can change these any time in System Settings."
   - Card 440 pt wide; rows at least 58 pt, padding 8/16, gap 12, 16 pt glyphs.
   - Microphone: "Hears you only while you dictate". When denied: "Switch on Dictator in System Settings".
   - Accessibility: "Notices the shortcut and pastes your words in any app". States:
     - Waiting: "Switch on Dictator in System Settings"
     - Stale: "An older Dictator entry can keep this off"
     - Restart: "Turns on when Dictator restarts"
   - Speech Recognition, shown only if needed: "Turns your speech into text on this Mac".
   - Pills: Allow → Open → "Still grey? Fix it" or "Open System Settings" → ✓ Allowed, or Needs a restart.
   - Microphone is prominent until it's allowed, then Accessibility. Move on 0.7 s after the last grant.
3. Speech:
   - Language.
   - "Downloading the English speech model…" with progress.
   - On macOS 14–15, the Dictation hint.
   - "Backup: Whisper in the agent's VM" with "Install Whisper".
4. Try it: "Your turn" / "Hold ⌥ and say anything." Field placeholder: "Hold ⌥ and say a sentence…".
   - Hints: "Hold the shortcut a little longer while you speak." / "Dictator didn't hear any words. Try again a little louder." / "That didn't work. Try again." / "Typing what you said…".
   - Success: "That's it" / "It types wherever your cursor is, in any app."
5. Ready: "Dictation is ready" / "Hold ⌥ anywhere, then talk." / "Lives in your menu bar", with "Try again" and "Start Dictating". Sets enabled = true.

Motion:
- Pills: scale 0.97 + opacity; spring(0.30, 0) in, 0.25 s out.
- Headings: y 8 + opacity; 0.34 s in, 0.26 s out; 0.05 s stagger.
- Grant: scale 1 → 0.94 over 0.14 s, then a 0.3 s spring with bounce 0.2. The check draws on, "ed" wipes in, and the ink turns green.
- Waiting dot: 8 pt, opacity 1 ↔ 0.45 every 2 s.
- Reduce Motion: opacity only.

12.8 Relaunch (listener failure only)
1. Save a marker.
2. Run `/bin/sh -c 'pid=$1; shift; while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open "$@"' teleharness-relaunch <pid> <bundlePath>`.
3. NSApp.terminate.
- The script waits for the old process, so terminateLater, the VM stop and InstanceLock still apply.
- At most one relaunch per 120 s; after that, show the 5.9 banner.

13. SETTINGS

13.1 dictation.json defaults
Missing keys take their defaults; StateFile quarantines a file it can't read.
- enabled: false (until onboarding)
- shortcut: {option: "either", control/shift/command: null, fn: false, keyCode: null, keyLabel: ""}
- mode: holdOrDoubleTap; tapOrHold: false
- cancel: {keyCode: 53}
- engine: automatic; locale: null; whisperLanguages: []; lastDetectedLanguage: null
- microphone: null; avoidBluetoothMicrophone: true; releaseMicrophoneWhileIdle: true, stored as microphoneOnlyWhileDictating (the old releaseMicrophoneWhileIdle key is ignored, so installs saved with the old warm default switch once)
- sounds: true; soundVolume: 0.5
- hudPosition: top | bottom | hidden (top)
- hudPlacement: below | menuBar | notch (below)
- processingLook: flow | pulse | sweep (flow)
- restoreClipboard: true; copyOnly: false; typeAsYouSpeak: null (on)
- onboarding: {complete, step, relaunchAt, resumeConsumed, designatedRequirement}

13.2 Page
- Settings/Section.swift: Section.dictation, "Dictation", waveform, orange (0.98, 0.45, 0.25), in the group (nil, [.overview, .dictation]).
  - The badge counts missing permissions while dictation is enabled.
  - SettingsSearch (Settings/Section.swift) lists every section; add the focus ids dictation.shortcut, .language, .microphone and .whisper.
- Form(.grouped):
  - Header: "Dictation", "Hold a shortcut in any app, speak, and the text appears where you type.", and the toggle "Dictate anywhere".
  - Shortcut:
    - The recorder.
    - Shortcut mode, with the 5.6 captions.
    - Tap mode only: "Cancel — Discards the recording", showing Esc, with "Restore default shortcut".
  - Speech:
    - Engine: Automatic / Apple on this Mac / Whisper in the agent's VM.
    - Language.
    - Status: "Automatic: English, Russian" (or the chosen language) / Downloading… n% / "This Mac can't transcribe <language>".
    - Whisper backup: Installed / Install Whisper / "Start the agent to use Whisper".
  - Microphone:
    - Device.
    - "Use the Mac's microphone instead of Bluetooth".
    - "Microphone is on": Only while dictating (the default; "It opens when you use the shortcut; start speaking at the tone") or Always ("so the first word is never cut off; your Mac shows the mic in use while dictation is on").
  - Feedback:
    - Sounds and Volume.
    - Indicator position: Top / Bottom / Off.
    - Placement: Below the menu bar / In the menu bar / From the notch (on notched screens).
    - Processing look: Flow / Pulse / Sweep.
  - Pasting: "Type as you speak"; "Restore the clipboard after pasting"; "Copy instead of pasting".
  - Permissions needed, shown only while something is missing:
    - Microphone: "Dictator can't record dictation until microphone access is on."
    - Accessibility: "Dictator can't notice the dictation shortcut or paste into other apps."
  - Footer: "Speech becomes text on this Mac, and audio is never saved. If this Mac can't transcribe your language, Dictator can use Whisper in the agent's VM."

13.2.1 Page contract (what the controller wires)
- DictationSettingsStore.shared owns dictation.json: update(_:) saves and then calls onChange(settings), which the controller uses to apply a new shortcut, mode, engine or microphone.
- setRecorderActive(Bool) goes to DictationShortcutListener.setRecorderActive while a recorder listens (5.10).
- providers (DictationPageProviders): engine, whisper, microphones, languages, speechRecognitionNeeded (default: before macOS 26), isDictating (requests wait while it's true, 12.2), installWhisper, startAgent. Until the controller sets them, the page shows "Checking…" and only the System default and Automatic choices.
  - The status providers are read on appear, on didBecomeActive, when providers is set, and when the controller calls refreshStatus() after a change. They must return cached values: never enumerate devices or await supportedLocales inside them.
  - The 0.25 s loop reads only the permissions and the stale tracker.
- The store is the only writer of dictation.json. The controller reads store.settings and changes it through update(_:); a second writer would undo the designated-requirement save (12.6).
- log(String) for the tccutil failure line (12.6).
- The sidebar badge is permissions.missing.count while enabled. The page's "Permissions needed" section shows whenever something is missing, enabled or not, so the switch can be turned on with the fix in view.
- "Restore default shortcut" belongs to the Tap-mode Cancel row and restores Esc; it shows only while the cancel shortcut isn't Esc.
- Placement applies only to the Top position, so it is disabled for Bottom and Off. "From the notch" is listed only when a screen has a notch, or when it is already chosen.

13.3 Menu bar (AgentHarnessApp.swift:102-135)
- Label: mic.fill while recording. The view observes both controllers.
- Status line: "Dictation: hold ⌥ to talk" / "needs Microphone access" / "off".
- Items:
  - Start Dictation / Stop Dictation
  - Cancel Dictation (while recording)
  - Paste Last Dictation
  - Dictation Settings…, which sets requestedSection = "dictation" and calls openWindow(id: "main")

14. INTEGRATION
- Call DictationController.shared.start() in applicationDidFinishLaunching, after the anotherCopyRunning guard (AgentHarnessApp.swift:28-33). Never from App.init: the MCP re-exec runs it too (L84-88) and would install a second tap.
- applicationShouldTerminate: call stop() first. It disables the taps, stops the engine and runs any pending clipboard restore at once. Then call stopForQuit.
- agent-harness://open/dictation works once the Section exists (L48-50). An agent-harness://dictate URL is optional.
- harness is used only for Whisper. It may be nil, and the Apple engines still work then.
- Journal: metadata only (engine, durations, character count, outcome), never transcripts. Activity shows the journal.
- InstanceLock ensures a single tap owner.

15. VERIFY ON DEVICE (each is specified above)
1. ⌥-chords (⌥-click, ⌥-arrows) discard. Typing during a locked or Tap recording doesn't stop it.
2. Stale ⌘Tab/⌘Q keys recover. A Spaceman Carbon hotkey is caught by the HID tap.
3. Fn bindings: no chord breaker, keycode 179 is ignored, the Globe warning shows.
4. A tap disabled mid-recording cancels the recording.
5. Agent-desktop keys are ignored.
6. Focus: when Dictator steals focus, the paste goes back to the original app. The VM view, a secure field or missing AX access copy instead.
7. Pasting: Chromium 155–156 get typed text, the markers are present, the clipboard is restored at 500 ms, and back-to-back dictations keep the first original.
8. Dvorak and Russian layouts paste with V.
9. HUD on multiple displays, in fullscreen, at the notch, with a hidden menu bar; no stale flash; looks the same at 60 and 120 Hz.
10. Microphone: Bluetooth headset, lid closed, device change between sessions, first word with a cold mic.

16. TESTS (HarnessCoreTests)
- From suppression.rs:
  - callback_double_tap_locks_for_modifier_and_key_bindings
  - callback_hold_and_double_tap_boundaries_are_milliseconds
  - toggle_mode_starts_on_a_press_and_finishes_on_the_next
  - double_tap_only_waits_for_two_complete_key_chord_taps
  - held_modifier_only_shortcut_plus_any_key_discards_after_the_hold_threshold
  - escape_never_ends_a_held_capture
  - the_cancel_shortcut_discards_only_a_toggled_recording (its Hold-mode Esc must carry ⌥: hex sends it with no flags, which its own machine reads as a release)
  - key_chord_starts_on_key_down_and_finishes_on_key_up
  - escape_is_suppressed_only_while_hex_takes_it
  - modifier_only_shortcuts_pass_through_after_delivery
  - function_keys_match_despite_the_fn_flag_macos_adds
  - the chord-breaker tests (4783-4912)
- From paste.rs:827-1344: join / set_initial_case / needs_leading_space, chromium_major_version, the restore registry, commit and post failures.
- spring.rs:124-185: semigroup, and equal results at 60, 120 and 240 Hz.
- scope.rs:
  - frame_rate_does_not_change_the_picture
  - done clears from the middle out
  - every look settles
  - Reduce Motion drift < 1e-3
  - auto level: above 0.8 for quiet and loud voices, below 0.05 for a −48 dB fan
- indicator.rs tests.
- hud_placement.rs:385-451: a 14-inch MacBook Pro (1512×982, notch 185×32) and a 2560×1440 display.
- fillIsland: 84 / 226.2 / 5.2.
- onboarding.rs:1480-2146: the tour, the stale tracker including Touch ID, Fix it, relaunching only once.
- Locale choice.
- Offscreen MTLTexture replay of rune_hud/tests.rs:38-65 (Started 0 s, Submitted 3.0, Processing 3.6, JobCompleted 4.4; 330 frames at 60 fps), written out as PNGs.

17. OPEN CHECKS (on a Developer ID build; not blocking)
1. Annotated-session taps after a runtime Accessibility grant with no Input Monitoring, on macOS 14, 15, 26 and 27.
2. Whether SpeechAnalyzer throws when Speech Recognition is denied, on macOS 26.
3. SpeechTranscriber vs DictationTranscriber on 1–30 s clips, and whether .fastResults helps.
4. Whether macOS 14 System Settings accepts the dragged app. hex's minimum is macOS 15.
5. Whether tccutil reset works without admin on macOS 14–27.
6. Whether ⌘Space-class symbolic hotkeys are visible only to the HID tap.
7. Whether flagsChanged arrives under Secure Event Input.
8. Whether constrainFrameRect keeps a hanging window at the top on macOS 14 and 15+.
9. Streamed text after pauses of 6–14 s.
10. Whisper base int8 latency in the VM on 10 s and 60 s clips.
11. How many frames the AVAudioEngine tap delivers per callback.
