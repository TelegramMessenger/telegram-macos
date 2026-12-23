# Cross-platform tasks

## How tasks are assigned

Check the issue for current claims and linked PRs before starting. Comment there to claim an open task. Until you have a merged PR, you may hold at most two claims at a time. We free a claim after three days without a PR. The first working PR wins.

For app changes, start a topic branch from `loom` and send a PR to `loom` linking the issue. Follow the [contributor guide](../CONTRIBUTING.md) for setup and checks. Claim engine and GPUI tasks on the app issue tracker too. Send PRs for tasks 101–111, 135 and 187–192 to [Loom on `main`](https://github.com/TelegramMessenger/Loom/tree/main) and tasks 193–197 to [GPUI on `telegram`](https://github.com/TelegramMessenger/gpui/tree/telegram). Leave dependency pins to maintainers.

The people who contribute the most will be thanked by name in the app's About screen.

S covers a focused change, M spans a few related types and L needs integration and failure-path tests. A **taken** task already has a contributor.

## Large tasks

Choose a subsystem below and claim its linked issue. Each task takes about 3–5 focused days. Each numbered step is a PR that can land with its own tests while the rest of the feature keeps working. Link every PR and leave the issue open until the last step.

| Area | Tasks | Count |
| --- | --- | ---: |
| Gallery and canvas | [171–172](#task-171) | 2 |
| Window state, menu input, chat permissions and pointer handling | [173–177](#task-173) | 5 |
| Instant View, pickers, Stories and group calls | [178–181](#task-178) | 4 |
| PlatformServices, Linux and Windows providers | [182–186](#task-182) | 5 |
| Android and desktop hosts | [187–190](#task-187) | 4 |
| Loom layout | [191–192](#task-191) | 2 |
| GPUI text, atlas, pacing, iOS input and compositing | [193–197](#task-193) | 5 |
| Swift UI migrations | [198–214](#task-198) | 17 |

The 15 **hard** tasks carry 50 base points each and the 29 **expert** tasks carry 100. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) lists the collectible gift prizes and explains how maintainers score merged PRs. Performance targets below are acceptance goals. Measure against your own base.

Start with [182](#task-182) for the portable contracts. Tasks 183–186 can develop their native adapters against fixtures while that work lands. Use the shared contracts for final integration. For tasks marked **folded**, follow the replacement link to claim the larger task. The original briefs preserve detailed test cases.

## Maintainer work

These areas are **in progress by maintainers**. Leave them out of contributor PRs.

- Screen factories returning `LoomScreenController`, `LoomScreenHost` or `LoomPresentable`, related hooks and `*ModalController` functions
- The replacement of `NSView` with `PlatformHost`
- `gpui-rust` owns the Rust bridge, command format, resource cache and renderer
- `gpui-mirror` owns the Swift layer traversal and display list encoder
- `gpui-shapes` owns path drawing, masks, gradients and effects in the mirror and bridge
- `gpui-app` owns macOS window integration, native overlays and frame delivery
- LoomCoreAnimation integration, including StoryRing and the CA adapter. Tasks 101–111 cover isolated values, tests and Devkit examples. Leave the timeline in [Loom PR 456](https://github.com/TelegramMessenger/Loom/pull/456) to its author.
- Skin-switch performance, per-platform skin declarations and the official Android and iOS skins
- MtProtoKit removal
- The [isolated service transport, macOS XPC adapter and desktop launcher reviews](#isolated-services-on-every-platform)

## Choosing a task

The counts below describe the original waves, including tasks since folded into [large tasks](#large-tasks). Wave 2 added 78 tasks. The [isolated services](#isolated-services-on-every-platform) section adds 25 more, including 21 contributor tasks. S takes a few hours, M about a day and L up to two days. Pick one deliverable per PR.

| Area | Tasks | Count |
| --- | --- | ---: |
| Platform services | [40–58](#task-40), [99–100](#task-99) | 21 |
| Swift to Loom | [59–77](#task-59) for state, formatting and the share library, [78–90](#task-78) for drawing | 32 |
| Portable models | [91–97](#task-91) and the [maintainer Linux job](#task-98) | 8 |
| Engine | [101–105](#task-101) for animation, [106–108](#task-106) for geometry, [109–111](#task-109) for shaping and hosts | 11 |
| Tests and tools | [112–117](#task-112) | 6 |
| Isolated services | [118–124](#task-118) for transport and launchers, [125–137](#task-125) for cores and codecs, [138–142](#task-138) for tests and CI | 25 |
| Code removal | [143–170](#task-143) for unused code, shared helpers and smaller test fixtures | 28 |

The 28 [code removal tasks](#task-143) target about 766 fewer lines in total. The 13 small tasks carry `good first issue`. Check Swift, Loom, generated bindings, tests and tools for callers, including selectors and string lookups. Keep behavior and test coverage intact. Report net lines removed and lower the Swift ceilings with `python3 -B tools/lint-swift-size --update-baseline`.

Tasks 21–39, 59–90, 171–172, 178–181 and 198–214 move presentation and logic into Loom. Open screens by ID and compose prelude components and skin contracts. Keep Swift for raw engine data, side effects and minimal native bindings. Delete the Swift you replace. Include before and after counts for the named lint in your PR, and compare visible changes in day and night. See the [census](#loom-refactoring-census) for the starting counts.

Use the [platform service protocols](ARCHITECTURE.md#platform-services) through `Platform.current`. Reuse a capability if another PR has landed it. If it is missing, add a portable protocol requirement, a headless implementation and a PlatformMac binding. Keep native callback signatures at the boundary. Run the affected package tests and include the focused test or fixture in your PR.

Compare counts to your PR base. The [first census](#loom-refactoring-census) predates several migrations. On the wave 2 checkout, `python3 -B tools/lint-platform --all` found **0** violations. Window queries, event construction and other services outside its patterns have separate counts below. `tools/lint-native-ui` reported 654 counted and 137 allowed imports, plus 121 counted drawing hits. Of 13 remaining direct `LoomScreens.make(` calls outside tests, seven passed state, including a debug preview. Some pass only an identifier. Verify the caller still makes the decision you plan to remove.

For new coverage, the lint count is the number of required cases missing or failing the named check. Count an absent suite as missing every listed case. These are task-specific checks. Keep existing lint baselines intact. Leave authentication, Telegram protocol internals, payments, wallet code, build scripts and CI to maintainers, except for the two parser CI jobs in [141](#task-141) and [142](#task-142).

## Isolated services on every platform

The [trust rules](START_HERE.md#10-untrusted-data-and-xpc-services) stay the same. Only a sandboxed helper parses untrusted bytes. The app bounds input and accepts only bounded, validated results. If isolation fails, the helper crashes, a deadline expires or validation fails, show the existing placeholder or error. Never parse in the app.

Define `IsolatedService` as a portable request/response protocol in [PlatformServices](ARCHITECTURE.md#platform-services). Expose it through `Platform.current`. Each request has an operation, ID, deadline and byte budget. Cancellation, timeout, crash or reply completes it once. Limit queue depth, total bytes in flight, CPU time and memory. A watchdog stops a stuck helper. After a crash, fail pending requests, discard stale replies and restart for new work with a fresh connection.

Build each service as a plain executable per platform. Keep the parser core and its message codec portable. Use one versioned, length-prefixed binary encoding with fixed byte order across all backends. Check lengths before allocation. Share validators between helper and client, and recheck each result against its request in the app, including counts, ranges and pixel buffer sizes.

| Platform | How the app reaches the helper |
| --- | --- |
| macOS | Keep sandboxed XPC bundles and carry the common messages over XPC. |
| Linux | Use a private socketpair and confine the child with seccomp plus either bubblewrap or Landlock. |
| Windows | Launch an AppContainer child with private anonymous pipes. |
| Android | Bind a non-exported service with `android:isolatedProcess="true"` and host the same helper entry point there. |

Maintainers own the [transport](#task-118), [macOS adapter](#task-119) and security reviews for [Linux](#task-123) and [Windows](#task-124). These four tasks are closed to claims. Contributors implement the launchers. Enable each desktop launcher only after its review passes.

Start with [tests 138–140](#task-138) for a `good first issue`. For [tasks 125–137](#task-125), extract the parser core independently and test its codec against the fixtures from task 118. Run valid and malformed cases through each helper and test invalid replies independently in the client. Keep platform-only APIs in adapters. The [Linux](#task-141) and [Windows](#task-142) parser CI jobs are open to contributors.

## Task board

**Before claiming a task:** Check the linked issue and its pull requests. The status column can lag behind what has landed in `loom`.

Examples of implementations merged into `loom`: 01 ([#666](https://github.com/TelegramMessenger/telegram-macos/pull/666)), 05 ([#792](https://github.com/TelegramMessenger/telegram-macos/pull/792)), 07 ([#785](https://github.com/TelegramMessenger/telegram-macos/pull/785)), 13 ([#663](https://github.com/TelegramMessenger/telegram-macos/pull/663)), 14 ([#664](https://github.com/TelegramMessenger/telegram-macos/pull/664)).

A merge does not imply that the issue is closed or that every acceptance check was run. For task 07, the PR did not report testing a click after a real display change or comparing the restored position after reopening.

| ID | Title | Area | Size | Status | Issue |
| --- | --- | --- | --- | --- | --- |
| 01 | [Parse color literals without NSColor](#task-01) | Theme colors | S | open | [#623](https://github.com/TelegramMessenger/telegram-macos/issues/623) |
| 02 | [Make chat span recoloring preserve portable text data](#task-02) | Chat text | M | open | [#624](https://github.com/TelegramMessenger/telegram-macos/issues/624) |
| 03 | [Resolve Instant Page font traits independently of the system font](#task-03) | Instant Page | M | open | [#625](https://github.com/TelegramMessenger/telegram-macos/issues/625) |
| 04 | [Choose rich editor button styles without native colors](#task-04) | Rich text editor | S | open | [#626](https://github.com/TelegramMessenger/telegram-macos/issues/626) |
| 05 | [Make Settings search key routing testable without a field editor](#task-05) | Settings | S | open | [#627](https://github.com/TelegramMessenger/telegram-macos/issues/627) |
| 06 | [Drive push-to-talk with normalized key transitions](#task-06) | Group calls | M | open | [#628](https://github.com/TelegramMessenger/telegram-macos/issues/628) |
| 07 | [Separate floating assistant placement from window operations](#task-07) | Assistant window | M | open | [#629](https://github.com/TelegramMessenger/telegram-macos/issues/629) |
| 08 | [Compute capture exclusion regions independently of NSWindow](#task-08) | Screen capture | M | open | [#630](https://github.com/TelegramMessenger/telegram-macos/issues/630) |
| 09 | [Defer notification image conversion until platform delivery](#task-09) | Notifications | M | open | [#631](https://github.com/TelegramMessenger/telegram-macos/issues/631) |
| 10 | [Compute QR module geometry without a drawing context](#task-10) | QR codes | M | open | [#632](https://github.com/TelegramMessenger/telegram-macos/issues/632) |
| 11 | [Describe gift background layers independently of CoreGraphics](#task-11) | Gifts | M | open | [#633](https://github.com/TelegramMessenger/telegram-macos/issues/633) |
| 12 | [Make image editor blur selection independent of CGImage](#task-12) | Image editor | M | open | [#634](https://github.com/TelegramMessenger/telegram-macos/issues/634) |
| 13 | [Calculate video scrubber timestamps without CoreMedia](#task-13) | Video editor | S | open | [#635](https://github.com/TelegramMessenger/telegram-macos/issues/635) |
| 14 | [Make avatar export frame selection portable](#task-14) | Avatar editor | S | open | [#636](https://github.com/TelegramMessenger/telegram-macos/issues/636) |
| 15 | [Describe incoming call video planes independently of Metal](#task-15) | Call video | L | open | [#637](https://github.com/TelegramMessenger/telegram-macos/issues/637) |
| 16 | [Separate confirmation particle simulation from Metal encoding](#task-16) | Animation | M | open | [#638](https://github.com/TelegramMessenger/telegram-macos/issues/638) |
| 17 | [Make audio decode request accounting independent of XPC](#task-17) | Audio decoding | L | open | [#639](https://github.com/TelegramMessenger/telegram-macos/issues/639) |
| 18 | [Test Loom compiler reconnection without a running XPC service](#task-18) | Loom compiler | L | open | [#640](https://github.com/TelegramMessenger/telegram-macos/issues/640) |
| 19 | [Normalize native field edits for Loom input policy](#task-19) | Text input | M | open | [#641](https://github.com/TelegramMessenger/telegram-macos/issues/641) |
| 20 | [Model phone sign-in editing without NSTextView](#task-20) | Sign-in | M | done | [#642](https://github.com/TelegramMessenger/telegram-macos/issues/642) |
| 21 | [Use typed bindings for share picker requests](#task-21) | Share extension | M | open | [#643](https://github.com/TelegramMessenger/telegram-macos/issues/643) |
| 22 | [Draw share picker topic initials with a Loom component](#task-22) | Share extension | M | open | [#644](https://github.com/TelegramMessenger/telegram-macos/issues/644) |
| 23 | [Build share search sections and separators in Loom](#task-23) | Share extension | M | open | [#645](https://github.com/TelegramMessenger/telegram-macos/issues/645) |
| 24 | [Derive the share account switcher from the primary ID](#task-24) | Share extension | S | open | [#646](https://github.com/TelegramMessenger/telegram-macos/issues/646) |
| 25 | [Show Loom app launch and installation errors through Loom](#task-25) | Loom apps | M | open | [#647](https://github.com/TelegramMessenger/telegram-macos/issues/647) |
| 26 | [Use one Loom title for the routine editor](#task-26) | Assistant routines | S | open | [#648](https://github.com/TelegramMessenger/telegram-macos/issues/648) |
| 27 | [Measure the chat list heading in its document](#task-27) | Chat list | M | open | [#649](https://github.com/TelegramMessenger/telegram-macos/issues/649) |
| 28 | [Decide unread badge text in the chat row document](#task-28) | Chat list | S | open | [#650](https://github.com/TelegramMessenger/telegram-macos/issues/650) |
| 29 | [Render the auto-delete badge backdrop in the skin](#task-29) | Chat list | M | open | [#651](https://github.com/TelegramMessenger/telegram-macos/issues/651) |
| 30 | [Format chat history date pills in Loom](#task-30) | Chat history | M | open | [#652](https://github.com/TelegramMessenger/telegram-macos/issues/652) |
| 31 | [Format shared file and audio metadata in Loom](#task-31) | Shared media | M | open | [#653](https://github.com/TelegramMessenger/telegram-macos/issues/653) |
| 32 | [Resolve shared media action icons in skin components](#task-32) | Shared media | M | open | [#654](https://github.com/TelegramMessenger/telegram-macos/issues/654) |
| 33 | [Reuse Premium limit copy for existing subscribers](#task-33) | Premium | S | open | [#655](https://github.com/TelegramMessenger/telegram-macos/issues/655) |
| 34 | [Localize the account export delay in Loom](#task-34) | Data export | S | open | [#656](https://github.com/TelegramMessenger/telegram-macos/issues/656) |
| 35 | [Open the contact editor by ID and bind its actions](#task-35) | Contacts | M | open | [#657](https://github.com/TelegramMessenger/telegram-macos/issues/657) |
| 36 | [Navigate nested report pages by screen ID](#task-36) | Reporting | L | open | [#658](https://github.com/TelegramMessenger/telegram-macos/issues/658) |
| 37 | [Animate the composer placeholder inside its Loom document](#task-37) | Text input | M | open | [#659](https://github.com/TelegramMessenger/telegram-macos/issues/659) |
| 38 | [Let Loom fade the assistant chat bubble](#task-38) | Assistant bubble | M | open | [#660](https://github.com/TelegramMessenger/telegram-macos/issues/660) |
| 39 | [Route search expansion by section in Loom](#task-39) | Chat search | S | open | [#661](https://github.com/TelegramMessenger/telegram-macos/issues/661) |
| 40 | [Release display sleep assertions with the player or call](#task-40) | Platform services | M | open | [#669](https://github.com/TelegramMessenger/telegram-macos/issues/669) |
| 41 | [Observe system appearance through the installed provider](#task-41) | Platform services | S | open | [#670](https://github.com/TelegramMessenger/telegram-macos/issues/670) |
| 42 | [Give menu bar items a platform lifetime](#task-42) | Platform services | M | open | [#671](https://github.com/TelegramMessenger/telegram-macos/issues/671) |
| 43 | [Resolve call window hit tests through the platform](#task-43) | Platform services | M | [folded into #845](#task-175) | [#672](https://github.com/TelegramMessenger/telegram-macos/issues/672) |
| 44 | [Read the live system accent as portable channels](#task-44) | Platform services | M | open | [#673](https://github.com/TelegramMessenger/telegram-macos/issues/673) |
| 45 | [Observe visibility for neural effects without AppKit](#task-45) | Platform services | M | [folded into #843](#task-173) | [#674](https://github.com/TelegramMessenger/telegram-macos/issues/674) |
| 46 | [Suspend HTML previews when their window is covered](#task-46) | Platform services | M | [folded into #843](#task-173) | [#675](https://github.com/TelegramMessenger/telegram-macos/issues/675) |
| 47 | [Route News feed focus changes through a cancellable observation](#task-47) | Platform services | M | [folded into #843](#task-173) | [#676](https://github.com/TelegramMessenger/telegram-macos/issues/676) |
| 48 | [Drive history decode demand from platform visibility](#task-48) | Platform services | M | [folded into #843](#task-173) | [#677](https://github.com/TelegramMessenger/telegram-macos/issues/677) |
| 49 | [Bind Instant Page GIF focus through the platform](#task-49) | Platform services | S | [folded into #843](#task-173) | [#679](https://github.com/TelegramMessenger/telegram-macos/issues/679) |
| 50 | [Select an assistant presentation window without global lookups](#task-50) | Platform services | M | [folded into #845](#task-175) | [#680](https://github.com/TelegramMessenger/telegram-macos/issues/680) |
| 51 | [Check for competing gallery windows through the platform](#task-51) | Platform services | M | [folded into #840](#task-171) | [#681](https://github.com/TelegramMessenger/telegram-macos/issues/681) |
| 52 | [Pause story playback for platform menus](#task-52) | Platform services | M | [folded into #845](#task-175) | [#682](https://github.com/TelegramMessenger/telegram-macos/issues/682) |
| 53 | [Create menu triggers at the Loom input boundary](#task-53) | Platform services | M | [folded into #844](#task-174) | [#683](https://github.com/TelegramMessenger/telegram-macos/issues/683) |
| 54 | [Anchor composer actions using platform input](#task-54) | Platform services | M | [folded into #844](#task-174) | [#684](https://github.com/TelegramMessenger/telegram-macos/issues/684) |
| 55 | [Translate chat header clicks at the platform edge](#task-55) | Platform services | M | [folded into #844](#task-174) | [#685](https://github.com/TelegramMessenger/telegram-macos/issues/685) |
| 56 | [Use platform context clicks for drawn and hosted chat rows](#task-56) | Platform services | M | [folded into #844](#task-174) | [#686](https://github.com/TelegramMessenger/telegram-macos/issues/686) |
| 57 | [Request editor and attachment menu presses through platform input](#task-57) | Platform services | M | [folded into #844](#task-174) | [#687](https://github.com/TelegramMessenger/telegram-macos/issues/687) |
| 58 | [Route list and search menu anchors through platform input](#task-58) | Platform services | M | [folded into #844](#task-174) | [#688](https://github.com/TelegramMessenger/telegram-macos/issues/688) |
| 59 | [Deliver the About feature kind as a screen argument](#task-59) | Swift to Loom | M | [folded into #915](#task-208) | [#690](https://github.com/TelegramMessenger/telegram-macos/issues/690) |
| 60 | [Compose the profile navigation fade in the page document](#task-60) | Swift to Loom | M | open | [#691](https://github.com/TelegramMessenger/telegram-macos/issues/691) |
| 61 | [Choose the main tab unread source in Loom](#task-61) | Swift to Loom | S | open | [#692](https://github.com/TelegramMessenger/telegram-macos/issues/692) |
| 62 | [Derive sidebar folder selection from one ID](#task-62) | Swift to Loom | M | open | [#693](https://github.com/TelegramMessenger/telegram-macos/issues/693) |
| 63 | [Own the gallery controls phase in Loom](#task-63) | Swift to Loom | M | [folded into #840](#task-171) | [#694](https://github.com/TelegramMessenger/telegram-macos/issues/694) |
| 64 | [Choose when gallery playback advances the Loom clock](#task-64) | Swift to Loom | M | [folded into #840](#task-171) | [#695](https://github.com/TelegramMessenger/telegram-macos/issues/695) |
| 65 | [Format read receipt times in the menu document](#task-65) | Swift to Loom | M | open | [#696](https://github.com/TelegramMessenger/telegram-macos/issues/696) |
| 66 | [Resolve the poll footer action label in Loom](#task-66) | Swift to Loom | S | open | [#697](https://github.com/TelegramMessenger/telegram-macos/issues/697) |
| 67 | [Let the poll notice choose country or subscriber copy](#task-67) | Swift to Loom | S | open | [#698](https://github.com/TelegramMessenger/telegram-macos/issues/698) |
| 68 | [Localize composer transcription failures in a Loom notice](#task-68) | Swift to Loom | M | [folded into #911](#task-204) | [#699](https://github.com/TelegramMessenger/telegram-macos/issues/699) |
| 69 | [Format channel row counts in the profile document](#task-69) | Swift to Loom | S | open | [#700](https://github.com/TelegramMessenger/telegram-macos/issues/700) |
| 70 | [Build personal channel status keys in profile rows](#task-70) | Swift to Loom | S | open | [#701](https://github.com/TelegramMessenger/telegram-macos/issues/701) |
| 71 | [Format chat list timestamps in the row document](#task-71) | Swift to Loom | M | open | [#702](https://github.com/TelegramMessenger/telegram-macos/issues/702) |
| 72 | [Format shared media section dates in Loom](#task-72) | Swift to Loom | M | open | [#703](https://github.com/TelegramMessenger/telegram-macos/issues/703) |
| 73 | [Trim assistant composer context titles in Loom](#task-73) | Swift to Loom | S | open | [#704](https://github.com/TelegramMessenger/telegram-macos/issues/704) |
| 74 | [Pass raw restriction expiry to the channel event log](#task-74) | Swift to Loom | M | [folded into #914](#task-207) | [#705](https://github.com/TelegramMessenger/telegram-macos/issues/705) |
| 75 | [Derive the Settings status image revision from raw facts](#task-75) | Swift to Loom | M | open | [#706](https://github.com/TelegramMessenger/telegram-macos/issues/706) |
| 76 | [Filter eligible community destinations in the share document](#task-76) | Swift to Loom | M | open | [#707](https://github.com/TelegramMessenger/telegram-macos/issues/707) |
| 77 | [Match forum destinations by their displayed title in Loom](#task-77) | Swift to Loom | M | open | [#708](https://github.com/TelegramMessenger/telegram-macos/issues/708) |
| 78 | [Clip the Dictator artwork in its Loom component](#task-78) | Swift to Loom | S | open | [#709](https://github.com/TelegramMessenger/telegram-macos/issues/709) |
| 79 | [Draw the assistant overflow count in Loom](#task-79) | Swift to Loom | M | [folded into #907](#task-200) | [#710](https://github.com/TelegramMessenger/telegram-macos/issues/710) |
| 80 | [Compose the automatic chat indicator in the header](#task-80) | Swift to Loom | M | [folded into #908](#task-201) | [#711](https://github.com/TelegramMessenger/telegram-macos/issues/711) |
| 81 | [Use Loom text for the agent avatar emoji](#task-81) | Swift to Loom | M | [folded into #908](#task-201) | [#712](https://github.com/TelegramMessenger/telegram-macos/issues/712) |
| 82 | [Share the avatar constructor gradient with still rendering](#task-82) | Swift to Loom | M | [folded into #910](#task-203) | [#713](https://github.com/TelegramMessenger/telegram-macos/issues/713) |
| 83 | [Tint webpage patterns in the message component](#task-83) | Swift to Loom | M | [folded into #905](#task-198) | [#714](https://github.com/TelegramMessenger/telegram-macos/issues/714) |
| 84 | [Draw the quote fold arrow in the text decoration component](#task-84) | Swift to Loom | L | [folded into #905](#task-198) | [#715](https://github.com/TelegramMessenger/telegram-macos/issues/715) |
| 85 | [Share the QR studio backdrop gradient with export](#task-85) | Swift to Loom | M | [folded into #909](#task-202) | [#716](https://github.com/TelegramMessenger/telegram-macos/issues/716) |
| 86 | [Clip the canvas camera inset through a shared picture component](#task-86) | Swift to Loom | M | [folded into #841](#task-172) | [#717](https://github.com/TelegramMessenger/telegram-macos/issues/717) |
| 87 | [Render mirrored canvas reactions with a Loom mask](#task-87) | Swift to Loom | M | [folded into #841](#task-172) | [#718](https://github.com/TelegramMessenger/telegram-macos/issues/718) |
| 88 | [Lay out the weather sticker in a Loom component](#task-88) | Swift to Loom | M | [folded into #841](#task-172) | [#719](https://github.com/TelegramMessenger/telegram-macos/issues/719) |
| 89 | [Draw the location sticker through the canvas document](#task-89) | Swift to Loom | M | [folded into #841](#task-172) | [#720](https://github.com/TelegramMessenger/telegram-macos/issues/720) |
| 90 | [Reuse Loom link cards in canvas previews and export](#task-90) | Swift to Loom | L | [folded into #841](#task-172) | [#721](https://github.com/TelegramMessenger/telegram-macos/issues/721) |
| 91 | [Replay story strip gestures without NSEvent](#task-91) | Portable models | M | open | [#722](https://github.com/TelegramMessenger/telegram-macos/issues/722) |
| 92 | [Test scroll indicator capture without a Loom view](#task-92) | Portable models | S | [folded into #847](#task-177) | [#723](https://github.com/TelegramMessenger/telegram-macos/issues/723) |
| 93 | [Remap preview ranges after a UTF-16 deletion](#task-93) | Portable models | M | open | [#724](https://github.com/TelegramMessenger/telegram-macos/issues/724) |
| 94 | [Compute brush widths from portable canvas dimensions](#task-94) | Portable models | S | open | [#725](https://github.com/TelegramMessenger/telegram-macos/issues/725) |
| 95 | [Select a pressed picker cell from portable hit records](#task-95) | Portable models | M | [folded into #847](#task-177) | [#726](https://github.com/TelegramMessenger/telegram-macos/issues/726) |
| 96 | [Resolve link progress anchors from portable rectangles](#task-96) | Portable models | M | [folded into #847](#task-177) | [#727](https://github.com/TelegramMessenger/telegram-macos/issues/727) |
| 97 | [Normalize an empty chat header stack without AppKit](#task-97) | Portable models | M | open | [#728](https://github.com/TelegramMessenger/telegram-macos/issues/728) |
| 98 | [Build platform-free Swift packages on ubuntu-latest](#task-98) | Portable models | M | maintainers | [#729](https://github.com/TelegramMessenger/telegram-macos/issues/729) |
| 99 | [Normalize folder swipe phases before calling the chat list shell](#task-99) | Platform services | S | open | [#731](https://github.com/TelegramMessenger/telegram-macos/issues/731) |
| 100 | [Remove Cocoa from the avatar preview and chat action declarations](#task-100) | Platform services | S | open | [#732](https://github.com/TelegramMessenger/telegram-macos/issues/732) |
| 101 | [Sample a stroke spring with explicit velocity](#task-101) | Engine | M | open | [#733](https://github.com/TelegramMessenger/telegram-macos/issues/733) |
| 102 | [Bound the settling time of a spring](#task-102) | Engine | M | open | [#734](https://github.com/TelegramMessenger/telegram-macos/issues/734) |
| 103 | [Sample discrete and eased segments of a trim track](#task-103) | Engine | M | open | [#735](https://github.com/TelegramMessenger/telegram-macos/issues/735) |
| 104 | [Retarget both stroke endpoints at one presentation time](#task-104) | Engine | M | open | [#736](https://github.com/TelegramMessenger/telegram-macos/issues/736) |
| 105 | [Compute the phase of a delayed ring replica](#task-105) | Engine | S | open | [#737](https://github.com/TelegramMessenger/telegram-macos/issues/737) |
| 106 | [Invert portable 4×4 transforms for hit testing](#task-106) | Engine | M | open | [#738](https://github.com/TelegramMessenger/telegram-macos/issues/738) |
| 107 | [Project a layer rectangle into a parent plane](#task-107) | Engine | M | open | [#739](https://github.com/TelegramMessenger/telegram-macos/issues/739) |
| 108 | [Compose a transform around a fractional anchor](#task-108) | Engine | S | open | [#740](https://github.com/TelegramMessenger/telegram-macos/issues/740) |
| 109 | [Compare Core Text and GPUI shaping with recorded runs](#task-109) | Engine | L | open | [#741](https://github.com/TelegramMessenger/telegram-macos/issues/741) |
| 110 | [Open and recycle a GPUI surface on Linux](#task-110) | Engine | L | open | [#742](https://github.com/TelegramMessenger/telegram-macos/issues/742) |
| 111 | [Open and recycle a GPUI surface on Windows](#task-111) | Engine | L | open | [#743](https://github.com/TelegramMessenger/telegram-macos/issues/743) |
| 112 | [Snapshot language exclusions and RTL selection](#task-112) | Tests and tools | S | open | [#744](https://github.com/TelegramMessenger/telegram-macos/issues/744) |
| 113 | [Snapshot partial and empty poll results](#task-113) | Tests and tools | S | open | [#745](https://github.com/TelegramMessenger/telegram-macos/issues/745) |
| 114 | [Snapshot a crowded folder strip at narrow widths](#task-114) | Tests and tools | S | open | [#746](https://github.com/TelegramMessenger/telegram-macos/issues/746) |
| 115 | [Snapshot mismatched sticker and effect aspect ratios](#task-115) | Tests and tools | S | open | [#747](https://github.com/TelegramMessenger/telegram-macos/issues/747) |
| 116 | [Make local platform lint proportional to changed files](#task-116) | Tests and tools | M | open | [#748](https://github.com/TelegramMessenger/telegram-macos/issues/748) |
| 117 | [Document a reproducible platform service migration](#task-117) | Tests and tools | S | open | [#749](https://github.com/TelegramMessenger/telegram-macos/issues/749) |
| 118 | [Define the IsolatedService transport and shared message format](#task-118) | Isolated services | L | maintainers | [#759](https://github.com/TelegramMessenger/telegram-macos/issues/759) |
| 119 | [Adapt macOS XPC clients and helpers to IsolatedService](#task-119) | Isolated services | L | maintainers | [#760](https://github.com/TelegramMessenger/telegram-macos/issues/760) |
| 120 | [Launch a sandboxed parser over a Linux socketpair](#task-120) | Sandbox launchers | L | open | [#761](https://github.com/TelegramMessenger/telegram-macos/issues/761) |
| 121 | [Launch a sandboxed parser over a private Windows pipe](#task-121) | Sandbox launchers | L | open | [#762](https://github.com/TelegramMessenger/telegram-macos/issues/762) |
| 122 | [Bind parser helpers through an isolated Android service](#task-122) | Sandbox launchers | L | open | [#763](https://github.com/TelegramMessenger/telegram-macos/issues/763) |
| 123 | [Review the Linux parser sandbox before activation](#task-123) | Security review | M | maintainers | [#764](https://github.com/TelegramMessenger/telegram-macos/issues/764) |
| 124 | [Review the Windows parser sandbox before activation](#task-124) | Security review | M | maintainers | [#765](https://github.com/TelegramMessenger/telegram-macos/issues/765) |
| 125 | [Port the image decoder and pixel message codec](#task-125) | Isolated services | L | open | [#766](https://github.com/TelegramMessenger/telegram-macos/issues/766) |
| 126 | [Port FFmpeg media sessions and frame messages](#task-126) | Isolated services | L | open | [#767](https://github.com/TelegramMessenger/telegram-macos/issues/767) |
| 127 | [Port plugin audio decoding and PCM messages](#task-127) | Isolated services | L | open | [#768](https://github.com/TelegramMessenger/telegram-macos/issues/768) |
| 128 | [Port Lottie rendering and batched frame messages](#task-128) | Isolated services | L | done | [#769](https://github.com/TelegramMessenger/telegram-macos/issues/769) |
| 129 | [Port document previews and recognition messages](#task-129) | Isolated services | L | open | [#770](https://github.com/TelegramMessenger/telegram-macos/issues/770) |
| 130 | [Port HTML, Markdown and vCard parsing and record codecs](#task-130) | Isolated services | L | open | [#771](https://github.com/TelegramMessenger/telegram-macos/issues/771) |
| 131 | [Port widget HTML execution and validator messages](#task-131) | Isolated services | L | open | [#772](https://github.com/TelegramMessenger/telegram-macos/issues/772) |
| 132 | [Port widget payload decoding and render frame messages](#task-132) | Isolated services | L | open | [#773](https://github.com/TelegramMessenger/telegram-macos/issues/773) |
| 133 | [Port syntax highlighting and token span messages](#task-133) | Isolated services | M | open | [#774](https://github.com/TelegramMessenger/telegram-macos/issues/774) |
| 134 | [Port Loom compilation and module resolution messages](#task-134) | Isolated services | L | open | [#775](https://github.com/TelegramMessenger/telegram-macos/issues/775) |
| 135 | [Port plugin archive parsing and Loom asset messages](#task-135) | Isolated services | L | open | [#776](https://github.com/TelegramMessenger/telegram-macos/issues/776) |
| 136 | [Port 3D model import and mesh messages](#task-136) | Isolated services | L | open | [#777](https://github.com/TelegramMessenger/telegram-macos/issues/777) |
| 137 | [Port live caption streams and recognition messages](#task-137) | Isolated services | L | open | [#778](https://github.com/TelegramMessenger/telegram-macos/issues/778) |
| 138 | [Test Lottie frame and timing limits without allocating pixels](#task-138) | Parser tests | S | open | [#779](https://github.com/TelegramMessenger/telegram-macos/issues/779) |
| 139 | [Test malformed caption sample blocks and normalization](#task-139) | Parser tests | S | open | [#780](https://github.com/TelegramMessenger/telegram-macos/issues/780) |
| 140 | [Test widget diagnostic limits with multibyte text](#task-140) | Parser tests | S | open | [#781](https://github.com/TelegramMessenger/telegram-macos/issues/781) |
| 141 | [Build and test isolated parsers on Linux CI](#task-141) | Parser CI | M | open | [#782](https://github.com/TelegramMessenger/telegram-macos/issues/782) |
| 142 | [Build and test isolated parsers on Windows CI](#task-142) | Parser CI | M | open | [#783](https://github.com/TelegramMessenger/telegram-macos/issues/783) |
| 143 | [Delete the unused broadcast testbench playhead](#task-143) | Broadcast playback | S | open | [#802](https://github.com/TelegramMessenger/telegram-macos/issues/802) |
| 144 | [Use the input panel parser for rich mentions](#task-144) | Chat links | S | open | [#803](https://github.com/TelegramMessenger/telegram-macos/issues/803) |
| 145 | [Use one private reply rule in rows and menus](#task-145) | Chat actions | S | [folded into #846](#task-176) | [#804](https://github.com/TelegramMessenger/telegram-macos/issues/804) |
| 146 | [Shorten history entry identity comparisons](#task-146) | Chat history | M | open | [#805](https://github.com/TelegramMessenger/telegram-macos/issues/805) |
| 147 | [Simplify chat mode comparisons and thread flags](#task-147) | Chat modes | M | open | [#806](https://github.com/TelegramMessenger/telegram-macos/issues/806) |
| 148 | [Simplify popular search item equality](#task-148) | Chat list | S | open | [#807](https://github.com/TelegramMessenger/telegram-macos/issues/807) |
| 149 | [Choose the restriction duration once for all send permissions](#task-149) | Chat permissions | M | [folded into #846](#task-176) | [#808](https://github.com/TelegramMessenger/telegram-macos/issues/808) |
| 150 | [Share the media exclusions for editing and fact checks](#task-150) | Chat permissions | M | [folded into #846](#task-176) | [#809](https://github.com/TelegramMessenger/telegram-macos/issues/809) |
| 151 | [Collapse duplicate media location lookups](#task-151) | Media references | S | open | [#810](https://github.com/TelegramMessenger/telegram-macos/issues/810) |
| 152 | [Remove repeated coordinate decoding from recognized text and barcodes](#task-152) | Text recognition | S | open | [#811](https://github.com/TelegramMessenger/telegram-macos/issues/811) |
| 153 | [Build scaled wide accents and arrows once](#task-153) | Math layout | M | open | [#812](https://github.com/TelegramMessenger/telegram-macos/issues/812) |
| 154 | [Share breakable element construction for four math atoms](#task-154) | Math layout | M | open | [#813](https://github.com/TelegramMessenger/telegram-macos/issues/813) |
| 155 | [Use one peer name lookup for admins, folders and storage](#task-155) | Peer data | S | open | [#814](https://github.com/TelegramMessenger/telegram-macos/issues/814) |
| 156 | [Reuse the chat document evaluator for service and empty rows](#task-156) | Chat presentation | M | open | [#815](https://github.com/TelegramMessenger/telegram-macos/issues/815) |
| 157 | [Format the News date fallback in the row document](#task-157) | News | M | open | [#816](https://github.com/TelegramMessenger/telegram-macos/issues/816) |
| 158 | [Use the shared locale and one compact count formatter in Stories](#task-158) | Stories | M | open | [#817](https://github.com/TelegramMessenger/telegram-macos/issues/817) |
| 159 | [Read download size separators from the shared locale](#task-159) | Downloads | S | open | [#818](https://github.com/TelegramMessenger/telegram-macos/issues/818) |
| 160 | [Delete the commented incremental secret photo decoder](#task-160) | Photo previews | S | open | [#819](https://github.com/TelegramMessenger/telegram-macos/issues/819) |
| 161 | [Remove duplicate audio renderer setup on play and seek](#task-161) | Playback | M | open | [#820](https://github.com/TelegramMessenger/telegram-macos/issues/820) |
| 162 | [Share the WebM end-frame bookkeeping](#task-162) | WebM playback | M | open | [#821](https://github.com/TelegramMessenger/telegram-macos/issues/821) |
| 163 | [Share the UTF-8 write loop across JSON and HTML export](#task-163) | Chat export | M | open | [#822](https://github.com/TelegramMessenger/telegram-macos/issues/822) |
| 164 | [Share journey completion and observer cleanup](#task-164) | Analytics | M | open | [#823](https://github.com/TelegramMessenger/telegram-macos/issues/823) |
| 165 | [Apply shared open and save panel options once](#task-165) | File panels | S | open | [#824](https://github.com/TelegramMessenger/telegram-macos/issues/824) |
| 166 | [Share the News feed reader and wheel fixture](#task-166) | News tests | M | open | [#825](https://github.com/TelegramMessenger/telegram-macos/issues/825) |
| 167 | [Use one rendered frame fixture for single and waiting frames](#task-167) | Player tests | S | open | [#826](https://github.com/TelegramMessenger/telegram-macos/issues/826) |
| 168 | [Share the two-paragraph canvas fixture](#task-168) | Editor tests | S | open | [#827](https://github.com/TelegramMessenger/telegram-macos/issues/827) |
| 169 | [Reuse feed setup in pointer and selection tests](#task-169) | Widget tests | M | open | [#828](https://github.com/TelegramMessenger/telegram-macos/issues/828) |
| 170 | [Share button and overlay test setup and mouse events](#task-170) | Control tests | S | open | [#829](https://github.com/TelegramMessenger/telegram-macos/issues/829) |
| 171 | [Move media viewer controls and playback timing into Loom](#task-171) | Gallery | expert | open | [#840](https://github.com/TelegramMessenger/telegram-macos/issues/840) |
| 172 | [Render the canvas overlay family once for preview and export](#task-172) | Image canvas | expert | open | [#841](https://github.com/TelegramMessenger/telegram-macos/issues/841) |
| 173 | [Give media and feed clients one window visibility lifecycle](#task-173) | Window state | hard | open | [#843](https://github.com/TelegramMessenger/telegram-macos/issues/843) |
| 174 | [Route contextual menu input through one portable presenter boundary](#task-174) | Menu input | expert | open | [#844](https://github.com/TelegramMessenger/telegram-macos/issues/844) |
| 175 | [Resolve overlay window ownership and hit testing through PlatformServices](#task-175) | Window routing | hard | open | [#845](https://github.com/TelegramMessenger/telegram-macos/issues/845) |
| 176 | [Unify message action eligibility across chat rows and menus](#task-176) | Chat permissions | hard | open | [#846](https://github.com/TelegramMessenger/telegram-macos/issues/846) |
| 177 | [Make pointer capture and target selection portable across history and pickers](#task-177) | Pointer input | hard | open | [#847](https://github.com/TelegramMessenger/telegram-macos/issues/847) |
| 178 | [Finish the Instant View reader and navigation migration to Loom](#task-178) | Instant View | expert | open | [#848](https://github.com/TelegramMessenger/telegram-macos/issues/848) |
| 179 | [Move emoji and sticker picker presentation into the panel documents](#task-179) | Pickers | expert | open | [#849](https://github.com/TelegramMessenger/telegram-macos/issues/849) |
| 180 | [Finish the Stories viewer state machine in Loom](#task-180) | Stories | expert | open | [#850](https://github.com/TelegramMessenger/telegram-macos/issues/850) |
| 181 | [Complete group call stage and participant controls in Loom](#task-181) | Group calls | expert | open | [#851](https://github.com/TelegramMessenger/telegram-macos/issues/851) |
| 182 | [Make the entire PlatformServices contract and headless provider portable](#task-182) | Platform services | expert | open | [#852](https://github.com/TelegramMessenger/telegram-macos/issues/852) |
| 183 | [Implement Linux open and save panels through the desktop portal](#task-183) | Linux | hard | open | [#853](https://github.com/TelegramMessenger/telegram-macos/issues/853) |
| 184 | [Deliver and reconcile Linux desktop notifications](#task-184) | Linux | expert | open | [#854](https://github.com/TelegramMessenger/telegram-macos/issues/854) |
| 185 | [Implement Windows display discovery and live monitor changes](#task-185) | Windows | hard | open | [#855](https://github.com/TelegramMessenger/telegram-macos/issues/855) |
| 186 | [Implement the Windows clipboard for text, files and image transfers](#task-186) | Windows | expert | open | [#856](https://github.com/TelegramMessenger/telegram-macos/issues/856) |
| 187 | [Connect Android keyboard composition to Loom fields](#task-187) | Android host | expert | open | [#858](https://github.com/TelegramMessenger/telegram-macos/issues/858) |
| 188 | [Give Android lists fling physics and a surface-aware lifecycle](#task-188) | Android host | hard | open | [#859](https://github.com/TelegramMessenger/telegram-macos/issues/859) |
| 189 | [Support native IME composition in LoomDesktop on Linux and Windows](#task-189) | Desktop input | expert | open | [#860](https://github.com/TelegramMessenger/telegram-macos/issues/860) |
| 190 | [Make nested scrolling consistent on Linux and Windows desktops](#task-190) | Desktop scrolling | hard | open | [#861](https://github.com/TelegramMessenger/telegram-macos/issues/861) |
| 191 | [Preserve LazyGrid anchors through live reflow and keyed edits](#task-191) | Loom layout | expert | open | [#862](https://github.com/TelegramMessenger/telegram-macos/issues/862) |
| 192 | [Reduce incremental layout work for nested text edits](#task-192) | Loom layout | hard | open | [#863](https://github.com/TelegramMessenger/telegram-macos/issues/863) |
| 193 | [Bound and reuse shaped text across GPUI frames](#task-193) | GPUI text | expert | open | [#864](https://github.com/TelegramMessenger/telegram-macos/issues/864) |
| 194 | [Bound WGPU image atlas churn during long media scrolls](#task-194) | GPUI images | expert | open | [#865](https://github.com/TelegramMessenger/telegram-macos/issues/865) |
| 195 | [Pace GPUI windows across 60 Hz and 120 Hz Windows displays](#task-195) | GPUI pacing | expert | open | [#866](https://github.com/TelegramMessenger/telegram-macos/issues/866) |
| 196 | [Handle bidirectional selection and marked text in the GPUI iOS host](#task-196) | iOS input | expert | open | [#867](https://github.com/TelegramMessenger/telegram-macos/issues/867) |
| 197 | [Optimize GPUI compositing for nested translucent layers](#task-197) | GPUI compositing | expert | open | [#868](https://github.com/TelegramMessenger/telegram-macos/issues/868) |
| 198 | [Render drawn message chrome and text decorations entirely in Loom](#task-198) | Message rows | expert | open | [#905](https://github.com/TelegramMessenger/telegram-macos/issues/905) |
| 199 | [Move the rich text editor canvas and selection visuals into Loom](#task-199) | Rich text editor | expert | open | [#906](https://github.com/TelegramMessenger/telegram-macos/issues/906) |
| 200 | [Let Loom compose the floating assistant panel, sheets and bubble artwork](#task-200) | Assistant windows | expert | open | [#907](https://github.com/TelegramMessenger/telegram-macos/issues/907) |
| 201 | [Share Loom artwork across assistant avatars, chat headers and exported badges](#task-201) | Assistant identity | hard | open | [#908](https://github.com/TelegramMessenger/telegram-macos/issues/908) |
| 202 | [Use one Loom scene for QR Studio previews and exports](#task-202) | QR Studio | expert | open | [#909](https://github.com/TelegramMessenger/telegram-macos/issues/909) |
| 203 | [Compose avatar construction, cropping and still export in Loom](#task-203) | Avatar editor | hard | open | [#910](https://github.com/TelegramMessenger/telegram-macos/issues/910) |
| 204 | [Drive voice recording, trimming and transcription feedback from Loom](#task-204) | Voice composer | expert | open | [#911](https://github.com/TelegramMessenger/telegram-macos/issues/911) |
| 205 | [Build read receipts, reaction details and forward destination menus in Loom](#task-205) | Message menus | hard | open | [#912](https://github.com/TelegramMessenger/telegram-macos/issues/912) |
| 206 | [Unify shared media grid layout, loading and scroll restoration in Loom](#task-206) | Shared media | expert | open | [#913](https://github.com/TelegramMessenger/telegram-macos/issues/913) |
| 207 | [Move channel event log rows, grouping and reveal state into Loom](#task-207) | Channel administration | expert | open | [#914](https://github.com/TelegramMessenger/telegram-macos/issues/914) |
| 208 | [Make feature introductions and boost sheets consume typed Loom state](#task-208) | Feature sheets | hard | open | [#915](https://github.com/TelegramMessenger/telegram-macos/issues/915) |
| 209 | [Render wallet cards and collectible grids with shared Loom components](#task-209) | Wallet artwork | expert | open | [#916](https://github.com/TelegramMessenger/telegram-macos/issues/916) |
| 210 | [Put the complete one-to-one call surface in Loom](#task-210) | Private calls | expert | open | [#917](https://github.com/TelegramMessenger/telegram-macos/issues/917) |
| 211 | [Share Loom playback chrome across the audio bar, playlist and profile](#task-211) | Audio playback | hard | open | [#918](https://github.com/TelegramMessenger/telegram-macos/issues/918) |
| 212 | [Compose the chat input bar, accessory stack and send controls in Loom](#task-212) | Chat composer | expert | open | [#919](https://github.com/TelegramMessenger/telegram-macos/issues/919) |
| 213 | [Make Loom own the chat screen header, floating controls and overlays](#task-213) | Chat screen | expert | open | [#920](https://github.com/TelegramMessenger/telegram-macos/issues/920) |
| 214 | [Replace the share extension comment view and folder presentation with Loom](#task-214) | Share extension | hard | open | [#921](https://github.com/TelegramMessenger/telegram-macos/issues/921) |

<a id="task-01"></a>

## 01. Parse color literals without NSColor

The hex parser lives in an NSColor extension. Importing a serialized theme should yield portable channel values before any native color is constructed.

**Files** [`packages/Strings/Sources/Colors/Colors.swift`](../packages/Strings/Sources/Colors/Colors.swift)

**Acceptance criteria**

- [ ] Use an existing portable color value or channel representation for parsing. Keep the macOS conversion at the edge.
- [ ] Characterize current supported lengths, casing, alpha ordering and malformed input with table tests. Verify results without NSColor.
- [ ] Check that existing macOS callers render identical colors, including transparent values.

<a id="task-02"></a>

## 02. Make chat span recoloring preserve portable text data

ChatTextSpans combines LoomParsedSpans, links and emoji with NSFont and NSColor. Recoloring should preserve text semantics independently of the native text renderer.

**Files** [`packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextSpans.swift`](../packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextSpans.swift), [`packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextComposer.swift`](../packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextComposer.swift)

**Acceptance criteria**

- [ ] Perform recoloring using Loom color and style values. Leave font resolution to the existing text backend.
- [ ] Test nested formatting, a link, an emoji with spoken text and right-to-left text. Assert marks, ranges and link targets survive each change.
- [ ] Compare a selected and unselected chat message in both themes. Reduce the native color dependencies in the span transformation.

<a id="task-03"></a>

## 03. Resolve Instant Page font traits independently of the system font

The Instant Page style stack combines nested bold, italic, fixed-width and serif choices with NSFont lookup. A second renderer needs the same trait precedence.

**Files** [`packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageTextStyleStack.swift`](../packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageTextStyleStack.swift), [`packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageTheme.swift`](../packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageTheme.swift)

**Acceptance criteria**

- [ ] Make push, pop and trait resolution produce an AppKit-free style value. Keep macOS font lookup in one conversion step.
- [ ] Use table tests for nested emphasis, fixed-width text, superscript and popping back to the prior size and weight.
- [ ] Compare line breaks and baselines in a mixed-style article at two text sizes.

<a id="task-04"></a>

## 04. Choose rich editor button styles without native colors

EditorAppearance.resolvedButtonColors chooses fills and labels for neutral, primary, danger and success buttons. Those rules can be tested without building a native editor.

**Files** [`packages/RichTextEditorViews/Sources/RichTextEditorViews/EditorAppearance.swift`](../packages/RichTextEditorViews/Sources/RichTextEditorViews/EditorAppearance.swift)

**Acceptance criteria**

- [ ] Express selection in terms of semantic palette roles or existing portable values, including the fallback for missing optional colors.
- [ ] Cover enabled, disabled, link and block cases with table tests. Verify current defaults in day and night modes.
- [ ] Keep the final NSColor conversion inside the macOS drawing boundary and avoid duplicating the decision tree.

<a id="task-05"></a>

## 05. Make Settings search key routing testable without a field editor

The Settings search handler checks the active NSTextView before deciding whether Escape or an arrow should be handled. Focus changes can leave old callbacks installed.

**Files** [`packages/SettingsUI/Sources/SettingsUI/SettingsSearchKeyboard.swift`](../packages/SettingsUI/Sources/SettingsUI/SettingsSearchKeyboard.swift)

**Acceptance criteria**

- [ ] Represent the decision using focus state and a portable key action. Keep responder inspection and registration at the platform boundary.
- [ ] Test Escape dismissing once, horizontal arrows reaching the focused editor and all three keys being rejected after focus moves.
- [ ] Reactivate the same input and then switch inputs. Confirm no duplicate handlers and no stale dismissal after deactivation.

<a id="task-06"></a>

## 06. Drive push-to-talk with normalized key transitions

KeyboardGlobalHandler reads NSEvent to decide when a push-to-talk binding starts and stops. Key repeat and focus loss must never leave the microphone held open.

**Files** [`packages/GroupCallScreenUI/Sources/GroupCallScreenUI/PushToTalk/PushToTalk.swift`](../packages/GroupCallScreenUI/Sources/GroupCallScreenUI/PushToTalk/PushToTalk.swift)

**Acceptance criteria**

- [ ] Translate key, modifier and mouse changes into portable transitions at the input boundary. Keep platform permission checks in the platform implementation.
- [ ] Test down, repeat, unrelated key release, binding change, lost focus and explicit listener removal. Verify exactly one release per hold.
- [ ] Verify both toggle and hold behavior locally with the input permission allowed and denied.

<a id="task-07"></a>

## 07. Separate floating assistant placement from window operations

The floating assistant computes overlay placement and translates coordinates while managing an NSWindow. Display geometry is enough to test placement.

**Files** [`packages/AIAssistantUI/Sources/AIAssistantUI/AIFloatingAssistant.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIFloatingAssistant.swift)

**Acceptance criteria**

- [ ] Compute placement from portable screen bounds, visible area and saved position without a live window. Leave window mutation in the macOS adapter.
- [ ] Test a secondary display with negative coordinates, a disconnected display and a changed visible area. Confirm the overlay remains reachable.
- [ ] Verify pointer hit testing after a display change and compare the restored location after reopening.

<a id="task-08"></a>

## 08. Compute capture exclusion regions independently of NSWindow

The capture exclusion manager tracks weak view references, observes frame changes and combines rectangles per window. Combining regions should be independent of AppKit observation.

**Files** [`packages/ChatHeaderPanels/Sources/ChatHeaderPanels/CaptureExclusion/CaptureExclusionManager.swift`](../packages/ChatHeaderPanels/Sources/ChatHeaderPanels/CaptureExclusion/CaptureExclusionManager.swift)

**Acceptance criteria**

- [ ] Keep the existing host signatures intact. Isolate the rectangle combination and clearing decisions using converted bounds and registration identities.
- [ ] Test overlapping and disjoint regions, disappearing views, removal of the final token and isolation of two windows.
- [ ] Verify with a local capture that protected content stays covered during resize and observers are released on cleanup.

<a id="task-09"></a>

## 09. Defer notification image conversion until platform delivery

Message and story notification pipelines carry NSImage through batching and lock-state decisions. A portable request can defer macOS image creation until delivery.

**Files** [`packages/FeatureScreensUI/Sources/FeatureScreensUI/NotificationsCore/NotificationListener.swift`](../packages/FeatureScreensUI/Sources/FeatureScreensUI/NotificationsCore/NotificationListener.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformNotifications.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformNotifications.swift)

**Acceptance criteria**

- [ ] Use an existing bounded image representation or resource identifier for the batch. Keep native conversion in PlatformMac and preserve helper isolation.
- [ ] Test correct photo association across two messages, a missing photo and a lock transition during loading. Locked notifications must reveal no preview.
- [ ] Confirm one delivery per eligible message or story and reduce NSImage references in the listener.

<a id="task-10"></a>

## 10. Compute QR module geometry without a drawing context

The QR renderer combines cutout size, marker locations and per-cell corner decisions with CGContext drawing. Another renderer needs the same matrix and geometry.

**Files** [`packages/TelegramHelpers/Sources/TelegramHelpers/QRCodeUtils/QRCode.swift`](../packages/TelegramHelpers/Sources/TelegramHelpers/QRCodeUtils/QRCode.swift)

**Acceptance criteria**

- [ ] Produce portable drawing data from a validated QR matrix, scale and icon choice without changing QRCodeHooks.
- [ ] Test odd and even matrix sizes, multiple scales and center cutouts. Assert marker positions, quiet zones and pixel alignment.
- [ ] Render representative codes using the existing macOS path and verify the scanned content matches the input.

<a id="task-11"></a>

## 11. Describe gift background layers independently of CoreGraphics

The gift renderer already consumes geometry and colors but assembles masks and gradient ellipses inside the CoreGraphics renderer. Other renderers need the same layer order and clipping.

**Files** [`packages/UniqueGiftRenderer/Sources/UniqueGiftRenderer/UniqueGiftBackgroundRenderer.swift`](../packages/UniqueGiftRenderer/Sources/UniqueGiftRenderer/UniqueGiftBackgroundRenderer.swift)

**Acceptance criteria**

- [ ] Express gradient stops, mask placement and clip bounds in portable data derived from the existing geometry. Keep bitmap creation in the renderer.
- [ ] Cover absent glyphs, a repeated pattern, transparent colors and a non-square output at 1× and 2×.
- [ ] Compare deterministic output against the current macOS renderer and keep large intermediate buffers bounded.

<a id="task-12"></a>

## 12. Make image editor blur selection independent of CGImage

The editor has portable and Accelerate blur paths alongside CoreGraphics image creation. Kernel selection and edge handling can be verified on bounded pixel arrays.

**Files** [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift)

**Acceptance criteria**

- [ ] Isolate kernel parameters and portable blur arithmetic from native image and context types. Preserve the existing accelerated path.
- [ ] Test uniform pixels, a single impulse, a one-pixel edge and invalid dimensions. Compare both paths using a documented tolerance.
- [ ] Run the editor preview at two scales and confirm no new unsafe memory operations or main-thread decoding.

<a id="task-13"></a>

## 13. Calculate video scrubber timestamps without CoreMedia

videoEditorThumbnailTimes uses CMTime to spread samples across a clip and avoid requesting the end frame. The sampling rule is independent of AVAssetImageGenerator.

**Files** [`packages/TelegramMediaImages/Sources/TelegramMediaImages/VideoEditorThumbs.swift`](../packages/TelegramMediaImages/Sources/TelegramMediaImages/VideoEditorThumbs.swift)

**Acceptance criteria**

- [ ] Express the schedule with checked integer ticks and a timescale. Convert to CMTime only where the generator consumes it.
- [ ] Test invalid duration, zero count, one thumbnail, more thumbnails than ticks and non-integral frame rates.
- [ ] Compare against current macOS output for ordinary clips. Preserve ordering and keep all times inside the clip.

<a id="task-14"></a>

## 14. Make avatar export frame selection portable

AvatarVideoFrameSequence selects input frames and output timestamps for a trimmed video. Tests should be able to exercise that schedule without an AV writer.

**Files** [`packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarVideoExport.swift`](../packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarVideoExport.swift)

**Acceptance criteria**

- [ ] Separate frame selection and progress calculation from CVPixelBuffer and CMTime. Keep output time conversion beside the writer.
- [ ] Test a nonzero trim start, a one-frame clip, mismatched source and output rates and invalid ranges.
- [ ] Verify monotonic timestamps and progress, correct last frame and termination without duplicate completion.

<a id="task-15"></a>

## 15. Describe incoming call video planes independently of Metal

VideoSourceOutput exposes Metal textures for bi-planar and BGRA frames. Consumers that only need layout, mirroring and frame dimensions should not require a GPU.

**Files** [`packages/CallVideoLayer/Sources/VideoSource.swift`](../packages/CallVideoLayer/Sources/VideoSource.swift), [`packages/CallVideoLayer/Sources/MetalVideoRenderView.swift`](../packages/CallVideoLayer/Sources/MetalVideoRenderView.swift)

**Acceptance criteria**

- [ ] Expose portable frame metadata for plane dimensions, pixel layout and mirroring. Keep texture ownership and lifetime in the rendering backend.
- [ ] Use simulated frames to test both layouts, rotated or mirrored frames and inconsistent plane sizes without a Metal device.
- [ ] Compare local preview and remote video orientation on macOS. Do not introduce per-frame CPU readback or change capture permissions.

<a id="task-16"></a>

## 16. Separate confirmation particle simulation from Metal encoding

ConfirmationParticles.advance runs next to the Metal renderer. The progress and reduced-motion behavior should be verifiable without a drawable.

**Files** [`packages/LockdownMode/Sources/LockdownDialogs/LockdownParticleField.swift`](../packages/LockdownMode/Sources/LockdownDialogs/LockdownParticleField.swift)

**Acceptance criteria**

- [ ] Separate simulation inputs and output sprite values from MTL types. Preserve existing confirmation and cancellation rules.
- [ ] Test forward progress, reversal, resize, reduced motion and a large time step using deterministic inputs. Keep particle counts bounded.
- [ ] Verify confirmation remains usable without a renderer and compare the normal animation in both themes.

<a id="task-17"></a>

## 17. Make audio decode request accounting independent of XPC

AudioDecodeClient records an NSXPCConnection alongside each pending request, byte reservation and timeout. Request accounting should survive a transport restart.

**Files** [`packages/TelegramXPC/Sources/AudioDecodeXPC/AudioDecodeClient.swift`](../packages/TelegramXPC/Sources/AudioDecodeXPC/AudioDecodeClient.swift)

**Acceptance criteria**

- [ ] Use a portable request and connection identity in the accounting logic. Keep NSXPCConnection creation, endpoints and proxy calls in the macOS adapter.
- [ ] With a fake transport, cover timeout followed by a late reply, invalidation during concurrent requests and a subsequent successful request. Release each reservation exactly once.
- [ ] Preserve byte limits and output validation. The sandboxed service remains the only decoder. Run the existing macOS integration tests.

<a id="task-18"></a>

## 18. Test Loom compiler reconnection without a running XPC service

The compiler client manages proxy and connection state for document compilation and developer requests. A stale error must not invalidate a replacement connection.

**Files** [`packages/LoomCompilerXPC/Sources/LoomCompilerXPC/LoomCompilerClient.swift`](../packages/LoomCompilerXPC/Sources/LoomCompilerXPC/LoomCompilerClient.swift)

**Acceptance criteria**

- [ ] Hide connection acquisition and invalidation behind a narrow request interface. Keep transport-independent retry decisions free of NSXPC types.
- [ ] Exercise initial failure, replacement, delayed failure from the old connection, malformed replies and exactly-once completion with a fake transport.
- [ ] Verify the embedded service still enforces existing trust and size limits. No in-process compilation fallback for untrusted documents.

<a id="task-19"></a>

## 19. Normalize native field edits for Loom input policy

LoomInputFieldPolicy handles prefix edits, caret positioning and limit feedback beside an NSTextView-backed input. Making edit decisions portable allows other input implementations to share the same behavior.

**Files** [`packages/InputTextView/Sources/InputTextView/LoomInputControl.swift`](../packages/InputTextView/Sources/InputTextView/LoomInputControl.swift)

**Acceptance criteria**

- [ ] Represent edits with text ranges, composition state and limits. Keep secure field and caret operations inside the native slot.
- [ ] Test prefix deletion, selection replacement, emoji composed of multiple scalars, marked text and a paste beyond the limit. Match existing caret and feedback behavior.
- [ ] Check focus, keyboard navigation and VoiceOver in normal and secure fields. Never expose secure text in diagnostics.

<a id="task-20"></a>

## 20. Model phone sign-in editing without NSTextView

`auth.phone.loom` holds the dialing code, national number and selected country, formats the number and moves the focus. Swift passes the countries and receives the finished number.

**Files** [`packages/AuthUI/Sources/AuthUI/Loom/auth.phone.loom`](../packages/AuthUI/Sources/AuthUI/Loom/auth.phone.loom), [`AuthPhoneNumberFlowTests.swift`](../packages/LoomTelegram/Tests/LoomTelegramTests/AuthPhoneNumberFlowTests.swift)

**Acceptance criteria**

- [ ] Represent edits and focus requests as portable data or Loom events. Keep text editor mutation confined to the existing native input slot.
- [ ] Cover pasting an international number, ambiguous country codes, backspace at the start of the number, external replacement and a disabled field.
- [ ] Verify Return submits at most once, tab order is unchanged and both controls have VoiceOver labels. Use fictional numbers in tests.

<a id="task-21"></a>

## 21. Use typed bindings for share picker requests

The picker already owns the query and destination. `makeLibraries` decodes six positional values again for `items` and indexes action arguments by hand.

**Files** [`TelegramShare/ShareExtensionLoomLibrary.swift`](../TelegramShare/ShareExtensionLoomLibrary.swift), [`TelegramShare/Loom/share.extension.loom`](../TelegramShare/Loom/share.extension.loom), [`packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json`](../packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json)

**Acceptance criteria**

- [ ] Declare the parameter types, regenerate bindings and remove the indexed decoding. Let the document choose the destination and supply defaults. Share the selection conversion between tracking and sending.
- [ ] Exercise folder search, forum and monoforum requests, cancellation and account switching. Check that empty selection sends nothing and that a valid send preserves the thread and comment exactly once.
- [ ] Reduce `args-text` from 5 to 0 and `args-truthy` from 2 to 0 in `python3 -B tools/lint-libraries --json`. The library must shrink.

<a id="task-22"></a>

## 22. Draw share picker topic initials with a Loom component

The share extension rasterizes a colored badge and a letter in `seGenerateTopicIcon`. The picker already distinguishes topic media from fallback images.

**Files** [`TelegramShare/ShareExtensionLoomLibrary.swift`](../TelegramShare/ShareExtensionLoomLibrary.swift), [`TelegramShare/Loom/share.extension.loom`](../TelegramShare/Loom/share.extension.loom)

**Acceptance criteria**

- [ ] Pass the title, color ID and icon facts to `ShareTopicRow`. Use a shared skin component for the letter badge and delete `seTopicColor`, the rasterizer and its letter-image lookup. Keep custom emoji playback in its slot.
- [ ] Compare an empty title, a multi-scalar initial and an unknown color at 1× and 2× in both themes. Verify General, custom emoji and saved-message avatars still take their own paths.
- [ ] Remove the 9 allowed `appkit-value` hits in the two helpers and their 1 `cg-drawing` hit in `python3 -B tools/lint-native-ui --allowed`.

<a id="task-23"></a>

## 23. Build share search sections and separators in Loom

`subscribeSearch` inserts a localized Recent row. Several sources also calculate whether each row needs a divider, and `itemsPayload` packs community membership by hand.

**Files** [`TelegramShare/ShareExtensionLoomLibrary.swift`](../TelegramShare/ShareExtensionLoomLibrary.swift), [`TelegramShare/Loom/share.extension.loom`](../TelegramShare/Loom/share.extension.loom)

**Acceptance criteria**

- [ ] Publish eligible peer and topic records plus community IDs through shared encoders. Build Saved Messages, Recent and divider placement in the document. Delete `sectionRow`, the Swift separator calculations and the manual children map.
- [ ] Check empty and typed queries, Saved Messages alone, hidden peers, duplicate results and the final divider. Selecting a community child must still mark its parent. Keep visibility and send permissions enforced before publishing data.
- [ ] Reduce `string-value-record` from 1 to 0 and lower the library line count in `python3 -B tools/lint-libraries --json`.

<a id="task-24"></a>

## 24. Derive the share account switcher from the primary ID

`subscribeAccounts` duplicates the primary account title and avatar and decorates every account with a selected flag. The document already has the primary ID and list.

**Files** [`TelegramShare/ShareExtensionLoomLibrary.swift`](../TelegramShare/ShareExtensionLoomLibrary.swift), [`TelegramShare/Loom/share.extension.loom`](../TelegramShare/Loom/share.extension.loom)

**Acceptance criteria**

- [ ] Send account facts and the primary ID through shared record encoding. Derive the header, checkmark and missing-account fallback in Loom. Delete the Swift title accumulator and selected flags. Retain the ID lookup for switching accounts.
- [ ] Cover zero, one and several accounts, a removed primary and a live switch. Verify that the selected avatar and accessible name follow the same account and a stale ID cannot switch accounts.
- [ ] Lower the measured lines of `ShareExtensionLoomLibrary.swift` in `python3 -B tools/lint-libraries --json` without increasing any pattern count.

<a id="task-25"></a>

## 25. Show Loom app launch and installation errors through Loom

`run` and `installDemo` each create an NSAlert and format a failure message. Both have the same acknowledgement action.

**Files** [`Telegram-Mac/packages-integration/hooks/LoomAppsInstall.swift`](../Telegram-Mac/packages-integration/hooks/LoomAppsInstall.swift), [`packages/InputDataUI/Sources/InputDataUI/Loom/alerts.modal.loom`](../packages/InputDataUI/Sources/InputDataUI/Loom/alerts.modal.loom)

**Acceptance criteria**

- [ ] Send the app name or fallback ID and error text to an app-owned document by ID. Assemble localized copy there and reuse the shared alert presentation. Remove both error alerts from Swift. Leave system menus, consent and write authorization intact.
- [ ] Test launch failure with and without a manifest, a demo installation error, success and denial. Denial stays silent. Each failure has one accessible acknowledgement and the menu still refreshes.
- [ ] Reduce allowed `menu-alert-popover` uses in `LoomAppsInstall.swift` from 5 to 3 in `python3 -B tools/lint-native-ui --allowed`.

<a id="task-26"></a>

## 26. Use one Loom title for the routine editor

`AIRoutineText.title` repeats the event, chat-count and watch-title rules already expressed by `editorRoutineTitle` and `hookTitle`.

**Files** [`packages/AIAssistantUI/Sources/AIAssistantUI/AIRoutineText.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIRoutineText.swift), [`packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantLoomScreens.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantLoomScreens.swift), [`packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.routine.loom`](../packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.routine.loom), [`packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.agent.routines.loom`](../packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.agent.routines.loom)

**Acceptance criteria**

- [ ] Bind the editor heading to the Loom result from raw routine fields. Delete the Swift title and event formatters and the registration-time title override. Preserve routine identity and hook classification.
- [ ] Compare a named watch, an unnamed schedule and hooks with zero, one and many chats. Verify an unknown event falls back to its name and reopening a renamed routine shows the new heading.
- [ ] Reduce the source lines for **packages/AIAssistantUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-27"></a>

## 27. Measure the chat list heading in its document

`ChatListHeaderTitle.caption` shapes and caches one line of host text. The header already has a `ChatListText` role for the same title.

**Files** [`packages/ChatListUI/Sources/ChatListUI/ChatListHeaderTitle.swift`](../packages/ChatListUI/Sources/ChatListUI/ChatListHeaderTitle.swift), [`packages/ChatListUI/Sources/ChatListUI/PeerListContainerView.swift`](../packages/ChatListUI/Sources/ChatListUI/PeerListContainerView.swift), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.header.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.header.loom)

**Acceptance criteria**

- [ ] Give the header the plain title, width constraint and status facts. Measure with Loom text APIs and render the header role. Delete the Swift caption cache, span registration and title registry wiring. Keep the interactive status slot.
- [ ] Compare Contacts, Chats and a long forum name at narrow and wide widths in both themes. Check truncation, status spacing, the status click target and VoiceOver during a swipe.
- [ ] Reduce the source lines for **packages/ChatListUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-28"></a>

## 28. Decide unread badge text in the chat row document

Two `badgeText` overloads choose between an empty label, a space and a number before the document measures the badge and builds the accessibility label.

**Files** [`packages/ChatListUI/Sources/ChatListUI/ChatListRowRecords.swift`](../packages/ChatListUI/Sources/ChatListUI/ChatListRowRecords.swift), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.row-fields.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.row-fields.loom)

**Acceptance criteria**

- [ ] Pass counter presence, count, marked-unread, mention and incoming transfer facts. Derive the badge once for both row record paths in Loom and remove the overloads. Keep the existing lazy transfer lookup.
- [ ] Test absent counters, zero marked unread, one with a mention or transfer, and multiple unread messages. Check badge width and spoken text, including the silent dot.
- [ ] Reduce the source lines for **packages/ChatListUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-29"></a>

## 29. Render the auto-delete badge backdrop in the skin

`ChatListTimerBadge` draws a crop of the avatar and applies a blur and color matrix in Swift. Both versions of the contract request that bitmap by a private image prefix.

**Files** [`packages/ChatListUI/Sources/ChatListUI/ChatListTimerBadge.swift`](../packages/ChatListUI/Sources/ChatListUI/ChatListTimerBadge.swift), [`packages/ChatListUI/Sources/ChatListUI/ChatListLoomRowsImages.swift`](../packages/ChatListUI/Sources/ChatListUI/ChatListLoomRowsImages.swift), [`packages/LoomTelegram/Sources/LoomTelegram/Resources/families/chatList.loom`](../packages/LoomTelegram/Sources/LoomTelegram/Resources/families/chatList.loom), [`skins/desktop-base/components/ChatListTimerBadge.loom`](../skins/desktop-base/components/ChatListTimerBadge.loom)

**Acceptance criteria**

- [ ] Use the avatar resource and shared Loom effects inside the badge contract. Update desktop-base and remove `ChatListTimerBadge.swift` and the `chatlist-timer:` image provider. Keep effects out of the core row.
- [ ] Compare bright, dark and missing avatars, then replace an avatar while scrolling. Check crop, orientation and label contrast at both scales in day and night. Run `tools/skins/verify`.
- [ ] Remove the 1 `cg-drawing` hit in `ChatListTimerBadge.swift` in `python3 -B tools/lint-native-ui --all`. Keep skin coverage at zero.

<a id="task-30"></a>

## 30. Format chat history date pills in Loom

The date pill already decides visibility and interaction in Loom. Swift still chooses Today, scheduled labels, year inclusion and date order with a locked formatter cache.

**Files** [`packages/ChatUI/Sources/ChatUI/ChatMessageDateHeader.swift`](../packages/ChatUI/Sources/ChatUI/ChatMessageDateHeader.swift), [`packages/ChatUI/Sources/ChatUI/ChatLoomHistorySeparatorItem.swift`](../packages/ChatUI/Sources/ChatUI/ChatLoomHistorySeparatorItem.swift), [`packages/ChatUI/Sources/ChatUI/Loom/chat.history.date-pill.loom`](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.date-pill.loom), [`packages/ChatUI/Sources/ChatUI/Loom/chat.history.date-pill.test.loom`](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.date-pill.test.loom)

**Acceptance criteria**

- [ ] Derive the title from the timestamp, current local date and schedule mode in the document. Reuse shared localized date formatting. Delete `chatHistoryDateTitle`, `chatDateFormat` and the private formatter cache. Preserve the message range used on click.
- [ ] Pin time for today, a previous year, a local midnight and scheduled-until-online. Check day-first and month-first locales, sticky header width and navigation to the same day.
- [ ] Reduce the source lines for **packages/ChatUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-31"></a>

## 31. Format shared file and audio metadata in Loom

`row` preformats file dates, music duration, fallback sizes and voice dates. The document already formats file sizes and joins the subtitle parts.

**Files** [`packages/PeerMediaUI/Sources/PeerMediaUI/PeerMediaListPresentation.swift`](../packages/PeerMediaUI/Sources/PeerMediaUI/PeerMediaListPresentation.swift), [`packages/PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list.loom`](../packages/PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list.loom)

**Acceptance criteria**

- [ ] Supply raw timestamps, time offset, bytes, duration and performer. Derive visible and spoken metadata in the document and delete the row formatter calls and Swift subtitle selection. Preserve the broadcast author and playback facts.
- [ ] Check a file near midnight, a song with and without performer or duration, an unknown size and an unheard voice note. Compare decimal separators, date localization and accessibility values.
- [ ] Reduce the source lines for **packages/PeerMediaUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-32"></a>

## 32. Resolve shared media action icons in skin components

`buildSnapshot` tints download, pause, voice pause and Instant View icons and registers each bitmap under a revision key. These are theme assets.

**Files** [`packages/PeerMediaUI/Sources/PeerMediaUI/PeerMediaListPresentation.swift`](../packages/PeerMediaUI/Sources/PeerMediaUI/PeerMediaListPresentation.swift), [`packages/PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list.loom`](../packages/PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list.loom)

**Acceptance criteria**

- [ ] Pass action state and profile color facts to the relevant skin components. Resolve theme keys and tint there. Remove the four `LoomImageTransform.tinted` paths and corresponding registrations, leaving real thumbnails alone.
- [ ] Compare normal and profile-tinted lists in day and night. Start, pause and resume a download, pause voice playback and open Instant View. Verify icons update on a theme change without changing hit targets.
- [ ] Reduce the source lines for **packages/PeerMediaUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-33"></a>

## 33. Reuse Premium limit copy for existing subscribers

The document has `lockedDescription(kind, free)`. The subscriber path in `showPremiumLimit` duplicates those translations in `LimitSpec` and builds its own message.

**Files** [`packages/PremiumUI/Sources/PremiumUI/PremiumLimitController.swift`](../packages/PremiumUI/Sources/PremiumUI/PremiumLimitController.swift), [`packages/PremiumUI/Sources/PremiumUI/Loom/premium.limit.loom`](../packages/PremiumUI/Sources/PremiumUI/Loom/premium.limit.loom)

**Acceptance criteria**

- [ ] Use the same Loom formatter for the subscriber notice and the limit sheet. Pass kind, subscription facts and raw limits. Delete the Swift localization closures, `lockedDescription` and redundant default-limit formatting. Keep analytics and configuration reads intact.
- [ ] Check pin, archive, accounts, public links and upload sizes. Subscribers see one informational notice, free accounts retain the upgrade flow and blocked purchases stay blocked.
- [ ] Reduce the source lines for **packages/PremiumUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-34"></a>

## 34. Localize the account export delay in Loom

`showTakeoutDelayAlert` splits a server delay into hours, formats the retry date and replaces two placeholders in Swift.

**Files** [`packages/ChatExportUI/Sources/ChatExportUI/ChatExportController.swift`](../packages/ChatExportUI/Sources/ChatExportUI/ChatExportController.swift), [`packages/ChatExportUI/Sources/ChatExportUI/Loom/export.account.loom`](../packages/ChatExportUI/Sources/ChatExportUI/Loom/export.account.loom), [`packages/ChatExportUI/Sources/ChatExportUI/Loom/export.account.test.loom`](../packages/ChatExportUI/Sources/ChatExportUI/Loom/export.account.test.loom)

**Acceptance criteria**

- [ ] Deliver the delay and time reference to Loom, using a registered notice if the settings sheet has closed. Compose the message there and delete the Swift alert helper. Keep takeout preparation and session cleanup in Swift.
- [ ] Pin the clock and test 0, 3599, 3600 and 7200 seconds plus a date rollover. Check the minimum delay, localized date and time, a single notice and the ability to retry without starting an export early.
- [ ] Reduce the source lines for **packages/ChatExportUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-35"></a>

## 35. Open the contact editor by ID and bind its actions

`editContact` builds a modal, packs draft and visibility state and switches on positional events. The document already validates names and tracks saving.

**Files** [`packages/PeerInfoUI/Sources/PeerInfoUI/UserInfoEntries.swift`](../packages/PeerInfoUI/Sources/PeerInfoUI/UserInfoEntries.swift), [`packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoLoomScreens.swift`](../packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoLoomScreens.swift), [`packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.contact.loom`](../packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.contact.loom), [`packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.contact.test.loom`](../packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.contact.test.loom)

**Acceptance criteria**

- [ ] Register `peerinfo.contact` and open it by ID. Feed it raw contact facts, derive action visibility in Loom and use typed effects for saving, photo actions and deletion. Delete the local `LoomScreens.make` and event switch. Preserve inline editing where it is used.
- [ ] Test a note-only save with entities, last name alone, an unchanged draft, save failure and retry, personal photo reset and cancelled deletion. Close once on success.
- [ ] Lower **packages/PeerInfoUI:sources** in `python3 -B tools/lint-swift-size --json` and remove the one direct construction in `editContact`.

<a id="task-36"></a>

## 36. Navigate nested report pages by screen ID

`showComplicatedReport` and the `openPage` request both construct the same screen and configure modal headers in Swift. The document already handles page replies.

**Files** [`packages/PeerModerationUI/Sources/PeerModerationUI/ReportUI/ComplicatedReportController.swift`](../packages/PeerModerationUI/Sources/PeerModerationUI/ReportUI/ComplicatedReportController.swift), [`packages/PeerModerationUI/Sources/PeerModerationUI/ReportUI/ReportLoomScreens.swift`](../packages/PeerModerationUI/Sources/PeerModerationUI/ReportUI/ReportLoomScreens.swift), [`packages/PeerModerationUI/Sources/PeerModerationUI/Loom/report.complicated.loom`](../packages/PeerModerationUI/Sources/PeerModerationUI/Loom/report.complicated.loom), [`packages/PeerModerationUI/Sources/PeerModerationUI/Loom/report.complicated.test.loom`](../packages/PeerModerationUI/Sources/PeerModerationUI/Loom/report.complicated.test.loom)

**Acceptance criteria**

- [ ] Register `report.complicated`. Let Loom choose the next heading, close or back action and page ID through shared navigation. Delete both direct constructions and manual header setup. Keep the report effect scoped to its account and session.
- [ ] Test nested options, back, required and optional comments, the 128 UTF-16 unit limit, no reply and a late reply after dismissal. Keep analytics per page and submit once.
- [ ] Lower **packages/PeerModerationUI:sources** in `python3 -B tools/lint-swift-size --json` and reduce `LoomScreens.make(` calls in the report controller from 2 to 0.

<a id="task-37"></a>

## 37. Animate the composer placeholder inside its Loom document

The placeholder document chooses the slide direction and timing. `updatePlaceholder` then animates a separate view with four layer calls.

**Files** [`packages/InputView/Sources/InputView/ChatInputTextView.swift`](../packages/InputView/Sources/InputView/ChatInputTextView.swift), [`packages/InputView/Sources/InputView/EditablePlaceholderLabel.swift`](../packages/InputView/Sources/InputView/EditablePlaceholderLabel.swift), [`packages/InputView/Sources/InputView/EditablePlaceholderPresentation.swift`](../packages/InputView/Sources/InputView/EditablePlaceholderPresentation.swift), [`packages/InputView/Sources/InputView/Loom/input.editable.placeholder.loom`](../packages/InputView/Sources/InputView/Loom/input.editable.placeholder.loom)

**Acceptance criteria**

- [ ] Apply the fade and slide in Loom around the existing text component. Remove the Swift motion decoding and animation calls. Keep native editing, hit testing and composition behavior in the input slot. This task covers motion only.
- [ ] Compare insertion, clearing and rapid reversal in both text directions. Check the immediate caret-aligned path and disabled animation. A stale completion must never remove a newly visible label.
- [ ] Reduce allowed `layer-animation` hits in `ChatInputTextView.swift` from 4 to 0 in `python3 -B tools/lint-native-ui --allowed`.

<a id="task-38"></a>

## 38. Let Loom fade the assistant chat bubble

The physics surface owns two opacity animations. The assistant also cancels a layer animation by key and schedules removal after a fixed delay.

**Files** [`packages/AIAssistantUI/Sources/AIAssistantUI/AIDuckChatBubbleView.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIDuckChatBubbleView.swift), [`packages/AIAssistantUI/Sources/AIAssistantUI/AIFloatingAssistant.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIFloatingAssistant.swift), [`packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.floating.bubble.loom`](../packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.floating.bubble.loom)

**Acceptance criteria**

- [ ] Place the existing physics surface in a Loom slot. Drive show, hide and delayed hide from the bubble document and release the slot on completion. Delete the Swift fades and their cleanup timers. Leave placement, physics and droplet simulation alone.
- [ ] Check a fresh appearance, a hide interrupted by a new chat and a panel opening after the membrane pops. Verify the visible bubble stays interactive and the display timer stops after dismissal.
- [ ] Remove 2 allowed `ca-animation` and 2 allowed `layer-animation` hits from `AIDuckChatBubbleView.swift` in `python3 -B tools/lint-native-ui --allowed`.

<a id="task-39"></a>

## 39. Route search expansion by section in Loom

The live search document can expand a section by name. The worker path still decodes `separator.-1` and `separator.10000` in Swift to decide which list to expand.

**Files** [`packages/ChatListUI/Sources/ChatListUI/ChatListSearchLoomResults.swift`](../packages/ChatListUI/Sources/ChatListUI/ChatListSearchLoomResults.swift), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.search.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.search.loom), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.search-logic.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.search-logic.loom)

**Acceptance criteria**

- [ ] Use the same Loom section decision for live and worker results. Remove the Swift separator-ID branch and forward only the validated action to the worker. Preserve the current key and token check.
- [ ] Expand and collapse global peers, joined channels and recent apps with five and six results. Test a stale result after changing the query. Confirm the message-source dropdown still opens its menu.
- [ ] Reduce the source lines for **packages/ChatListUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-40"></a>

## 40. Release display sleep assertions with the player or call

Video playback and both call surfaces each manage a display activity token.

**Files** [`packages/GalleryUI/Sources/GalleryUI/SVideoController.swift`](../packages/GalleryUI/Sources/GalleryUI/SVideoController.swift), [`packages/PrivateCallScreen/Sources/PeerCallScreen.swift`](../packages/PrivateCallScreen/Sources/PeerCallScreen.swift), [`packages/GroupCallScreenUI/Sources/GroupCallScreenUI/GroupCallLoomSession.swift`](../packages/GroupCallScreenUI/Sources/GroupCallScreenUI/GroupCallLoomSession.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for a cancellable display-awake request. Pair each successful acquisition with one release in PlatformMac. Keep pause and call lifecycle decisions in their callers.
- [ ] Use a recording provider to test duplicate starts, pause and resume, ending during playback and disposal. Two clients must release independently.
- [ ] Reduce `ProcessInfo.processInfo.` references in these callers from 9 to 0. Lower the Swift line count for **packages/GalleryUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-41"></a>

## 41. Observe system appearance through the installed provider

The status icon refresh subscribes to a platform notification in the app.

**Files** [`Telegram-Mac/app/ApplicationServices.swift`](../Telegram-Mac/app/ApplicationServices.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for the existing appearance observation. Retain and cancel its token, preserve delayed icon refresh and keep the window-specific appearance callback.
- [ ] Simulate a light to dark switch and disposal before another change. Assert one refresh per change and no callback after teardown. Check the pre-10.14 path.
- [ ] Reduce `DistributedNotificationCenter.default()` references in these callers from 1 to 0. Lower the Swift line count for `Telegram-Mac` in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-42"></a>

## 42. Give menu bar items a platform lifetime

Toggling the menu bar preference creates and removes a system item directly.

**Files** [`Telegram-Mac/account/SharedAccountContext.swift`](../Telegram-Mac/account/SharedAccountContext.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for an optional status item handle with idempotent removal. Keep icon and menu attachment at the Mac boundary. Leave account switching unchanged.
- [ ] Record creation and removal for on, on, off, off and teardown while shown. Verify an unsupported provider returns no item and existing menu commands still work.
- [ ] Reduce `NSStatusBar.system` references in these callers from 2 to 0. Lower the Swift line count for `Telegram-Mac` in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-43"></a>

## 43. Resolve call window hit tests through the platform

**Folded into [task 175](#task-175)** · [#845](https://github.com/TelegramMessenger/telegram-macos/issues/845)

Call transitions and picture in picture query the top window at a screen point.

**Files** [`packages/CallVideoLayer/Sources/CallWindowTransition.swift`](../packages/CallVideoLayer/Sources/CallWindowTransition.swift), [`packages/PrivateCallScreen/Sources/PeerCallScreen.swift`](../packages/PrivateCallScreen/Sources/PeerCallScreen.swift), [`packages/GalleryUI/Sources/GalleryUI/PIPVideoWindow.swift`](../packages/GalleryUI/Sources/GalleryUI/PIPVideoWindow.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for a point query that reports a matching local window identity or no match. Preserve the transition visibility check and the PiP hover gate.
- [ ] Test an overlapping window, a foreign hit, a hidden target and a second display with a negative origin. No hit must leave the pointer outside.
- [ ] Reduce `NSWindow.windowNumber(` references in these callers from 3 to 0. Lower the Swift line count for **packages/CallVideoLayer:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-44"></a>

## 44. Read the live system accent as portable channels

The live palette reads the desktop accent while resolving several semantic roles.

**Files** [`packages/ColorPalette/Sources/ColorPalette/LiveSystemPalette.swift`](../packages/ColorPalette/Sources/ColorPalette/LiveSystemPalette.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift), [`packages/ColorPalette/Package.swift`](../packages/ColorPalette/Package.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for a current device RGB accent with alpha and a headless fallback. Leave role selection and darkening in the palette. Respect the 10.14 availability boundary.
- [ ] Inject two accents in sequence. Check the link, selected text and cached contrasting foreground against current output, including fallback.
- [ ] Reduce `NSColor.controlAccentColor` references in these callers from 1 to 0. Lower the Swift line count for **packages/ColorPalette:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-45"></a>

## 45. Observe visibility for neural effects without AppKit

**Folded into [task 173](#task-173)** · [#843](https://github.com/TelegramMessenger/telegram-macos/issues/843)

The effect watcher owns a window reference and a notification token solely for visibility.

**Files** [`packages/NeuralActivityViews/Sources/NeuralActivityViews/ChatNeuralWindowWatch.swift`](../packages/NeuralActivityViews/Sources/NeuralActivityViews/ChatNeuralWindowWatch.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for a visibility read and observation keyed by the existing platform window. Reduce `appkit-import` in `tools/lint-native-ui --all` from 1 to 0 in this watcher and release the old token on rebinding.
- [ ] Use fake windows to test no window, repeat attachment, occlusion, replacement and teardown. A late event from the previous window must have no effect.
- [ ] Reduce `NSWindow` references in these callers from 4 to 0. Lower the Swift line count for **packages/NeuralActivityViews:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-46"></a>

## 46. Suspend HTML previews when their window is covered

**Folded into [task 173](#task-173)** · [#843](https://github.com/TelegramMessenger/telegram-macos/issues/843)

The interactive and passive previews subscribe separately to the same native event.

**Files** [`packages/HTMLBubbles/Sources/HTMLBubbles/HTMLInteractiveBubble.swift`](../packages/HTMLBubbles/Sources/HTMLBubbles/HTMLInteractiveBubble.swift), [`packages/HTMLBubbles/Sources/HTMLBubbles/HTMLPassivePreview.swift`](../packages/HTMLBubbles/Sources/HTMLBubbles/HTMLPassivePreview.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for per-window visibility observation. Reuse a shared observation when available. Keep rendering, document content and navigation unchanged.
- [ ] Replay hide, show, move to a new window and detach in both hosts. Assert updates resume once and detached previews stay idle.
- [ ] Reduce `NSWindow.didChangeOcclusionStateNotification` references in these callers from 2 to 0. Lower the Swift line count for **packages/HTMLBubbles:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-47"></a>

## 47. Route News feed focus changes through a cancellable observation

**Folded into [task 173](#task-173)** · [#843](https://github.com/TelegramMessenger/telegram-macos/issues/843)

News combines focus and occlusion events to decide when the feed is visible.

**Files** [`packages/NewsUI/Sources/NewsUI/NewsFeedModel.swift`](../packages/NewsUI/Sources/NewsUI/NewsFeedModel.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for focus and visibility facts for the owning window. Keep application notifications distinct and let the feed retain the platform token.
- [ ] Test key loss while visible, occlusion while key, recovery and disposal. Verify the same read tracking decisions and no duplicate work.
- [ ] Reduce `NSWindow.did` references in these callers from 3 to 0. Lower the Swift line count for **packages/NewsUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-48"></a>

## 48. Drive history decode demand from platform visibility

**Folded into [task 173](#task-173)** · [#843](https://github.com/TelegramMessenger/telegram-macos/issues/843)

The history image demand observer registers native window notifications for minimization, occlusion and close.

**Files** [`packages/ChatUI/Sources/ChatUI/ChatController+HistoryQueries.swift`](../packages/ChatUI/Sources/ChatUI/ChatController+HistoryQueries.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for a window-state observation covering all four transitions. Keep image requests, cache policy and decoding untouched.
- [ ] Replay minimize, restore behind another window, reveal and close. Assert demand changes only when visibility changes and no observer survives close.
- [ ] Reduce `NSWindow.` references in these callers from 4 to 0. Lower the Swift line count for **packages/ChatUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-49"></a>

## 49. Bind Instant Page GIF focus through the platform

**Folded into [task 173](#task-173)** · [#843](https://github.com/TelegramMessenger/telegram-macos/issues/843)

An embedded GIF listens for the containing window gaining and losing focus.

**Files** [`packages/InstantPageUI/Sources/InstantPageUI/InstantPageGifLayer.swift`](../packages/InstantPageUI/Sources/InstantPageUI/InstantPageGifLayer.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for a scoped key-state observation. Cancel it on detach and preserve the existing playback eligibility checks.
- [ ] Exercise key, resign, reattach and repeated detach with a fake source. No old window may restart playback.
- [ ] Reduce `NSWindow.did` references in these callers from 2 to 0. Lower the Swift line count for **packages/InstantPageUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-50"></a>

## 50. Select an assistant presentation window without global lookups

**Folded into [task 175](#task-175)** · [#845](https://github.com/TelegramMessenger/telegram-macos/issues/845)

Two assistant actions select a presentation window independently.

**Files** [`packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for a key-window identity with the existing context window fallback. Keep forwarding and chat selection unchanged.
- [ ] Test a local key window, no key window and an unrelated panel. Verify the expected presentation target for each action and one presentation per request.
- [ ] Reduce `NSApp.keyWindow` references in these callers from 2 to 0. Lower the Swift line count for **packages/AIAssistantUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-51"></a>

## 51. Check for competing gallery windows through the platform

**Folded into [task 171](#task-171)** · [#840](https://github.com/TelegramMessenger/telegram-macos/issues/840)

Gallery checks for a visible key-capable window at screen-saver level.

**Files** [`packages/GalleryUI/Sources/GalleryUI/GalleryViewer.swift`](../packages/GalleryUI/Sources/GalleryUI/GalleryViewer.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for a competing-window query excluding the current gallery. Keep native level comparisons in PlatformMac and preserve the existing winner order.
- [ ] Test own window only, hidden and non-key candidates, two eligible windows and a headless provider. Verify keyboard routing stays with the correct window.
- [ ] Reduce `NSApp.windows` references in these callers from 1 to 0. Lower the Swift line count for **packages/GalleryUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-52"></a>

## 52. Pause story playback for platform menus

**Folded into [task 175](#task-175)** · [#845](https://github.com/TelegramMessenger/telegram-macos/issues/845)

Story playback polls open windows as well as the Loom menu presenter.

**Files** [`packages/StoriesUI/Sources/StoriesUI/StoryViewerSurface.swift`](../packages/StoriesUI/Sources/StoriesUI/StoryViewerSurface.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.application` for the presence of the window named `reactions`. Keep the existing volume exception and Loom menu check. Avoid retaining menu windows.
- [ ] Test no menu, a volume menu, a reactions window and dismissal while another pause reason remains. Verify resume happens only after all blockers clear.
- [ ] Reduce `NSApp.windows` references in these callers from 1 to 0. Lower the Swift line count for **packages/StoriesUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-53"></a>

## 53. Create menu triggers at the Loom input boundary

**Folded into [task 174](#task-174)** · [#844](https://github.com/TelegramMessenger/telegram-macos/issues/844)

The screen menu extension manufactures two presses when a live event is unavailable.

**Files** [`packages/InputDataUI/Sources/InputDataUI/LoomScreenController+Menu.swift`](../packages/InputDataUI/Sources/InputDataUI/LoomScreenController+Menu.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacInput.swift`](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.input` for the shared pointer event factory. Reuse or add the AppKit-free request and headless implementation. Pass window identity, local point, phase, timestamp and modifiers. Keep native event conversion at the presenter.
- [ ] Test a keyboard invocation, an anchor near an edge, an existing event and failure to create a trigger. Verify a single menu at the expected point.
- [ ] Reduce `NSEvent.mouseEvent(` references in these callers from 2 to 0. Lower the Swift line count for **packages/InputDataUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-54"></a>

## 54. Anchor composer actions using platform input

**Folded into [task 174](#task-174)** · [#844](https://github.com/TelegramMessenger/telegram-macos/issues/844)

The send menu and composer each synthesize a click.

**Files** [`packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputSendModel.swift`](../packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputSendModel.swift), [`packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputView.swift`](../packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputView.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacInput.swift`](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.input` for the shared pointer event factory. Reuse or add the AppKit-free request and headless implementation. Preserve the send button right press and the centered left press with the original window coordinates.
- [ ] Record both requests, a live pointer invocation and a detached composer. Verify no duplicate send or menu when creation fails.
- [ ] Reduce `NSEvent.mouseEvent(` references in these callers from 2 to 0. Lower the Swift line count for **packages/ChatInputPanel:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-55"></a>

## 55. Translate chat header clicks at the platform edge

**Folded into [task 174](#task-174)** · [#844](https://github.com/TelegramMessenger/telegram-macos/issues/844)

Header bubbles and panels construct left-button events for actions.

**Files** [`packages/ChatHeaderPanels/Sources/ChatHeaderPanels/ChatHeaderBubblesView.swift`](../packages/ChatHeaderPanels/Sources/ChatHeaderPanels/ChatHeaderBubblesView.swift), [`packages/ChatHeaderPanels/Sources/ChatHeaderPanels/ChatHeaderLoomPanels.swift`](../packages/ChatHeaderPanels/Sources/ChatHeaderPanels/ChatHeaderLoomPanels.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacInput.swift`](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.input` for the shared pointer event factory. Reuse or add the AppKit-free request and headless implementation. Keep the bubble anchor and the panel pointer position separate. Forward the existing click count and modifier policy.
- [ ] Record requests at two backing scales, with an absent window and with a supplied event. Assert unchanged points and at most one action.
- [ ] Reduce `NSEvent.mouseEvent(` references in these callers from 2 to 0. Lower the Swift line count for **packages/ChatHeaderPanels:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-56"></a>

## 56. Use platform context clicks for drawn and hosted chat rows

**Folded into [task 174](#task-174)** · [#844](https://github.com/TelegramMessenger/telegram-macos/issues/844)

Three context menu paths synthesize right clicks in row code.

**Files** [`packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnRowNative.swift`](../packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnRowNative.swift), [`packages/HostedRows/Sources/HostedRows/HostedRowView.swift`](../packages/HostedRows/Sources/HostedRows/HostedRowView.swift), [`packages/ChatUI/Sources/ChatUI/ChatMessagePreview.swift`](../packages/ChatUI/Sources/ChatUI/ChatMessagePreview.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacInput.swift`](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.input` for the shared pointer event factory. Reuse or add the AppKit-free request and headless implementation. Supply window-local anchor points and keep the current nil-event fallback in each presenter. Leave row layout untouched.
- [ ] Replay a keyboard menu on a scrolled row, a preview and a detached row. Verify the correct message, button and anchor without posting a global event.
- [ ] Reduce `NSEvent.mouseEvent(` references in these callers from 3 to 0. Lower the Swift line count for **packages/ChatDrawnRows:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-57"></a>

## 57. Request editor and attachment menu presses through platform input

**Folded into [task 174](#task-174)** · [#844](https://github.com/TelegramMessenger/telegram-macos/issues/844)

Editor selection, attachment preview and cutout menus each construct a native press.

**Files** [`packages/ChatUI/Sources/ChatUI/RichTextEditorSession.swift`](../packages/ChatUI/Sources/ChatUI/RichTextEditorSession.swift), [`packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderSession.swift`](../packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderSession.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCutoutLoomController.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCutoutLoomController.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacInput.swift`](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.input` for the shared pointer event factory. Reuse or add the AppKit-free request and headless implementation. Preserve the local anchor and live-event precedence. Do not change selection or attachment processing.
- [ ] Check converted coordinates, an empty cutout menu, keyboard invocation and missing window. Each eligible menu opens once.
- [ ] Reduce `NSEvent.mouseEvent(` references in these callers from 3 to 0. Lower the Swift line count for **packages/ChatUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-58"></a>

## 58. Route list and search menu anchors through platform input

**Folded into [task 174](#task-174)** · [#844](https://github.com/TelegramMessenger/telegram-macos/issues/844)

The peer list uses a centered press while the search menu uses the current pointer.

**Files** [`packages/ChatListUI/Sources/ChatListUI/PeerListContainerView.swift`](../packages/ChatListUI/Sources/ChatListUI/PeerListContainerView.swift), [`packages/ChatListUI/Sources/ChatListUI/SearchController.swift`](../packages/ChatListUI/Sources/ChatListUI/SearchController.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacInput.swift`](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift)

**Acceptance criteria**

- [ ] Use `Platform.current.input` for the shared pointer event factory. Reuse or add the AppKit-free request and headless implementation. Preserve the left and right buttons and their distinct coordinates. Leave result ranking and expansion untouched.
- [ ] Test both buttons at nonzero origins, a keyboard action and removal of the window. Assert no trigger is posted twice.
- [ ] Reduce `NSEvent.mouseEvent(` references in these callers from 2 to 0. Lower the Swift line count for **packages/ChatListUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep `tools/lint-platform --ci` at 0.

<a id="task-59"></a>

## 59. Deliver the About feature kind as a screen argument

The presentation helper constructs a state dictionary and decodes boolean and URL results in one closure.

**Files** [`packages/FeatureScreensUI/Sources/FeatureScreensUI/AboutFeatureUI/AboutFeatureModals.swift`](../packages/FeatureScreensUI/Sources/FeatureScreensUI/AboutFeatureUI/AboutFeatureModals.swift), [`packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom/about.feature.loom`](../packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom/about.feature.loom)

**Acceptance criteria**

- [ ] Use the existing registered presentation and result mechanism for the kind and actions. Delete the local `LoomScreens.make(` call. Preserve the analytics scope and existing link effect. Leave factory signatures alone.
- [ ] Test the default introduction, sharing confirmation, dismissed sheet and a handled link. Only confirmation should run the toggle once.
- [ ] Lower the Swift line count for **packages/FeatureScreensUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-60"></a>

## 60. Compose the profile navigation fade in the page document

The initial screen state retains a merged edge record and the update path inserts a background fallback in Swift.

**Files** [`packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoLoomPage.swift`](../packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoLoomPage.swift), [`packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.page.loom`](../packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.page.loom)

**Acceptance criteria**

- [ ] Give the document separate raw edge and background facts. Resolve the fallback once in `navigationFade` for initial attachment and updates. Delete the Swift record merge. Leave navigation hooks and identity motion unchanged.
- [ ] Test no edge, explicit color, background fallback, missing backdrop and reattachment after a theme change. Check the capture bounds and fade alpha.
- [ ] Lower the Swift line count for **packages/PeerInfoUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-61"></a>

## 61. Choose the main tab unread source in Loom

The tab record chooses between a global count and a menu count and adds a second flag describing the choice.

**Files** [`packages/ChatListUI/Sources/ChatListUI/MainTabBarChrome.swift`](../packages/ChatListUI/Sources/ChatListUI/MainTabBarChrome.swift), [`packages/ChatListUI/Sources/ChatListUI/Loom/main.tabbar.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/main.tabbar.loom), [`packages/ChatListUI/Sources/ChatListUI/Loom/main.tabbar.test.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/main.tabbar.test.loom)

**Acceptance criteria**

- [ ] Pass nullable global and menu counts. Derive the effective count and badge kind in the tab bar document. Delete the Swift fallback and flag. Preserve lazy count subscriptions.
- [ ] Test explicit zero over a nonzero menu count, absent global count, both missing and a large count. Verify the spoken count and selected tab.
- [ ] Lower the Swift line count for **packages/ChatListUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-62"></a>

## 62. Derive sidebar folder selection from one ID

The sidebar builds a selected flag for every folder before publishing its rows.

**Files** [`packages/FeatureScreensUI/Sources/FeatureScreensUI/SidebarUI/LeftSidebar.swift`](../packages/FeatureScreensUI/Sources/FeatureScreensUI/SidebarUI/LeftSidebar.swift), [`packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom/sidebar.folders.loom`](../packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom/sidebar.folders.loom)

**Acceptance criteria**

- [ ] Pass the selected ID once. Resolve selected styling, the active frame and drop appearance in Loom using stable row IDs. Remove selection comparisons from `sidebarFolderRow`.
- [ ] Test All Chats, reorder while selected, a removed selection and a shared folder. Keep keyboard focus and the target reported for drops consistent.
- [ ] Lower the Swift line count for **packages/FeatureScreensUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-63"></a>

## 63. Own the gallery controls phase in Loom

**Folded into [task 171](#task-171)** · [#840](https://github.com/TelegramMessenger/telegram-macos/issues/840)

The controls snapshot duplicates document defaults and writes phase strings on animated entry and exit.

**Files** [`packages/GalleryUI/Sources/GalleryUI/GalleryControls.swift`](../packages/GalleryUI/Sources/GalleryUI/GalleryControls.swift), [`packages/GalleryUI/Sources/GalleryUI/GalleryViewer.swift`](../packages/GalleryUI/Sources/GalleryUI/GalleryViewer.swift), [`packages/GalleryUI/Sources/GalleryUI/Loom/gallery.controls.loom`](../packages/GalleryUI/Sources/GalleryUI/Loom/gallery.controls.loom)

**Acceptance criteria**

- [ ] Deliver initial visibility and show or hide events. Own hidden, entering and exiting state in Loom. Remove the mirrored phase field and duplicate defaults while retaining raw updates before attachment.
- [ ] Replay initial hidden and visible presentation, idle timeout, hover, rapid reopen and reduced motion. A stale timeout must not hide the reopened controls.
- [ ] Lower the Swift line count for **packages/GalleryUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-64"></a>

## 64. Choose when gallery playback advances the Loom clock

**Folded into [task 171](#task-171)** · [#840](https://github.com/TelegramMessenger/telegram-macos/issues/840)

The status adapter compares the previous seek and timestamp to decide whether to reuse the displayed clock.

**Files** [`packages/GalleryUI/Sources/GalleryUI/GalleryVideoPlayback.swift`](../packages/GalleryUI/Sources/GalleryUI/GalleryVideoPlayback.swift), [`packages/GalleryUI/Sources/GalleryUI/Loom/gallery.video.loom`](../packages/GalleryUI/Sources/GalleryUI/Loom/gallery.video.loom)

**Acceptance criteria**

- [ ] Publish raw player facts and let the document decide when to restart, freeze or retain the clock. Delete the Swift animated predicate and playback fallback. Keep media playback and caption restoration in Swift.
- [ ] Use a manual clock for repeated samples, backward seek, paused buffering, playback buffering and zero duration. Assert the scrubber position and that a seek updates immediately.
- [ ] Lower the Swift line count for **packages/GalleryUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-65"></a>

## 65. Format read receipt times in the menu document

Two read menu paths call `stringForRelativeTimestamp` and compare local day numbers.

**Files** [`packages/ChatUI/Sources/ChatUI/MessageReadMenuItem.swift`](../packages/ChatUI/Sources/ChatUI/MessageReadMenuItem.swift), [`packages/ChatUI/Sources/ChatUI/Loom/chat.read.menu.loom`](../packages/ChatUI/Sources/ChatUI/Loom/chat.read.menu.loom)

**Acceptance criteria**

- [ ] Give both paths one Loom formatter with a timestamp, reference time and locale. Replace the Swift helper and its calendar conversion. Preserve the full date for older receipts.
- [ ] Fix the time zone and test same day, midnight, a year boundary and identical day numbers in different years. Compare 12 and 24 hour output and the no-receipt state.
- [ ] Lower the Swift line count for **packages/ChatUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-66"></a>

## 66. Resolve the poll footer action label in Loom

The compact card requests a localized action from `actionButtonText` before footer layout.

**Files** [`packages/ChatUI/Sources/ChatUI/ChatPollActions.swift`](../packages/ChatUI/Sources/ChatUI/ChatPollActions.swift), [`packages/ChatUI/Sources/ChatUI/ChatCompactPollCard.swift`](../packages/ChatUI/Sources/ChatUI/ChatCompactPollCard.swift), [`packages/ChatUI/Sources/ChatUI/Loom/chat.history.poll.footer-presentation.loom`](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.poll.footer-presentation.loom)

**Acceptance criteria**

- [ ] Send closed, multiple, selected, bot quiz, publicity and count facts to the document. Derive the nullable label before measurement and remove the Swift formatter. Keep voting effects unchanged.
- [ ] Test anonymous and public results, zero and plural votes, a bot quiz and a multiple-choice poll before and after selection. Verify absent actions reserve no space.
- [ ] Lower the Swift line count for **packages/ChatUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-67"></a>

## 67. Let the poll notice choose country or subscriber copy

The formatter and its Swift caller both decide whether a restriction applies and whether the peer name is useful.

**Files** [`packages/ChatUI/Sources/ChatUI/ChatMessageMenuItems.swift`](../packages/ChatUI/Sources/ChatUI/ChatMessageMenuItems.swift), [`packages/ChatUI/Sources/ChatUI/ChatController+PollsActions.swift`](../packages/ChatUI/Sources/ChatUI/ChatController+PollsActions.swift), [`packages/ChatUI/Sources/ChatUI/Loom/chat.poll.restriction.loom`](../packages/ChatUI/Sources/ChatUI/Loom/chat.poll.restriction.loom)

**Acceptance criteria**

- [ ] Pass the subscriber flag, optional peer name and localized region values directly. Keep region lookup at the locale boundary. Delete the Swift presentation branches in `pollVoteRestrictionText`.
- [ ] Test no restriction, one and three countries, unknown region code, subscriber-only without a peer and both flags together. Keep eligibility checks and vote requests unchanged.
- [ ] Lower the Swift line count for **packages/ChatUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-68"></a>

## 68. Localize composer transcription failures in a Loom notice

The composer asks a Swift adapter to turn a transcription error into display text.

**Files** [`packages/ChatUI/Sources/ChatUI/ChatAudioFileTranscription.swift`](../packages/ChatUI/Sources/ChatUI/ChatAudioFileTranscription.swift), [`packages/ChatUI/Sources/ChatUI/ChatInputPanelAdapters.swift`](../packages/ChatUI/Sources/ChatUI/ChatInputPanelAdapters.swift), [`packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputPanelProtocols.swift`](../packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputPanelProtocols.swift), [`packages/ChatInputPanel/Sources/ChatInputPanel/ChatVoiceTranscription.swift`](../packages/ChatInputPanel/Sources/ChatInputPanel/ChatVoiceTranscription.swift). Create `packages/ChatUI/Sources/ChatUI/Loom/chat.transcription.error.loom`

**Acceptance criteria**

- [ ] Deliver raw error cases and seconds to a Loom notice in ChatUI. Delete `audioFileTranscriptionErrorText` and the description forwarding method. Retain recording, limits and request handling.
- [ ] Cover every error case, a singular and plural delay and disposal during a request. Verify one localized notice on failure and none on success.
- [ ] Lower the Swift line count for **packages/ChatUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-69"></a>

## 69. Format channel row counts in the profile document

Three channel rows call `peerInfoCountText` before constructing a disclosure row.

**Files** [`packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoEntries.swift`](../packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoEntries.swift), [`packages/PeerInfoUI/Sources/PeerInfoUI/ChannelInfoEntries.swift`](../packages/PeerInfoUI/Sources/PeerInfoUI/ChannelInfoEntries.swift), [`packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.rows.loom`](../packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.rows.loom)

**Acceptance criteria**

- [ ] Send optional counts for subscribers, administrators and removed users. Resolve positive text and empty context in one document helper. Remove the Swift formatter.
- [ ] Test missing, zero, negative and positive counts. Verify row spacing, disclosure actions and accessible values remain correct.
- [ ] Lower the Swift line count for **packages/PeerInfoUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-70"></a>

## 70. Build personal channel status keys in profile rows

The image provider assembles a presentation key with a fixed size and tint for personal channels.

**Files** [`packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoLoomRowsImages.swift`](../packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoLoomRowsImages.swift), [`packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoLoomRowsRecords.swift`](../packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoLoomRowsRecords.swift), [`packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.rows.loom`](../packages/PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.rows.loom)

**Acceptance criteria**

- [ ] Send the peer ID as a lossless string and compose the status resource in the row component. Delete `personalChannelStatus` and keep the existing resource provider.
- [ ] Check absent status, an ID above 2^53, a different channel after row reuse and both themes. Verify the loaded key and accent.
- [ ] Lower the Swift line count for **packages/PeerInfoUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-71"></a>

## 71. Format chat list timestamps in the row document

Both row paths ask the Swift date cache to select a date or minute label.

**Files** [`packages/ChatListUI/Sources/ChatListUI/ChatListLoomRowsCache.swift`](../packages/ChatListUI/Sources/ChatListUI/ChatListLoomRowsCache.swift), [`packages/ChatListUI/Sources/ChatListUI/ChatListRowRecords.swift`](../packages/ChatListUI/Sources/ChatListUI/ChatListRowRecords.swift), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.row-fields.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.row-fields.loom)

**Acceptance criteria**

- [ ] Supply raw row timestamps and a shared reference day. Use the same Loom date rule in both paths and remove the local `format` helper. Preserve bounded reuse and keep formatter creation off the paint path.
- [ ] Test just before and at midnight, a change of locale, an invalid time and two updates in one minute. Compare live and cached row labels and widths.
- [ ] Lower the Swift line count for **packages/ChatListUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-72"></a>

## 72. Format shared media section dates in Loom

The section title cache formats dates in Swift independently of file and voice subtitles.

**Files** [`packages/PeerMediaUI/Sources/PeerMediaUI/PeerMediaHistorySupport.swift`](../packages/PeerMediaUI/Sources/PeerMediaUI/PeerMediaHistorySupport.swift), [`packages/PeerMediaUI/Sources/PeerMediaUI/PeerMediaListPresentation.swift`](../packages/PeerMediaUI/Sources/PeerMediaUI/PeerMediaListPresentation.swift), [`packages/PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list.loom`](../packages/PeerMediaUI/Sources/PeerMediaUI/Loom/peermedia.list.loom)

**Acceptance criteria**

- [ ] Supply the section timestamp and let the list localize the header before measurement. Delete the date title cache. Leave item metadata and icon loading to tasks 31 and 32.
- [ ] Test the first and last day of a month, the same month in different years and a locale change. Check sticky header labels and stable section IDs.
- [ ] Lower the Swift line count for **packages/PeerMediaUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-73"></a>

## 73. Trim assistant composer context titles in Loom

The composer shortens attached and current chat names with `shortPlaceholderTitle` before localizing the prompt.

**Files** [`packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift). Create `packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.composer.placeholder.loom`

**Acceptance criteria**

- [ ] Pass the existing title and attachment facts to a document formatter. Select the prompt and truncate by grapheme there. Delete the Swift shortening helper. Leave the native text input slot alone.
- [ ] Test empty, 31, 32 and 33 characters, whitespace at the cut and a family emoji. Verify the attachment prompt wins and no grapheme splits.
- [ ] Lower the Swift line count for **packages/AIAssistantUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-74"></a>

## 74. Pass raw restriction expiry to the channel event log

The local `memberText` helper resolves an optional expiry string before invoking the event log document.

**Files** [`packages/FeatureScreensUI/Sources/FeatureScreensUI/ChannelAdminUI/ChannelEventLogItem.swift`](../packages/FeatureScreensUI/Sources/FeatureScreensUI/ChannelAdminUI/ChannelEventLogItem.swift), [`packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom/channel.eventlog.message.loom`](../packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom/channel.eventlog.message.loom)

**Acceptance criteria**

- [ ] Send raw expiry seconds. Choose indefinite versus dated wording and localized time in the document. Delete the Swift formatting and preserve the linked member and rank. Limit changes to display.
- [ ] Test absent rights, zero, maximum Int32, a finite date and an unchanged rank. Verify the linked range in a long translated sentence.
- [ ] Lower the Swift line count for **packages/FeatureScreensUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-75"></a>

## 75. Derive the Settings status image revision from raw facts

The header and account rows build cache revisions using a debug representation of emoji status.

**Files** [`packages/SettingsUI/Sources/SettingsUI/SettingsSidebar.swift`](../packages/SettingsUI/Sources/SettingsUI/SettingsSidebar.swift), [`packages/SettingsUI/Sources/SettingsUI/Loom/settings.root.loom`](../packages/SettingsUI/Sources/SettingsUI/Loom/settings.root.loom)

**Acceptance criteria**

- [ ] Pass stable status identifiers and flags. Compose the revision in `statusImage` and remove `statusRevision` in Swift. Keep the existing key lookup and mark measurement.
- [ ] Test equal input, emoji replacement and expiry, verified and premium changes, and two accounts with similar peer IDs. Check that only affected marks refresh.
- [ ] Lower the Swift line count for **packages/SettingsUI:sources** in `python3 -B tools/lint-swift-size --json`.

<a id="task-76"></a>

## 76. Filter eligible community destinations in the share document

The community subscription lowercases the query and filters cached peers every time it delivers a result.

**Files** [`TelegramShare/ShareExtensionLoomLibrary.swift`](../TelegramShare/ShareExtensionLoomLibrary.swift), [`TelegramShare/Loom/share.extension.loom`](../TelegramShare/Loom/share.extension.loom)

**Acceptance criteria**

- [ ] Publish only the already eligible child records. Apply the display-title query in Loom and delete the filter from `subscribeCommunityChats`. Keep the full eligible child ID set for selection. Leave dividers to task 23.
- [ ] Test empty, mixed case, no match and cleared queries against fresh and cached results. Ensure excluded peers never reach the document and selected children survive filtering.
- [ ] Lower the nonblank line count of `ShareExtensionLoomLibrary.swift` in `python3 -B tools/lint-libraries --json` from its PR base (1,030 at census). Keep every banned-pattern count flat or lower.

<a id="task-77"></a>

## 77. Match forum destinations by their displayed title in Loom

The forum subscription computes the title twice, once for search and once for display.

**Files** [`TelegramShare/ShareExtensionLoomLibrary.swift`](../TelegramShare/ShareExtensionLoomLibrary.swift), [`TelegramShare/Loom/share.extension.loom`](../TelegramShare/Loom/share.extension.loom)

**Acceptance criteria**

- [ ] Pass only eligible topic titles and fallback peer titles. Resolve the displayed string once in Loom and use it for matching. Delete the Swift query filter in `subscribeForumTopics`. Leave icon creation and section rows unchanged.
- [ ] Test the General topic, empty title, missing thread data, monoforum fallback and clearing a filter. Verify the selected thread ID and row order.
- [ ] Lower the nonblank line count of `ShareExtensionLoomLibrary.swift` in `python3 -B tools/lint-libraries --json` from its PR base (1,030 at census). Keep every banned-pattern count flat or lower.

<a id="task-78"></a>

## 78. Clip the Dictator artwork in its Loom component

The icon loader creates a rounded image for an 80-point picture.

**Files** [`packages/AIAssistantUI/Sources/AIAssistantUI/DictatorController.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/DictatorController.swift), [`packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.dictator.loom`](../packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.dictator.loom)

**Acceptance criteria**

- [ ] Provide the installed or bundled artwork directly. Apply the existing 22.5% corner ratio inside a shared picture component. Delete the Bezier clip and composed image cache entries.
- [ ] Compare installed and fallback icons at both scales in day and night. Check transparent corners, orientation and the existing artwork ID.
- [ ] Reduce `cg-drawing` in `DictatorController.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-79"></a>

## 79. Draw the assistant overflow count in Loom

The overflow droplet rasterizes a circle and a Core Text count into a 64-pixel bitmap.

**Files** [`packages/AIAssistantUI/Sources/AIAssistantUI/AIDuckChatBubbleLayer.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIDuckChatBubbleLayer.swift), [`packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.floating.bubble.loom`](../packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.floating.bubble.loom)

**Acceptance criteria**

- [ ] Generate the count texture from a reusable Loom badge with the existing filtered color. Keep the overflow ID, physics and animation timing intact. Delete the Swift bitmap construction.
- [ ] Compare counts 0, 1, 9, 10 and 99 in both themes. Check optical centering and ensure a reused droplet never shows the previous count.
- [ ] Reduce `cg-drawing` in `AIDuckChatBubbleLayer.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-80"></a>

## 80. Compose the automatic chat indicator in the header

The Recent Chats action draws an A over a symbol and clears a ring around it.

**Files** [`packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChats.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChats.swift), [`packages/ChatUI/Sources/ChatUI/Loom/chat.header.actions.loom`](../packages/ChatUI/Sources/ChatUI/Loom/chat.header.actions.loom)

**Acceptance criteria**

- [ ] Supply the automatic mode flag and base symbol separately. Use a shared header action component for the badge and cutout. Remove the composite image closure in `chatsIcon`.
- [ ] Snapshot both modes against light and dark backgrounds at 1× and 2×. Verify the accessibility label and menu anchor are unchanged.
- [ ] Reduce `cg-drawing` in `AIAssistantChats.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-81"></a>

## 81. Use Loom text for the agent avatar emoji

The agent avatar image draws emoji through its own Core Text sizing and fallback path.

**Files** [`packages/AIAssistantUI/Sources/AIAssistantUI/AIAgentAvatarArtwork.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIAgentAvatarArtwork.swift), [`packages/AIAssistantUI/Sources/AIAssistantUI/AIAgentAvatarLoomImages.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIAgentAvatarLoomImages.swift), [`packages/AIAssistantUI/Sources/AIAssistantUI/AIAgentPeers.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIAgentPeers.swift), [`packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.agent.profile.loom`](../packages/AIAssistantUI/Sources/AIAssistantUI/Loom/ai.agent.profile.loom)

**Acceptance criteria**

- [ ] Replace only `drawEmoji` with a shared Loom emoji component for both preview and generated artwork. Preserve the shape and palette rendering and the no-emoji sticker path.
- [ ] Compare a family emoji, a flag, missing glyph, empty text and flipped output at two sizes. Verify exported artwork and preview have the same baseline.
- [ ] Reduce `cg-drawing` in `AIAgentAvatarArtwork.swift` from 3 to 2 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-82"></a>

## 82. Share the avatar constructor gradient with still rendering

The avatar preview and the composite image path use separate background drawing rules.

**Files** [`packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarPatternLoomImages.swift`](../packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarPatternLoomImages.swift), [`packages/AvatarEditorUI/Sources/AvatarEditorUI/MediaObjectToAvatar.swift`](../packages/AvatarEditorUI/Sources/AvatarEditorUI/MediaObjectToAvatar.swift), [`packages/AvatarEditorUI/Sources/AvatarEditorUI/Loom/avatar.constructor.loom`](../packages/AvatarEditorUI/Sources/AvatarEditorUI/Loom/avatar.constructor.loom)

**Acceptance criteria**

- [ ] Use one gradient description and shared Loom component for both. Delete `drawAvatarGradientBackground`. Keep frame selection and video encoding outside this change.
- [ ] Compare the current solid and multicolor options, reversed stops and a zoomed foreground at two sizes. Check gradient direction in the exported still.
- [ ] Reduce `cg-drawing` in `AvatarPatternLoomImages.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-83"></a>

## 83. Tint webpage patterns in the message component

The pattern loader allocates a second bitmap to multiply a prepared image by a color.

**Files** [`packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnWebpageMedia.swift`](../packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnWebpageMedia.swift), [`packages/ChatUI/Sources/ChatUI/Loom/chat.history.drawn.webpage.loom`](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.drawn.webpage.loom)

**Acceptance criteria**

- [ ] Pass the pattern image and color to the shared component. Apply the equivalent blend there and delete `multiply`. Preserve opacity, the request key and valid image bounds.
- [ ] Compare translucent edges, dark and light tints, missing image and recoloring the same image. Verify reuse cannot deliver a stale pattern.
- [ ] Reduce `cg-drawing` in `ChatLoomDrawnWebpageMedia.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-84"></a>

## 84. Draw the quote fold arrow in the text decoration component

The host text painter constructs a separate arrow for folded block quotes.

**Files** [`packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnHostText.swift`](../packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnHostText.swift), [`packages/ChatUI/Sources/ChatUI/Loom/chat.history.drawn.hosttext.loom`](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.drawn.hosttext.loom)

**Acceptance criteria**

- [ ] Pass the fold state and measured bounds to a reusable Loom decoration. Remove `drawArrow` and its call without changing the glyph pass, selection or other quote drawing.
- [ ] Snapshot folded and expanded quotes, right-to-left text and a short last line. Verify arrow direction and the existing toggle target at both scales.
- [ ] Reduce `cg-drawing` in `ChatLoomDrawnHostText.swift` from 4 to 3 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-85"></a>

## 85. Share the QR studio backdrop gradient with export

The decorative background has a separate radial gradient painter used at two scales.

**Files** [`packages/QrStudioUI/Sources/QrStudioUI/QrStudioBackgroundContent.swift`](../packages/QrStudioUI/Sources/QrStudioUI/QrStudioBackgroundContent.swift), [`packages/QrStudioUI/Sources/QrStudioUI/QrStudioGiftPatternView.swift`](../packages/QrStudioUI/Sources/QrStudioUI/QrStudioGiftPatternView.swift), [`packages/QrStudioUI/Sources/QrStudioUI/QrStudioExportRenderer.swift`](../packages/QrStudioUI/Sources/QrStudioUI/QrStudioExportRenderer.swift), [`packages/QrStudioUI/Sources/QrStudioUI/Loom/qr.studio.loom`](../packages/QrStudioUI/Sources/QrStudioUI/Loom/qr.studio.loom)

**Acceptance criteria**

- [ ] Use one Loom gradient component with center, radius and two colors for the background and its export. Delete `qrStudioDrawGiftGradient`. Leave code generation and module geometry untouched.
- [ ] Compare center, edge and corner samples at preview and export scales for square and wide frames. Confirm the foreground stays pixel aligned.
- [ ] Reduce `cg-drawing` in `QrStudioBackgroundContent.swift` from 5 to 4 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-86"></a>

## 86. Clip the canvas camera inset through a shared picture component

**Folded into [task 172](#task-172)** · [#841](https://github.com/TelegramMessenger/telegram-macos/issues/841)

The entity model paints a centered circular crop before a camera inset can be placed.

**Files** [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasModel.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasModel.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.surface.loom`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.surface.loom)

**Acceptance criteria**

- [ ] Use an aspect-fill Loom picture with circular clipping for preview and export. Keep the original 1080-pixel bound, frame center and archive behavior. Delete the bitmap painter in `cameraInset`.
- [ ] Check portrait, landscape, tiny and zero-size fixtures. Compare transparency at the corners, restore after save and output at two zoom levels.
- [ ] Reduce `cg-drawing` in `EditImageCanvasModel.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-87"></a>

## 87. Render mirrored canvas reactions with a Loom mask

**Folded into [task 172](#task-172)** · [#841](https://github.com/TelegramMessenger/telegram-macos/issues/841)

The reaction entity paints its own tinted mask with a mirrored variant.

**Files** [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasReaction.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasReaction.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.surface.loom`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.surface.loom)

**Acceptance criteria**

- [ ] Describe the backing, tint and mirror flag in a shared Loom component. Reuse it for preview and exported frames. Remove the reaction draw and mask methods.
- [ ] Test both directions, transparent pixels, each style and a missing sticker frame. Check the backing flips exactly once and the emoji remains upright.
- [ ] Reduce `cg-drawing` in `EditImageCanvasReaction.swift` from 2 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-88"></a>

## 88. Lay out the weather sticker in a Loom component

**Folded into [task 172](#task-172)** · [#841](https://github.com/TelegramMessenger/telegram-macos/issues/841)

Weather entities combine a temperature line and a sticker frame in a drawing context.

**Files** [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasWeather.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasWeather.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.surface.loom`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.surface.loom)

**Acceptance criteria**

- [ ] Send temperature, unit, style and frame resource to one Loom component. Let it measure the text and place the icon for preview and export. Delete the weather drawing method.
- [ ] Snapshot negative and three-digit temperatures, both units and a missing icon. Compare baseline, bounds and rotation after reloading a draft.
- [ ] Reduce `cg-drawing` in `EditImageCanvasWeather.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-89"></a>

## 89. Draw the location sticker through the canvas document

**Folded into [task 172](#task-172)** · [#841](https://github.com/TelegramMessenger/telegram-macos/issues/841)

The location label paints a fitted badge directly into the image context.

**Files** [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasLocation.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasLocation.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.surface.loom`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.surface.loom)

**Acceptance criteria**

- [ ] Pass label and appearance facts to a shared badge component. Use it for preview and exported frames and delete the location painter. Preserve the stored location and entity transform.
- [ ] Test a long venue, mixed direction text, transparent style and a custom color. Compare fitting, alignment and export with the editor at two scales.
- [ ] Reduce `cg-drawing` in `EditImageCanvasLocation.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-90"></a>

## 90. Reuse Loom link cards in canvas previews and export

**Folded into [task 172](#task-172)** · [#841](https://github.com/TelegramMessenger/telegram-macos/issues/841)

Link entities allocate a separate preview bitmap and draw a second time for export.

**Files** [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasLink.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasLink.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasLinkPreview.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasLinkPreview.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.story_link.loom`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.story_link.loom)

**Acceptance criteria**

- [ ] Render the prepared title, label and preview facts through one shared card component in both paths. Delete the two link drawing paths. Leave fetching, URL handling and saved data unchanged.
- [ ] Compare title only, a multiline preview, absent image, light and dark styles and a rotated card. Assert equal measured bounds in preview and export.
- [ ] Reduce `cg-drawing` in `EditImageCanvasLink.swift` from 2 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.

<a id="task-91"></a>

## 91. Replay story strip gestures without NSEvent

The strip uses native event phases to manage horizontal ownership and the pull to compose.

**Files** [`packages/ChatListUI/Sources/ChatListUI/StoryStripScrollRouter.swift`](../packages/ChatListUI/Sources/ChatListUI/StoryStripScrollRouter.swift), [`packages/ChatListUI/Package.swift`](../packages/ChatListUI/Package.swift). Create `packages/ChatListUI/Sources/StoryStripInput/StoryStripInput.swift`. Create `packages/ChatListUI/Tests/StoryStripInputTests/StoryStripInputTests.swift`

**Acceptance criteria**

- [ ] Normalize phase and momentum at the caller and run the router on deltas, precision, time and expansion state. Reuse the existing axis semantics. Use a dependency-free target in this package and delete the old implementation. Keep macOS dependencies out of Linux resolution.
- [ ] Replay a wheel at both limits, cancellation, the 0.3 second tail, release at 70 points and a pull past 85. Check compose opens once. On Linux run `swift build --package-path packages/ChatListUI --target StoryStripInput` and the portable tests. Check the macOS caller too.
- [ ] Reduce `NSEvent.Phase` occurrences in the original file from 6 to 0. Lower the Swift line count for **packages/ChatListUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep AppKit imports in the portable target at 0.

<a id="task-92"></a>

## 92. Test scroll indicator capture without a Loom view

**Folded into [task 177](#task-177)** · [#847](https://github.com/TelegramMessenger/telegram-macos/issues/847)

The indicator hit region and press ownership live beside native mouse callbacks.

**Files** [`packages/ChatCore/Sources/ChatCore/ChatHistoryScrollerGesture.swift`](../packages/ChatCore/Sources/ChatCore/ChatHistoryScrollerGesture.swift), [`packages/ChatCore/Package.swift`](../packages/ChatCore/Package.swift). Create `packages/ChatCore/Sources/HistoryPointer/HistoryPointer.swift`. Create `packages/ChatCore/Tests/HistoryPointerTests/HistoryPointerTests.swift`

**Acceptance criteria**

- [ ] Give a portable reducer the point, rectangle, content height, visibility and pointer phase. Keep weak target storage and event delivery in the adapter. Use a dependency-free target in this package and delete the old implementation. Keep macOS dependencies out of Linux resolution.
- [ ] Test the last 12 points, one point of overflow, an invisible indicator, pressure before capture, drag outside and release twice. On Linux run `swift build --package-path packages/ChatCore --target HistoryPointer` and the portable tests. Check the macOS caller too.
- [ ] Reduce `frame.maxX - 12` occurrences in the original file from 1 to 0. Lower the Swift line count for **packages/ChatCore:sources** in `python3 -B tools/lint-swift-size --json`. Keep AppKit imports in the portable target at 0.

<a id="task-93"></a>

## 93. Remap preview ranges after a UTF-16 deletion

Deleting part of a message preview clips a text range and remaps every mark inside an AppKit span type.

**Files** [`packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextSpansPreview.swift`](../packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextSpansPreview.swift), [`packages/ChatModeTypes/Package.swift`](../packages/ChatModeTypes/Package.swift). Create `packages/ChatModeTypes/Sources/PreviewRanges/PreviewRanges.swift`. Create `packages/ChatModeTypes/Tests/PreviewRangesTests/PreviewRangesTests.swift`

**Acceptance criteria**

- [ ] Extract the bounded deletion and endpoint mapping over integer offsets. Keep attributed values and colors in the caller. Leave recoloring to task 02. Use a dependency-free target in this package and delete the old implementation. Keep macOS dependencies out of Linux resolution.
- [ ] Test disjoint, enclosed and partial intersections, a composed emoji, a right-to-left link and deletion past the end. Drop empty ranges. On Linux run `swift build --package-path packages/ChatModeTypes --target PreviewRanges` and the portable tests. Check the macOS caller too.
- [ ] Reduce `func position(` occurrences in the original file from 1 to 0. Lower the Swift line count for **packages/ChatModeTypes:sources** in `python3 -B tools/lint-swift-size --json`. Keep AppKit imports in the portable target at 0.

<a id="task-94"></a>

## 94. Compute brush widths from portable canvas dimensions

Four size calculations depend only on the longer side, the tool category and a normalized width.

**Files** [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasModel.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasModel.swift), [`packages/ImageCanvasUI/Package.swift`](../packages/ImageCanvasUI/Package.swift). Create `packages/ImageCanvasUI/Sources/CanvasMetrics/CanvasMetrics.swift`. Create `packages/ImageCanvasUI/Tests/CanvasMetricsTests/CanvasMetricsTests.swift`

**Acceptance criteria**

- [ ] Replace the formulas in `EditImageCanvasMetrics` with portable scalar math. Keep tools, preferences, colors and entity rendering in the editor. Use a dependency-free target in this package and delete the old implementation. Keep macOS dependencies out of Linux resolution.
- [ ] Compare marker and ordinary widths at 0, 0.5 and 1, tiny canvases, 1920 units and swapped axes. Preserve minimum widths. On Linux run `swift build --package-path packages/ImageCanvasUI --target CanvasMetrics` and the portable tests. Check the macOS caller too.
- [ ] Reduce `let longSide =` occurrences in the original file from 2 to 0. Lower the Swift line count for **packages/ImageCanvasUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep AppKit imports in the portable target at 0.

<a id="task-95"></a>

## 95. Select a pressed picker cell from portable hit records

**Folded into [task 177](#task-177)** · [#847](https://github.com/TelegramMessenger/telegram-macos/issues/847)

The quick preview walks media elements and checks visibility while resolving a native target.

**Files** [`packages/EntertainmentUI/Sources/EntertainmentUI/PickerPressPreview.swift`](../packages/EntertainmentUI/Sources/EntertainmentUI/PickerPressPreview.swift), [`packages/EntertainmentUI/Package.swift`](../packages/EntertainmentUI/Package.swift). Create `packages/EntertainmentUI/Sources/PickerHitTest/PickerHitTest.swift`. Create `packages/EntertainmentUI/Tests/PickerHitTestTests/PickerHitTestTests.swift`

**Acceptance criteria**

- [ ] Separate the ordered media candidate decision from coordinate conversion and file lookup. Accept a visible rectangle, hit rectangles, keys and a cell-anchor requirement. Keep the existing Loom picker plan. Use a dependency-free target in this package and delete the old implementation. Keep macOS dependencies out of Linux resolution.
- [ ] Test clipped cells, overlapping children, an unresolved first hit, a wrong prefix and an empty tree. Check the same target opens for each picker. On Linux run `swift build --package-path packages/EntertainmentUI --target PickerHitTest` and the portable tests. Check the macOS caller too.
- [ ] Reduce `func find(` occurrences in the original file from 1 to 0. Lower the Swift line count for **packages/EntertainmentUI:sources** in `python3 -B tools/lint-swift-size --json`. Keep AppKit imports in the portable target at 0.

<a id="task-96"></a>

## 96. Resolve link progress anchors from portable rectangles

**Folded into [task 177](#task-177)** · [#847](https://github.com/TelegramMessenger/telegram-macos/issues/847)

The link indicator decides which anchor owns both the press and current point while also reading theme colors.

**Files** [`packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnLinkProgress.swift`](../packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnLinkProgress.swift), [`packages/ChatDrawnRows/Package.swift`](../packages/ChatDrawnRows/Package.swift). Create `packages/ChatDrawnRows/Sources/LinkProgressHit/LinkProgressHit.swift`. Create `packages/ChatDrawnRows/Tests/LinkProgressHitTests/LinkProgressHitTests.swift`

**Acceptance criteria**

- [ ] Resolve ordered anchor IDs and rectangles to an optional block or button hit. Leave palette lookup, message lookup and motion settings at the caller. Use a dependency-free target in this package and delete the old implementation. Keep macOS dependencies out of Linux resolution.
- [ ] Test nested webpage media, missing parent, overlapping markup buttons, release outside and a press on a different anchor. Match last-hit precedence. On Linux run `swift build --package-path packages/ChatDrawnRows --target LinkProgressHit` and the portable tests. Check the macOS caller too.
- [ ] Reduce `anchor.frame.contains(pressed)` occurrences in the original file from 1 to 0. Lower the Swift line count for **packages/ChatDrawnRows:sources** in `python3 -B tools/lint-swift-size --json`. Keep AppKit imports in the portable target at 0.

<a id="task-97"></a>

## 97. Normalize an empty chat header stack without AppKit

The header stack decides when to discard its slots, frame and motion while also packing renderer values.

**Files** [`packages/ChatHeaderPanels/Sources/ChatHeaderPanels/ChatHeaderDocumentLayout.swift`](../packages/ChatHeaderPanels/Sources/ChatHeaderPanels/ChatHeaderDocumentLayout.swift), [`packages/ChatHeaderPanels/Package.swift`](../packages/ChatHeaderPanels/Package.swift). Create `packages/ChatHeaderPanels/Sources/HeaderStackFacts/HeaderStackFacts.swift`. Create `packages/ChatHeaderPanels/Tests/HeaderStackFactsTests/HeaderStackFactsTests.swift`

**Acceptance criteria**

- [ ] Derive the visible stack from portable slot facts and optional bounds. Keep native attachments and Loom encoding at the edge. Use the same decision for initial and replacement stacks. Use a dependency-free target in this package and delete the old implementation. Keep macOS dependencies out of Linux resolution.
- [ ] Test empty slots, nil frame, zero or negative height and a populated stack with stable order. Verify clearing a stack clears its motion. On Linux run `swift build --package-path packages/ChatHeaderPanels --target HeaderStackFacts` and the portable tests. Check the macOS caller too.
- [ ] Reduce `!slots.isEmpty &&` occurrences in the original file from 1 to 0. Lower the Swift line count for **packages/ChatHeaderPanels:sources** in `python3 -B tools/lint-swift-size --json`. Keep AppKit imports in the portable target at 0.

<a id="task-98"></a>

## 98. Build platform-free Swift packages on ubuntu-latest

Maintainers own this Linux CI job. Contributors can supply clean-checkout build results in the issue.

**Files** [`packages/ChatHistoryPosition/Package.swift`](../packages/ChatHistoryPosition/Package.swift), [`packages/Loom`](../packages/Loom), new `.github/workflows/portable-swift.yml`

**Acceptance criteria**

- [ ] Run a read-only, secret-free job on `ubuntu-latest` with the pinned public Loom checkout. Run `swift build --package-path packages/ChatHistoryPosition` and `swift build --package-path packages/Loom` for the Linux graph. Include the portable tests. No app setup or signing.
- [ ] Verify each package from a clean checkout and show that a failing compile or test fails the job. Record the Swift version and separate logs for each package.
- [ ] Workflow coverage lint must drop from 2 unchecked package paths to 0. Count each named path missing a successful build step on the Linux runner. Keep privileged triggers at 0.

<a id="task-99"></a>

## 99. Normalize folder swipe phases before calling the chat list shell

The folder swipe bridge imports AppKit for a native phase enum.

**Files** [`packages/ChatListUI/Sources/ChatListUI/ChatListFolderSwipe.swift`](../packages/ChatListUI/Sources/ChatListUI/ChatListFolderSwipe.swift), [`packages/ChatListUI/Sources/ChatListUI/ChatListController.swift`](../packages/ChatListUI/Sources/ChatListUI/ChatListController.swift), [`packages/ChatListUI/Tests/ChatListUITests/ChatListFolderSwipeTests.swift`](../packages/ChatListUI/Tests/ChatListUITests/ChatListFolderSwipeTests.swift), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.shell.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.shell.loom), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacInput.swift`](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift)

**Acceptance criteria**

- [ ] Use portable phases from the input boundary. Reuse or extend `Platform.current.input` and normalize native events in PlatformMac. Keep the existing Loom decisions and leave story strip routing alone.
- [ ] Test wheel events with empty phases, may-begin, cancel, momentum only and an unknown phase. Compare the strings reaching the shell and its consumed flag.
- [ ] Lower `appkit-import` in `ChatListFolderSwipe.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Keep `tools/lint-platform --ci` at 0.

<a id="task-100"></a>

## 100. Remove Cocoa from the avatar preview and chat action declarations

These declarations import Cocoa even though the preview dimensions and action signatures can be expressed through Foundation and their current modules.

**Files** [`packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarEditorAppActions.swift`](../packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarEditorAppActions.swift), [`packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputUIHooks.swift`](../packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputUIHooks.swift), [`packages/ChatUI/Sources/ChatUI/ChatUIHooks.swift`](../packages/ChatUI/Sources/ChatUI/ChatUIHooks.swift)

**Acceptance criteria**

- [ ] Remove the three direct Cocoa imports. Use Foundation for portable scalars where needed. Keep action signatures, hook installation and feature behavior unchanged. Add no re-export or native alias.
- [ ] Typecheck AvatarEditorUI, ChatInputPanel and ChatUI and run their existing action tests. Include the before and after import listing.
- [ ] Reduce `appkit-import` across the three named files from 3 to 0 in `python3 -B tools/lint-native-ui --all`. No new imports elsewhere.

<a id="task-101"></a>

## 101. Sample a stroke spring with explicit velocity

The two trim endpoints of a ring can overshoot in opposite directions. The renderer needs the distance and velocity before it clips either endpoint. This is an independent Swift value for LoomCoreAnimation. Leave the timeline and adapter in [Loom PR 456](https://github.com/TelegramMessenger/Loom/pull/456) alone.

**Files** new `Sources/LoomCoreAnimation/StrokeSpring.swift`, new `Devkit/StrokeSpringChecks/main.swift`

**Acceptance criteria**

- [ ] Sample a damped scalar spring at elapsed seconds using mass, stiffness, damping, displacement and initial velocity. Handle all three damping regimes continuously near critical damping and reject invalid parameters. Use only portable Swift and math. Keep the new file compilable on its own without changing the package manifest.
- [ ] Check position and velocity against analytic fixtures at time zero, peak and late times. Compare identical times sampled at 60 and 120 Hz without sleeping. Run `swiftc Sources/LoomCoreAnimation/StrokeSpring.swift Devkit/StrokeSpringChecks/main.swift -o /tmp/check-StrokeSpring && /tmp/check-StrokeSpring` on macOS and Linux.
- [ ] Fixture lint must fall from 4 to 0 missing or failing cases. Have the driver require and report each of `underdamped`, `critical`, `overdamped`, `invalid` and exit nonzero for any gap.

<a id="task-102"></a>

## 102. Bound the settling time of a spring

Stopping a stroke when it first crosses its target can cut off the next oscillation. This is an independent Swift value for LoomCoreAnimation. Leave the timeline and adapter in [Loom PR 456](https://github.com/TelegramMessenger/Loom/pull/456) alone.

**Files** new `Sources/LoomCoreAnimation/SpringRest.swift`, new `Devkit/SpringRestChecks/main.swift`

**Acceptance criteria**

- [ ] Given physical spring parameters, initial conditions and two tolerances, return a conservative rest time for both displacement and speed. Use bounded work and represent a nonsettling spring explicitly. No dependency on a live sampler. Use only portable Swift and math. Keep the new file compilable on its own without changing the package manifest.
- [ ] Use independent reference traces and check every later peak stays within tolerance. Include a zero displacement with velocity and a tighter tolerance. Run `swiftc Sources/LoomCoreAnimation/SpringRest.swift Devkit/SpringRestChecks/main.swift -o /tmp/check-SpringRest && /tmp/check-SpringRest` on macOS and Linux.
- [ ] Fixture lint must fall from 4 to 0 missing or failing cases. Have the driver require and report each of `crossing`, `critical`, `slowTail`, `undamped` and exit nonzero for any gap.

<a id="task-103"></a>

## 103. Sample discrete and eased segments of a trim track

Whole-track easing cannot represent a held stroke followed by a fast draw and a slow finish. This is an independent Swift value for LoomCoreAnimation. Leave the timeline and adapter in [Loom PR 456](https://github.com/TelegramMessenger/Loom/pull/456) alone.

**Files** new `Sources/LoomCoreAnimation/StrokeKeyframes.swift`, new `Devkit/StrokeKeyframesChecks/main.swift`

**Acceptance criteria**

- [ ] Implement a piecewise scalar value with normalized strictly increasing times from 0 to 1. Support hold, linear and eased segments. Select the segment before applying its local curve. Reject nonfinite or duplicate times. Use only portable Swift and math. Keep the new file compilable on its own without changing the package manifest.
- [ ] Check values immediately before, at and after a key, the last frame, a skipped interval and a nonuniform sequence. Compare the linear case to hand-calculated values. Run `swiftc Sources/LoomCoreAnimation/StrokeKeyframes.swift Devkit/StrokeKeyframesChecks/main.swift -o /tmp/check-StrokeKeyframes && /tmp/check-StrokeKeyframes` on macOS and Linux.
- [ ] Fixture lint must fall from 4 to 0 missing or failing cases. Have the driver require and report each of `hold`, `boundary`, `eased`, `invalidTimes` and exit nonzero for any gap.

<a id="task-104"></a>

## 104. Retarget both stroke endpoints at one presentation time

Changing a ring from loading to progress can jump if the endpoints are sampled on different ticks. This is an independent Swift value for LoomCoreAnimation. Leave the timeline and adapter in [Loom PR 456](https://github.com/TelegramMessenger/Loom/pull/456) alone.

**Files** new `Sources/LoomCoreAnimation/TrimRetarget.swift`, new `Devkit/TrimRetargetChecks/main.swift`

**Acceptance criteria**

- [ ] Accept two outgoing scalar sampling closures and a shared timestamp. Return paired start and model endpoints keyed by generation. Handle a pre-start replacement and reject a stale generation. Keep the calculation independent of any timeline. Use only portable Swift and math. Keep the new file compilable on its own without changing the package manifest.
- [ ] Record both sampler arguments. Verify continuity halfway through a cycle, before the first frame, after completion and after recycling. No frame counter or wall clock. Run `swiftc Sources/LoomCoreAnimation/TrimRetarget.swift Devkit/TrimRetargetChecks/main.swift -o /tmp/check-TrimRetarget && /tmp/check-TrimRetarget` on macOS and Linux.
- [ ] Fixture lint must fall from 4 to 0 missing or failing cases. Have the driver require and report each of `pairedTime`, `prestart`, `finished`, `recycled` and exit nonzero for any gap.

<a id="task-105"></a>

## 105. Compute the phase of a delayed ring replica

Copies of a rotating stroke share a start but may have a negative delay and alternate direction. This is an independent Swift value for LoomCoreAnimation. Leave the timeline and adapter in [Loom PR 456](https://github.com/TelegramMessenger/Loom/pull/456) alone.

**Files** new `Sources/LoomCoreAnimation/ReplicaPhase.swift`, new `Devkit/ReplicaPhaseChecks/main.swift`

**Acceptance criteria**

- [ ] Compute local elapsed time and repeat phase from one timestamp, start, copy index, delay and duration. Support finite cycles and autoreverse, with explicit inactive and final states. Keep the CA adapter untouched. Use only portable Swift and math. Keep the new file compilable on its own without changing the package manifest.
- [ ] Exercise a negative delay, exact cycle boundaries, a large skipped interval and zero duration. Check reversing twice returns the original phase. Run `swiftc Sources/LoomCoreAnimation/ReplicaPhase.swift Devkit/ReplicaPhaseChecks/main.swift -o /tmp/check-ReplicaPhase && /tmp/check-ReplicaPhase` on macOS and Linux.
- [ ] Fixture lint must fall from 4 to 0 missing or failing cases. Have the driver require and report each of `negativeDelay`, `boundary`, `reverse`, `invalidDuration` and exit nonzero for any gap.

<a id="task-106"></a>

## 106. Invert portable 4×4 transforms for hit testing

Nested transforms can collapse an axis, making inverse hit tests undefined.

**Files** [`Sources/LoomGeometry/Transform3D.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomGeometry/Transform3D.swift), new `Sources/LoomGeometry/TransformInverse.swift`, new `Tests/LoomTests/TransformInverseTests.swift`

**Acceptance criteria**

- [ ] Add a checked inverse to LoomTransform3D. Return no result for singular or nonfinite input and document the numerical tolerance. Use the row-vector convention and portable types. Do not modify the renderer.
- [ ] Multiply in both orders for a translation, composed rotation and nonuniform scale, reflection and perspective. Verify the identity within tolerance and cover a zero scale. Run `swift test --filter TransformInverseTests` on Linux and macOS.
- [ ] Test coverage lint must drop from 4 to 0 missing or failing XCTest methods. Require `testAffineRoundTrip`, `testPerspective`, `testSingular`, `testNonfinite` in the filtered test output. Keep platform-only imports in the new source at 0.

<a id="task-107"></a>

## 107. Project a layer rectangle into a parent plane

An affine bounding box fails when perspective changes the homogeneous divisor along an edge.

**Files** [`Sources/LoomGeometry/Transform3D.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomGeometry/Transform3D.swift), new `Sources/LoomGeometry/ProjectedBounds.swift`, new `Tests/LoomTests/ProjectedBoundsTests.swift`

**Acceptance criteria**

- [ ] Project four corners at a supplied depth, divide by w and return finite axis-aligned bounds. Explicitly reject a rectangle crossing the eye plane. Preserve the top-left origin. Use the row-vector convention and portable types. Do not modify the renderer.
- [ ] Check identity, a quarter turn, a reflected rectangle, foreshortening and an edge crossing w = 0. Use independent expected coordinates. Run `swift test --filter ProjectedBoundsTests` on Linux and macOS.
- [ ] Test coverage lint must drop from 4 to 0 missing or failing XCTest methods. Require `testRotation`, `testReflection`, `testPerspective`, `testEyePlane` in the filtered test output. Keep platform-only imports in the new source at 0.

<a id="task-108"></a>

## 108. Compose a transform around a fractional anchor

A layer anchor is a fraction of its bounds, including when the bounds have a nonzero origin.

**Files** [`Sources/LoomGeometry/Transform3D.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomGeometry/Transform3D.swift), new `Sources/LoomGeometry/AnchorTransform.swift`, new `Tests/LoomTests/AnchorTransformTests.swift`

**Acceptance criteria**

- [ ] Implement pivot composition around an arbitrary fractional anchor using the existing matrix operations. Accept anchors outside the unit square. Leave layout and CA conversion unchanged. Use the row-vector convention and portable types. Do not modify the renderer.
- [ ] Check the pivot stays fixed under scale and rotation. Verify a corner, a center with nonzero origin and an external anchor with translated parent. Run `swift test --filter AnchorTransformTests` on Linux and macOS.
- [ ] Test coverage lint must drop from 3 to 0 missing or failing XCTest methods. Require `testCorner`, `testOffsetCenter`, `testExternalAnchor` in the filtered test output. Keep platform-only imports in the new source at 0.

<a id="task-109"></a>

## 109. Compare Core Text and GPUI shaping with recorded runs

Comparing widths alone misses cluster splits and caret drift. A small offline harness can compare the two shapers without a window.

**Files** [`Sources/LoomCore/TextBackend.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomCore/TextBackend.swift), [`Sources/LoomUI/CoreTextBackend.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomUI/CoreTextBackend.swift), new `Devkit/TextParity/main.swift`, new `Devkit/TextParity/fixtures.json`

**Acceptance criteria**

- [ ] Read paired recorded runs for identical font, text, locale, width and scale. Include reproducible capture instructions for Core Text and GPUI. Normalize UTF-8 and UTF-16 offsets to common boundaries. Report baseline, width, advances and caret differences with explicit tolerances. Leave the production backends untouched.
- [ ] Run `swift Devkit/TextParity/main.swift Devkit/TextParity/fixtures.json` with Latin ligatures, combining marks, RTL and joined emoji. Fail a deliberate one-cluster shift. Keep font fallback visible in the report.
- [ ] Fixture lint must fall from 4 to 0 missing paired shaping cases. Reject empty runs and invalid boundary offsets with a nonzero exit.

<a id="task-110"></a>

## 110. Open and recycle a GPUI surface on Linux

A standalone Linux window can exercise the host lifecycle without the Telegram app or the macOS backend.

**Files** new `Devkit/GPUILinux/Cargo.toml`, new `Devkit/GPUILinux/src/main.rs`, new `Devkit/GPUILinux/README.md`

**Acceptance criteria**

- [ ] Use the public GPUI API in an isolated Devkit example. Open one window, drive its event loop, submit a two-stop gradient and a trimmed ring at two fixed phases, handle resize and close, then reopen. Choose one Linux window system and document its display prerequisites. Leave the shared bridge, encoder, shape code and app host unchanged.
- [ ] Run `cargo test --manifest-path Devkit/GPUILinux/Cargo.toml` with a fake surface on a headless runner. Include a target OS smoke command. Compare direction, coverage, resize dimensions and resource counts after reopen.
- [ ] Lifecycle lint must fall from 4 to 0 missing or failing traces. Require open, resize, close and reopen in test output. Assert zero live surfaces after final close and no redraw while idle.

<a id="task-111"></a>

## 111. Open and recycle a GPUI surface on Windows

A standalone Windows window can exercise the host lifecycle without the Telegram app or the macOS backend.

**Files** new `Devkit/GPUIWindows/Cargo.toml`, new `Devkit/GPUIWindows/src/main.rs`, new `Devkit/GPUIWindows/README.md`

**Acceptance criteria**

- [ ] Use the public GPUI API in an isolated Devkit example. Open one window, drive its event loop, submit a two-stop gradient and a trimmed ring at two fixed phases, handle resize and close, then reopen. Check a DPI change and a minimized zero-sized surface before restoring. Leave the shared bridge, encoder, shape code and app host unchanged.
- [ ] Run `cargo test --manifest-path Devkit/GPUIWindows/Cargo.toml` with a fake surface on a headless runner. Include a target OS smoke command. Compare direction, coverage, resize dimensions and resource counts after reopen.
- [ ] Lifecycle lint must fall from 4 to 0 missing or failing traces. Require open, resize, close and reopen in test output. Assert zero live surfaces after final close and no redraw while idle.

<a id="task-112"></a>

## 112. Snapshot language exclusions and RTL selection

The language picker fixtures cover search but do not combine excluded rows and multiple selection in a narrow window.

**Files** [`packages/NewsUI/Sources/NewsUI/Loom/news.settings.language.loom`](../packages/NewsUI/Sources/NewsUI/Loom/news.settings.language.loom), [`packages/NewsUI/Sources/NewsUI/Loom/news.settings.language.mock.json`](../packages/NewsUI/Sources/NewsUI/Loom/news.settings.language.mock.json), [`packages/NewsUI/Sources/NewsUI/Loom/news.settings.language.test.loom`](../packages/NewsUI/Sources/NewsUI/Loom/news.settings.language.test.loom)

**Acceptance criteria**

- [ ] Add deterministic `excludedSelection` and `rtlMultiple` mock scenarios using fictional data. Add flow assertions for the same states. Leave production presentation unchanged.
- [ ] Verify excluded codes are absent, Arabic titles fit, a toggle keeps the page open and Done returns the selected codes once. Run `tools/loom/loom test news.settings.language` and `tools/loom/loom shot news.settings.language --all /tmp/news.settings.language`. Compare day and night pairs.
- [ ] Snapshot coverage lint must fall from 4 to 0 missing renders. Count each new scenario once per theme. Require nonempty output and passing assertions for both scenarios.

<a id="task-113"></a>

## 113. Snapshot partial and empty poll results

The standard ballot fixture shows a loaded page with six voters.

**Files** [`packages/PollResultsUI/Sources/PollResultsUI/Loom/poll.results.loom`](../packages/PollResultsUI/Sources/PollResultsUI/Loom/poll.results.loom), [`packages/PollResultsUI/Sources/PollResultsUI/Loom/poll.results.mock.json`](../packages/PollResultsUI/Sources/PollResultsUI/Loom/poll.results.mock.json), [`packages/PollResultsUI/Sources/PollResultsUI/Loom/poll.results.test.loom`](../packages/PollResultsUI/Sources/PollResultsUI/Loom/poll.results.test.loom)

**Acceptance criteria**

- [ ] Add deterministic `partialVoters` and `emptyBallot` mock scenarios using fictional data. Add flow assertions for the same states. Leave production presentation unchanged.
- [ ] Show a partially loaded page with a remaining count and a zero-vote poll. Check the option IDs, voter ordering, loading state and absence of invalid percentages. Run `tools/loom/loom test poll.results` and `tools/loom/loom shot poll.results --all /tmp/poll.results`. Compare day and night pairs.
- [ ] Snapshot coverage lint must fall from 4 to 0 missing renders. Count each new scenario once per theme. Require nonempty output and passing assertions for both scenarios.

<a id="task-114"></a>

## 114. Snapshot a crowded folder strip at narrow widths

A single Work tab cannot catch clipping or stale selection when several wide tabs compete.

**Files** [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.folders.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.folders.loom), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.folders.mock.json`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.folders.mock.json), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.folders.test.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.folders.test.loom)

**Acceptance criteria**

- [ ] Add deterministic `longFolderBadge` and `selectedLast` mock scenarios using fictional data. Add flow assertions for the same states. Leave production presentation unchanged.
- [ ] Exercise a long title beside a large badge and selection of the last tab. Verify the selected key, visible label and dispatched index after revealing the tab. Run `tools/loom/loom test chatlist.folders` and `tools/loom/loom shot chatlist.folders --all /tmp/chatlist.folders`. Compare day and night pairs.
- [ ] Snapshot coverage lint must fall from 4 to 0 missing renders. Count each new scenario once per theme. Require nonempty output and passing assertions for both scenarios.

<a id="task-115"></a>

## 115. Snapshot mismatched sticker and effect aspect ratios

The pack flow tests already check sizing. The mock catalog needs matching visual cases for the effect overlay.

**Files** [`packages/EntertainmentUI/Sources/EntertainmentUI/Loom/stickers.set.loom`](../packages/EntertainmentUI/Sources/EntertainmentUI/Loom/stickers.set.loom), [`packages/EntertainmentUI/Sources/EntertainmentUI/Loom/stickers.set.mock.json`](../packages/EntertainmentUI/Sources/EntertainmentUI/Loom/stickers.set.mock.json), [`packages/EntertainmentUI/Sources/EntertainmentUI/Loom/stickers.set.test.loom`](../packages/EntertainmentUI/Sources/EntertainmentUI/Loom/stickers.set.test.loom)

**Acceptance criteria**

- [ ] Add deterministic `wideStickerTallEffect` and `noEffectFrame` mock scenarios using fictional data. Add flow assertions for the same states. Leave production presentation unchanged.
- [ ] Pair a landscape sticker with a portrait effect and compare a missing effect. Assert aspect-fit frames, centering and no empty effect layer in the second case. Run `tools/loom/loom test stickers.set` and `tools/loom/loom shot stickers.set --all /tmp/stickers.set`. Compare day and night pairs.
- [ ] Snapshot coverage lint must fall from 4 to 0 missing renders. Count each new scenario once per theme. Require nonempty output and passing assertions for both scenarios.

<a id="task-116"></a>

## 116. Make local platform lint proportional to changed files

The default platform scan searches every Swift root, even for a one-file edit. Keep the full scan authoritative.

**Files** [`tools/lint-platform`](../tools/lint-platform), [`tools/tests/test_lint_platform.py`](../tools/tests/test_lint_platform.py)

**Acceptance criteria**

- [ ] Add an opt-in local path filter for explicit source files. Intersect it with the normal roots and exclusions. Reject partial mode with CI or baseline writes. Keep the existing default and diagnostic ordering.
- [ ] In a temporary repository compare selected results to the same subset of a full scan. Include spaces, an untracked file, a deletion and a PlatformMac file. Run `python3 -B tools/tests/test_lint_platform.py` and report repeated local timings.
- [ ] On a fixture with two matching Swift files and one selected path, reduce unselected files read by the lint scanner from 1 to 0. Instrument file reads in the test. Keep full `tools/lint-platform --ci` at 0.

<a id="task-117"></a>

## 117. Document a reproducible platform service migration

Contributors need a short exercise connecting a feature call, a headless test and the lint evidence for one service.

**Files** [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md), [`docs/HOW_TO.md`](../docs/HOW_TO.md), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacInput.swift`](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift)

**Acceptance criteria**

- [ ] Add a linked recipe in HOW_TO using the existing input monitor. Show how to locate the protocol, follow the Mac implementation, test token cancellation and compare scoped counts. Include a worked example with a clean full scan. Change documentation only.
- [ ] Run the documented read-only commands from the repository root. Check both guides with `python3 -B tools/check-markdown-links.py docs/ARCHITECTURE.md docs/HOW_TO.md`. Verify the recipe links directly to both source files.
- [ ] Documentation lint must drop from 2 to 0 missing direct links in the new recipe. Count each named Swift file without a working relative link and require zero new broken links.

<a id="task-118"></a>

## 118. Define the IsolatedService transport and shared message format

**Maintainers only.** This task is closed to claims. Every helper needs the same request lifecycle and framing rules.

**Files** [`packages/PlatformServices/Sources/PlatformServices/Platform.swift`](../packages/PlatformServices/Sources/PlatformServices/Platform.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift), [`docs/START_HERE.md`](../docs/START_HERE.md#10-untrusted-data-and-xpc-services)

**Acceptance criteria**

- [ ] Expose `IsolatedService` through `Platform.current` with a headless test double. Specify request IDs, operations, replies, errors, cancellation, deadlines and connection generations. The default provider must fail closed.
- [ ] Publish a versioned, length-prefixed binary format with fixed byte order, checked lengths and per-operation validators. Cap queued work, bytes and execution time. Share golden request and reply bytes with every backend.
- [ ] Test truncated frames, unknown versions, excess lengths and a cancel/timeout/crash race. Complete once, release budgets, discard late replies and start a fresh helper for subsequent work without replaying failed input.

<a id="task-119"></a>

## 119. Adapt macOS XPC clients and helpers to IsolatedService

**Maintainers only.** This task is closed to claims. Use task 118 for the existing sandboxed services while preserving their bundle identities and entitlements.

**Files** [`packages/PlatformMac/Sources/PlatformMac/MacPlatform.swift`](../packages/PlatformMac/Sources/PlatformMac/MacPlatform.swift), [`Telegram-Mac/CodeHighlightService/main.swift`](../Telegram-Mac/CodeHighlightService/main.swift), [`packages/TelegramXPC/Sources/CodeHighlightXPC/CodeHighlightClient.swift`](../packages/TelegramXPC/Sources/CodeHighlightXPC/CodeHighlightClient.swift)

**Acceptance criteria**

- [ ] Implement the backend in `PlatformMac` and a matching helper adapter. Carry the common frames over XPC. Keep NSXPC types and validated file or surface transfers inside macOS bindings.
- [ ] Prove the complete path with CodeHighlightService, then migrate clients as codecs land. Preserve worker selection, watchdogs, share extension support and macOS 10.13. Coordinate client lifecycle work with [#639](https://github.com/TelegramMessenger/telegram-macos/issues/639) and [#640](https://github.com/TelegramMessenger/telegram-macos/issues/640).
- [ ] Run the same transport fixtures as the headless provider. In an isolated Release smoke test, kill the helper mid-request and verify one failure, no local parse and a successful next request.

<a id="task-120"></a>

## 120. Launch a sandboxed parser over a Linux socketpair

Implement the Linux backend of task 118. Task 123 gates activation.

**Files** [`packages/PlatformServices/Sources/PlatformServices/Platform.swift`](../packages/PlatformServices/Sources/PlatformServices/Platform.swift), [`docs/START_HERE.md`](../docs/START_HERE.md#10-untrusted-data-and-xpc-services), new `PlatformLinux` package under [`packages/`](../packages/)

**Acceptance criteria**

- [ ] Start a fixed helper executable with a private socketpair. Combine [bubblewrap](https://github.com/containers/bubblewrap) or [Landlock](https://docs.kernel.org/userspace-api/landlock.html) with [seccomp](https://docs.kernel.org/userspace-api/seccomp_filter.html). Close unrelated descriptors and deny network and profile access before accepting input.
- [ ] Enforce memory, CPU and wall-time limits. Reject startup if isolation fails. Handle short reads, cancellation and EOF, reap the child and restart on the next request.
- [ ] Run a fixture round trip and denial probes for a private test file and network access. Show that failed setup, a stalled child and a crash release every descriptor and child process.

<a id="task-121"></a>

## 121. Launch a sandboxed parser over a private Windows pipe

Implement the Windows backend of task 118. Task 124 gates activation.

**Files** [`packages/PlatformServices/Sources/PlatformServices/Platform.swift`](../packages/PlatformServices/Sources/PlatformServices/Platform.swift), [`docs/START_HERE.md`](../docs/START_HERE.md#10-untrusted-data-and-xpc-services), new `PlatformWindows` package under [`packages/`](../packages/)

**Acceptance criteria**

- [ ] Launch a fixed helper in an [AppContainer](https://learn.microsoft.com/en-us/windows/win32/secauthz/appcontainer-isolation) without network capabilities. Pass only the required anonymous pipe handles and approved input. Restrict access to the app profile.
- [ ] Apply job object resource limits before processing input. Fail closed on setup errors. Handle partial messages, deadline expiry, cancellation and disconnect. Close handles and terminate the job on teardown.
- [ ] Round-trip a fixture and demonstrate denial of private test files and network access. Test failed containment, a broken pipe and a child crash followed by a successful clean launch.

<a id="task-122"></a>

## 122. Bind parser helpers through an isolated Android service

Host the task 118 backend in an Android service with a separate identity.

**Files** [`packages/PlatformServices/Sources/PlatformServices/Platform.swift`](../packages/PlatformServices/Sources/PlatformServices/Platform.swift), [`docs/START_HERE.md`](../docs/START_HERE.md#10-untrusted-data-and-xpc-services), new `PlatformAndroid` package under [`packages/`](../packages/)

**Acceptance criteria**

- [ ] Declare a non-exported [service](https://developer.android.com/guide/topics/manifest/service-element) with `android:isolatedProcess="true"`. Bind explicitly and run the portable helper entry point there. Pass bounded frames over a dedicated channel.
- [ ] Limit outstanding requests and bytes. Cancel work on timeout or unbind, close descriptors and handle Binder death. Refuse an unavailable isolated service.
- [ ] On an emulator, verify distinct UIDs and denied access to an app-private fixture. Exercise a valid reply, an oversized frame and service death during a request followed by a clean rebind.

<a id="task-123"></a>

## 123. Review the Linux parser sandbox before activation

**Maintainers only.** This task is closed to claims. Review the launcher from task 120 independently before enabling it for untrusted input.

**Files** [`packages/PlatformServices/Sources/PlatformServices/Platform.swift`](../packages/PlatformServices/Sources/PlatformServices/Platform.swift), [`docs/START_HERE.md`](../docs/START_HERE.md#10-untrusted-data-and-xpc-services), new `PlatformLinux` package under [`packages/`](../packages/)

**Acceptance criteria**

- [ ] Record the reviewed revision, OS versions and effective permissions. Check filesystem view, network restrictions, seccomp policy, inherited descriptors and CPU and memory limits. Verify isolation takes effect before any request bytes arrive.
- [ ] Reproduce missing sandbox support, a denied private file, a denied network connection, excess memory and a stalled child. Verify no orphaned resources, unsandboxed retry or in-process fallback.
- [ ] Post evidence and a pass or block decision on this issue. Track fixes and rerun failed checks before signing off on the final revision.

<a id="task-124"></a>

## 124. Review the Windows parser sandbox before activation

**Maintainers only.** This task is closed to claims. Review the launcher from task 121 independently before enabling it for untrusted input.

**Files** [`packages/PlatformServices/Sources/PlatformServices/Platform.swift`](../packages/PlatformServices/Sources/PlatformServices/Platform.swift), [`docs/START_HERE.md`](../docs/START_HERE.md#10-untrusted-data-and-xpc-services), new `PlatformWindows` package under [`packages/`](../packages/)

**Acceptance criteria**

- [ ] Record the reviewed revision, OS versions and effective permissions. Check AppContainer capabilities, pipe ownership, inherited handles, profile ACLs and job limits. Verify isolation takes effect before any request bytes arrive.
- [ ] Reproduce failed token or job setup, denied file and network access, a broken pipe and a child that exceeds its budget. Verify no orphaned resources, unsandboxed retry or in-process fallback.
- [ ] Post evidence and a pass or block decision on this issue. Track fixes and rerun failed checks before signing off on the final revision.

<a id="task-125"></a>

## 125. Port the image decoder and pixel message codec

ImageDecodeService mixes image operations with Apple image types and shared surfaces.

**Files** [`packages/ImageDecodeXPC/Sources/ImageDecodeServer/ImageDecodeEngine.swift`](../packages/ImageDecodeXPC/Sources/ImageDecodeServer/ImageDecodeEngine.swift), [`packages/ImageDecodeXPC/Sources/ImageDecodeTransport/ImageDecodeOptions.swift`](../packages/ImageDecodeXPC/Sources/ImageDecodeTransport/ImageDecodeOptions.swift), [`packages/ImageDecodeXPC/Sources/ImageDecodeXPC/ImageDecodeClient.swift`](../packages/ImageDecodeXPC/Sources/ImageDecodeXPC/ImageDecodeClient.swift)

**Acceptance criteria**

- [ ] Extract the helper core for probes and frame decoding. Exercise libwebp and mozjpeg with bounded input. Keep GIF frame selection, plugin format restrictions and output budgets. Isolate ImageIO and IOSurface in adapters.
- [ ] Encode format, requested size, frame index and flags. Validate reply dimensions, stride, pixel format, frame count and exact byte length with checked arithmetic before constructing an image.
- [ ] Round-trip a small WebP, JPEG and animated fixture. Reject truncated data, an out-of-range frame and replies with oversized dimensions or a short final row.

<a id="task-126"></a>

## 126. Port FFmpeg media sessions and frame messages

MediaDecodeService and MediaDecodeStandbyService should run the same portable decoder.

**Files** [`packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift`](../packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift), [`packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeProtocol.swift`](../packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeProtocol.swift), [`packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift`](../packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift), [`packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg/MediaDecodeFFmpeg.c`](../packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg/MediaDecodeFFmpeg.c)

**Acceptance criteria**

- [ ] Extract FFmpeg open, read, seek, thumbnail, metadata and close operations. Preserve stream limits, cancellation of pending reads and frame release. Keep hardware acceleration and shared surfaces behind platform bindings.
- [ ] Encode session IDs, bounded range reads, timestamps, audio batches and pixel planes. Check offsets against the approved input and all plane lengths against the buffer. Invalidate outstanding frame IDs on restart.
- [ ] Decode a small WebM and seek it. Test a truncated stream, an out-of-bounds read, invalid timescale and stale frame release. Verify cancellation frees the stream slot.

<a id="task-127"></a>

## 127. Port plugin audio decoding and PCM messages

AudioDecodeService uses AudioToolbox. Task 17 ([#639](https://github.com/TelegramMessenger/telegram-macos/issues/639)) owns client request accounting.

**Files** [`packages/TelegramXPC/Sources/AudioDecodeServer/AudioDecoder.swift`](../packages/TelegramXPC/Sources/AudioDecodeServer/AudioDecoder.swift), [`packages/TelegramXPC/Sources/AudioDecodeCore/AudioDecodeRequest.swift`](../packages/TelegramXPC/Sources/AudioDecodeCore/AudioDecodeRequest.swift), [`packages/TelegramXPC/Sources/AudioDecodeXPC/AudioDecodeClient.swift`](../packages/TelegramXPC/Sources/AudioDecodeXPC/AudioDecodeClient.swift)

**Acceptance criteria**

- [ ] Extract the container and sample policy into a portable helper core. Add a portable decode path for allowed input, starting with WAV. Keep AudioToolbox in the Mac adapter and reject unsupported formats explicitly.
- [ ] Encode the extension, bounded bytes and request ID. Reuse `LoomAudioPayload` checks for sample rate, channels, frame count, finite samples and total PCM size. Bound errors separately.
- [ ] Compare a known waveform across adapters. Reject mismatched headers, truncated samples and an inconsistent reply frame count. Show that a valid request still succeeds.

<a id="task-128"></a>

## 128. Port Lottie rendering and batched frame messages

LottieRenderService can drive tlottie without exposing an IOSurface to the portable renderer.

**Files** [`packages/TelegramXPC/Sources/LottieRenderCore/LottiePayload.swift`](../packages/TelegramXPC/Sources/LottieRenderCore/LottiePayload.swift), [`packages/TelegramXPC/Sources/LottieRenderCore/LottieIsolatedService.swift`](../packages/TelegramXPC/Sources/LottieRenderCore/LottieIsolatedService.swift), [`packages/TelegramXPC/Sources/LottieRenderCore/LottieIsolatedClient.swift`](../packages/TelegramXPC/Sources/LottieRenderCore/LottieIsolatedClient.swift), [`packages/TelegramXPC/Sources/LottieRenderHelper/LottieHelperCore.swift`](../packages/TelegramXPC/Sources/LottieRenderHelper/LottieHelperCore.swift), [`packages/TelegramXPC/Sources/LottieRenderServer/LottieRenderService.swift`](../packages/TelegramXPC/Sources/LottieRenderServer/LottieRenderService.swift)

**Acceptance criteria**

- [x] Extract bounded input preparation, animation lifetime and frame rendering into a helper core. Keep instance limits, the watchdog and per-batch byte budgets.
- [x] Encode open, render (with its colors) and close operations. Validate timing, frame range, step, count, stride and returned byte length. Bind each animation ID to its connection.
- [x] Compare a reference animation at two frames. Reject malformed JSON, an excessive batch and a stale handle after close. Confirm that a failed batch publishes no partial frame.

A render reply carries the frames and the render time, so the client still flags slow animations. A batch whose reply would not fit one isolated frame (64 MiB) is refused before it is sent. The helper core and the client run over any IsolatedService backend; macOS runs the same core in LottieRenderService and draws into one IOSurface the app attaches, and a helper executable ships with each platform's tlottie build.

<a id="task-129"></a>

## 129. Port document previews and recognition messages

DocumentService, DocumentFastService and DocumentRecognitionService share a protocol. Task 130 handles text and contacts.

**Files** [`packages/DocumentXPC/Sources/DocumentServer/DocumentService.swift`](../packages/DocumentXPC/Sources/DocumentServer/DocumentService.swift), [`packages/DocumentXPC/Sources/DocumentServer/DocumentSVGPreflight.swift`](../packages/DocumentXPC/Sources/DocumentServer/DocumentSVGPreflight.swift), [`packages/DocumentXPC/Sources/DocumentXPC/DocumentProtocol.swift`](../packages/DocumentXPC/Sources/DocumentXPC/DocumentProtocol.swift), [`packages/DocumentXPC/Sources/DocumentXPC/DocumentClient.swift`](../packages/DocumentXPC/Sources/DocumentXPC/DocumentClient.swift)

**Acceptance criteria**

- [ ] Extract portable preview dispatch and SVG preflight. Use helper-side adapters for PDF pages, recognition and subject lifting. Preserve worker selection, progress, cancellation and buffer release. Return unavailable when a platform lacks a provider.
- [ ] Encode page, vector and pixel requests and bounded metadata, pixels and observation records. Check page indices, dimensions, offsets, row sizes, counts and finite coordinates before handing results to the app.
- [ ] Run a valid SVG preview and a recognition fixture through the codec. Test malformed SVG, a truncated PDF, a short pixel buffer and excess observations. Verify cancellation releases the buffer.

<a id="task-130"></a>

## 130. Port HTML, Markdown and vCard parsing and record codecs

The document workers need portable text and contact records for imports, including HTML received from outside the app.

**Files** [`packages/DocumentXPC/Sources/DocumentServer/DocumentParser.swift`](../packages/DocumentXPC/Sources/DocumentServer/DocumentParser.swift), [`packages/DocumentXPC/Sources/DocumentServer/DocumentMarkdownPreparation.swift`](../packages/DocumentXPC/Sources/DocumentServer/DocumentMarkdownPreparation.swift), [`packages/DocumentXPC/Sources/DocumentServer/DocumentContactParser.swift`](../packages/DocumentXPC/Sources/DocumentServer/DocumentContactParser.swift), [`packages/DocumentXPC/Sources/DocumentXPC/DocumentTextWire.swift`](../packages/DocumentXPC/Sources/DocumentXPC/DocumentTextWire.swift), [`packages/DocumentXPC/Sources/DocumentXPC/DocumentContactWire.swift`](../packages/DocumentXPC/Sources/DocumentXPC/DocumentContactWire.swift)

**Acceptance criteria**

- [ ] Move text and contact import into a helper core with a portable HTML parser. Preserve Lockdown Markdown rules, contact limits and sanitization. Do not load external resources or execute embedded content.
- [ ] Encode format and bounded source bytes. Validate plain text, allowed attributes, UTF-16 ranges, run counts and contact field lengths. Keep native attributed strings out of messages.
- [ ] Compare valid HTML, Markdown and vCard fixtures. Cover invalid encoding, excessive nesting, oversized contacts and a run extending beyond the returned text. Check the sanitized result or rejection for each.

<a id="task-131"></a>

## 131. Port widget HTML execution and validator messages

WidgetService multiplexes engine, validator and rendering sessions. Task 132 owns rendering and compressed payloads.

**Files** [`packages/TelegramXPC/Sources/WidgetServiceServer/WidgetService.swift`](../packages/TelegramXPC/Sources/WidgetServiceServer/WidgetService.swift), [`packages/TelegramXPC/Sources/WidgetEngineServer/WidgetEngineService.swift`](../packages/TelegramXPC/Sources/WidgetEngineServer/WidgetEngineService.swift), [`packages/TelegramXPC/Sources/WidgetEngineServer/WidgetValidatorSession.swift`](../packages/TelegramXPC/Sources/WidgetEngineServer/WidgetValidatorSession.swift), [`packages/TelegramXPC/Sources/WidgetEngineXPC/WidgetEngineXPCProtocols.swift`](../packages/TelegramXPC/Sources/WidgetEngineXPC/WidgetEngineXPCProtocols.swift), [`packages/TelegramXPC/Sources/WidgetEngineXPC/WidgetValidatorReplyWire.swift`](../packages/TelegramXPC/Sources/WidgetEngineXPC/WidgetValidatorReplyWire.swift)

**Acceptance criteria**

- [ ] Extract the helper core for HTML startup, events, validation and shutdown. Keep existing sandbox capabilities and broker checks. Give each session a fixed role and clear its state on disconnect.
- [ ] Encode configuration, bounded events, calls and replies. Validate session and request IDs, operation counts, nesting, diagnostics and callback sizes. The app remains the authority for privileged requests.
- [ ] Run one HTML widget and one validator batch. Test malformed configuration, excess operations, a reply for another session and an event after shutdown. Verify no unauthorized callback reaches the host.

<a id="task-132"></a>

## 132. Port widget payload decoding and render frame messages

The render path in WidgetService needs portable payload and frame handling alongside the engine in task 131.

**Files** [`packages/WidgetRenderXPC/Sources/WidgetRenderServer/WidgetRenderSession.swift`](../packages/WidgetRenderXPC/Sources/WidgetRenderServer/WidgetRenderSession.swift), [`packages/WidgetRenderXPC/Sources/WidgetRenderServer/WidgetFrameRing.swift`](../packages/WidgetRenderXPC/Sources/WidgetRenderServer/WidgetFrameRing.swift), [`packages/WidgetRenderXPC/Sources/WidgetRenderXPC/WidgetPayloadDecoder.swift`](../packages/WidgetRenderXPC/Sources/WidgetRenderXPC/WidgetPayloadDecoder.swift), [`packages/WidgetRenderXPC/Sources/WidgetRenderXPC/WidgetRenderXPCProtocols.swift`](../packages/WidgetRenderXPC/Sources/WidgetRenderXPC/WidgetRenderXPCProtocols.swift)

**Acceptance criteria**

- [ ] Extract bounded decompression, render session state and frame slot management into the helper. Keep IOSurface and native drawing behind adapters. Cap compressed and expanded bytes.
- [ ] Encode payload requests, viewport changes, input, frames and acknowledgements. Validate scale, geometry, slot ownership, frame sequence and buffer length before display or reuse.
- [ ] Round-trip a small compressed widget and acknowledge one frame. Reject truncated gzip, excessive expansion, a short buffer and duplicate acknowledgements. Reclaim outstanding slots on disconnect.

<a id="task-133"></a>

## 133. Port syntax highlighting and token span messages

CodeHighlightService already emits compact span records. Its tokenizer can run without a macOS status board.

**Files** [`packages/TelegramXPC/Sources/CodeHighlightTokenizerCore/CodeHighlightTokenizer.swift`](../packages/TelegramXPC/Sources/CodeHighlightTokenizerCore/CodeHighlightTokenizer.swift), [`packages/TelegramXPC/Sources/CodeHighlightCore/CodeHighlightRequest.swift`](../packages/TelegramXPC/Sources/CodeHighlightCore/CodeHighlightRequest.swift), [`packages/TelegramXPC/Sources/CodeHighlightXPC/CodeHighlightClient.swift`](../packages/TelegramXPC/Sources/CodeHighlightXPC/CodeHighlightClient.swift)

**Acceptance criteria**

- [ ] Extract the tokenizer and language selection into the portable helper. Keep the grammar, input caps, timeout and plain-text fallback. Leave IOSurface tracking in the Mac adapter.
- [ ] Encode language and code with explicit byte counts. Reuse the little-endian span triples. Validate token kinds and ordered, nonoverlapping UTF-16 ranges against the original string.
- [ ] Compare a Unicode snippet across the helper and current tokenizer. Reject unknown languages, a partial triple and a span splitting a surrogate pair. Return no partial highlighting.

<a id="task-134"></a>

## 134. Port Loom compilation and module resolution messages

LoomCompileService must preserve source trust on every platform. Task 18 ([#640](https://github.com/TelegramMessenger/telegram-macos/issues/640)) covers client reconnection.

**Files** [`packages/LoomCompilerXPC/Sources/LoomCompilerServer/LoomCompileService.swift`](../packages/LoomCompilerXPC/Sources/LoomCompilerServer/LoomCompileService.swift), [`packages/LoomCompilerXPC/Sources/LoomCompilerContract/LoomCompileMessages.swift`](../packages/LoomCompilerXPC/Sources/LoomCompilerContract/LoomCompileMessages.swift), [`packages/LoomCompilerXPC/Sources/LoomCompilerXPC/LoomCompilerClient.swift`](../packages/LoomCompilerXPC/Sources/LoomCompilerXPC/LoomCompilerClient.swift)

**Acceptance criteria**

- [ ] Extract the helper core for external source compilation. Preserve widget and plugin profiles, import budgets and the `user` or `untrusted` trust ceiling. Reject external `.loomb` input and attempts to select app trust.
- [ ] Encode source, profile and scoped module requests. Validate compiled output, source maps, diagnostics and warning locations against the request and existing limits. Restrict imports to the approved resolver.
- [ ] Compile a small widget and compare its diagnostics with macOS. Test malformed source, an unauthorized module, excess imports, bad node indices and a forged trust level. Never compile in the app.

<a id="task-135"></a>

## 135. Port plugin archive parsing and Loom asset messages

LoomAssetService lives in TelegramMessenger/Loom. Claim here and send the engine PR there. Maintainers update the app pin.

**Files** [`packages/Loom/Sources/LoomAssetServer/AssetService.swift`](https://github.com/TelegramMessenger/Loom/blob/4c2e4378dc6f73f08a64c0dfeab6c203bed37271/Sources/LoomAssetServer/AssetService.swift), [`packages/Loom/Sources/LoomAssetServer/ArchiveParser.swift`](https://github.com/TelegramMessenger/Loom/blob/4c2e4378dc6f73f08a64c0dfeab6c203bed37271/Sources/LoomAssetServer/ArchiveParser.swift), [`packages/Loom/Sources/LoomAssetWire/AssetServiceProtocol.swift`](https://github.com/TelegramMessenger/Loom/blob/4c2e4378dc6f73f08a64c0dfeab6c203bed37271/Sources/LoomAssetWire/AssetServiceProtocol.swift), [`packages/Loom/Sources/LoomAssetClient/AssetClient.swift`](https://github.com/TelegramMessenger/Loom/blob/4c2e4378dc6f73f08a64c0dfeab6c203bed37271/Sources/LoomAssetClient/AssetClient.swift)

**Acceptance criteria**

- [ ] Extract the helper core for archives, installed packages and structured values. Preserve operation-specific input, expansion, depth, entry and execution limits. Keep archive and JSON parsing out of the client.
- [ ] Map operation and status tags, archive entries and value payloads to the task 118 format without importing Telegram app packages. Validate names, lengths, counts and aggregate reply bytes in the client.
- [ ] Round-trip a minimal plugin and widget state. Reject malformed JSON, duplicate or escaping paths, excess expansion and a reply tagged for the wrong operation. Admit no partial package.

<a id="task-136"></a>

## 136. Port 3D model import and mesh messages

ModelPreviewService can use LoomGLTF independently of SceneKit and ModelIO.

**Files** [`packages/ModelPreviewUI/Sources/ModelPreviewImport/ModelPreviewImporter.swift`](../packages/ModelPreviewUI/Sources/ModelPreviewImport/ModelPreviewImporter.swift), [`packages/ModelPreviewUI/Sources/ModelPreviewCore/ModelPreviewHelper.swift`](../packages/ModelPreviewUI/Sources/ModelPreviewCore/ModelPreviewHelper.swift), [`packages/ModelPreviewUI/Sources/ModelPreviewCore/ModelPreviewRemote.swift`](../packages/ModelPreviewUI/Sources/ModelPreviewCore/ModelPreviewRemote.swift)

**Acceptance criteria**

- [ ] Extract the glTF and GLB helper path. Preserve standard and plugin policies. Accept only approved input and keep native format importers behind service adapters.
- [ ] Encode model policy, input extent and bounded `LoomModelPayload` pages. Validate indices, finite coordinates, texture dimensions, page order and total bytes before constructing a scene.
- [ ] Import a tiny triangle. Reject truncated GLB, a missing page, an out-of-range vertex index and a plugin format outside policy. Verify that partial meshes never reach the viewer.

<a id="task-137"></a>

## 137. Port live caption streams and recognition messages

LiveCaptionsService needs a portable recognizer session independent of XPC file handles.

**Files** [`packages/LiveCaptions/Sources/LiveCaptionsServer/LiveCaptionsService.swift`](../packages/LiveCaptions/Sources/LiveCaptionsServer/LiveCaptionsService.swift), [`packages/LiveCaptions/Sources/LiveCaptionsCore/CaptionRecognizer.swift`](../packages/LiveCaptions/Sources/LiveCaptionsCore/CaptionRecognizer.swift), [`packages/LiveCaptions/Sources/LiveCaptionsContract/CaptionService.swift`](../packages/LiveCaptions/Sources/LiveCaptionsContract/CaptionService.swift), [`packages/LiveCaptions/Sources/LiveCaptions/LiveCaptionsClient.swift`](../packages/LiveCaptions/Sources/LiveCaptions/LiveCaptionsClient.swift)

**Acceptance criteria**

- [ ] Extract model loading, stream state and ordered decoding into the helper. Accept only approved model data and preserve model, thread, language, stream and sample budgets.
- [ ] Encode load, open, append, finish and close operations plus ordered transcript events. Check sample alignment, stream IDs, text lengths and event ordering. Preserve sample normalization.
- [ ] Run a short known-answer fixture. Exercise truncated model input, an oversized sample batch, a stale event and close during decode. Verify the stream slot is reusable.

<a id="task-138"></a>

## 138. Test Lottie frame and timing limits without allocating pixels

Pin the existing frame rules before task 128 moves them. This is a test-only good first issue.

**Files** [`packages/TelegramXPC/Sources/LottieRenderCore/LottieRenderLimits.swift`](../packages/TelegramXPC/Sources/LottieRenderCore/LottieRenderLimits.swift), [`packages/TelegramXPC/Tests/LottieRenderCoreTests/LottieRenderLimitTests.swift`](../packages/TelegramXPC/Tests/LottieRenderCoreTests/LottieRenderLimitTests.swift)

**Acceptance criteria**

- [ ] Add table tests for `isValidFrame` at the exact byte budget and one row over it. Include zero or negative dimensions, a short row and a misaligned stride.
- [ ] Exercise `isValidTiming` at the first and last allowed frame rates, just outside each bound, with reversed frames and with an excessive end index.
- [ ] Run the focused LottieRenderXPCTests cases. Derive inputs from the published limits and show both valid and rejected rows without a surface, renderer or pixel allocation.

<a id="task-139"></a>

## 139. Test malformed caption sample blocks and normalization

Pin the caption sample format before task 137. This is a test-only good first issue.

**Files** [`packages/LiveCaptions/Sources/LiveCaptionsContract/LiveCaptionsInterface.swift`](../packages/LiveCaptions/Sources/LiveCaptionsContract/LiveCaptionsInterface.swift), [`packages/LiveCaptions/Tests/LiveCaptionsStreamsTests/CaptionMessagesTests.swift`](../packages/LiveCaptions/Tests/LiveCaptionsStreamsTests/CaptionMessagesTests.swift)

**Acceptance criteria**

- [ ] Use a small, explicit little-endian Float32 fixture. Check known values, clipping above and below the signal range and conversion of nonfinite samples to zero.
- [ ] Reject one, two and three trailing bytes. Accept exactly `maximumAppendSamples` and reject one extra sample. Check decoded values and counts.
- [ ] Run the focused LiveCaptionsStreamsTests cases without a model, microphone or service. Use deterministic bytes so the fixtures can run unchanged on other platforms.

<a id="task-140"></a>

## 140. Test widget diagnostic limits with multibyte text

Existing widget reply tests cover truncation. Add deterministic boundary cases for diagnostics. This is a test-only good first issue.

**Files** [`packages/TelegramXPC/Sources/WidgetEngineXPC/WidgetValidatorReplyWire.swift`](../packages/TelegramXPC/Sources/WidgetEngineXPC/WidgetValidatorReplyWire.swift), [`packages/TelegramXPC/Sources/WidgetEngineXPC/WidgetValidatorXPCProtocols.swift`](../packages/TelegramXPC/Sources/WidgetEngineXPC/WidgetValidatorXPCProtocols.swift), [`packages/TelegramXPC/Tests/WidgetEngineXPCTests/WidgetEngineXPCTests.swift`](../packages/TelegramXPC/Tests/WidgetEngineXPCTests/WidgetEngineXPCTests.swift)

**Acceptance criteria**

- [ ] Round-trip a diagnostic containing exactly `maxDiagnosticBytes` of UTF-8 using multibyte characters. Verify that a field one byte longer is refused.
- [ ] Test the maximum diagnostic count and four fields per diagnostic. Include independently constructed replies with an excessive count, a fifth field and an invalid UTF-8 sequence.
- [ ] Run the focused WidgetEngineXPCTests cases without starting a widget. Assert complete rejection of each malformed reply, including one with a valid first diagnostic.

<a id="task-141"></a>

## 141. Build and test isolated parsers on Linux CI

This contributor task covers the Linux parser job only. The general Swift build in task 98 ([#729](https://github.com/TelegramMessenger/telegram-macos/issues/729)) stays separate.

**Files** [`packages/ImageDecodeXPC/Package.swift`](../packages/ImageDecodeXPC/Package.swift), [`packages/MediaDecodeXPC/Package.swift`](../packages/MediaDecodeXPC/Package.swift), [`packages/TelegramXPC/Package.swift`](../packages/TelegramXPC/Package.swift), [`packages/DocumentXPC/Package.swift`](../packages/DocumentXPC/Package.swift), [`packages/WidgetRenderXPC/Package.swift`](../packages/WidgetRenderXPC/Package.swift), new `.github/workflows/isolated-parsers-linux.yml`

**Acceptance criteria**

- [ ] Use a read-only, secret-free `pull_request` job on `ubuntu-latest` with pinned dependencies and a timeout. Build the portable helper executables and codecs from a clean checkout without Xcode, signing or app credentials.
- [ ] Run the shared frame fixtures and valid and malformed parser cases for tasks 125–137 as they land. Start with a real helper and its codec. List covered targets, fail on an empty suite and record toolchain versions and per-target results.
- [ ] Demonstrate a passing run and a deliberate fixture mismatch that fails the job. Run the socketpair smoke test from task 120 in an isolated job once available. Report missing sandbox prerequisites explicitly.

<a id="task-142"></a>

## 142. Build and test isolated parsers on Windows CI

This contributor task covers the Windows parser job only. The general Swift build in task 98 ([#729](https://github.com/TelegramMessenger/telegram-macos/issues/729)) stays separate.

**Files** [`packages/ImageDecodeXPC/Package.swift`](../packages/ImageDecodeXPC/Package.swift), [`packages/MediaDecodeXPC/Package.swift`](../packages/MediaDecodeXPC/Package.swift), [`packages/TelegramXPC/Package.swift`](../packages/TelegramXPC/Package.swift), [`packages/DocumentXPC/Package.swift`](../packages/DocumentXPC/Package.swift), [`packages/WidgetRenderXPC/Package.swift`](../packages/WidgetRenderXPC/Package.swift), new `.github/workflows/isolated-parsers-windows.yml`

**Acceptance criteria**

- [ ] Use a read-only, secret-free `pull_request` job on `windows-latest` with pinned dependencies and a timeout. Build the portable helper executables and codecs from a clean checkout without Xcode, signing or app credentials.
- [ ] Run the shared frame fixtures and valid and malformed parser cases for tasks 125–137 as they land. Start with a real helper and its codec. List covered targets, fail on an empty suite and record toolchain versions and per-target results.
- [ ] Demonstrate a passing run and a deliberate fixture mismatch that fails the job. Run the private pipe smoke test from task 121 in an isolated job once available. Include a clean working directory whose path contains spaces.

<a id="task-143"></a>

## 143. Delete the unused broadcast testbench playhead

A focused Periphery scan flagged `BroadcastPlayhead`. Its comment refers to a testbench, and `git grep -w BroadcastPlayhead -- "*.swift"` finds only the declaration in Swift. Group calls use `BroadcastPlaybackController`. This is a good first issue.

**Files** [`packages/BroadcastPlayback/Sources/BroadcastPlayhead.swift`](../packages/BroadcastPlayback/Sources/BroadcastPlayhead.swift), [`packages/TelegramCallsCore/Sources/TelegramCallsCore/GroupCallStreamPlayer.swift`](../packages/TelegramCallsCore/Sources/TelegramCallsCore/GroupCallStreamPlayer.swift)

**Expected reduction** About 48 Swift lines.

**Acceptance criteria**

- [ ] Confirm there is no runner, nested `Play` consumer or exported client using the type. Delete the 48-line file and leave the controller and audio clock intact.
- [ ] Build BroadcastPlayback and run TelegramCallsCore tests. Test live playback across a segment boundary and a seek in an isolated group call.
- [ ] Run `tools/tgcheck --changed` and report the line delta against your base.

<a id="task-144"></a>

## 144. Use the input panel parser for rich mentions

`chatRichTextEditorLink` repeats both prefixes and numeric guards in `ChatInputRichTextEditorLink.parse`. The only call is in the compact text row. ChatUI already depends on ChatInputPanel. This is a good first issue.

**Files** [`packages/ChatUI/Sources/ChatUI/ChatRichTextEditorLink.swift`](../packages/ChatUI/Sources/ChatUI/ChatRichTextEditorLink.swift), [`packages/ChatUI/Sources/ChatUI/ChatCompactTextItem.swift`](../packages/ChatUI/Sources/ChatUI/ChatCompactTextItem.swift), [`packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputPanelProtocols.swift`](../packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputPanelProtocols.swift), [`packages/ChatUI/Tests/ChatUITests/ChatRichMentionRoutingTests.swift`](../packages/ChatUI/Tests/ChatUITests/ChatRichMentionRoutingTests.swift)

**Expected reduction** About 20 Swift lines.

**Acceptance criteria**

- [ ] Use the existing parser at the tap site. Delete the local enum and function and check for references to both names. Keep the mention-only routing guard.
- [ ] Run `ChatRichMentionRoutingTests`. Exercise IDs 1, 0, −1 and 2⁵², a timestamp and an ordinary URL. Only valid mentions should open profiles.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-145"></a>

## 145. Use one private reply rule in rows and menus

**Folded into [task 176](#task-176)** · [#846](https://github.com/TelegramMessenger/telegram-macos/issues/846)

`ChatCompactVisibilityBadge.allowsReply` repeats the seven lines of `ChatMessageEligibility.allowsPrivateReply` used by history actions. This is a good first issue.

**Files** [`packages/ChatCompactRows/Sources/ChatCompactRows/ChatCompactVisibilityBadge.swift`](../packages/ChatCompactRows/Sources/ChatCompactRows/ChatCompactVisibilityBadge.swift), [`packages/ChatCompactRows/Sources/ChatCompactRows/ChatCompactStickerRow.swift`](../packages/ChatCompactRows/Sources/ChatCompactRows/ChatCompactStickerRow.swift), [`packages/ChatUI/Sources/ChatUI/ChatCompactMediaItem.swift`](../packages/ChatUI/Sources/ChatUI/ChatCompactMediaItem.swift), [`packages/ChatUI/Sources/ChatUI/ChatCompactTextItem.swift`](../packages/ChatUI/Sources/ChatUI/ChatCompactTextItem.swift), [`packages/ChatUI/Sources/ChatUI/ChatMessageMenuItems.swift`](../packages/ChatUI/Sources/ChatUI/ChatMessageMenuItems.swift), [`packages/ChatCore/Sources/ChatCore/ChatMessageEligibility.swift`](../packages/ChatCore/Sources/ChatCore/ChatMessageEligibility.swift), [`packages/ChatUI/Tests/ChatUITests/ChatEphemeralMessageRenderingTests.swift`](../packages/ChatUI/Tests/ChatUITests/ChatEphemeralMessageRenderingTests.swift)

**Expected reduction** About 8 Swift lines.

**Acceptance criteria**

- [ ] Replace all five production calls and the test references with the ChatCore rule. Delete the duplicate and keep the restricted-mode checks at the callers.
- [ ] Run `ChatEphemeralMessageRenderingTests`. Compare menu and accessibility replies for incoming bot messages, outgoing messages, replacements and ordinary rows.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-146"></a>

## 146. Shorten history entry identity comparisons

`ChatHistoryEntryId.isValueEqual` repeats a separate success and failure branch for each of 15 cases. The hash and ordering logic rely on different parts of the payload.

**Files** [`packages/ChatModeTypes/Sources/ChatModeTypes/ChatHistoryEntryId.swift`](../packages/ChatModeTypes/Sources/ChatModeTypes/ChatHistoryEntryId.swift), [`packages/ChatUI/Tests/ChatUITests/ChatHistoryEntryIdTests.swift`](../packages/ChatUI/Tests/ChatUITests/ChatHistoryEntryIdTests.swift)

**Expected reduction** About 65 Swift lines.

**Acceptance criteria**

- [ ] Use one switch over the pair. Preserve stable message IDs, group equality, both parts of media IDs and all index comparisons. Keep `hash(into:)` and `stableIndex` unchanged.
- [ ] Run `ChatHistoryEntryIdTests` and ChatHistoryModel tests. Compare same and different cases, changed message text with a stable ID, distinct media IDs and equal keys in a set.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-147"></a>

## 147. Simplify chat mode comparisons and thread flags

`ChatMode.isValueEqual` repeats seven matches. Four Boolean getters switch over the same optional value already exposed by `threadMode`.

**Files** [`packages/ChatModeTypes/Sources/ChatModeTypes/ChatMode.swift`](../packages/ChatModeTypes/Sources/ChatModeTypes/ChatMode.swift), [`packages/ChatUI/Tests/ChatUITests/ChatModePolicyTests.swift`](../packages/ChatUI/Tests/ChatUITests/ChatModePolicyTests.swift)

**Expected reduction** About 56 Swift lines.

**Acceptance criteria**

- [ ] Compare case pairs once and use the existing thread accessor in the flags. Keep custom contents and custom links equal by case. Compare thread modes by value.
- [ ] Run the `ChatHistoryMediaModeTests` cases in `ChatModePolicyTests.swift` and exercise all case pairs. Check saved, saved-messages, topic and ordinary reply threads separately, including their different `isThreadMode` results.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-148"></a>

## 148. Simplify popular search item equality

`PopularItemType.==` nests three matches. Saved Messages ignores its peer, articles compare the unread count and peer rows compare three fields. This is a good first issue.

**Files** [`packages/ChatListUI/Sources/ChatListUI/PopularPeersRowItem.swift`](../packages/ChatListUI/Sources/ChatListUI/PopularPeersRowItem.swift), [`packages/ChatListUI/Tests/ChatListUITests/SearchPeerContextMenuTests.swift`](../packages/ChatListUI/Tests/ChatListUITests/SearchPeerContextMenuTests.swift)

**Expected reduction** About 14 Swift lines.

**Acceptance criteria**

- [ ] Replace the nested matches with a pair switch and one mismatch path. Keep `Peer.isEqual`, the badge and active flag checks. Leave hashing and menu actions alone.
- [ ] Run `SearchPeerContextMenuTests` and compare pairs with different saved peers, unread counts, badges and active states. Verify mixed cases never match.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-149"></a>

## 149. Choose the restriction duration once for all send permissions

**Folded into [task 176](#task-176)** · [#846](https://github.com/TelegramMessenger/telegram-macos/issues/846)

The 12 branches of `permissionText` repeat the same personal, permanent and default restriction decision, including 12 full-date calls.

**Files** [`packages/ChatModeTypes/Sources/ChatPermissions/GroupPermissions.swift`](../packages/ChatModeTypes/Sources/ChatPermissions/GroupPermissions.swift), [`packages/ChatUI/Tests/ChatUITests/ChatHistoryEntryIdTests.swift`](../packages/ChatUI/Tests/ChatUITests/ChatHistoryEntryIdTests.swift)

**Expected reduction** About 48 Swift lines.

**Acceptance criteria**

- [ ] Keep the localized keys for each media kind. Share the duration decision and format a date only for a finite personal restriction. Preserve the nil result for unsupported flags and the existing media fallback.
- [ ] Run ChatModeTypes tests and `ChatHistoryEntryIdTests`. Compare all 12 kinds with a default ban, a finite ban, 0, Int32.max and no ban. Check generated localization accessors.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-150"></a>

## 150. Share the media exclusions for editing and fact checks

**Folded into [task 176](#task-176)** · [#846](https://github.com/TelegramMessenger/telegram-macos/issues/846)

`canEditMessage` and `canFactCheck` both reject contacts, service actions, maps, dice and instant video. Their poll and animated emoji rules differ.

**Files** [`packages/ChatModeTypes/Sources/ChatModeTypes/MessageUtils/MessagePermissions.swift`](../packages/ChatModeTypes/Sources/ChatModeTypes/MessageUtils/MessagePermissions.swift)

**Expected reduction** About 24 Swift lines.

**Acceptance criteria**

- [ ] Consolidate only the shared media checks. Remove the commented voice rejection. Keep `ignorePoll` specific to editing and preserve all account, time and message restrictions.
- [ ] Build ChatModeTypes and run its tests. Compare both predicates for each excluded kind, voice, ordinary video, animated emoji, stickers and both poll settings.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-151"></a>

## 151. Collapse duplicate media location lookups

The file and image extensions repeat a 12-line `userLocation` getter. Both return the message peer when present and fall back to `.other`. This is a good first issue.

**Files** [`packages/TelegramMediaResources/Sources/TelegramMediaResources/MediaReferenceUserInfo.swift`](../packages/TelegramMediaResources/Sources/TelegramMediaResources/MediaReferenceUserInfo.swift)

**Expected reduction** About 12 Swift lines.

**Acceptance criteria**

- [ ] Use the common media reference type or the existing message accessor for the lookup. Preserve the public getters and keep the distinct file and image content types.
- [ ] Run TelegramMediaResources tests. Build GalleryUI and test both reference kinds with a peer, a missing message ID and a standalone resource.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-152"></a>

## 152. Remove repeated coordinate decoding from recognized text and barcodes

`Point` and `Size` each repeat two Float conversions with zero fallback. Both `Detected` and `Barcode` rebuild four points from those same accessors. This is a good first issue.

**Files** [`packages/OnDeviceSpeech/Sources/OnDeviceSpeech/TextRecognizing/TextRecognizing.swift`](../packages/OnDeviceSpeech/Sources/OnDeviceSpeech/TextRecognizing/TextRecognizing.swift), [`packages/OnDeviceSpeech/Tests/OnDeviceSpeechTests/TextRecognizing/BarcodeRecognitionTests.swift`](../packages/OnDeviceSpeech/Tests/OnDeviceSpeechTests/TextRecognizing/BarcodeRecognitionTests.swift)

**Expected reduction** About 28 Swift lines.

**Acceptance criteria**

- [ ] Use one conversion and one point projection. Retain Float precision, the stored string fields, Codable keys, public corner getters and existing availability guards.
- [ ] Run `BarcodeRecognitionTests` and the OnDeviceSpeech tests. Round-trip an existing detection and barcode, including fractional coordinates and an invalid numeric string.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-153"></a>

## 153. Build scaled wide accents and arrows once

In `makeAccent`, the wide and stretchy-arrow paths repeat 30 nonblank lines from horizontal scaling through script attachment and display metrics.

**Files** [`packages/SwiftMath/Sources/SwiftMath/MathRender/MTTypesetter.swift`](../packages/SwiftMath/Sources/SwiftMath/MathRender/MTTypesetter.swift)

**Expected reduction** About 40 Swift lines.

**Acceptance criteria**

- [ ] Keep font-size padding divisors 10 and 6 distinct. Share the scaled glyph and display construction, apply scripts once and preserve centering for unscaled accents.
- [ ] Build SwiftMath. Compare rendered bounds, baselines and script placement for wide hats, tildes, stretchy arrows and a short vector. Run `ChatRichTextFormulaTests` in the consumer.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-154"></a>

## 154. Share breakable element construction for four math atoms

`tokenizeUnderline`, `tokenizeOverline`, `tokenizeTable` and `tokenizeInner` repeat the same display measurements and source bookkeeping.

**Files** [`packages/SwiftMath/Sources/SwiftMath/MathRender/Tokenization/MTAtomTokenizer.swift`](../packages/SwiftMath/Sources/SwiftMath/MathRender/Tokenization/MTAtomTokenizer.swift)

**Expected reduction** About 44 Swift lines.

**Acceptance criteria**

- [ ] Build the common element once. Preserve table width and moderate penalties, breakable inner groups, original atoms, index ranges and each typesetter’s nil result.
- [ ] Build SwiftMath and run `CanvasFormulaTests`. Compare token ranges, penalties, dimensions and narrow-width line breaks for all four inputs, including a nested group.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-155"></a>

## 155. Use one peer name lookup for admins, folders and storage

Two `peerDisplayName` methods and storage’s `displayName` have identical bodies, including the phone fallback and community case. This is a good first issue.

**Files** [`packages/TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataChannelAdmin.swift`](../packages/TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataChannelAdmin.swift), [`packages/TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataFolders.swift`](../packages/TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataFolders.swift), [`packages/TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataStorage.swift`](../packages/TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataStorage.swift)

**Expected reduction** About 22 Swift lines.

**Acceptance criteria**

- [ ] Keep one implementation in TelegramCoreBackend. Check every caller including promoter names and storage rows. Remove the other two switches without changing emitted keys.
- [ ] Run TelegramCoreBackend tests. Compare records for first-only and last-only names, phone-only and empty users, a group, a channel and a community.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-156"></a>

## 156. Reuse the chat document evaluator for service and empty rows

Both row helpers implement the same `Language` environment as ChatCore’s `ChatPresentationDocument`. One also keeps a manual thread dictionary of runtimes.

**Files** [`packages/ChatMessageContent/Sources/ChatMessageContent/ChatServicePresentation.swift`](../packages/ChatMessageContent/Sources/ChatMessageContent/ChatServicePresentation.swift), [`packages/ChatMessageContent/Sources/ChatMessageContent/ChatEmptyPeerItem.swift`](../packages/ChatMessageContent/Sources/ChatMessageContent/ChatEmptyPeerItem.swift), [`packages/ChatCore/Sources/ChatCore/ChatPresentationDocument.swift`](../packages/ChatCore/Sources/ChatCore/ChatPresentationDocument.swift), [`packages/ChatMessageContent/Sources/ChatMessageContent/Loom/chat.service.presentation.loom`](../packages/ChatMessageContent/Sources/ChatMessageContent/Loom/chat.service.presentation.loom), [`packages/ChatMessageContent/Sources/ChatMessageContent/Loom/chat.history.empty-peer.presentation.loom`](../packages/ChatMessageContent/Sources/ChatMessageContent/Loom/chat.history.empty-peer.presentation.loom)

**Expected reduction** About 33 Swift lines.

**Acceptance criteria**

- [ ] Use the existing evaluator for the two output slots and delete redundant environments and cache plumbing. Preserve zero arguments for empty service facts and one record for empty-peer calls. Check runtime reuse and missing-handler behavior.
- [ ] Run ChatMessageContent tests and the service line case in `ChatHistoryMediaModeTests`. Compare localized integers, text and records across repeated and concurrent calls. Check both rows in day and night.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-157"></a>

## 157. Format the News date fallback in the row document

Swift maintains a `NewsPostDates` formatter cache and sends `dateText`. The row’s `newsTimeText` already selects `timeDate` or `date` and formats every relative interval.

**Files** [`packages/NewsUI/Sources/NewsUI/NewsPostRowItem.swift`](../packages/NewsUI/Sources/NewsUI/NewsPostRowItem.swift), [`packages/NewsUI/Sources/NewsUI/NewsPostCompactRecord.swift`](../packages/NewsUI/Sources/NewsUI/NewsPostCompactRecord.swift), [`packages/NewsUI/Sources/NewsUI/Loom/news.home.loom`](../packages/NewsUI/Sources/NewsUI/Loom/news.home.loom), [`packages/NewsUI/Sources/NewsUI/Loom/news.post.loom`](../packages/NewsUI/Sources/NewsUI/Loom/news.post.loom), [`packages/NewsUI/Sources/NewsUI/Loom/news.home.test.loom`](../packages/NewsUI/Sources/NewsUI/Loom/news.home.test.loom)

**Expected reduction** About 18 Swift lines.

**Acceptance criteria**

- [ ] Use Loom’s localized `formatDate` template `MMMdd` for the fallback. Delete the cache, field and forwarding after checking every producer and consumer. Preserve explicit time text and feed bucket dates.
- [ ] Run `NewsPostBodyTests` and the News home fixture. Compare a missing clock, 6 and 7 days, different post and message timestamps, and two locales with opposite date order in day and night.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-158"></a>

## 158. Use the shared locale and one compact count formatter in Stories

`publishStats` and reaction areas send the decimal separator separately. `storyInputCompactCount` and `reactionCount` contain the same recursive calculation. `app.locale()` exposes the separator.

**Files** [`packages/StoriesUI/Sources/StoriesUI/StoryInputBar.swift`](../packages/StoriesUI/Sources/StoriesUI/StoryInputBar.swift), [`packages/StoriesUI/Sources/StoriesUI/StoryChromeAreas.swift`](../packages/StoriesUI/Sources/StoriesUI/StoryChromeAreas.swift), [`packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.input.loom`](../packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.input.loom), [`packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.chrome.loom`](../packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.chrome.loom), [`packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.input.test.loom`](../packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.input.test.loom), [`packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.chrome.test.loom`](../packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.chrome.test.loom)

**Expected reduction** About 7 Swift and Loom lines.

**Acceptance criteria**

- [ ] Read `app.locale()` once per document and reuse one Loom calculation. Delete the Swift separator fields and one formatter. Keep the shape and positional values aligned and preserve the dot fallback.
- [ ] Run StoriesUI tests and both viewer fixtures. Compare 999, 1,000, 1,599 and 1,000,000 with dot and comma separators. Verify reaction stickers, view and share counts in day and night.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-159"></a>

## 159. Read download size separators from the shared locale

The downloads source constructs a NumberFormatter for `sizeDecimalSeparator`. Only `fileMetadata` reads it. `app.locale()` already publishes the decimal separator. This is a good first issue.

**Files** [`packages/TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataAccountBackend.swift`](../packages/TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataAccountBackend.swift), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.downloads.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.downloads.loom), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.downloads.mock.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.downloads.mock.loom), [`packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.downloads.test.loom`](../packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.downloads.test.loom), [`packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json`](../packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json)

**Expected reduction** About 3 Swift lines.

**Acceptance criteria**

- [ ] Read the shared value with a dot fallback. Drop the field from the source, mock and library summary. Simplify the repeated status assignments into one status and progress pair per case. Keep size rounding, visibility checks, initial unknown status and zero progress outside fetching.
- [ ] Run TelegramCoreBackend tests and the downloads fixture. Compare every status and progress transition. Check 1,126 bytes and 1.5 MB in two locales, including a locale change during a download. Check day and night.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-160"></a>

## 160. Delete the commented incremental secret photo decoder

An entire incremental decoding branch remains inside a block comment in `drawChatSecretPhoto`, between the complete image path and the thumbnail fallback. This is a good first issue.

**Files** [`packages/TelegramMediaImages/Sources/TelegramMediaImages/PhotoImages.swift`](../packages/TelegramMediaImages/Sources/TelegramMediaImages/PhotoImages.swift), [`packages/TelegramMediaImages/Tests/TelegramMediaImagesTests/BlurredImageTests.swift`](../packages/TelegramMediaImages/Tests/TelegramMediaImagesTests/BlurredImageTests.swift)

**Expected reduction** About 9 Swift lines.

**Acceptance criteria**

- [ ] Delete the inactive branch only. Search for `remoteImageSourceCreateIncremental` and check that no active call or decode boundary changes. Keep both blur passes and the fallback.
- [ ] Run `BlurredImageTests` and build TelegramMediaImages. Compare the Swift tokens around the edit and verify thumbnail-only and complete-image previews.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-161"></a>

## 161. Remove duplicate audio renderer setup on play and seek

Initial play and seek completion repeat 19 nonblank lines of renderer setup, queued callbacks and context startup.

**Files** [`packages/MediaPlayerCore/Sources/MediaPlayerCore/MediaPlayer.swift`](../packages/MediaPlayerCore/Sources/MediaPlayerCore/MediaPlayer.swift), [`packages/MediaPlayerCore/Tests/MediaPlayerCoreTests/MediaPlayerAudioRendererTests.swift`](../packages/MediaPlayerCore/Tests/MediaPlayerCoreTests/MediaPlayerAudioRendererTests.swift), [`packages/MediaPlayerCore/Tests/MediaPlayerCoreTests/MediaPlayerSurfaceTests.swift`](../packages/MediaPlayerCore/Tests/MediaPlayerCoreTests/MediaPlayerSurfaceTests.swift)

**Expected reduction** About 18 Swift lines.

**Acceptance criteria**

- [ ] Share construction inside the player. Preserve weak captures, queue affinity, pause on session loss and the muted restart. Leave renderer reuse, flush and timebase selection at their current call sites.
- [ ] Run `MediaPlayerAudioRendererTests` and `MediaPlayerSurfaceTests`. Test first play, seek with and without audio, rate changes and teardown with queued callbacks. Check that each renderer starts once.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-162"></a>

## 162. Share the WebM end-frame bookkeeping

`WebmExportRenderer` and `WebmRenderer` repeat the stored frame check and the entire `reachedEnd` implementation.

**Files** [`packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift`](../packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift), [`packages/LottiePlayer/Tests/LottiePlayerTests/LottiePlayerStateTests.swift`](../packages/LottiePlayer/Tests/LottiePlayerTests/LottiePlayerStateTests.swift)

**Expected reduction** About 14 Swift lines.

**Acceptance criteria**

- [ ] Keep one first-positive-frame rule and one cache update path. Preserve per-instance atomic state, frame rate and the distinction between waiting, failure and end of stream. Leave both decoders untouched.
- [ ] Run `LottiePlayerStateTests`. Exercise frame zero, a cached positive end, repeated end notifications and conflicting later indices for both renderers. Check cache writes and loop boundaries.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-163"></a>

## 163. Share the UTF-8 write loop across JSON and HTML export

The two writers repeat the same partial-write loop, including interrupted calls and the zero-byte failure path.

**Files** [`packages/ChatExportUI/Sources/ChatExportUI/ExportJsonWriter.swift`](../packages/ChatExportUI/Sources/ChatExportUI/ExportJsonWriter.swift), [`packages/ChatExportUI/Sources/ChatExportUI/ChatExportHtmlWriter.swift`](../packages/ChatExportUI/Sources/ChatExportUI/ChatExportHtmlWriter.swift), [`packages/ChatExportUI/Tests/ChatExportUITests/ExportJsonWriterTests.swift`](../packages/ChatExportUI/Tests/ChatExportUITests/ExportJsonWriterTests.swift), [`packages/ChatExportUI/Tests/ChatExportUITests/ChatExportHtmlWriterTests.swift`](../packages/ChatExportUI/Tests/ChatExportUITests/ChatExportHtmlWriterTests.swift)

**Expected reduction** About 9 Swift lines.

**Acceptance criteria**

- [ ] Use one throwing file write operation for the shared loop. Keep the JSON writer’s first-error handling and the HTML writer’s immediate throw. Preserve the existing missing-handle behavior of each writer.
- [ ] Run `ExportJsonWriterTests` and `ChatExportHtmlWriterTests`. Compare output bytes for large multibyte strings and exercise a failing file descriptor. Verify that failure cannot report a successful export.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-164"></a>

## 164. Share journey completion and observer cleanup

Five journey types repeat the same `finish` and `discard` sequence. Their individual `revokeAnalytics` methods reset different state.

**Files** [`packages/AppAnalytics/Sources/AppAnalytics/AnalyticsShareJourney.swift`](../packages/AppAnalytics/Sources/AppAnalytics/AnalyticsShareJourney.swift), [`packages/AppAnalytics/Sources/AppAnalytics/AnalyticsPreparedShareJourney.swift`](../packages/AppAnalytics/Sources/AppAnalytics/AnalyticsPreparedShareJourney.swift), [`packages/AppAnalytics/Sources/AppAnalytics/AnalyticsForwardPickerJourney.swift`](../packages/AppAnalytics/Sources/AppAnalytics/AnalyticsForwardPickerJourney.swift), [`packages/AppAnalytics/Sources/AppAnalytics/AnalyticsRecordingJourney.swift`](../packages/AppAnalytics/Sources/AppAnalytics/AnalyticsRecordingJourney.swift), [`packages/AppAnalytics/Sources/AppAnalytics/AnalyticsStickerJourney.swift`](../packages/AppAnalytics/Sources/AppAnalytics/AnalyticsStickerJourney.swift)

**Expected reduction** About 30 Swift lines.

**Acceptance criteria**

- [ ] Consolidate the shared sequence within AppAnalytics. Detach the flow before revocation, remove the observer before completion and preserve synchronized discard. Leave journey-specific resets and event names intact.
- [ ] Run the five corresponding journey test classes and `AnalyticsPrivacyTests`. Compare ordered events for success, failure, repeated cancellation and revocation. Verify zero retained state after teardown.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-165"></a>

## 165. Apply shared open and save panel options once

`open` and `save` repeat the directory, message, prompt, appearance and presentation callback setup in MacFilePanels. This is a good first issue.

**Files** [`packages/PlatformMac/Sources/PlatformMac/MacFilePanels.swift`](../packages/PlatformMac/Sources/PlatformMac/MacFilePanels.swift), [`packages/PlatformMac/Tests/PlatformMacTests/MacPlatformTests.swift`](../packages/PlatformMac/Tests/PlatformMacTests/MacPlatformTests.swift)

**Expected reduction** About 10 Swift lines.

**Acceptance criteria**

- [ ] Fold the repeated assignments into the existing private setup path. Keep content-type availability checks, multiple selection, save names and the URL versus URL-array results distinct.
- [ ] Run `MacPlatformTests` and build PlatformMac. Test open and save with missing and supplied options, sheet and floating hosts, acceptance and cancellation. Verify callback order and single delivery.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-166"></a>

## 166. Share the News feed reader and wheel fixture

Both suites build a synthetic News row and a nested Reader. Their reading-row, frame and wheel helpers share a 41-line block.

**Files** [`packages/NewsUI/Tests/NewsUITests/NewsFeedListMergeHoldTests.swift`](../packages/NewsUI/Tests/NewsUITests/NewsFeedListMergeHoldTests.swift), [`packages/NewsUI/Tests/NewsUITests/NewsFeedListTouchStopTests.swift`](../packages/NewsUI/Tests/NewsUITests/NewsFeedListTouchStopTests.swift)

**Expected reduction** About 85 Swift lines.

**Acceptance criteria**

- [ ] Keep one test fixture with explicit choices for the swipe area and momentum. Remove the duplicate row and driver code. Keep each test’s scroll phases, offsets and assertions visible.
- [ ] Run `NewsFeedListMergeHoldTests` and `NewsFeedListTouchStopTests` separately and together. Confirm the same six tests run, including paused drag, stop during glide and prepend anchoring.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-167"></a>

## 167. Use one rendered frame fixture for single and waiting frames

`SingleFrame` and `WaitingFrame` are identical 17-line local implementations of `RenderedFrame` in two tests. This is a good first issue.

**Files** [`packages/LottiePlayer/Tests/LottiePlayerTests/LottiePlayerStateTests.swift`](../packages/LottiePlayer/Tests/LottiePlayerTests/LottiePlayerStateTests.swift)

**Expected reduction** About 17 Swift lines.

**Acceptance criteria**

- [ ] Keep one private fixture in the test class. Remove the second definition and preserve separate immediate and callback-driven containers. Give every test fresh frame instances.
- [ ] Run `LottiePlayerStateTests` and check that frame zero is displayed, waiting uses the availability callback and the busy-poll guard still fails on repeated requests.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-168"></a>

## 168. Share the two-paragraph canvas fixture

Three `canvas()` helpers set up the same Alpha and Beta paragraphs, block IDs, 300-point width, frame and first layout. This is a good first issue.

**Files** [`packages/RichTextEditorViews/Tests/RichTextEditorViewsTests/CanvasNavigationTests.swift`](../packages/RichTextEditorViews/Tests/RichTextEditorViewsTests/CanvasNavigationTests.swift), [`packages/RichTextEditorViews/Tests/RichTextEditorViewsTests/CanvasTextInputClientTests.swift`](../packages/RichTextEditorViews/Tests/RichTextEditorViewsTests/CanvasTextInputClientTests.swift), [`packages/RichTextEditorViews/Tests/RichTextEditorViewsTests/CanvasTextInputTests.swift`](../packages/RichTextEditorViews/Tests/RichTextEditorViewsTests/CanvasTextInputTests.swift)

**Expected reduction** About 18 Swift lines.

**Acceptance criteria**

- [ ] Keep one helper in the editor test target. Delete the duplicates while retaining a fresh session per call, layout before selection and the original macOS availability.
- [ ] Run `CanvasNavigationTests`, `CanvasTextInputClientTests` and `CanvasTextInputTests` together and independently. Check caret movement, cross-paragraph ranges and marked text without changing assertions.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-169"></a>

## 169. Reuse feed setup in pointer and selection tests

Three tests repeat `Space` and `pump`. The pointer and selection harnesses also repeat slot attachment, the wait for rendering and window cleanup.

**Files** [`packages/HTMLBubbles/Tests/HTMLBubblesTests/WidgetPointerStateTests.swift`](../packages/HTMLBubbles/Tests/HTMLBubblesTests/WidgetPointerStateTests.swift), [`packages/HTMLBubbles/Tests/HTMLBubblesTests/WidgetTextSelectionWindowTests.swift`](../packages/HTMLBubbles/Tests/HTMLBubblesTests/WidgetTextSelectionWindowTests.swift), [`packages/HTMLBubbles/Tests/HTMLBubblesTests/RemoteDocumentTests.swift`](../packages/HTMLBubbles/Tests/HTMLBubblesTests/RemoteDocumentTests.swift)

**Expected reduction** About 42 Swift lines.

**Acceptance criteria**

- [ ] Share the feed fixture and common attach and detach steps. Preserve each HTML sample, appearance and event sequence. Keep service isolation and the load and render checks. Release slots even on setup failure.
- [ ] Run `WidgetPointerStateTests`, `WidgetTextSelectionWindowTests` and `RemoteDocumentTests` twice in one process. Check hover, drag selection, placeholder rendering and absence of leftover feed slots.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-170"></a>

## 170. Share button and overlay test setup and mouse events

Button and overlay tests have the same 240 × 120 window setup. All five suites repeat a mouse event helper that converts element coordinates. This is a good first issue.

**Files** [`packages/LoomTelegram/Tests/LoomTelegramUITests/ButtonStateTests.swift`](../packages/LoomTelegram/Tests/LoomTelegramUITests/ButtonStateTests.swift), [`packages/LoomTelegram/Tests/LoomTelegramUITests/OverlayTests.swift`](../packages/LoomTelegram/Tests/LoomTelegramUITests/OverlayTests.swift), [`packages/LoomTelegram/Tests/LoomTelegramUITests/ButtonContentStateTests.swift`](../packages/LoomTelegram/Tests/LoomTelegramUITests/ButtonContentStateTests.swift), [`packages/LoomTelegram/Tests/LoomTelegramUITests/PressScaleTests.swift`](../packages/LoomTelegram/Tests/LoomTelegramUITests/PressScaleTests.swift), [`packages/LoomTelegram/Tests/LoomTelegramUITests/SelectionControlsTests.swift`](../packages/LoomTelegram/Tests/LoomTelegramUITests/SelectionControlsTests.swift)

**Expected reduction** About 24 Swift lines.

**Acceptance criteria**

- [ ] Reuse one test helper for the matching setup and event construction. Keep differing view sizes, prelude choices, horizontal offsets and per-test window ownership. Retain the explicit release checks.
- [ ] Run the five named suites together and individually. Verify clicks, dragged switches, canceled presses, overlay dismissal and deallocation. Keep the same test count and assertions.
- [ ] Build the affected targets and run `tools/tgcheck --changed`. Report the line delta against your base.

<a id="task-171"></a>

## 171. Move media viewer controls and playback timing into Loom

Give every host the same show, hide, seek and keyboard behavior. The viewer currently keeps animation phases and playback clock decisions in Swift alongside the documents.

**Expert · 100 points · 4 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/GalleryUI/Sources/GalleryUI/GalleryControls.swift`](../packages/GalleryUI/Sources/GalleryUI/GalleryControls.swift), [`packages/GalleryUI/Sources/GalleryUI/GalleryViewer.swift`](../packages/GalleryUI/Sources/GalleryUI/GalleryViewer.swift), [`packages/GalleryUI/Sources/GalleryUI/GalleryVideoPlayback.swift`](../packages/GalleryUI/Sources/GalleryUI/GalleryVideoPlayback.swift), [`packages/GalleryUI/Sources/GalleryUI/Loom/gallery.controls.loom`](../packages/GalleryUI/Sources/GalleryUI/Loom/gallery.controls.loom), [`packages/GalleryUI/Sources/GalleryUI/Loom/gallery.video.loom`](../packages/GalleryUI/Sources/GalleryUI/Loom/gallery.video.loom)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/loom/design/guidelines.md`](loom/design/guidelines.md), [`docs/loom/design/snippets.md`](loom/design/snippets.md), [`docs/loom/skins/architecture.md`](loom/skins/architecture.md). Include the cases and file lists from [#681](https://github.com/TelegramMessenger/telegram-macos/issues/681), [#694](https://github.com/TelegramMessenger/telegram-macos/issues/694), [#695](https://github.com/TelegramMessenger/telegram-macos/issues/695).

**Acceptance criteria**

- [ ] Own transitions, idle deadlines and the scrubber clock in the documents. Keep player effects and caption restoration in Swift. Use Platform.current.application to exclude the viewer from competing windows and preserve key routing.
- [ ] Extend `GalleryInteractionPolicyTests` with two windows, hidden candidates and a detached viewer. Replay hover, reopen during fade, reduced motion, buffering, backward seek and zero duration with a manual clock. Assert no stale hide or clock jump.
- [ ] Use shared skin contracts and typed raw bindings. Delete replaced Swift in each PR. Compare day and night shots in an isolated profile and run both skin lints. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Switch keyboard eligibility to the platform query with fake window tests.
2. Migrate controls visibility and timeouts with transition fixtures.
3. Migrate scrubber timing with deterministic player samples and remove the fallback.

<a id="task-172"></a>

## 172. Render the canvas overlay family once for preview and export

Make camera insets, reactions, weather, locations and link cards portable. Running the same Loom components in the editor and exporter prevents a saved story from changing appearance.

**Expert · 100 points · 5 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasModel.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasModel.swift), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.surface.loom`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.surface.loom), [`packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.story_link.loom`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.story_link.loom)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/loom/design/guidelines.md`](loom/design/guidelines.md), [`docs/loom/design/snippets.md`](loom/design/snippets.md), [`docs/loom/skins/architecture.md`](loom/skins/architecture.md). Include the cases and file lists from [#717](https://github.com/TelegramMessenger/telegram-macos/issues/717), [#718](https://github.com/TelegramMessenger/telegram-macos/issues/718), [#719](https://github.com/TelegramMessenger/telegram-macos/issues/719), [#720](https://github.com/TelegramMessenger/telegram-macos/issues/720), [#721](https://github.com/TelegramMessenger/telegram-macos/issues/721).

**Acceptance criteria**

- [ ] Use shared components for all five entities. Delete their Swift painters and masks. Preserve stored transforms, the 1080 px camera bound, transparent corners, upright emoji, units, text direction and link destinations.
- [ ] Extend `ImageCanvasLoomScreensTests`. Save and reload rotated drafts at two scales. Compare preview and export bounds within one output pixel for missing frames, long RTL labels and both temperature units. Show zero remaining drawing hits in the five entity files with `tools/lint-native-ui --all`.
- [ ] Use shared skin contracts and typed raw bindings. Delete replaced Swift in each PR. Compare day and night shots in an isolated profile and run both skin lints. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Ship circular camera clipping with portrait and landscape goldens.
2. Migrate mirrored reactions with alpha checks.
3. Replace weather and location drawing with measured badges.
4. Unify preview and exported link cards with multiline and image-free cases.

<a id="task-173"></a>

## 173. Give media and feed clients one window visibility lifecycle

Hosts need a portable way to stop hidden work. Replace direct window notifications in neural effects, both HTML previews, News, chat history and Instant Page GIF playback.

**Hard · 50 points · 3 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/NeuralActivityViews/Sources/NeuralActivityViews/ChatNeuralWindowWatch.swift`](../packages/NeuralActivityViews/Sources/NeuralActivityViews/ChatNeuralWindowWatch.swift), [`packages/ChatUI/Sources/ChatUI/ChatController+HistoryQueries.swift`](../packages/ChatUI/Sources/ChatUI/ChatController+HistoryQueries.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/ARCHITECTURE.md`](ARCHITECTURE.md). Include the cases and file lists from [#674](https://github.com/TelegramMessenger/telegram-macos/issues/674), [#675](https://github.com/TelegramMessenger/telegram-macos/issues/675), [#676](https://github.com/TelegramMessenger/telegram-macos/issues/676), [#677](https://github.com/TelegramMessenger/telegram-macos/issues/677), [#679](https://github.com/TelegramMessenger/telegram-macos/issues/679).

**Acceptance criteria**

- [ ] Expose current focus, occlusion and minimization with a cancellable per-window observation. Preserve separate application activity, read tracking, playback and decode policy. Remove native window observations in all six consumers.
- [ ] Replay visible focus loss, minimize, covered restore, reveal, rebind and double detach with two fake windows. Assert exact read, decode and playback transitions, no callbacks from the old window and zero live tokens after close.
- [ ] Supply headless tests and keep native conversion in PlatformMac. Run `python3 -B tools/lint-platform --ci` and report the reduction in direct calls. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Deliver the observation and migrate neural effects with cancellation tests.
2. Migrate interactive and passive HTML previews and GIF playback.
3. Switch News read tracking and history decode demand with event traces.

<a id="task-174"></a>

## 174. Route contextual menu input through one portable presenter boundary

Keyboard and pointer menus should land on the same item on every host. Replace synthetic mouse events across Loom menus, composer, chat headers, rows, editors, attachments and search.

**Expert · 100 points · 4 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacInput.swift`](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift), [`packages/InputDataUI/Sources/InputDataUI/LoomScreenController+Menu.swift`](../packages/InputDataUI/Sources/InputDataUI/LoomScreenController+Menu.swift), [`packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputSendModel.swift`](../packages/ChatInputPanel/Sources/ChatInputPanel/ChatInputSendModel.swift), [`packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnRowNative.swift`](../packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnRowNative.swift), [`packages/ChatListUI/Sources/ChatListUI/SearchController.swift`](../packages/ChatListUI/Sources/ChatListUI/SearchController.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/ARCHITECTURE.md`](ARCHITECTURE.md). Include the cases and file lists from [#683](https://github.com/TelegramMessenger/telegram-macos/issues/683), [#684](https://github.com/TelegramMessenger/telegram-macos/issues/684), [#685](https://github.com/TelegramMessenger/telegram-macos/issues/685), [#686](https://github.com/TelegramMessenger/telegram-macos/issues/686), [#687](https://github.com/TelegramMessenger/telegram-macos/issues/687), [#688](https://github.com/TelegramMessenger/telegram-macos/issues/688).

**Acceptance criteria**

- [ ] Carry window identity, local anchor, button, phase, time, click count and modifiers through Platform.current.input. Prefer supplied events and preserve each missing-event fallback. Remove all 14 `NSEvent.mouseEvent(` sites in the listed issue scopes without posting global events.
- [ ] Record requests at 1× and 2× with shifted origins, scrolled rows, keyboard invocation, both buttons, empty menus and detached targets. Assert the expected item and anchor, at most one menu and no accidental send.
- [ ] Supply headless tests and keep native conversion in PlatformMac. Run `python3 -B tools/lint-platform --ci` and report the reduction in direct calls. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Ship the request, Mac binding and headless recorder with the Loom presenter.
2. Migrate composer and header triggers with coordinate tests.
3. Migrate drawn rows, hosted rows and previews.
4. Switch editor, attachment and cutout menus.
5. Switch peer lists and search with keyboard tests.

<a id="task-175"></a>

## 175. Resolve overlay window ownership and hit testing through PlatformServices

Calls, picture in picture, the assistant and Stories need to know which window owns an interaction. Hosts should answer that without exposing a global native window list to features.

**Hard · 50 points · 3 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformMac/Sources/PlatformMac/MacApplication.swift`](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift), [`packages/CallVideoLayer/Sources/CallWindowTransition.swift`](../packages/CallVideoLayer/Sources/CallWindowTransition.swift), [`packages/PrivateCallScreen/Sources/PeerCallScreen.swift`](../packages/PrivateCallScreen/Sources/PeerCallScreen.swift), [`packages/GalleryUI/Sources/GalleryUI/PIPVideoWindow.swift`](../packages/GalleryUI/Sources/GalleryUI/PIPVideoWindow.swift), [`packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift), [`packages/StoriesUI/Sources/StoriesUI/StoryViewerSurface.swift`](../packages/StoriesUI/Sources/StoriesUI/StoryViewerSurface.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/ARCHITECTURE.md`](ARCHITECTURE.md). Include the cases and file lists from [#672](https://github.com/TelegramMessenger/telegram-macos/issues/672), [#680](https://github.com/TelegramMessenger/telegram-macos/issues/680), [#682](https://github.com/TelegramMessenger/telegram-macos/issues/682).

**Acceptance criteria**

- [ ] Support local point hits, active presentation identity and reactions-window presence. Remove direct window enumeration, key-window and point queries in these paths. Keep assistant fallback, PiP hover, transition visibility and the story volume exception.
- [ ] Test a negative-origin display, overlapping, foreign and hidden windows, missing key window and reactions dismissal during another pause. Verify correct presentation exactly once and no retained windows after close.
- [ ] Supply headless tests and keep native conversion in PlatformMac. Run `python3 -B tools/lint-platform --ci` and report the reduction in direct calls. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Add local point queries and switch call and PiP hit testing.
2. Route assistant presentation through the active identity with fallback tests.
3. Use scoped menu presence for Stories and verify pause and resume.

<a id="task-176"></a>

## 176. Unify message action eligibility across chat rows and menus

Give future hosts one answer for private replies, editing, fact checks and restricted sends. Remove divergent policy branches so a menu and an accessible row cannot disagree.

**Hard · 50 points · 3 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/ChatCore/Sources/ChatCore/ChatMessageEligibility.swift`](../packages/ChatCore/Sources/ChatCore/ChatMessageEligibility.swift), [`packages/ChatModeTypes/Sources/ChatModeTypes/MessageUtils/MessagePermissions.swift`](../packages/ChatModeTypes/Sources/ChatModeTypes/MessageUtils/MessagePermissions.swift), [`packages/ChatModeTypes/Sources/ChatPermissions/GroupPermissions.swift`](../packages/ChatModeTypes/Sources/ChatPermissions/GroupPermissions.swift), [`packages/ChatUI/Sources/ChatUI/ChatMessageMenuItems.swift`](../packages/ChatUI/Sources/ChatUI/ChatMessageMenuItems.swift), [`packages/ChatUI/Tests/ChatUITests/ChatEphemeralMessageRenderingTests.swift`](../packages/ChatUI/Tests/ChatUITests/ChatEphemeralMessageRenderingTests.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/HOW_TO.md`](HOW_TO.md). Include the cases and file lists from [#804](https://github.com/TelegramMessenger/telegram-macos/issues/804), [#808](https://github.com/TelegramMessenger/telegram-macos/issues/808), [#809](https://github.com/TelegramMessenger/telegram-macos/issues/809).

**Acceptance criteria**

- [ ] Use ChatCore for all five private-reply callers. Share media exclusions without changing edit-only poll handling. Resolve restriction duration once across all 12 media kinds. Keep account rules, localized keys and unsupported flags intact.
- [ ] Run ChatModeTypes tests, `ChatEphemeralMessageRenderingTests` and `ChatHistoryEntryIdTests`. Compare menu and accessibility results for bot, replacement and outgoing rows, voice, stickers and polls. Check default, finite, zero, maximum and absent bans and generated strings.
- [ ] Preserve coverage, report net deletions and run `python3 -B tools/lint-swift-size --update-baseline` and `--ci`. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Delete duplicate private-reply logic and test row and menu parity.
2. Consolidate eligibility for edits and fact checks with paired media cases.
3. Collapse duration branches and verify every send restriction against the previous output.

<a id="task-177"></a>

## 177. Make pointer capture and target selection portable across history and pickers

Run the complete hit decision for history indicators, picker previews and link progress without native views. Linux hosts need the same ownership rules when a press moves outside its target.

**Hard · 50 points · 3 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/ChatCore/Sources/ChatCore/ChatHistoryScrollerGesture.swift`](../packages/ChatCore/Sources/ChatCore/ChatHistoryScrollerGesture.swift), [`packages/EntertainmentUI/Sources/EntertainmentUI/PickerPressPreview.swift`](../packages/EntertainmentUI/Sources/EntertainmentUI/PickerPressPreview.swift), [`packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnLinkProgress.swift`](../packages/ChatDrawnRows/Sources/ChatDrawnRows/ChatLoomDrawnLinkProgress.swift), [`packages/ChatCore/Package.swift`](../packages/ChatCore/Package.swift), [`packages/EntertainmentUI/Package.swift`](../packages/EntertainmentUI/Package.swift), [`packages/ChatDrawnRows/Package.swift`](../packages/ChatDrawnRows/Package.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/ARCHITECTURE.md`](ARCHITECTURE.md). Include the cases and file lists from [#723](https://github.com/TelegramMessenger/telegram-macos/issues/723), [#726](https://github.com/TelegramMessenger/telegram-macos/issues/726), [#727](https://github.com/TelegramMessenger/telegram-macos/issues/727).

**Acceptance criteria**

- [ ] Use dependency-free targets in the owning packages. Pass rectangles, keys, visibility and phases. Keep conversion, weak references, media lookup and dispatch at the edges. Preserve first eligible picker hits and last matching link precedence.
- [ ] Run `swift test` in each package with Linux manifests resolving only portable targets. Replay the last 12 points, one-point overflow, pressure and double release, clipped or unresolved cells, overlapping links and release on another anchor. Match the Mac target IDs and capture transitions.
- [ ] Run the portable suites on Linux and affected Mac package tests. Delete the original decisions and report Swift line deltas. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Ship the history capture reducer with drag traces and its Mac adapter.
2. Switch all picker previews to ordered hit records and test clipping.
3. Switch progress anchors to portable geometry and test nested links.

<a id="task-178"></a>

## 178. Finish the Instant View reader and navigation migration to Loom

Let desktop and mobile hosts reuse the article, inline preview and reader stack. Move the remaining presentation choices out of article assembly and the Swift navigation stack.

**Expert · 100 points · 5 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/InstantPageUI/Sources/InstantPageUI/InstantPageArticle.swift`](../packages/InstantPageUI/Sources/InstantPageUI/InstantPageArticle.swift), [`packages/InstantPageUI/Sources/InstantPageUI/InstantPageStack.swift`](../packages/InstantPageUI/Sources/InstantPageUI/InstantPageStack.swift), [`packages/InstantPageUI/Sources/InstantPageUI/InstantPageFind.swift`](../packages/InstantPageUI/Sources/InstantPageUI/InstantPageFind.swift), [`packages/InstantPageUI/Sources/InstantPageUI/InstantPageInlineDocument.swift`](../packages/InstantPageUI/Sources/InstantPageUI/InstantPageInlineDocument.swift), [`packages/InstantPageUI/Sources/InstantPageUI/Loom/instantPage.article.loom`](../packages/InstantPageUI/Sources/InstantPageUI/Loom/instantPage.article.loom), [`packages/InstantPageUI/Sources/InstantPageUI/Loom/instantPage.inline.loom`](../packages/InstantPageUI/Sources/InstantPageUI/Loom/instantPage.inline.loom), [`packages/InstantPageUI/Sources/InstantPageUI/Loom/instantPage.instantView.loom`](../packages/InstantPageUI/Sources/InstantPageUI/Loom/instantPage.instantView.loom)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/loom/design/guidelines.md`](loom/design/guidelines.md), [`docs/loom/design/snippets.md`](loom/design/snippets.md), [`docs/loom/skins/architecture.md`](loom/skins/architecture.md).

**Acceptance criteria**

- [ ] Derive headings, quotes, captions, collapsed details, find counters and chrome from raw blocks and events. Restore anchor, expansion and scroll state on back. Keep fetch, media playback, secure embed handling and navigation effects at the edge. Exclude the separate font-trait work in [#625](https://github.com/TelegramMessenger/telegram-macos/issues/625).
- [ ] Extend `InstantPageLoomScreensTests` and `InstantPageStackTests`. Replay nested details, RTL links, missing media, zero matches, repeated forward/back and width changes. Verify the same block is visible on return and a link opens once. Run embed lockdown tests.
- [ ] Use shared skin contracts and typed raw bindings. Delete replaced Swift in each PR. Compare day and night shots in an isolated profile and run both skin lints. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Migrate article text and caption assembly with block fixtures.
2. Share inline preview and full-page media presentation.
3. Move find, detail expansion and anchor decisions with interaction tests.
4. Move stack chrome and restoration rules with navigation replay.

<a id="task-179"></a>

## 179. Move emoji and sticker picker presentation into the panel documents

Give the composer, reaction popup and status picker the same catalog and selection behavior on every host. Finish the work already started in the panel rules and viewport documents.

**Expert · 100 points · 5 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/EntertainmentUI/Sources/EntertainmentUI/EmojiesLoomSession.swift`](../packages/EntertainmentUI/Sources/EntertainmentUI/EmojiesLoomSession.swift), [`packages/EntertainmentUI/Sources/EntertainmentUI/PanelSearchState.swift`](../packages/EntertainmentUI/Sources/EntertainmentUI/PanelSearchState.swift), [`packages/EntertainmentUI/Sources/EntertainmentUI/PanelViewportPlanner.swift`](../packages/EntertainmentUI/Sources/EntertainmentUI/PanelViewportPlanner.swift), [`packages/EntertainmentUI/Sources/EntertainmentUI/PanelReactionBuckets.swift`](../packages/EntertainmentUI/Sources/EntertainmentUI/PanelReactionBuckets.swift), [`packages/EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.emojies.loom`](../packages/EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.emojies.loom), [`packages/EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.stickers.loom`](../packages/EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.stickers.loom), [`packages/EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.reactions.popup.loom`](../packages/EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.reactions.popup.loom)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/loom/design/guidelines.md`](loom/design/guidelines.md), [`docs/loom/design/snippets.md`](loom/design/snippets.md), [`docs/loom/skins/architecture.md`](loom/skins/architecture.md).

**Acceptance criteria**

- [ ] Derive sections, tabs, recents, premium visibility, empty and loading states, deduplication and selection from keyed data in Loom. Reuse existing plans. Keep fetching, media lifetimes and sending in Swift. Leave press hit testing to [task 177](#task-177).
- [ ] Add panel flow cases and run `EntertainmentHostedPageViewTests` and `ReactionsWindowContentViewTests`. Replay a stale search, duplicate page, pack install, entitlement change and reopen. Assert selected key, scroll anchor and one send. Compare Release opening and scrolling with 100 packs.
- [ ] Use shared skin contracts and typed raw bindings. Delete replaced Swift in each PR. Compare day and night shots in an isolated profile and run both skin lints. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Move pack tabs and recents assembly with stable-key tests.
2. Migrate search pagination and empty states for both catalogs.
3. Unify reaction and status filtering and selection.
4. Let the documents reconcile viewport and tab changes and delete duplicate planning.

<a id="task-180"></a>

## 180. Finish the Stories viewer state machine in Loom

Make the story stage, caption, controls and reply surface behave consistently with touch and pointer input. Swift still coordinates page changes, pauses and overlay lifetimes.

**Expert · 100 points · 5 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/StoriesUI/Sources/StoriesUI/StoryViewerSurface.swift`](../packages/StoriesUI/Sources/StoriesUI/StoryViewerSurface.swift), [`packages/StoriesUI/Sources/StoriesUI/StoryChromeCaption.swift`](../packages/StoriesUI/Sources/StoriesUI/StoryChromeCaption.swift), [`packages/StoriesUI/Sources/StoriesUI/StoryInputBar.swift`](../packages/StoriesUI/Sources/StoriesUI/StoryInputBar.swift), [`packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.stage.loom`](../packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.stage.loom), [`packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.chrome.loom`](../packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.chrome.loom), [`packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.clock.loom`](../packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.clock.loom), [`packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.input.loom`](../packages/StoriesUI/Sources/StoriesUI/Loom/stories.viewer.input.loom)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/loom/design/guidelines.md`](loom/design/guidelines.md), [`docs/loom/design/snippets.md`](loom/design/snippets.md), [`docs/loom/skins/architecture.md`](loom/skins/architecture.md).

**Acceptance criteria**

- [ ] Own page selection, drag cancellation, caption expansion, tooltip dismissal, reply focus and pause reasons in Loom. Consume menu facts without changing window lookup, strip gestures, count formatting or paid-reply policy. Retain playback, recording and read effects in Swift.
- [ ] Run `StoryViewerWiringTests`, `StoryPlaybackAndGlitchTests` and `StoryCaptionAccessibilityTests`. Replay interrupted swipes, overlapping blockers, stale media completion, skip and close while focused. Assert one advance and read per eligible story and no active timer after close.
- [ ] Use shared skin contracts and typed raw bindings. Delete replaced Swift in each PR. Compare day and night shots in an isolated profile and run both skin lints. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Move stage paging and canceled gestures with keyed fixtures.
2. Consolidate pause and progress transitions using a manual clock.
3. Migrate caption and tooltip visibility with accessibility checks.
4. Move reply focus and recording chrome with dismissal tests.

<a id="task-181"></a>

## 181. Complete group call stage and participant controls in Loom

Allow a host to present a live group call from participant and device facts. Remove remaining Swift choices about the stage, action menus and control visibility.

**Expert · 100 points · 4 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/GroupCallScreenUI/Sources/GroupCallScreenUI/GroupCallLoomSession.swift`](../packages/GroupCallScreenUI/Sources/GroupCallScreenUI/GroupCallLoomSession.swift), [`packages/GroupCallScreenUI/Sources/GroupCallScreenUI/GroupCallFacts.swift`](../packages/GroupCallScreenUI/Sources/GroupCallScreenUI/GroupCallFacts.swift), [`packages/GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.loom`](../packages/GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.loom), [`packages/GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.roster.loom`](../packages/GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.roster.loom), [`packages/GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.spotlight.loom`](../packages/GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.spotlight.loom), [`packages/GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.tiles.loom`](../packages/GroupCallScreenUI/Sources/GroupCallScreenUI/Loom/calls.groupcall.tiles.loom)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/loom/design/guidelines.md`](loom/design/guidelines.md), [`docs/loom/design/snippets.md`](loom/design/snippets.md), [`docs/loom/skins/architecture.md`](loom/skins/architecture.md).

**Acceptance criteria**

- [ ] Use existing roster, tile and spotlight contracts for pinning, speaking, sharing and participant actions. Derive hover, idle and narrow-window states in Loom. Keep permissions, subscriptions, push-to-talk input, media renderers and call commands in their adapters.
- [ ] Extend `GroupCallCompactionTests` and run `GroupVideoCoverageTests`. Replay 1, 4 and 25 participants, a departing pinned speaker, screen-share start and stop, reconnect and denied mic. Check tile keys, accessible actions and one video request per visible endpoint. Compare Release layout and memory after leaving.
- [ ] Use shared skin contracts and typed raw bindings. Delete replaced Swift in each PR. Compare day and night shots in an isolated profile and run both skin lints. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Migrate participant actions with role and mute fixtures.
2. Unify stage selection, pin and share transitions.
3. Move responsive control visibility and idle timers and verify teardown.

<a id="task-182"></a>

## 182. Make the entire PlatformServices contract and headless provider portable

Linux and Windows providers need to import the actual service contracts. CoreGraphics image, glass color and display types currently cross that boundary even in headless builds.

**Expert · 100 points · 4 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/PlatformServices/Package.swift`](../packages/PlatformServices/Package.swift), [`packages/PlatformServices/Sources/PlatformServices/Platform.swift`](../packages/PlatformServices/Sources/PlatformServices/Platform.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformGlass.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformGlass.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformPasteboard.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformPasteboard.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformScreens.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformScreens.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformWorkspace.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformWorkspace.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift), [`packages/PlatformServices/Tests/PlatformServicesTests/PlatformRegistryTests.swift`](../packages/PlatformServices/Tests/PlatformServicesTests/PlatformRegistryTests.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/ARCHITECTURE.md`](ARCHITECTURE.md).

**Acceptance criteria**

- [ ] Make the complete package build on Linux without Apple frameworks or Objective-C discovery. Use portable values for images, colors and display metadata with Mac conversions in PlatformMac. Keep the public service coverage, provider installation and memory-backed behavior. Do not drop requirements on Linux.
- [ ] Run all registry tests from a clean Linux checkout, including concurrent access, named pasteboards, ordered files, fallback screens and glass. Compile the Mac provider and dependent callers and round-trip transparent colors, scale and image dimensions. Show the Linux dependency graph.
- [ ] Run `swift test --package-path packages/PlatformServices` on the target OS and macOS. Keep PlatformMac working and include the native smoke log. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Land portable screen and glass values with Mac adapters and conversion tests.
2. Convert workspace, application and pasteboard image boundaries and their callers together.
3. Finish headless discovery and remove residual platform imports with the full Linux suite.

<a id="task-183"></a>

## 183. Implement Linux open and save panels through the desktop portal

Let the Linux host choose attachments and export files through Platform.current.filePanels. Portal requests must survive a disappearing parent or a dismissed dialog.

**Hard · 50 points · 3 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/PlatformServices/Sources/PlatformServices/PlatformFilePanels.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformFilePanels.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift), [`packages/PlatformMac/Sources/PlatformMac/MacFilePanels.swift`](../packages/PlatformMac/Sources/PlatformMac/MacFilePanels.swift), [`packages/PlatformServices/Package.swift`](../packages/PlatformServices/Package.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/ARCHITECTURE.md`](ARCHITECTURE.md).

**Acceptance criteria**

- [ ] Add a Linux FileChooser portal adapter and install it in a test host using the portable contracts from [task 182](#task-182). Map parents, filters, initial location, suggested name, multiple selection and directory mode. Return chosen, cancelled or failed exactly once. Close outstanding requests and unsubscribe on teardown.
- [ ] Record portal requests with a fake bus. Race cancel against success, reject unsupported URI schemes and simulate service loss. Smoke-test Unicode filenames, multi-open, folder choice, save and dismissal in a real Linux desktop session. Verify ordered URLs and zero remaining subscriptions.
- [ ] Run `swift test --package-path packages/PlatformServices` on the target OS and macOS. Keep PlatformMac working and include the native smoke log. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Ship request and response mapping with recorded portal fixtures.
2. Wire open and folder selection to the provider with cancellation.
3. Add save, parent-loss cleanup and a native round-trip test.

<a id="task-184"></a>

## 184. Deliver and reconcile Linux desktop notifications

Give Linux users actionable message notifications and let read events clear the right alerts. Keep host-specific notification IDs outside chat code.

**Expert · 100 points · 4 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/PlatformServices/Sources/PlatformServices/PlatformNotifications.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformNotifications.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift), [`packages/PlatformMac/Sources/PlatformMac/MacNotifications.swift`](../packages/PlatformMac/Sources/PlatformMac/MacNotifications.swift), [`packages/PlatformServices/Package.swift`](../packages/PlatformServices/Package.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/ARCHITECTURE.md`](ARCHITECTURE.md).

**Acceptance criteria**

- [ ] Implement Platform.current.notifications over the desktop notification bus using [task 182](#task-182)’s contracts. Map support and sound capabilities, replacement IDs, categories, open, dismissal and supported replies. Track pending and delivered records per account. Keep userInfo local and honor already-redacted text.
- [ ] Use a fake daemon to test identical IDs across accounts, out-of-order acknowledgements, removal before delivery, daemon restart, unknown actions and unsupported reply. Show a native post, replacement, click and clear. Assert one delegate event per action and no stale records.
- [ ] Run `swift test --package-path packages/PlatformServices` on the target OS and macOS. Keep PlatformMac working and include the native smoke log. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Implement capability discovery and the pending/delivered store with replay tests.
2. Wire posting, replacement and removal into a Linux host and test reconnect.
3. Add category actions and reply capability handling with native proof.

<a id="task-185"></a>

## 185. Implement Windows display discovery and live monitor changes

Window placement and animation timing need accurate work areas, scaling and refresh rates when a Windows user moves between monitors.

**Hard · 50 points · 3 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/PlatformServices/Sources/PlatformServices/PlatformScreens.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformScreens.swift), [`packages/PlatformServices/Sources/PlatformServices/Platform.swift`](../packages/PlatformServices/Sources/PlatformServices/Platform.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift), [`packages/PlatformMac/Sources/PlatformMac/MacScreens.swift`](../packages/PlatformMac/Sources/PlatformMac/MacScreens.swift), [`packages/PlatformServices/Tests/PlatformServicesTests/PlatformRegistryTests.swift`](../packages/PlatformServices/Tests/PlatformServicesTests/PlatformRegistryTests.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/ARCHITECTURE.md`](ARCHITECTURE.md).

**Acceptance criteria**

- [ ] Provide Platform.current.screens for Windows against [task 182](#task-182)’s portable types. Publish stable display identities, primary order, bounds, work area, per-monitor scale and refresh with documented fallbacks. Coalesce changes and make observation cancellation idempotent.
- [ ] Replay 100%, 150% and 200% scaling, negative origins, a taskbar, a spanning window, unplug and replug. Assert largest-overlap selection and no stale callbacks. Compare host output to a dual-monitor Windows session within one logical pixel and 1 Hz.
- [ ] Run `swift test --package-path packages/PlatformServices` on the target OS and macOS. Keep PlatformMac working and include the native smoke log. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Ship deterministic coordinate mapping and overlap fixtures.
2. Install native monitor enumeration and verify primary and work areas.
3. Add live updates with cancellation and hot-plug traces.

<a id="task-186"></a>

## 186. Implement the Windows clipboard for text, files and image transfers

Enable interoperable copy and paste between Telegram and Windows applications without teaching editors native clipboard formats.

**Expert · 100 points · 5 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`packages/PlatformServices/Sources/PlatformServices/PlatformPasteboard.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformPasteboard.swift), [`packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift`](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift), [`packages/PlatformMac/Sources/PlatformMac/MacPasteboard.swift`](../packages/PlatformMac/Sources/PlatformMac/MacPasteboard.swift), [`packages/PlatformServices/Package.swift`](../packages/PlatformServices/Package.swift), [`docs/START_HERE.md`](START_HERE.md)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [`docs/ARCHITECTURE.md`](ARCHITECTURE.md).

**Acceptance criteria**

- [ ] Bind Platform.current.pasteboard to Windows using [task 182](#task-182)’s contract. Preserve Unicode, URL and ordered file-drop semantics, format priority, change counts and isolated named boards. Transfer bounded PNG bytes opaquely. Keep all untrusted image parsing in isolated services and fail closed if unavailable.
- [ ] Use a fake owner to exercise contention, ownership changes, malformed or oversized offers and cancellation. Show round trips with a text editor and Explorer, including emoji and multiple paths. Compare a trusted PNG fixture byte for byte. Verify handles return to baseline after 100 cycles.
- [ ] Run `swift test --package-path packages/PlatformServices` on the target OS and macOS. Keep PlatformMac working and include the native smoke log. Run `tools/tgcheck --changed` on macOS.

**Independently mergeable PRs**

1. Ship clipboard ownership, Unicode and change tracking with a native test host.
2. Add URL and ordered file formats with fallback tests.
3. Add opaque image transfer and bounds with isolated decode failure tests.
4. Complete named boards and mixed-format negotiation with resource checks.

<a id="task-187"></a>

## 187. Connect Android keyboard composition to Loom fields

Make search and multiline editing usable with Android soft keyboards. The NativeActivity forwards taps and Back but the focused Loom field also needs a real input session.

**Expert · 100 points · 5 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`Devkit/android/README.md`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/android/README.md), [`Devkit/android/src/lib.rs`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/android/src/lib.rs), [`Devkit/desktop/Sources/LoomDesktop/Android.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/LoomDesktop/Android.swift), [`Devkit/desktop/Sources/LoomDesktop/Field.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/LoomDesktop/Field.swift), [`Devkit/desktop/Sources/LoomDesktop/Screen.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/LoomDesktop/Screen.swift), [`Devkit/android/AndroidManifest.xml`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/android/AndroidManifest.xml)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md).

**Acceptance criteria**

- [ ] Connect an Android input connection to the focused field. Round-trip selection, marked text, replacement, surrounding deletion, action keys and keyboard dismissal. Bound all ranges and reject callbacks from a previous focus session. Use a public trusted demo with no private assets.
- [ ] Replay Latin autocorrection, CJK composition, emoji deletion, rotation and Back on an emulator. Assert one final commit, valid selection and no text in the next field after 50 focus swaps. Measure p95 edit-to-present submission under 33 ms over 200 edits.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Ship a tested field edit model with UTF-16 range conversion.
2. Connect focus, keyboard visibility and commit to a public demo.
3. Enable marked edits and selection with IME traces.
4. Handle resume, rotation, action keys and stale callbacks with emulator tests.

<a id="task-188"></a>

## 188. Give Android lists fling physics and a surface-aware lifecycle

Make long lists continue naturally after touch release and stop scheduling work when the Android surface goes away. The current drag path forwards only the latest vertical delta.

**Hard · 50 points · 3 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`Devkit/android/README.md`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/android/README.md), [`Devkit/android/src/lib.rs`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/android/src/lib.rs), [`Devkit/desktop/Sources/LoomDesktop/Android.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/LoomDesktop/Android.swift), [`Devkit/android/src/gpu.rs`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/android/src/gpu.rs), [`Devkit/android/smoke.py`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/android/smoke.py), [`Devkit/desktop/Sources/LoomDesktop/Screen.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/LoomDesktop/Screen.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md).

**Acceptance criteria**

- [ ] Track the active pointer, velocity and density. Schedule time-based decay, respect bounds and stop on a new press, cancel, second pointer or pause. Discard stale wakes across surface recreation and preserve the last valid scroll position.
- [ ] Replay a timestamped gesture at 60 and 120 Hz. End positions must agree within 2 logical pixels and interruption must stop by the next frame. Extend the smoke harness with a public list fixture and 20 background/resume cycles. Record zero presents while suspended and no tap after a drag.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Replace drag classification and velocity sampling with replay-tested logic.
2. Enable bounded fling and interruption in the activity.
3. Tie scheduling to surface lifetime and add background and restore checks.

<a id="task-189"></a>

## 189. Support native IME composition in LoomDesktop on Linux and Windows

Key strings alone lose marked ranges and candidate placement. Give both desktop hosts a shared composition path through GPUI for search and multiline fields.

**Expert · 100 points · 5 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`Devkit/desktop/README.md`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/README.md), [`Devkit/gpui/src/desktop/window.rs`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/gpui/src/desktop/window.rs), [`Devkit/desktop/Sources/CLoomHost/include/loom_host.h`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/CLoomHost/include/loom_host.h), [`Devkit/desktop/Sources/LoomDesktop/Screen.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/LoomDesktop/Screen.swift), [`Devkit/desktop/Sources/LoomDesktop/Field.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/LoomDesktop/Field.swift), [`Devkit/desktop/Sources/LoomDesktop/Typesetter.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/LoomDesktop/Typesetter.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md).

**Acceptance criteria**

- [ ] Carry preedit, selection, replacement, commit and cancel with explicit index units. Convert shaped caret bounds to the candidate rectangle at host scale. Respect secure fields and invalidate the old session on blur. Keep surface creation in [#742](https://github.com/TelegramMessenger/telegram-macos/issues/742) and [#743](https://github.com/TelegramMessenger/telegram-macos/issues/743) separate.
- [ ] Test a public demo on Wayland with an IME and Windows with a Japanese IME. Replay combining marks, emoji, candidate cancellation, undo and blur. Compare committed strings and selection ranges on both OSes. At 100% and 150% scale keep the reported caret anchor within one logical pixel of the painted caret.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Land range conversion and marked-field edits with deterministic tests.
2. Connect GPUI input requests and composition to the running desktop demo.
3. Provide candidate geometry and secure-field filtering with scaled fixtures.
4. Cover both native backends and fix focus transfer and undo edge cases.

<a id="task-190"></a>

## 190. Make nested scrolling consistent on Linux and Windows desktops

Wheel lines, trackpad pixels and diagonal gestures must scroll the intended list. Unify routing across a horizontal tab strip and its vertical parent in LoomDesktop.

**Hard · 50 points · 3 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`Devkit/desktop/README.md`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/README.md), [`Devkit/gpui/src/desktop/window.rs`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/gpui/src/desktop/window.rs), [`Devkit/desktop/Sources/CLoomHost/include/loom_host.h`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/CLoomHost/include/loom_host.h), [`Devkit/desktop/Sources/LoomDesktop/Screen.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/Sources/LoomDesktop/Screen.swift), [`Devkit/desktop/demo/home.loom`](https://github.com/TelegramMessenger/Loom/blob/main/Devkit/desktop/demo/home.loom)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md).

**Acceptance criteria**

- [ ] Normalize units once, lock a precise gesture to its owner and route unconsumed movement at boundaries without doubling momentum. Release capture on focus loss or target removal. Keep keyboard paging and bottom anchoring working.
- [ ] Use recorded Linux and Windows traces with a nested demo, a mid-gesture resize and a removed child. Compare owner IDs and offsets within one logical pixel at 1× and 2×. Replay 10,000 events with p95 routing under 1 ms and no duplicate end-of-list request. Include native captures.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Land unit conversion and wheel fixtures in the desktop adapter.
2. Ship axis selection and parent handoff with nested-list replay.
3. Add cancellation, page-key and bottom-anchor regression cases on both hosts.

<a id="task-191"></a>

## 191. Preserve LazyGrid anchors through live reflow and keyed edits

Sticker grids must keep the same item under the reader when a desktop window resizes or a phone rotates while packs change. Solve anchor correction in shared layout.

**Expert · 100 points · 4 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`Sources/LoomCore/LazyGrid.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomCore/LazyGrid.swift), [`Sources/LoomCore/Layout.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomCore/Layout.swift), [`Sources/LoomCore/ListTable.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomCore/ListTable.swift), [`Tests/LoomTests/LazyGridLayoutTests.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Tests/LoomTests/LazyGridLayoutTests.swift), [Loom grids](https://github.com/TelegramMessenger/Loom/blob/main/docs/grids.md), [Loom list stability](https://github.com/TelegramMessenger/Loom/blob/main/docs/list-stability.md)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [Loom performance](https://github.com/TelegramMessenger/Loom/blob/main/docs/performance.md).

**Acceptance criteria**

- [ ] Retain the first visible surviving key and its viewport offset across column changes, sticky headers, prepends and moves. Define deterministic neighbor selection on deletion and clamp at bounds. Do not realize the full catalog.
- [ ] Run `swift test -c release --filter LazyGridLayoutTests` and seeded mixed edits against a fresh layout. On 50,000 cells with 1,000 width changes require at most 0.5 pt anchor error when unclamped, no duplicate visible keys and p95 layout under 8 ms. Report realized cell counts.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Cover width-only reflow with a keyed anchor and resize tests.
2. Support sparse edits and deletion fallback with section headers.
3. Bound reflow work and add seeded large-grid benchmarks.

<a id="task-192"></a>

## 192. Reduce incremental layout work for nested text edits

Typing in a single field should leave unrelated subtrees alone. Improve the shared layout session so desktop and mobile hosts can update deeply nested forms within a frame.

**Hard · 50 points · 3 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`Sources/LoomCore/LayoutSession.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomCore/LayoutSession.swift), [`Sources/LoomCore/Layout.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomCore/Layout.swift), [`Sources/LoomCore/TextMeasure.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Sources/LoomCore/TextMeasure.swift), [`Tests/LoomTests/LayoutWorkCountTests.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Tests/LoomTests/LayoutWorkCountTests.swift), [`Tests/LoomTests/LayoutWorkFuzzTests.swift`](https://github.com/TelegramMessenger/Loom/blob/main/Tests/LoomTests/LayoutWorkFuzzTests.swift)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md). See [Loom performance](https://github.com/TelegramMessenger/Loom/blob/main/docs/performance.md).

**Acceptance criteria**

- [ ] Limit repeated measurement and placement to affected constraints. Invalidate correctly for wrapping, font changes, scale, hidden alternatives and parent width. Preserve callback ordering and handle reentrant measurement.
- [ ] Run `swift test -c release --filter Layout`. Compare every visible frame to a fresh layout over 1,000 seeded edits in a 500-field form within 0.5 pt. Cut p95 single-edit layout time by at least 20% with no increase in full-resize time or retained memory. Include work counts.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Add the nested typing workload and fresh-layout oracle to existing tests.
2. Reuse unaffected text measurements with invalidation tests.
3. Skip clean placement work and prove callback and resize parity.

<a id="task-193"></a>

## 193. Bound and reuse shaped text across GPUI frames

Repeated chat lines should reuse shaping across frames and widths without inheriting another font or direction. Optimize the GPUI fork’s line layout cache for multilingual scrolling.

**Expert · 100 points · 4 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`crates/gpui/README.md`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui/README.md), [`crates/gpui/src/text_system.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui/src/text_system.rs), [`crates/gpui/src/text_system/line_layout.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui/src/text_system/line_layout.rs), [`crates/gpui_renderer_wgpu/src/cosmic_text_system.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_renderer_wgpu/src/cosmic_text_system.rs), [`crates/gpui_platform/benches/line_layout.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_platform/benches/line_layout.rs), [`crates/gpui_platform/tests/text_system.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_platform/tests/text_system.rs)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md).

**Acceptance criteria**

- [ ] Separate reusable shape data from wrapping. Include font fallback, features, size and direction in invalidation. Bound retained entries by bytes and clear obsolete font generations. Preserve glyph order, cluster indices and caret positions. Leave the Core Text comparison harness in [#741](https://github.com/TelegramMessenger/telegram-macos/issues/741) separate.
- [ ] Run `cargo bench -p gpui_platform --features bench-support --bench line_layout` on 10,000 Latin, Arabic, CJK and emoji lines at three widths. Match uncached output exactly, cut warm p95 by 25% or more and cap cache data at 16 MiB. Report cold time, hits and evictions.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Land mixed-script benchmarks and uncached equivalence tests.
2. Reuse shaping across wrap widths with full key and invalidation tests.
3. Bound retained bytes and verify eviction and font replacement under churn.

<a id="task-194"></a>

## 194. Bound WGPU image atlas churn during long media scrolls

Scrolling through thousands of avatars should reuse GPU pages without stale tiles or growing memory. Work inside the fork’s WGPU atlas so all hosts using it benefit.

**Expert · 100 points · 4 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`crates/gpui_renderer_wgpu/README.md`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_renderer_wgpu/README.md), [`crates/gpui/src/atlas.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui/src/atlas.rs), [`crates/gpui_renderer_wgpu/src/wgpu_atlas.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_renderer_wgpu/src/wgpu_atlas.rs), [`crates/gpui_renderer_wgpu/src/wgpu_renderer.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_renderer_wgpu/src/wgpu_renderer.rs), [`crates/gpui_platform/benches/atlas_upload.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_platform/benches/atlas_upload.rs)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md).

**Acceptance criteria**

- [ ] Account for packed and dedicated textures, reclaim unused space after in-flight work retires and batch uploads. Preserve padding, alpha and tile identity through eviction, scale changes and device recreation. Leave the Loom bridge cache alone.
- [ ] Run `cargo bench -p gpui_platform --features bench-support --bench atlas_upload`. Scroll 10,000 distinct 64×64 sprites in windows of 100 for five passes. Target at least 20% lower p95 upload CPU time and at most 32 MiB resident image pages after idle. Compare rendered edges and report peak and final GPU bytes.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Add accounting and a repeatable churn workload with edge fixtures.
2. Reclaim packed and dedicated storage with in-flight lifetime tests.
3. Batch uploads and verify device loss and reallocation against rendered samples.

<a id="task-195"></a>

## 195. Pace GPUI windows across 60 Hz and 120 Hz Windows displays

Keep animations smooth when a window crosses monitors and avoid idle wakeups when hidden. Work on the Windows scheduler and compositor wait path in the fork.

**Expert · 100 points · 4 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`crates/gpui_platform_windows/README.md`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_platform_windows/README.md), [`crates/gpui_platform_windows/src/vsync.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_platform_windows/src/vsync.rs), [`crates/gpui_platform_windows/src/window.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_platform_windows/src/window.rs), [`crates/gpui_platform_windows/src/dispatcher.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_platform_windows/src/dispatcher.rs), [`crates/gpui/src/platform_scheduler.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui/src/platform_scheduler.rs)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md).

**Acceptance criteria**

- [ ] Update deadlines on display and refresh changes. Coalesce redundant requests, distinguish native callbacks from fallback timing and recover after delayed or failed waits. Avoid busy waiting and background redraw while minimized.
- [ ] Run scheduler tests with an injected clock, then trace a continuously animated window for 60 seconds per display. Require at least 99% of presentation intervals within 1.5 refresh periods at steady state, no duplicate submissions per tick and zero redraws during 10 seconds minimized. Report p50, p95, p99 and CPU.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Make cadence and fallback deadlines testable and cover drift.
2. Handle monitor changes and coalesce requests with per-window tests.
3. Verify suspend and resume, multiple windows and 120 Hz hardware traces.

<a id="task-196"></a>

## 196. Handle bidirectional selection and marked text in the GPUI iOS host

Selection handles and candidate placement must follow visual lines in Arabic and mixed-direction conversations. The iOS responder currently returns natural writing direction for every valid position.

**Expert · 100 points · 4 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`crates/gpui_platform_ios/README.md`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_platform_ios/README.md), [`crates/gpui_platform_ios/src/ios/text_input.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_platform_ios/src/ios/text_input.rs), [`crates/gpui_platform_ios/src/ios/window.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_platform_ios/src/ios/window.rs), [`crates/gpui/src/text_system/line_layout.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui/src/text_system/line_layout.rs)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md).

**Acceptance criteria**

- [ ] Derive writing direction and visual movement from shaped runs. Return correct start and end rectangles for wrapped selections. Preserve marked text on selection changes and reject positions from a previous responder session. Keep UIKit details in the iOS host.
- [ ] Exercise Arabic mixed with digits, Hebrew links, emoji and Japanese preedit in simulator tests. Compare range and point round trips with a reference text field at two scales. Target caret error at most 1 pt away from ambiguous run boundaries and zero stale edits in 100 focus swaps. Attach a selection recording.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Expose run direction and visual movement through tested input queries.
2. Use those queries for UIKit caret and selection geometry.
3. Integrate marked text and focus changes with simulator regression tests.

<a id="task-197"></a>

## 197. Optimize GPUI compositing for nested translucent layers

Menus and overlays need the same blending and clip order on Metal and WGPU. Reduce offscreen work for nested translucent groups inside GPUI while keeping their pixels stable.

**Expert · 100 points · 5 days**. The [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md) awards collectible Telegram gifts. Final scores depend on PR quality.

**Files** [`crates/gpui/README.md`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui/README.md), [`crates/gpui/src/scene.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui/src/scene.rs), [`crates/gpui/src/scene/bounds_tree.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui/src/scene/bounds_tree.rs), [`crates/gpui_renderer_wgpu/src/wgpu_renderer.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_renderer_wgpu/src/wgpu_renderer.rs), [`crates/gpui_renderer_metal/src/metal_renderer.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_renderer_metal/src/metal_renderer.rs), [`crates/gpui_visual_tests/src/scenes/composite.rs`](https://github.com/TelegramMessenger/gpui/blob/telegram/crates/gpui_visual_tests/src/scenes/composite.rs)

**Read** [AGENTS.md](../AGENTS.md) and [the contributor guide](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md).

**Acceptance criteria**

- [ ] Compute conservative visible bounds for nested clips and opacity groups. Skip fully hidden work and reuse scratch targets only after retirement. Preserve draw order, premultiplied alpha and overlapping content. Leave the app bridge, command format and mirror unchanged.
- [ ] Run GPUI visual tests on both renderers for fractional scale, overlapping text, clipped images and moving translucent panels. Compare each backend with its own unoptimized rendering within one 8-bit channel step. For 100 groups in a 1920×1080 viewport cut offscreen pixels by 30% and report GPU time, pass count and peak bytes.
- [ ] Include the test commands, device, OS and before/after results from three Release runs on the same hardware. Report peak memory and any regressions.

**Independently mergeable PRs**

1. Add nested scenes, a reference path and offscreen counters.
2. Use conservative culling in the shared scene with draw-order tests.
3. Bound WGPU group targets and verify reuse across frames.
4. Apply the same bounds on Metal and publish both comparisons.

## Swift UI migrations

Tasks 198–214 target the public `loom` branch. Comment on the issue to claim it. For expert tasks, post a short plan with your PR split. The linked issues contain permanent source links. The inventories below count physical lines at [`b3556edc`](https://github.com/TelegramMessenger/telegram-macos/tree/b3556edc74106d414e89cb3e7a036bc2fc3e6e48), including code that stays in Swift.

### Checks for every migration

- [ ] Create all UI in `.loom` with [skin contracts](https://github.com/TelegramMessenger/telegram-macos/blob/loom/docs/loom/skins/architecture.md) and semantic roles. Keep formatting, ordering, visibility and transitions in the document. Use generated bindings and shared record encoders. Libraries only read TelegramEngine data and run side effects. No direct Postbox access, Swift UI construction or hand-packed presentation records. Reuse existing host slots and leave factory and modal signatures intact.
- [ ] Delete replaced Swift, obsolete tests and labs in the same PR as each switch. Keep each step working and tested. Do not move code to another Swift file or increase a baseline.
- [ ] Add deterministic **day and night snapshot tests** for these states and interaction assertions for the effects. Compare before and after in an isolated Debug profile. Check keyboard and VoiceOver behavior.
- [ ] Run `tools/tgcheck --changed`, affected package or extension tests and `tools/loom/loom check <file>` on each changed document. Run `python3 -B tools/lint-native-ui --ci`, `python3 -B tools/lint-swift-size --ci`, `python3 -B tools/lint-libraries --ci` and both skin lints. Follow [CONTRIBUTING.md](https://github.com/TelegramMessenger/telegram-macos/blob/loom/CONTRIBUTING.md) for baseline comparisons and shared skin verification. Link each PR and close only after the last one.

<a id="task-198"></a>

## 198. Render drawn message chrome and text decorations entirely in Loom

**Expert · 100 base points** · [#905](https://github.com/TelegramMessenger/telegram-macos/issues/905) · [Shared checks](#checks-for-every-migration)

Make the history row and preview use the same decoration contracts. Swift currently combines bubble regions, measured text, status overlays and raster effects. Feed the contracts raw message facts, text runs and media handles. Preserve the text selection and pointer interfaces, playback and the separate poll, service and date work.

Includes the regression cases from [#714](https://github.com/TelegramMessenger/telegram-macos/issues/714) and [#715](https://github.com/TelegramMessenger/telegram-macos/issues/715).

**Source files and line counts**

- Under `packages/ChatDrawnRows/Sources/` — `ChatDrawnRows/ChatLoomDrawnRowChrome.swift` (541), `ChatDrawnRows/ChatLoomDrawnRowNative.swift` (1,752), `ChatDrawnRows/ChatLoomDrawnHostText.swift` (809), `ChatDrawnRows/ChatLoomDrawnWebpage.swift` (276), `ChatDrawnRows/ChatLoomDrawnWebpageMedia.swift` (763), `ChatDrawnRows/ChatLoomDrawnReply.swift` (258), `ChatDrawnRows/ChatLoomDrawnRecords.swift` (139), `ChatDrawnRows/ChatLoomTextBubble.swift` (1,606), `ChatDrawnRows/ChatPreviewChromeSurface.swift` (397), `ChatDrawnRows/MemberTagTextMotion.swift` (167)
- Under `packages/ChatUI/Sources/` — `ChatUI/ChatLoomDrawnWebpage+ChatUI.swift` (655), `ChatUI/ChatLoomDrawnWebpageArticle.swift` (166), `ChatUI/ChatDrawnRowsAdapters.swift` (366), `ChatUI/Loom/chat.history.drawn.chrome.loom` (9), `ChatUI/Loom/chat.history.drawn.hosttext.loom` (3), `ChatUI/Loom/chat.history.drawn.webpage.loom` (39), `ChatUI/Loom/chat.history.drawn.bubble.loom` (83), `ChatUI/Loom/chat.history.drawn.reply.loom` (4)

**Independently mergeable PRs**

1. Move author, topic, reply, share and comment visibility into the chrome document and compare region IDs.
2. Move quote folds and member decorations into shared text components. Remove drawArrow while preserving glyph metrics.
3. Replace multiply and article progress, sticker and auction overlays with webpage contracts. Replay a recycled download.
4. Have preview and live rows consume the same layout and motion. Delete duplicate native decoration layers and hand-built region records.

**Acceptance criteria**

- [ ] Exercise incoming and outgoing bubbles and list rows at 1× and 2×. Assert selection and hit rectangles after resizing, a reused preview, missing thumbnails and auction expiry. Check that an offscreen row stops requesting decoration updates.
- [ ] Compare translucent edges, dark and light tints, missing image and recoloring the same image. Verify reuse cannot deliver a stale pattern. Reduce `cg-drawing` in `ChatLoomDrawnWebpageMedia.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.
- [ ] Snapshot folded and expanded quotes, right-to-left text and a short last line. Verify arrow direction and the existing toggle target at both scales. Reduce `cg-drawing` in `ChatLoomDrawnHostText.swift` from 4 to at most 3 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **17 to ≤13** and live `python3 -B tools/lint-native-ui` hits from **17 to ≤13**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **7,895** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/ChatDrawnRows:sources` 17,697, `packages/ChatUI:sources` 47,438. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 34 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-199"></a>

## 199. Move the rich text editor canvas and selection visuals into Loom

**Expert · 100 base points** · [#906](https://github.com/TelegramMessenger/telegram-macos/issues/906) · [Shared checks](#checks-for-every-migration)

Give the viewport one layout for paint, selection, accessibility and scrolling. Several decorations already have documents. Remove the Swift decisions and per-block surfaces around them. Keep the document model, undo, platform text input, selection offsets and media delivery intact. Exclude button colors, edit-menu input and paste parsing.

**Source files and line counts**

- Under `packages/RichTextEditorViews/Sources/` — `RichTextEditorViews/RichTextEditorView.swift` (415), `RichTextEditorViews/Canvas/DocumentCanvasView.swift` (674), `RichTextEditorViews/Canvas/BlockBox.swift` (136), `RichTextEditorViews/Canvas/BlockQuoteBox.swift` (246), `RichTextEditorViews/Canvas/BlockStack.swift` (178), `RichTextEditorViews/Canvas/PullQuoteBox.swift` (145), `RichTextEditorViews/Canvas/CodeBlockBox.swift` (128), `RichTextEditorViews/Layout/BlockLayout.swift` (389), `RichTextEditorViews/Canvas/DocumentBlockBackgroundInk.swift` (139), `RichTextEditorViews/Canvas/DocumentListMarkerInk.swift` (79), `RichTextEditorViews/Canvas/DocumentCaretPresentation.swift` (52), `RichTextEditorViews/Canvas/DocumentMarkedTextPresentation.swift` (25), `RichTextEditorViews/Canvas/DocumentTableSelectionInk.swift` (91), `RichTextEditorViews/Canvas/TableBlockBox.swift` (505), `RichTextEditorViews/Canvas/DocumentCanvasView+Decorations.swift` (125), `RichTextEditorViews/Canvas/DocumentCanvasView+TableControls.swift` (224), `RichTextEditorViews/Canvas/DocumentCanvasView+Spoilers.swift` (141), `RichTextEditorViews/Canvas/SpoilerEffectView.swift` (58), `RichTextEditorViews/Canvas/CanvasMediaSelectionSurface.swift` (225), `RichTextEditorViews/Canvas/MediaControls.swift` (74), `RichTextEditorViews/Canvas/MediaBlockBox.swift` (46), `RichTextEditorViews/Canvas/MediaGroupBlockBox.swift` (61), `RichTextEditorViews/Canvas/DocumentCanvasView+MediaBlocks.swift` (170), `RichTextEditorViews/Canvas/DocumentCanvasView+MediaGroup.swift` (288), `RichTextEditorViews/Loom/rich.editor.viewport.loom` (29), `RichTextEditorViews/Loom/rich.editor.block-backgrounds.loom` (14), `RichTextEditorViews/Loom/rich.editor.pull-quotes.loom` (21), `RichTextEditorViews/Loom/rich.editor.list-markers.loom` (57), `RichTextEditorViews/Loom/rich.editor.caret.loom` (17), `RichTextEditorViews/Loom/rich.editor.marked-text.loom` (19), `RichTextEditorViews/Loom/rich.editor.table-frame.loom` (12), `RichTextEditorViews/Loom/rich.editor.table-selection.loom` (32), `RichTextEditorViews/Loom/rich.editor.media-selection.loom` (27), `RichTextEditorViews/Loom/rich.editor.spoiler-cover.loom` (25)

**Independently mergeable PRs**

1. Move block spacing, quote nesting, code backgrounds and list markers into the viewport and block contracts.
2. Drive caret, composition underline and spoiler coverage from document ranges. Delete their Swift decoration passes.
3. Unify table frames, handles and selection in the table documents. Check drag selection while scrolling.
4. Move media borders, handles and group controls to the selection contract. Remove redundant canvas child surfaces and validate reuse.

**Acceptance criteria**

- [ ] Replay marked CJK text, an RTL selection crossing a quote, nested list reflow, a merged table selection, concealed spoilers and a resized media group. Assert caret and accessibility bounds agree after scroll, undo and redo. Verify one input client remains focused.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **16 to ≤10** and live `python3 -B tools/lint-native-ui` hits from **16 to ≤10**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **4,614** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/RichTextEditorViews:sources` 9,659. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 19 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-200"></a>

## 200. Let Loom compose the floating assistant panel, sheets and bubble artwork

**Expert · 100 base points** · [#907](https://github.com/TelegramMessenger/telegram-macos/issues/907) · [Shared checks](#checks-for-every-migration)

Use one document state for panel content, sheet bounds, highlights and bubble artwork. Feed it window bounds, chat IDs and simulation samples. Keep OS window operations and the physics integrator as effects or data. Exclude bubble fades and cleanup timers (task 38), placement (07), window discovery and context-title trimming.

Includes the regression cases from [#710](https://github.com/TelegramMessenger/telegram-macos/issues/710).

**Source files and line counts**

- Under `packages/AIAssistantUI/Sources/` — `AIAssistantUI/AIFloatingAssistant.swift` (2,698), `AIAssistantUI/AIFloatingPanelView.swift` (120), `AIAssistantUI/AIFloatingSheetHost.swift` (57), `AIAssistantUI/AIFloatingBubbleView.swift` (558), `AIAssistantUI/AIFloatingMessageHighlight.swift` (117), `AIAssistantUI/AIFloatingPanelResize.swift` (116), `AIAssistantUI/AIFloatingViewport.swift` (38), `AIAssistantUI/AIDuckChatBubbleLayer.swift` (646), `AIAssistantUI/Loom/ai.floating.panel.loom` (9), `AIAssistantUI/Loom/ai.floating.bubble.loom` (142), `AIAssistantUI/Loom/ai.floating.highlight.loom` (91), `AIAssistantUI/Loom/ai.floating.swap.loom` (39), `AIAssistantUI/Loom/ai.panel.motion.loom` (45)

**Independently mergeable PRs**

1. Move panel sizing, clipping and embedded chat layout into the panel contract. Replace the sheet NSView wrapper with the existing host slot.
2. Drive highlight, sheet and swap transitions from document events. Verify an interrupted resize cannot restore stale geometry.
3. Render avatar positions, the membrane and overflow badge through shared Loom visuals using stable IDs. Preserve physics timing and remove bitmap and layer construction.
4. Remove the superseded panel and bubble view paths. Replay repeated attach and detach with no retained observers.

**Acceptance criteria**

- [ ] Replay open, resize, sheet replacement, chat swap and close during a flight. Verify focus returns, only the top sheet responds and the highlight follows the message after scrolling. Check all overflow counts below at both scales.
- [ ] Compare counts 0, 1, 9, 10 and 99 in both themes. Check optical centering and ensure a reused droplet never shows the previous count. Reduce `cg-drawing` in `AIDuckChatBubbleLayer.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **7 to ≤4** and live `python3 -B tools/lint-native-ui` hits from **7 to ≤4**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **4,350** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/AIAssistantUI:sources` 20,258. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 4 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-201"></a>

## 201. Share Loom artwork across assistant avatars, chat headers and exported badges

**Hard · 50 base points** · [#908](https://github.com/TelegramMessenger/telegram-macos/issues/908) · [Shared checks](#checks-for-every-migration)

Use a single skin composition for the agent mark, palette, emoji or sticker and automatic-mode indicator. The same inputs must produce profile, chat list and offscreen artwork. Keep peer lookup, sticker loading and export delivery as effects. Exclude Dictator controller clipping and the routine editor.

Includes the regression cases from [#711](https://github.com/TelegramMessenger/telegram-macos/issues/711) and [#712](https://github.com/TelegramMessenger/telegram-macos/issues/712).

**Source files and line counts**

- Under `packages/AIAssistantUI/Sources/` — `AIAssistantUI/AIAgentAvatarArtwork.swift` (201), `AIAssistantUI/AIAgentAvatarLoomImages.swift` (27), `AIAssistantUI/AIAgentAvatarStickerLayer.swift` (86), `AIAssistantUI/AIAgentPeers.swift` (81), `AIAssistantUI/AIAgentProfileHeader.swift` (6), `AIAssistantUI/AIAssistantArtwork.swift` (100), `AIAssistantUI/AIAssistantChats.swift` (1,314), `AIAssistantUI/AIChatAvatars.swift` (53), `AIAssistantUI/Loom/ai.agent.profile.loom` (234), `AIAssistantUI/Loom/ai.conversation.profile.header.loom` (17), `AIAssistantUI/Loom/ai.chats.menu.loom` (34), `AIAssistantUI/Loom/ai.sidebar.rows.loom` (88)
- Under `packages/ChatUI/Sources/` — `ChatUI/Loom/chat.header.actions.loom` (11)

**Independently mergeable PRs**

1. Render shape, palette and emoji through the avatar contract for preview and export and delete drawEmoji.
2. Bind the sticker slot and sidebar avatars to the same identities. Check reuse with slow or missing media.
3. Move the chatsIcon cutout, automatic badge and monochrome treatment into skin components and remove the bitmap compositors.

**Acceptance criteria**

- [ ] Check initials, emoji, animated sticker and fallback artwork against each other in the profile and header. Change palette and automatic mode while a sticker request is in flight. Assert the old peer cannot repaint the new one.
- [ ] Snapshot both modes against light and dark backgrounds at 1× and 2×. Verify the accessibility label and menu anchor are unchanged. Reduce `cg-drawing` in `AIAssistantChats.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.
- [ ] Compare a family emoji, a flag, missing glyph, empty text and flipped output at two sizes. Verify exported artwork and preview have the same baseline. Reduce `cg-drawing` in `AIAgentAvatarArtwork.swift` from 3 to at most 2 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **9 to ≤3** and live `python3 -B tools/lint-native-ui` hits from **9 to ≤3**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **1,868** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/AIAssistantUI:sources` 20,258. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 1 literal or shaped record construction site. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-202"></a>

## 202. Use one Loom scene for QR Studio previews and exports

**Expert · 100 base points** · [#909](https://github.com/TelegramMessenger/telegram-macos/issues/909) · [Shared checks](#checks-for-every-migration)

Make preview, still and timed export render the same contract at a supplied size and time. Remove parallel Swift scene assembly and drawing. Leave QR encoding, module geometry, media decoding, file writing and sharing alone.

Includes the regression cases from [#716](https://github.com/TelegramMessenger/telegram-macos/issues/716).

**Source files and line counts**

- Under `packages/QrStudioUI/Sources/` — `QrStudioUI/QrStudioController.swift` (906), `QrStudioUI/QrStudioBackgroundContent.swift` (110), `QrStudioUI/QrStudioBackgroundStage.swift` (97), `QrStudioUI/QrStudioGiftPatternView.swift` (249), `QrStudioUI/QrStudioMeshBackgroundView.swift` (173), `QrStudioUI/QrStudioEmojiPatternView.swift` (202), `QrStudioUI/QrStudioThemeBackgroundView.swift` (238), `QrStudioUI/QrStudioNoGiftsLayer.swift` (48), `QrStudioUI/QrStudioUsernameLabel.swift` (101), `QrStudioUI/QrStudioPillEffects.swift` (215), `QrStudioUI/QrStudioCardExport.swift` (79), `QrStudioUI/QrStudioExportLayout.swift` (28), `QrStudioUI/QrStudioExportMotion.swift` (27), `QrStudioUI/QrStudioExportRenderer.swift` (106), `QrStudioUI/QrStudioExportStickers.swift` (133), `QrStudioUI/QrStudioLook.swift` (150), `QrStudioUI/QrStudioMotion.swift` (305), `QrStudioUI/Loom/qr.studio.loom` (1,120), `QrStudioUI/Loom/qr.motion.loom` (96), `QrStudioUI/Loom/qr.ash.loom` (55), `QrStudioUI/Loom/qr.noise.loom` (5), `QrStudioUI/Loom/qr.sweep.loom` (9)

**Independently mergeable PRs**

1. Unify gift gradients, emoji tiling and empty states and delete qrStudioDrawGiftGradient.
2. Move theme and mesh choice, username placement and pill effects into the scene with fixed-size tests.
3. Drive preview and export transitions from one motion document using a deterministic clock.
4. Replace the export compositor with offscreen rendering of that scene. Remove the redundant stage and sticker placement code.

**Acceptance criteria**

- [ ] Render a gift, no gifts, a theme, a mesh and a long username at square and landscape sizes. Compare the preview and exported frame at fixed times, including transition endpoints. Verify the code still scans and a cancelled export releases its assets.
- [ ] Compare center, edge and corner samples at preview and export scales for square and wide frames. Confirm the foreground stays pixel aligned. Reduce `cg-drawing` in `QrStudioBackgroundContent.swift` from 5 to at most 4 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **14 to ≤7** and live `python3 -B tools/lint-native-ui` hits from **14 to ≤7**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **3,167** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/QrStudioUI:sources` 4,353. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 4 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-203"></a>

## 203. Compose avatar construction, cropping and still export in Loom

**Hard · 50 base points** · [#910](https://github.com/TelegramMessenger/telegram-macos/issues/910) · [Shared checks](#checks-for-every-migration)

Give the constructor and video preview the same foreground transform, clip, pattern and background description. Snapshot that composition for still output. Keep decode, file access and export delivery at the edge. Leave frame selection, writer timing and modal entry points unchanged.

Includes the regression cases from [#713](https://github.com/TelegramMessenger/telegram-macos/issues/713).

**Source files and line counts**

- Under `packages/AvatarEditorUI/Sources/` — `AvatarEditorUI/AvatarConstructorController.swift` (188), `AvatarEditorUI/AvatarImageRendering.swift` (54), `AvatarEditorUI/AvatarPatternLoomImages.swift` (148), `AvatarEditorUI/MediaObjectToAvatar.swift` (502), `AvatarEditorUI/VideoAvatarLoomController.swift` (283), `AvatarEditorUI/AvatarMediaPreparation.swift` (94), `AvatarEditorUI/AvatarVideoImagePreparation.swift` (21), `AvatarEditorUI/Loom/avatar.constructor.loom` (399), `AvatarEditorUI/Loom/avatar.video.loom` (351)

**Independently mergeable PRs**

1. Move solid and gradient backgrounds to a shared component and delete drawAvatarGradientBackground.
2. Move clipping, pattern, foreground scale and position into document state. Test round trips between preview sizes.
3. Render stills and cover artwork from the same contract. Remove Swift compositing and verify the writer still receives the expected dimensions.

**Acceptance criteria**

- [ ] Compare a still, sticker and video cover after drag, zoom, replacement and reset. Check that cancellation publishes nothing, replacement ignores late images and confirming once produces one correctly cropped result.
- [ ] Compare the current solid and multicolor options, reversed stops and a zoomed foreground at two sizes. Check gradient direction in the exported still. Reduce `cg-drawing` in `AvatarPatternLoomImages.swift` from 1 to 0 in `python3 -B tools/lint-native-ui --all`. Add no drawing hits elsewhere.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **6 to ≤2** and live `python3 -B tools/lint-native-ui` hits from **6 to ≤2**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **1,290** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/AvatarEditorUI:sources` 1,817. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 5 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-204"></a>

## 204. Drive voice recording, trimming and transcription feedback from Loom

**Expert · 100 base points** · [#911](https://github.com/TelegramMessenger/telegram-macos/issues/911) · [Shared checks](#checks-for-every-migration)

Let the recording documents own lock, cancel, trim, preview, busy and error states. Replace the recording blob view and glyph effects with skin visuals driven by levels and time. Keep permission checks, capture, trimming audio bytes, transcription requests and playback as effects. Leave composer placeholder work alone.

Includes the regression cases from [#699](https://github.com/TelegramMessenger/telegram-macos/issues/699).

**Source files and line counts**

- Under `packages/ChatInputPanel/Sources/` — `ChatInputPanel/ChatInputRecordingPanel.swift` (1,030), `ChatInputPanel/ChatInputRecordingLayout.swift` (61), `ChatInputPanel/ChatRecorderOverlayWindow.swift` (74), `ChatInputPanel/ChatRecordingBlobMotion.swift` (99), `ChatInputPanel/ChatRecordingBlobView.swift` (123), `ChatInputPanel/RecordingTrimState.swift` (26), `ChatInputPanel/RecordingPreviewPlayer.swift` (111), `ChatInputPanel/ChatVoiceTranscription.swift` (589), `ChatInputPanel/ChatVoiceTranscriptionLoom.swift` (165), `ChatInputPanel/ChatInputPanelProtocols.swift` (130), `ChatInputPanel/ChatDictationAura.swift` (72), `ChatInputPanel/ChatDictationBubble.swift` (37), `ChatInputPanel/ChatDictationTextEffect.swift` (577)
- Under `packages/ChatUI/Sources/` — `ChatUI/ChatAudioFileTranscription.swift` (84), `ChatUI/ChatInputPanelAdapters.swift` (203), `ChatUI/ChatLocalVoiceTranscriptionPresentation.swift` (65), `ChatUI/ChatController+VoiceTranscription.swift` (77), `ChatUI/Loom/chat.input.recording.loom` (25), `ChatUI/Loom/chat.input.recording.overlay.loom` (160), `ChatUI/Loom/chat.input.recording.panel.loom` (39), `ChatUI/Loom/chat.input.recording.trim.view.loom` (3), `ChatUI/Loom/chat.input.recording.flight.loom` (29), `ChatUI/Loom/chat.input.transcription.aura.loom` (15)

**Independently mergeable PRs**

1. Replace overlay and recording layout decisions with document transitions. Feed level samples to a Loom blob.
2. Bind trim handles, playback position and preview controls to one timeline. Preserve the selected audio range across resize.
3. Render dictation feedback, glyph effects and transcription progress in the skin using normalized samples.
4. Pass error kinds and seconds to a localized notice. Remove audioFileTranscriptionErrorText and its forwarding method and test cancellation.

**Acceptance criteria**

- [ ] Drive short tap, slide to cancel, lock, pause, trim to either end, replay and send. Verify no duplicate sends or microphone activity after dismissal. Test silent input, interrupted playback and stale recognition callbacks.
- [ ] Cover every error case, a singular and plural delay and disposal during a request. Verify one localized notice on failure and none on success.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **13 to ≤6** and live `python3 -B tools/lint-native-ui` hits from **13 to ≤6**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **3,523** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/ChatInputPanel:sources` 14,025, `packages/ChatUI:sources` 47,438. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 2 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-205"></a>

## 205. Build read receipts, reaction details and forward destination menus in Loom

**Hard · 50 base points** · [#912](https://github.com/TelegramMessenger/telegram-macos/issues/912) · [Shared checks](#checks-for-every-migration)

Make live menu rows and their measurements come from the same documents. Supply reaction peers, permissions and topic identities through typed bindings. Keep engine subscriptions and effect dispatch. Preserve the receipt time formatter and its inputs for task 65. Leave message eligibility, poll actions and platform menu event delivery unchanged.

**Source files and line counts**

- Under `packages/ChatUI/Sources/` — `ChatUI/MessageReadMenuItem.swift` (746), `ChatUI/ChatForwardMenuAction.swift` (24), `ChatUI/ChatAvatarContextMenu.swift` (217), `ChatUI/Loom/chat.read.menu.loom` (75), `ChatUI/Loom/chat.menu.avatars.loom` (22), `ChatUI/Loom/chat.forward.targets.menu.loom` (17), `ChatUI/Loom/chat.avatar.menu.loom` (33)

**Independently mergeable PRs**

1. Drive loading, visibility and summary measurement from a single live menu model. Preserve the timestamp interface.
2. Compose reaction avatars, counts, loading and moderation rows in the menu documents with stable peer identities.
3. Move forward topic and avatar menu layout and labels into the contracts. Delete the corresponding Swift menu item builders and test keyboard selection.

**Acceptance criteria**

- [ ] Open a menu before data arrives and then replace the message, invalidate a peer and dismiss during avatar loading. Verify the latest names, identical measured and visible rows, one moderation confirmation and the correct forward thread.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **1 to 0** and live `python3 -B tools/lint-native-ui` hits from **1 to 0**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **987** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/ChatUI:sources` 47,438. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 7 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-206"></a>

## 206. Unify shared media grid layout, loading and scroll restoration in Loom

**Expert · 100 base points** · [#913](https://github.com/TelegramMessenger/telegram-macos/issues/913) · [Shared checks](#checks-for-every-migration)

Use one document model for grid breakpoints, loading state and visible anchors across profile and standalone media. Keep fetching, cancellation and actual scroll effects in the adapter. Treat PeerMediaListPresentation as a read-only integration reference. Leave header dates, the title cache, metadata and action icons to tasks 72, 31 and 32.

**Source files and line counts**

- Under `packages/PeerMediaUI/Sources/` — `PeerMediaUI/PeerMediaHistorySupport.swift` (494), `PeerMediaUI/PeerMediaListPresentation.swift` (487), `PeerMediaUI/PeerMediaListSource.swift` (504), `PeerMediaUI/PeerMediaListController.swift` (146), `PeerMediaUI/PeerMediaGridLayout.swift` (169), `PeerMediaUI/PeerMediaPhotosHistory.swift` (660), `PeerMediaUI/PeerMediaProfileColors.swift` (30), `PeerMediaUI/PeerMediaPagination.swift` (100), `PeerMediaUI/PeerMediaSearchPagination.swift` (25), `PeerMediaUI/Loom/peermedia.list.loom` (362), `PeerMediaUI/Loom/peermedia.photos.loom` (354)
- Under `packages/ChatUI/Sources/` — `ChatUI/Loom/peermedia.drawn.rows.loom` (77)

**Independently mergeable PRs**

1. Bind list and grid data using stable media identities, preserving the existing section header interface.
2. Move grid columns, spacing and grouping into the photos document with stable item keys.
3. Let the documents choose loading, empty and search transitions and anchor restoration. Keep page requests cancellable.
4. Apply the shared profile appearance contract and remove superseded Swift layout code.

**Acceptance criteria**

- [ ] Switch list and grid during pagination, rotate through narrow and wide widths and clear a search with a late page pending. Check the same logical item stays visible. Check an empty embedded profile and a search with no results.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **2 to ≤1** and live `python3 -B tools/lint-native-ui` hits from **3 to ≤2**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **2,615** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/PeerMediaUI:sources` 3,175. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 5 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-207"></a>

## 207. Move channel event log rows, grouping and reveal state into Loom

**Expert · 100 base points** · [#914](https://github.com/TelegramMessenger/telegram-macos/issues/914) · [Shared checks](#checks-for-every-migration)

Replace the Swift event row builder and hosted service row with keyed document rows. Give Loom the original event, member, rank, permission changes and timestamps. Keep authorization, engine pagination, moderation effects and existing message media delivery intact.

Includes the regression cases from [#705](https://github.com/TelegramMessenger/telegram-macos/issues/705).

**Source files and line counts**

- Under `packages/FeatureScreensUI/Sources/` — `FeatureScreensUI/ChannelAdminUI/ChannelEventLogHost.swift` (188), `FeatureScreensUI/ChannelAdminUI/ChannelEventLogItem.swift` (288), `FeatureScreensUI/ChannelAdminUI/ChannelAdminLoomScreens.swift` (175), `FeatureScreensUI/Loom/channel.eventlog.loom` (119), `FeatureScreensUI/Loom/channel.eventlog.header.loom` (27), `FeatureScreensUI/Loom/channel.eventlog.message.loom` (69), `FeatureScreensUI/Loom/channel.eventfilter.loom` (126), `FeatureScreensUI/Loom/eventlog.moderation.menu.loom` (13)
- Under `packages/ChatUI/Sources/` — `ChatUI/ChatEventLogHistory.swift` (178)
- Under `packages/ChatCompactRows/Sources/` — `ChatCompactRows/ChatCompactEventLogServiceItem.swift` (219)

**Independently mergeable PRs**

1. Move time, rank, restriction and member-link assembly to the message document. Preserve links in translated text.
2. Drive deletion grouping, media reveal and search transitions from event IDs in the list. Preserve filters across pagination.
3. Replace hosted service measurement and drawing with a skin row using the same link regions for mouse and keyboard.
4. Remove the duplicate Swift row and header state and test restoration with late pages and live events.

**Acceptance criteria**

- [ ] Replay adjacent deletions across a page boundary, search while expanding a group and jump to the latest event. Verify stable row IDs, correct linked authors, a single moderation action and no reveal of hidden content on reuse.
- [ ] Test absent rights, zero, maximum Int32, a finite date and an unchanged rank. Verify the linked range in a long translated sentence.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **2 to 0** and live `python3 -B tools/lint-native-ui` hits from **2 to 0**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **1,048** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/FeatureScreensUI:sources` 8,933, `packages/ChatUI:sources` 47,438, `packages/ChatCompactRows:sources` 12,975. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 2 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-208"></a>

## 208. Make feature introductions and boost sheets consume typed Loom state

**Hard · 50 base points** · [#915](https://github.com/TelegramMessenger/telegram-macos/issues/915) · [Shared checks](#checks-for-every-migration)

Unify how feature and boost sheets receive their initial state and return results. Replace About’s local screen construction and the boost host’s presentation dictionaries, theme choices and random-recipient artwork with registered document arguments and skin contracts. Keep factory and hook signatures, analytics, authorization checks and purchase effects unchanged.

Includes the regression cases from [#690](https://github.com/TelegramMessenger/telegram-macos/issues/690).

**Source files and line counts**

- Under `packages/FeatureScreensUI/Sources/` — `FeatureScreensUI/AboutFeatureUI/AboutFeatureModals.swift` (32), `FeatureScreensUI/BoostUI/BoostModals.swift` (187), `FeatureScreensUI/BoostUI/BoostHooks.swift` (42), `FeatureScreensUI/Loom/about.feature.loom` (124), `FeatureScreensUI/Loom/boost.levels.loom` (1), `FeatureScreensUI/Loom/boost.giftlink.loom` (184), `FeatureScreensUI/Loom/boost.giveaway.loom` (434), `FeatureScreensUI/Loom/boost.reassign.loom` (120), `FeatureScreensUI/Loom/boosts.overview.loom` (223)

**Independently mergeable PRs**

1. Pass About kind and premium facts through the registered screen. Deliver confirmation and link results once.
2. Replace boost status dictionaries and gradient, glyph and avatar choices with raw typed facts and document composition.
3. Let the giveaway document choose the random option, country selection presentation and progress state. Delete redundant scene controls and test dismissal.

**Acceptance criteria**

- [ ] Exercise Cocoon, Grams, sharing, info-only boosts, a gift link and a prepaid giveaway. Verify dismissed sheets have no effects, handled links retain their analytics origin and duplicate completion or cancellation cannot trigger a second purchase. Use fake purchase effects.
- [ ] Test the default introduction, sharing confirmation, dismissed sheet and a handled link. Only confirmation should run the toggle once.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **2 to ≤1** and live `python3 -B tools/lint-native-ui` hits from **2 to ≤1**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **261** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/FeatureScreensUI:sources` 8,933. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 4 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-209"></a>

## 209. Render wallet cards and collectible grids with shared Loom components

**Expert · 100 base points** · [#916](https://github.com/TelegramMessenger/telegram-macos/issues/916) · [Shared checks](#checks-for-every-migration)

Give wallet home, chat cards, collectible tiles and details one visual vocabulary and one source of layout and motion. Keep data reads, media resource lifetime and player effects in their existing services. Exclude balances, transaction construction, authorization, key access and signing.

**Source files and line counts**

- Under `packages/WalletUI/Sources/` — `WalletUI/WalletCard.swift` (681), `WalletUI/WalletCardView.swift` (27), `WalletUI/WalletCardGiftStyle.swift` (9), `WalletUI/WalletChatCard.swift` (341), `WalletUI/WalletCollectables.swift` (778), `WalletUI/WalletCollectibleGridView.swift` (287), `WalletUI/WalletCollectibleArtwork.swift` (404), `WalletUI/WalletCollectiblePlayback.swift` (165), `WalletUI/WalletCollectibleLottieLayer.swift` (60), `WalletUI/WalletDashboardMedia.swift` (555), `WalletUI/WalletHomeLoomMedia.swift` (214), `WalletUI/WalletClassicAccent.swift` (32), `WalletUI/Loom/wallet.card.loom` (1,421), `WalletUI/Loom/wallet.card.layout.loom` (10), `WalletUI/Loom/wallet.card.placement.loom` (54), `WalletUI/Loom/wallet.card.sway.loom` (16), `WalletUI/Loom/wallet.chatCard.loom` (361), `WalletUI/Loom/wallet.collectible.loom` (697), `WalletUI/Loom/wallet.collectible.tile.loom` (136), `WalletUI/Loom/wallet.collectible.table.loom` (37), `WalletUI/Loom/wallet.home.loom` (1,193)

**Independently mergeable PRs**

1. Render card faces, accents and placement through one contract shared by home and chat.
2. Move collectible tile layout, placeholders and badges to the grid and detail documents. Bind by stable asset ID.
3. Drive sway, wiggle and play state from visibility and interaction events in Loom. Test interruption and reuse.
4. Delete duplicate dashboard media composition, retaining only asset acquisition and cancellation behind typed effects.

**Acceptance criteria**

- [ ] Use synthetic data for a missing asset, a gift, an animated collectible and a long localized title. Switch accounts during loading, resize the grid and reuse a tile. Verify no stale artwork, no offscreen playback and matching detail transitions with reduced motion.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **6 to ≤3** and live `python3 -B tools/lint-native-ui` hits from **8 to ≤5**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **3,553** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/WalletUI:sources` 11,639. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 12 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-210"></a>

## 210. Put the complete one-to-one call surface in Loom

**Expert · 100 base points** · [#917](https://github.com/TelegramMessenger/telegram-macos/issues/917) · [Shared checks](#checks-for-every-migration)

Have call.peer own the visual state of incoming, connected, paused and terminated calls. Replace hand-packed status, error and caption records with typed facts. Keep session commands, OS window effects and frame delivery behind existing bindings. Exclude group calls, Metal plane handling and window hit testing.

**Source files and line counts**

- Under `packages/PrivateCallScreen/Sources/` — `PeerCallAction.swift` (108), `PeerCallAvatarImages.swift` (45), `PeerCallChrome.swift` (206), `PeerCallLogic.swift` (35), `PeerCallScreen.swift` (532), `PeerCallSurface.swift` (148), `PeerCallVideoFrames.swift` (101), `State.swift` (139), `PrivateCallScreenLoomScreens.swift` (15), `Loom/call.peer.loom` (801)

**Independently mergeable PRs**

1. Bind peer, status and termination facts to document state and remove the hand-built status records.
2. Compose the avatar, action strip, captions and busy state through the skin with accessible labels.
3. Drive local and remote video slot geometry and transitions from one document layout. Preserve frame ownership.
4. Retire the remaining Swift surface presentation and close the package native baseline. Verify reopen and teardown.

**Acceptance criteria**

- [ ] Drive ringing, accept, reconnect, camera off, caption updates, a peer switch and termination during resize. Assert one effect per action, no video behind a disabled camera, correct mirroring and no retained caption stream. Cover small windows and reduced motion.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **3 to 0** and live `python3 -B tools/lint-native-ui` hits from **4 to 0**. Reach zero for all of PrivateCallScreen. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **1,329** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/PrivateCallScreen:sources` 1,469. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 6 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-211"></a>

## 211. Share Loom playback chrome across the audio bar, playlist and profile

**Hard · 50 base points** · [#918](https://github.com/TelegramMessenger/telegram-macos/issues/918) · [Shared checks](#checks-for-every-migration)

Use the existing playback clock as data for a shared transport contract. Move button artwork, sticker transitions, buffering display, theme strings and popover selection to Loom. Limit FeatureLoomScreens changes to playlist presentation. Keep decoding, queue operations, player subscriptions and actual seek and volume commands unchanged.

**Source files and line counts**

- Under `packages/FeatureScreensUI/Sources/` — `FeatureScreensUI/AudioPlayerUI/AudioPlayerBarModel.swift` (280), `FeatureScreensUI/AudioPlayerUI/AudioPlayerBuffering.swift` (17), `FeatureScreensUI/AudioPlayerUI/AudioPlayerListSource.swift` (7), `FeatureScreensUI/AudioPlayerUI/AudioTransportLayer.swift` (75), `FeatureScreensUI/AudioPlayerUI/InlineAudioPlayerView.swift` (413), `FeatureScreensUI/AudioPlayerUI/SliderContextMenuItem.swift` (48), `FeatureScreensUI/FeatureLoomScreens.swift` (252), `FeatureScreensUI/Loom/audio.playerbar.loom` (382), `FeatureScreensUI/Loom/audio.playlist.presentation.loom` (47), `FeatureScreensUI/Loom/audio.profileplayer.loom` (393), `FeatureScreensUI/Loom/audio.rate.menu.loom` (94), `FeatureScreensUI/Loom/media.volume.loom` (29)

**Independently mergeable PRs**

1. Publish clock, range and track facts through typed bindings. Remove Swift palette and chrome assembly.
2. Compose transport buttons and progress in one contract, replacing the transport layer and frame-choice code.
3. Move order, rate and volume popover state and playlist presentation to the documents. Remove obsolete slider chrome and check keyboard operation.

**Acceptance criteria**

- [ ] Compare music, voice and profile playback with a missing cover, buffering, a discontinuous seek, a rate change and an empty queue. Verify one seek per commit, continuous progress between ticks and no old title or listener after a track change.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **2 to ≤1** and live `python3 -B tools/lint-native-ui` hits from **2 to ≤1**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **1,092** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/FeatureScreensUI:sources` 8,933. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 1 literal or shaped record construction site. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-212"></a>

## 212. Compose the chat input bar, accessory stack and send controls in Loom

**Expert · 100 base points** · [#919](https://github.com/TelegramMessenger/telegram-macos/issues/919) · [Shared checks](#checks-for-every-migration)

Let one root document lay out composer parts and drive their transitions. Supply draft facts, available actions, attachment IDs and editor measurements. Keep the existing text input slot, send permissions and send effects. Exclude recording, placeholder animation, rich mention parsing and platform menu events.

**Source files and line counts**

- Under `packages/ChatInputPanel/Sources/` — `ChatInputPanel/ChatInputView.swift` (1,510), `ChatInputPanel/ChatInputDocumentLoom.swift` (831), `ChatInputPanel/ChatInputDocumentComposer.swift` (572), `ChatInputPanel/ChatInputDocumentGeometry.swift` (73), `ChatInputPanel/ChatInputDocumentViews.swift` (85), `ChatInputPanel/ChatInputRootPlanner.swift` (79), `ChatInputPanel/ChatInputActionsView.swift` (274), `ChatInputPanel/ChatInputButtonsLoom.swift` (45), `ChatInputPanel/ChatInputChipsView.swift` (12), `ChatInputPanel/ChatInputChipsLoom.swift` (50), `ChatInputPanel/ChatInputAccessoryLoomHost.swift` (280), `ChatInputPanel/ChatInputAccessoryLoom.swift` (220), `ChatInputPanel/ChatInputGlassLoom.swift` (109), `ChatInputPanel/ChatInputGlassMorph.swift` (17), `ChatInputPanel/ChatInputSendAsView.swift` (90), `ChatInputPanel/ChatInputSendLoom.swift` (115), `ChatInputPanel/ChatInputSendModel.swift` (93), `ChatInputPanel/ChatInputSendProvider.swift` (409), `ChatInputPanel/ChatInputStagedFilesView.swift` (70), `ChatInputPanel/ChatInputStagedFilesLoom.swift` (144)
- Under `packages/ChatUI/Sources/` — `ChatUI/Loom/chat.input.loom` (1,499), `ChatUI/Loom/chat.input.bar.loom` (16), `ChatUI/Loom/chat.input.accessory.loom` (16), `ChatUI/Loom/chat.input.chips.loom` (21), `ChatUI/Loom/chat.input.send.loom` (42), `ChatUI/Loom/chat.input.sendcluster.loom` (59), `ChatUI/Loom/chat.input.sendas.loom` (15), `ChatUI/Loom/chat.input.staged.loom` (16), `ChatUI/Loom/chat.input.motion.loom` (166)

**Independently mergeable PRs**

1. Move root geometry, glass placement and part visibility into the bar. Delete duplicate standalone frames.
2. Give reply accessories, chips and staged files one document stack with stable IDs. Verify replacement during animation.
3. Drive button, sender and send-cluster visuals from raw capabilities. Keep authorization at the engine boundary.
4. Remove Swift attachment and transition bookkeeping replaced by the root and test narrow and wide layouts.

**Acceptance criteria**

- [ ] Replay reply → edit → staged files → clear, long chips, a paid send, switching sender and rapid resize with active composition. Assert one focused editor, no duplicate sends and matching hit regions before and after animation.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **11 to ≤6** and live `python3 -B tools/lint-native-ui` hits from **11 to ≤6**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **5,078** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/ChatInputPanel:sources` 14,025. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 7 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-213"></a>

## 213. Make Loom own the chat screen header, floating controls and overlays

**Expert · 100 base points** · [#920](https://github.com/TelegramMessenger/telegram-macos/issues/920) · [Shared checks](#checks-for-every-migration)

Replace parallel Swift layout and visibility policy with a single chat screen state. Feed the documents interface facts, content bounds and counters. Keep search reads, navigation and actual media effects. Exclude row decoration, input bar internals, automatic assistant badges, header stack normalization and sidebar resize performance work.

**Source files and line counts**

- Under `packages/ChatUI/Sources/` — `ChatUI/ChatScreenChromeLoom.swift` (213), `ChatUI/ChatScreenHeaderLibrary.swift` (317), `ChatUI/ChatScreenLoom.swift` (214), `ChatUI/ChatScreenLoomLayout.swift` (310), `ChatUI/ChatScreenMonoforum.swift` (79), `ChatUI/ChatScreenMonoforumLoom.swift` (116), `ChatUI/ChatScreenOverlays.swift` (478), `ChatUI/ChatScreenSlots.swift` (166), `ChatUI/ChatScreenBackground.swift` (90), `ChatUI/Loom/chat.screen.loom` (619), `ChatUI/Loom/chat.screen.chrome.loom` (301), `ChatUI/Loom/chat.screen.monoforum.loom` (112), `ChatUI/Loom/chat.screen.transient-overlays.loom` (152), `ChatUI/Loom/chat.screen.mode-policy.loom` (96), `ChatUI/Loom/chat.header.part.panels.loom` (594), `ChatUI/Loom/chat.header.part.layout.loom` (232)

**Independently mergeable PRs**

1. Replace panel selection flags and pinned-state branches with document rules and raw typed inputs.
2. Unify forum and search layout, header mounting and the history inset in the screen document.
3. Replace glass records, active icon pairs and floating badge visibility with skin contracts.
4. Let transient overlays and background motion follow document lifecycle. Remove duplicate frame and transition caches.

**Acceptance criteria**

- [ ] Replay pinned messages, search focus, forum sidebar changes, pending requests, selection, unread jumps and transient progress during resize. Verify one top inset, no hidden hit targets, correct badge resets and a stable history anchor.
- [ ] For the listed Swift paths, reduce `tools/lint-native-ui.baseline.json` hits from **7 to ≤4** and live `python3 -B tools/lint-native-ui` hits from **7 to ≤4**. Remove real dependencies and lower their ceilings. Add no allowlist entries.
- [ ] Reduce the listed Swift total below **1,983** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `packages/ChatUI:sources` 47,438. Report before and after counts.
- [ ] Keep `python3 -B tools/lint-libraries` at **0 matching libraries and 0 banned uses in scope**. The Swift inventory has 13 literal or shaped record construction sites. Replace the presentation records for this feature with typed facts. The only repository match is in TelegramShare, outside this task.

<a id="task-214"></a>

## 214. Replace the share extension comment view and folder presentation with Loom

**Hard · 50 base points** · [#921](https://github.com/TelegramMessenger/telegram-macos/issues/921) · [Shared checks](#checks-for-every-migration)

Replace ShareExtensionCommentControl and SE_UITextView with document state and the existing prelude input slot. Let the folder strip consume typed folder facts. Keep sending, media preparation and filter lookup as effects. Scope the library edits to comment ownership, measurement and subscribeFolders. Preserve the send interface from task 21. Leave tasks 21–24 and 76–77 to their claimants, including request decoding, search rows, topic artwork, account switching and destination filters.

**Source files and line counts**

- Under `TelegramShare/` — `ShareExtensionLoomLibrary.swift` (1,127), `SEUIInputView.swift` (284), `SESelectController.swift` (230), `Loom/share.extension.loom` (276)
- Under `Telegram.xcodeproj/` — `project.pbxproj` (7,819)

**Independently mergeable PRs**

1. Drive the folder strip from typed folder facts and remove the hand-packed folder records. Preserve the default folder and removed-folder fallback.
2. Bind focus, placeholder, growth and Return to the document input. Use the existing selection and send effects and test with marked text.
3. Delete the obsolete comment control, its measurement hook and SE_UITextView. Remove stale target references and test extension teardown.

**Acceptance criteria**

- [ ] Check IME composition, multiline paste, a 50 to 180 point height range, empty selection, Return versus newline, folder removal and cancellation. Verify that the selected thread receives the exact comment once and closing the extension discards it. Rebuild share bytecode locally with the documented script.
- [ ] The extension has 0 counted hits in `tools/lint-native-ui.baseline.json`. Keep that figure at 0 and reduce direct `View` subclasses in these files from 1 to 0. Check `python3 -B tools/lint-native-ui --allowed` for obsolete exceptions.
- [ ] Reduce the listed Swift total below **1,641** and lower each source unit in `python3 -B tools/lint-swift-size --json` from its PR base. Census values were `TelegramShare` 4,565. Report before and after counts.
- [ ] In `python3 -B tools/lint-libraries --json`, lower ShareExtensionLoomLibrary from 1,030 nonblank lines to at most 980, with a net decrease from the rebased PR base and remove both folder record literals. Do not increase the 5 indexed text reads, 2 truth tests or 1 dictionary hit. Rebase on the other picker changes and preserve every reduction.

## Loom refactoring census

These measurements cover public `loom` at `b3556edc` on 21 December 2026. Compare your change against your own base. A single line can match multiple patterns.

| `python3 -B tools/lint-native-ui` | Counted | Baseline | Allowed |
| --- | ---: | ---: | ---: |
| view-subclass | 0 | 0 | 21 |
| draw-override | 0 | 0 | 10 |
| ca-animation | 0 | 0 | 16 |
| layer-animation | 0 | 0 | 18 |
| menu-alert-popover | 0 | 0 | 14 |
| generateImage | 0 | 0 | 0 |
| cg-drawing | 120 | 85 | 146 |
| appkit-value | 0 | 0 | 11 |
| legacy-controller | 0 | 0 | 1 |
| appkit-import | 657 | 601 | 137 |
| **Total** | **777** | **686** | **374** |

The 91 uses above the baseline are platform warnings. The allowed column includes system integrations and custom presentation in the same files. Tasks [22](#task-22), [25](#task-25), [37](#task-37) and [38](#task-38) target 20 of those hits across topic drawing, error alerts, placeholder motion and bubble fades. Use `--allowed` to check the actual call sites.

- `python3 -B tools/lint-libraries` found one matching library. The share extension is the only exception above 500 lines, with 1,030 nonblank lines, 5 text reads, 2 truth tests and 1 hand-packed record. Argument-count guards and `getGeneralValue` reads were both zero.
- `python3 -B tools/lint-skin-coverage` found zero raw drawing, control, color, font or shape uses in 1,065 core documents, matching the zero baseline. Its scope excludes the share extension.

The following narrower searches are from the earlier board census.

- No host lint was present. In tracked app, extension and package sources, 30 of 110 inline `onEvent` closures contained a switch on `event`, `action` or `name`. Of 73 production `LoomScreens.make(` calls, 38 built state dictionaries inline, 21 passed other state expressions and 14 omitted state. [Contact editing](#task-35) and [reporting](#task-36) demonstrate where Swift still chooses UI.
- A scan of `*UI` package sources found 96 Swift functions in 69 files returning `String` or `String?` with text, format, caption, title, label, description, summary, status or string in their names, excluding generated accessors. Like the host scan, this identifies candidates for review. Check the caller before removing a helper. [Routine titles](#task-26) and [Premium limits](#task-33) already have matching logic in Loom.

### Swift presentation by package

The [21 December 2026 snapshot](https://github.com/TelegramMessenger/telegram-macos/tree/b3556edc74106d414e89cb3e7a036bc2fc3e6e48) covers tracked package, app and extension Swift outside `packages/Loom`. The ranking counts each candidate file once, including any data and effects it also contains. This measures review scope. It does not predict deletions. App and extension totals appear separately.

- **18 direct subclasses** comprise 8 of `NSView`, 1 of `NSViewController` and 9 of `View`. No direct subclasses of `TableRowItem`, `GeneralRowItem`, `TableRowView` or `Control` surfaced. No TGUIKit or GeneralRows screen entry points surfaced. [TGUIKit](https://github.com/TelegramMessenger/telegram-macos/blob/b3556edc74106d414e89cb3e7a036bc2fc3e6e48/packages/SharedCore/Sources/TGUIKit/Exports.swift) re-exports LoomNative. The 27 direct HostedRowItem subclasses include chat history and profile rows. No direct HostedRowView subclasses surfaced.
- **1,630 record sites in 415 files** use nonempty record literals or explicit shapes. The 638 dictionary type mentions include readers and signatures. These searches overlap and include data plumbing. Review the caller before moving a decision.
- **92 LoomScreens.make calls in 84 files** include 66 files with state, branching or collection logic. The broader host scan flags 392 files. For example, [About](https://github.com/TelegramMessenger/telegram-macos/blob/b3556edc74106d414e89cb3e7a036bc2fc3e6e48/packages/FeatureScreensUI/Sources/FeatureScreensUI/AboutFeatureUI/AboutFeatureModals.swift#L9) branches on the feature kind and [the channel log](https://github.com/TelegramMessenger/telegram-macos/blob/b3556edc74106d414e89cb3e7a036bc2fc3e6e48/packages/FeatureScreensUI/Sources/FeatureScreensUI/ChannelAdminUI/ChannelEventLogHost.swift#L136) groups events. Keep factory signatures and platform bindings with maintainers.
- **One matching library** has 1,127 physical lines and 1,030 nonblank lines. The library lint reports argument and record patterns. Source inspection also shows [ordering](https://github.com/TelegramMessenger/telegram-macos/blob/b3556edc74106d414e89cb3e7a036bc2fc3e6e48/TelegramShare/ShareExtensionLoomLibrary.swift#L812), [case folding and filtering](https://github.com/TelegramMessenger/telegram-macos/blob/b3556edc74106d414e89cb3e7a036bc2fc3e6e48/TelegramShare/ShareExtensionLoomLibrary.swift#L901) and [title and row assembly](https://github.com/TelegramMessenger/telegram-macos/blob/b3556edc74106d414e89cb3e7a036bc2fc3e6e48/TelegramShare/ShareExtensionLoomLibrary.swift#L1056). Check claims before editing these paths.

The scan excludes symlinks, tests, manifests, generated bindings and string accessors. UI signals include view and layer types, screen and menu APIs, hosted rows and feature presentation types, record construction or text helpers. Hosts include screen, registry, event and view files with inline state, event or kind checks, filtering, sorting or joining. Native counts use the lint’s own file scope. Baseline hits sum the per-pattern ceilings in `tools/lint-native-ui.baseline.json`, separately from the current scan.

<details>
<summary>All packages ranked by candidate Swift lines, followed by the app and share extension</summary>

| Package or target | UI Swift lines | Files | Classes | Hosted rows | Records | Dictionaries | Factories | Hosts | Baseline files | Baseline hits | Live hits |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| ChatUI | 40,195 | 124 | 0 | 10 | 142 | 56 | 6 | 40 | 71 | 72 | 73 |
| ChatListUI | 18,219 | 57 | 0 | 0 | 66 | 30 | 10 | 33 | 28 | 29 | 34 |
| ChatDrawnRows | 16,701 | 35 | 0 | 0 | 70 | 32 | 0 | 6 | 30 | 35 | 35 |
| StoriesUI | 16,667 | 38 | 0 | 0 | 67 | 18 | 2 | 16 | 22 | 22 | 25 |
| PeerInfoUI | 14,886 | 56 | 0 | 1 | 105 | 13 | 7 | 16 | 22 | 22 | 28 |
| AIAssistantUI | 14,673 | 31 | 2 | 0 | 26 | 17 | 1 | 10 | 20 | 27 | 26 |
| ChatInputPanel | 10,852 | 40 | 1 | 0 | 24 | 21 | 0 | 18 | 23 | 28 | 29 |
| ChatCompactRows | 10,717 | 42 | 0 | 9 | 19 | 12 | 0 | 2 | 36 | 37 | 37 |
| NewsUI | 10,704 | 28 | 0 | 0 | 34 | 21 | 3 | 9 | 12 | 12 | 13 |
| WalletUI | 10,598 | 43 | 0 | 0 | 23 | 20 | 4 | 22 | 14 | 14 | 19 |
| ChatCore | 10,284 | 38 | 0 | 4 | 8 | 18 | 0 | 5 | 20 | 20 | 20 |
| SettingsUI | 9,967 | 44 | 0 | 0 | 72 | 21 | 3 | 16 | 8 | 8 | 13 |
| GalleryUI | 7,888 | 27 | 6 | 0 | 33 | 9 | 2 | 9 | 12 | 12 | 12 |
| InputDataUI | 7,480 | 35 | 0 | 0 | 25 | 60 | 0 | 14 | 0 | 0 | 1 |
| TelegramCoreBackend | 6,935 | 5 | 0 | 0 | 304 | 67 | 0 | 3 | 0 | 0 | 4 |
| RichTextEditorViews | 6,887 | 41 | 0 | 0 | 21 | 2 | 0 | 2 | 36 | 36 | 36 |
| FeatureScreensUI | 6,382 | 46 | 0 | 0 | 25 | 18 | 7 | 20 | 12 | 12 | 10 |
| ImageCanvasUI | 6,267 | 19 | 1 | 0 | 13 | 5 | 1 | 7 | 18 | 42 | 46 |
| EntertainmentUI | 6,261 | 21 | 0 | 0 | 6 | 8 | 5 | 10 | 8 | 8 | 13 |
| AssistantStudio | 5,995 | 24 | 0 | 0 | 25 | 5 | 0 | 5 | 5 | 5 | 5 |
| StarsUI | 5,958 | 43 | 0 | 0 | 21 | 11 | 14 | 19 | 9 | 9 | 11 |
| LoomPlugins | 5,859 | 9 | 1 | 0 | 17 | 19 | 0 | 8 | 10 | 10 | 10 |
| ChatMessageContent | 5,769 | 22 | 0 | 2 | 24 | 17 | 0 | 4 | 16 | 16 | 18 |
| ChatModeTypes | 5,662 | 22 | 0 | 0 | 1 | 4 | 0 | 0 | 3 | 3 | 8 |
| ChatHeaderPanels | 4,996 | 16 | 0 | 0 | 44 | 5 | 0 | 4 | 11 | 11 | 11 |
| InputView | 4,602 | 19 | 0 | 0 | 8 | 0 | 0 | 4 | 4 | 4 | 6 |
| WebAppUI | 4,436 | 18 | 0 | 0 | 19 | 8 | 6 | 12 | 5 | 5 | 5 |
| InputTextView | 4,366 | 18 | 0 | 0 | 10 | 0 | 0 | 3 | 8 | 8 | 11 |
| ChatExportUI | 3,819 | 7 | 0 | 0 | 4 | 3 | 2 | 2 | 1 | 1 | 1 |
| InstantPageUI | 3,520 | 11 | 0 | 0 | 32 | 22 | 0 | 3 | 5 | 5 | 6 |
| SceneEffects | 3,123 | 13 | 0 | 0 | 5 | 1 | 0 | 1 | 4 | 4 | 4 |
| QrStudioUI | 3,082 | 16 | 0 | 0 | 4 | 2 | 0 | 1 | 11 | 17 | 17 |
| PreviewSenderUI | 3,044 | 2 | 0 | 0 | 1 | 0 | 0 | 1 | 1 | 1 | 2 |
| WidgetRenderXPC | 2,933 | 5 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| ModelPreviewUI | 2,704 | 6 | 0 | 0 | 0 | 0 | 0 | 2 | 2 | 2 | 3 |
| GroupCallScreenUI | 2,650 | 13 | 0 | 0 | 22 | 5 | 2 | 4 | 0 | 0 | 0 |
| PeerMediaUI | 2,648 | 10 | 0 | 0 | 8 | 7 | 2 | 4 | 2 | 2 | 3 |
| LottiePlayer | 2,439 | 3 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| NeuralActivityViews | 2,031 | 3 | 0 | 0 | 0 | 0 | 0 | 0 | 4 | 6 | 6 |
| InlineStickerLayer | 1,670 | 6 | 0 | 0 | 5 | 1 | 0 | 0 | 6 | 6 | 7 |
| LoomAppKit | 1,587 | 6 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| PlatformMac | 1,559 | 7 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| TelegramTheme | 1,534 | 3 | 0 | 0 | 0 | 7 | 0 | 1 | 15 | 17 | 20 |
| TelegramCallsCore | 1,388 | 3 | 0 | 0 | 0 | 0 | 0 | 0 | 3 | 3 | 3 |
| CallsUI | 1,253 | 10 | 0 | 0 | 8 | 1 | 1 | 4 | 2 | 2 | 2 |
| HTMLBubbles | 1,236 | 7 | 0 | 0 | 2 | 0 | 0 | 3 | 8 | 8 | 8 |
| AvatarEditorUI | 1,142 | 5 | 0 | 0 | 5 | 2 | 1 | 2 | 5 | 8 | 8 |
| AuthUI | 1,107 | 8 | 0 | 0 | 3 | 2 | 0 | 1 | 3 | 3 | 3 |
| PrivateCallScreen | 1,002 | 5 | 0 | 0 | 6 | 0 | 0 | 0 | 3 | 3 | 4 |
| TelegramMedia | 920 | 4 | 0 | 0 | 0 | 3 | 0 | 0 | 8 | 12 | 22 |
| CallVideoLayer | 782 | 3 | 0 | 0 | 0 | 1 | 0 | 1 | 0 | 0 | 0 |
| ChannelSettingsUI | 749 | 6 | 0 | 0 | 6 | 4 | 4 | 5 | 0 | 0 | 0 |
| MediaRecorder | 715 | 2 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 1 | 1 |
| PremiumUI | 704 | 7 | 0 | 0 | 2 | 5 | 1 | 3 | 3 | 3 | 3 |
| PollResultsUI | 699 | 5 | 0 | 0 | 3 | 2 | 0 | 3 | 0 | 0 | 0 |
| LoomTelegram | 577 | 6 | 0 | 0 | 0 | 2 | 0 | 0 | 2 | 2 | 2 |
| UniqueGiftBackground | 555 | 2 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 2 | 2 |
| LockdownMode | 512 | 3 | 0 | 0 | 0 | 0 | 0 | 1 | 2 | 2 | 2 |
| ChatHistoryModel | 502 | 4 | 0 | 0 | 0 | 0 | 0 | 0 | 3 | 3 | 3 |
| PeerModerationUI | 467 | 5 | 0 | 0 | 5 | 1 | 2 | 2 | 0 | 0 | 0 |
| HostedRows | 462 | 3 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 2 | 2 |
| MediaPlayerCore | 451 | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| FeatureNavigation | 433 | 3 | 0 | 0 | 0 | 0 | 0 | 0 | 3 | 3 | 3 |
| StatisticsUI | 421 | 5 | 0 | 0 | 3 | 6 | 0 | 2 | 1 | 1 | 1 |
| DataUsageUI | 338 | 3 | 0 | 0 | 0 | 1 | 0 | 1 | 2 | 2 | 3 |
| LoomWidgets | 305 | 2 | 0 | 0 | 0 | 6 | 0 | 2 | 1 | 1 | 1 |
| LoomApps | 259 | 1 | 0 | 0 | 1 | 7 | 0 | 0 | 2 | 2 | 2 |
| HiddenChats | 213 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 1 | 1 |
| BusinessUI | 118 | 2 | 0 | 0 | 0 | 0 | 2 | 1 | 0 | 0 | 0 |
| InviteLinksUI | 107 | 2 | 0 | 0 | 3 | 2 | 0 | 1 | 0 | 0 | 0 |
| LocalAnimations | 47 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 1 | 1 |
| LoomCompilerXPC | 38 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| InstantPageRendering | 21 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 12 | 12 | 20 |
| SwiftMath | 14 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| BoundedInflate | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 2 | 2 |
| ColorPalette | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 5 | 6 | 6 |
| InAppSettings | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 2 | 2 |
| LoomStore | 0 | 0 | 0 | 0 | 2 | 0 | 0 | 0 | 0 | 0 | 0 |
| LoomTelegramAPI | 0 | 0 | 0 | 0 | 216 | 13 | 0 | 0 | 0 | 0 | 0 |
| SharedCore | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 |
| Strings | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 2 | 2 |
| TelegramContext | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 1 | 1 |
| TelegramHelpers | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 2 | 8 |
| TelegramLinks | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 1 | 1 |
| TelegramMediaImages | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 9 | 9 | 9 |
| TelegramMediaResources | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 1 | 1 |
| TelegramUtils | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 8 | 8 | 12 |
| ThemeSettings | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 1 | 1 |
| UniqueGiftRenderer | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 6 | 6 |
| ApiCredentials | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| AppAnalytics | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| BroadcastPlayback | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| CallsMediaIsolation | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| ChatHistoryPosition | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| CurrencyFormat | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| DocumentXPC | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| FoundationUtils | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| HLSPlayback | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| HotKey | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| ImageDecodeXPC | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| LiveCaptions | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| Localization | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| LoomTelegramCLI | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| MediaDecodeXPC | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| NumberPluralization | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| OnDeviceSpeech | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| PlatformServices | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| RingBuffer | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| Svg | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| TelegramIconsTheme | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| TelegramXPC | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| WalletEngine | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| Telegram-Mac | 25,441 | 50 | 0 | 1 | 24 | 14 | 4 | 21 | 0 | 0 | 0 |
| TelegramShare | 3,717 | 8 | 3 | 0 | 8 | 1 | 0 | 3 | 0 | 0 | 0 |
| **All** | 365,244 | 1,242 | 18 | 27 | 1,630 | 638 | 92 | 392 | 617 | 686 | 777 |

</details>
