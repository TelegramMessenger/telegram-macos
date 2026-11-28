# Code highlighting isolation

Code blocks are zero-click input. The Telegram process no longer loads grammars or runs CodeSyntax, libprisma, or Boost.Regex. It renders the original text with its existing monospace font, requests highlighting asynchronously, and applies only foreground colors. There is no native fallback in either configuration.

## Boundary and build

`packages/CodeHighlightXPC` separates the Swift client/protocol product from `CodeHighlightServer` and `CodeHighlightNative`. Native code compiles the worktree's libprisma and header-only Boost.Regex. Scoped macros in `submodules/libprisma/libprisma/SyntaxHighlighter.cpp` preserve its defaults; the service translation unit alone selects 500 ms and propagates depth/regex exceptions instead of silently returning partial/plain tokens as success. These libprisma edits remain uncommitted inside the submodule. The former CodeSyntax attributed-string builder is unused.

`Telegram-Mac/CodeHighlightService` is an embedded XPC target. Its only entitlement is `com.apple.security.app-sandbox`; it receives no network, app-group, home-directory, keychain-group, or user-file entitlements. Before admitting requests it checks the sandbox entitlement, container environment, and denial of access to the real home directory. Both configurations enable hardened runtime. Release uses `-O`, `-no_exported_symbols`, dead stripping, and `STRIP_STYLE=all`, following LottieRenderService. Hot-module overrides live in `buildbox/swift-optimization.xcconfig`.

The app's CodeSyntax framework link, dangling static-library reference, and workspace project reference are removed. `grammars.dat` belongs to the service resources. Native calls share one process-wide serial queue; grammar initialization and tokenization never run in the app.

The adapter in `CodeSyntaxKeyBridge.swift` serves chat, rich-text editor, Instant View, rich messages, AI compose, and translation previews. Export, LocalAgent, and the share extension have no direct native caller. An export can remain plain when its asynchronous result is unavailable.

The service gives up its bootstrap port before it handles any request. `CodeHighlightService.run()` warms up before check-in:
- runs the sandbox check (`getpwuid` goes through opendirectoryd);
- resolves the bundle's localizations and `grammars.dat`;
- creates an IOSurface;
- logs once at info level.

The first accepted connection calls `code_highlight_bootstrap_drop()` (`Sources/CodeHighlightBootstrap`) before `resume()`. It clears `TASK_BOOTSTRAP_PORT` and `bootstrap_port` and frees every reference to the old port. After that, lookups of pasteboard, LaunchServices, WindowServer, Dock, tccd and other services fail with EPIPE. The helper logs `CodeHighlightService: bootstrap dropped=1`. Grammar loading, tokenization, new connections and the 2 s idle exit don't need the port. A relaunched helper drops it again. In Debug builds the protocol has an optional `bootstrapStatus` call, and the client logs its JSON once per connection. Release builds don't have the call. `Harness/BootstrapDrop/run.sh <scratch>` exercises the real `run()` in a sandboxed bundle with a fresh test-only identifier.

## Input and output contract

- Input: at most 65,536 UTF-8 bytes; normalized language at most 64 bytes and present in the bundled whitelist. Update identifiers after grammar changes with `python3 packages/CodeHighlightXPC/generate-languages.py`.
- Output: at most 16,384 records of three little-endian `UInt32` values: UTF-16 location, length, and one of 31 token kinds. No fonts, colors, replacement text, or service-supplied attribute names cross the boundary.
- The host allocates one IOSurface containing a 16-byte header and a fixed 196,608-byte payload, with OS page alignment. The service writes into this buffer and replies with an `Int32` record count, or `-1` for refusal. The host checks the count before copying at most 196,608 bytes into an owned snapshot. A compromised helper changing the shared bytes during the copy cannot bypass validation of that snapshot.
- Accepted board allocation sizes range from payload plus header to 256 KiB; neither side trusts service-provided buffer dimensions or lengths. There is one sent request per connection/generation.
- Both ends validate size, kinds, positive lengths, in-bounds arithmetic, ordered nonoverlapping ranges, and surrogate boundaries. Native flattening also checks exact UTF-8 reconstruction, depth, and node visits. The app checks exact text again before coloring.

The installed SDK and Apple's public [NSXPCConnection API](https://developer.apple.com/documentation/foundation/nsxpcconnection) expose no `setMaximumMessageSize`. The fixed shared reply removes variable-sized reply `Data` deserialization. Foundation still processes the XPC envelope and primitive reply; this is not a general memory ceiling for compromised Foundation/XPC code.

## Recovery and failure attribution

The client serial queue owns `stopped → starting → ready` and generation checks. A sandbox handshake precedes text. Fatal-signal handlers and the independent watchdog mark the active shared slot as the culprit. **Only that marker creates durable poison.** Busy/idle markers, unmarked connection loss, client deadlines, invalid replies, native time limits, and span/node/depth refusals never poison a hash or count toward language cooldown.

After connection loss, requests remain queued through a 15-second recovery window, with connection backoff from 250 ms to two seconds and three-second startup attempts. There is no three-failure cutoff. A fresh marked crash renews that window for unsent work; ordinary failed starts do not. The marked culprit completes with failure and is removed; an unmarked active request can be retried. A successful/refused reply resets connection recovery. Expired recovery, missing transport resources, or a refused sandbox handshake returns failure without inserting a successful result.

Native refusal/malformed replies use per-key transient backoff (250 ms doubling to 30 seconds), cleared on success and expired after five minutes of inactivity. After the backoff, another layout/request can retry. Chat keeps pending subscriptions separately from presentation results, and disposes them on success, failure, replacement, or destruction. Both chat and editor preserve `nil` as failure, clear their pending work, and never cache it as an empty successful highlight. A genuinely empty successful span array remains cacheable.

Three distinct marked culprits for one language within ten minutes pause that language for five minutes. This cooldown is process-local. Poison contains only SHA-256(language + exact code) hashes, stored in `Application Support/<bundle id>/CodeHighlight/poison-v2.bin`. It retains the newest 4,096 hashes and evicts the oldest; reaching capacity never disables highlighting globally. A new culprit normally appends 32 bytes. The journal compacts to 128 KiB after reaching 256 KiB, with bounded reads and recovery of complete records after a partial append. No `.standard` preference rewrite occurs. Old v1 preference poison is ignored because it mixed transient refusals with actual culprits.

## Budgets and presentation

The independent watchdog checks every 5 ms and terminates the helper at a 750 ms wall-clock deadline covering grammar loading, tokenization, flattening, and validation. The cooperative native limit and wrapper rejection threshold are 500 ms; the client response deadline is two seconds. Termination replaces unsafe cancellation. Scheduler delay can exceed these nominal budgets.

| State | Bound and eviction |
|---|---|
| Client admission, including duplicate callbacks | 128 requests / 8 MiB input, released on every completion |
| Positive token cache | 8 MiB including entry overhead, LRU with five-minute inactivity expiry; no 128-entry cutoff |
| Durable poison | Newest 4,096 hashes; append journal at most 256 KiB before compaction |
| Transient failures | 4,096 entries, oldest eviction and five-minute expiry |
| Service connections / admitted work | 16 each; one outstanding operation per connection; serial tokenizer |
| Chat presentation cache | LRU, 256 results / estimated 8 MiB, obsolete same-message/range variants replaced; pending requests separate |
| Synchronous-layout attempts | 4,096 hashes with oldest eviction, successful attempts expire after five minutes, failures eligible on a later layout after about five seconds |

Cache access refreshes chat LRU order without emitting a UI update. Theme changes replace the old presentation for the same block. More than 256 historical entries never stop new highlights. Instant View token reuse is bounded by bytes, so pages with more than 128 small blocks no longer cycle through that count cap.

Rich layouts retain per-block highlight state. Frame-coalesced notifications identify exact normalized language/code pairs; only matching blocks refresh. A serial background queue builds colored CoreText lines using the original line ranges. Main installs those lines and coalesces drawing invalidations, including active reveal snippets. It never calls `item.makeSize`, typesets whole rows, or mutates the layout used by background sizing. Original text, fonts, line ranges, frames, selection geometry, and row heights stay unchanged. Checks on binding and a deferred follow-up cover results arriving before binding or during an in-flight lookup. Failed lookups also retry after 1, 2, 4, and 8 seconds while an owner remains alive, so blocks initially rejected by the 128-request admission limit can recover without a notification or rebind. Owner-keyed callbacks replace duplicates and are bounded at 128 per shared block; weak retry timers and generation checks stop stale work. Observers and callbacks hold views weakly and observers are removed at destruction.

## Verification

Run with a writable scratch directory; no Telegram app `xcodebuild` is required:

```sh
swift test --package-path packages/CodeHighlightXPC --scratch-path "$scratch/build" --disable-sandbox -debug-info-format none
swift test --package-path packages/CodeHighlightXPC --scratch-path "$scratch/build" --disable-sandbox -c release -debug-info-format none
packages/CodeHighlightXPC/run-watchdog-harness.sh "$scratch/watchdog"
packages/CodeHighlightXPC/run-fuzz-harness.sh "$scratch/fuzz"
packages/CodeHighlightXPC/run-benchmark.sh "$scratch/benchmark" --local
packages/CodeHighlightXPC/run-benchmark.sh "$scratch/benchmark"
python3 tools/tests/code-highlight-chat-cache.py --scratch "$scratch/chat-checks"
python3 tools/tests/code-highlight-app.py --scratch "$scratch/app-checks"
```

Set `CLANG_MODULE_CACHE_PATH`, `SWIFTPM_MODULECACHE_OVERRIDE`, and `CODE_HIGHLIGHT_TEST_SCRATCH` inside scratch when the default cache/temp locations are unavailable. The Debug injected transport can exercise lifecycle tests without IOSurface; the bypass is internal and absent from Release.

### Fix-round results, November 15–16, 2026

On arm64 macOS 27.2.1:

- Final full CodeHighlightXPC Debug suite: 60 tests, 58 passed, two IOSurface skips, zero failures, 16.632 seconds. Release: 60 tests, 38 passed, 22 IPC/IOSurface skips, zero failures, 0.642 seconds. Tests include malformed packets, shared-reply bounds/snapshot copying, transient retries, crash attribution, consecutive crashes, cooldown, journal eviction/reload, positive byte LRU, and over 128 cached blocks.
- A real-time injected ten-second launchd throttle recovered the healthy queued request at 12.916 seconds after more than three startup attempts. Only the marked culprit was blocked. The external signed-service lab's earlier `run1.txt` observed actual relaunch at about 10.28 seconds; that is pre-fix evidence, not a post-fix IPC run.
- 8,194 poison insertions plus reload produced a 131,104-byte compact journal, evicted oldest hashes, retained newest hashes, and allowed unrelated code. Transient failures did not write the journal.
- Fourteen production-extracted chat checks pass, including nil versus empty success, retry after failure, obsolete completions, 1,024 inserts through the 256-result LRU, byte eviction, access order, and theme/edit replacement. Eighteen editor syntax tests pass, including failure clearing in-flight state without caching and a later successful retry.
- Native coverage includes self-recursive-grammar/invalid-regex refusal tests and ordinary 60 KB blocks, preventing swallowed exceptions from becoming successful cached results.
- Thirty-four app checks pass: eight color/geometry checks, six palette checks, fifteen per-item/retry checks (including missed admission notifications, bounded retries, deduplicated weak observers, destruction, and row reuse), and five attempt-cache checks. All 802 line ranges, typographic widths, and glyph offsets remain unchanged with tabs and emoji. A synthetic NSTableView binds 60 cells with 200 source lines / 802 wrapped lines each; 40 distinct one-key result batches redraw only the matching row. Main submission measured 0.024 ms p50 / 0.040 ms p95 / 0.046 ms maximum. This measures dispatch/invalidation, not GPU rendering or scrolling frame time.
- The final standalone grammar fuzz run covered 142 fixtures: 111 validated, 31 safely refused, no uncontrolled native crashes, maximum child lifetime 394.340 ms including launch. The watchdog harness marked and terminated a blocked helper in 962.750 ms including cold startup; an intentional SIGSEGV left the correct culprit marker. Four synthetic catastrophic regex programs against 65,536-byte strings safely refused through native guards in 6.684–403.414 ms. The harness accepts either such explicit refusal or watchdog termination; its 1.5-second child-lifetime assertion includes launch overhead.

Release native benchmark, 40 samples, milliseconds:

| Ordinary block | UTF-8 bytes | Spans | p50 | p95 | Projected 4× p95 |
|---|---:|---:|---:|---:|---:|
| Swift | 59,950 | 12,535 | 14.665 | 15.067 | 60.267 |
| Python | 59,969 | 9,885 | 9.530 | 14.299 | 57.194 |
| JavaScript | 59,994 | 11,880 | 37.152 | 38.470 | 153.880 |

The largest projected p95 is about 3.25 times below the 500 ms cooperative budget. The projection is arithmetic, not an Intel measurement or a guarantee for every grammar/input. Twenty distinct 100-line blocks measured 16.756 ms p50 / 22.306 ms p95 native serial time.

The standalone host/helper builds and ad-hoc hardened-runtime signing succeed, but IOSurface creation remains unavailable in this execution environment, so the post-fix signed XPC smoke run fails closed before tokenization. Run the signed-service lab from a normal macOS login session to verify the new shared reply and real launchd recovery before shipping.

Direct Swift module emission/typechecking passed for CodeHighlightXPC, ChatHistoryModel, RichTextEditorUI, InstantPageUI, ChatUI, TranslateUI, and the Telegram Release-path app sources using read-only DerivedData interfaces. After adding owner-scoped rich retries, InstantPageUI was re-emitted and the actual affected ChatUI refresh/detachment methods typechecked against its final API. Project/service plists passed `plutil -lint`; parent and libprisma `git diff --check` passed. No commits or Telegram app `xcodebuild` were run; all generated artifacts are under the requested `codex-hl` scratch directory.

## Remaining limits

An exploited helper keeps its sandbox container, the IPC ports it opened before the drop (cfprefsd, logd, coreservicesd and the app connection), and kernel interfaces such as IOKit. It can no longer look up new mach services; there is no dedicated resident-memory ceiling. A crash outside the marked native scope, SIGKILL, or a lost marker is treated as transient and can repeat during the bounded recovery window. Evicted culprit hashes can be retried. Disk failures or installation changes can lose poison persistence. Large/adversarial documents can exhaust admission, presentation, or native budgets and remain plain until a later retry. Repeated genuine culprits can temporarily cool down a language.

The synthetic table measurements do not establish production scrolling frame time. This environment cannot validate the post-fix real XPC path or older Intel Macs. The shared-memory reply narrows the allocation surface but does not replace Foundation/XPC's message decoder or impose a process memory cap. Other parsers and media decoders are outside this boundary.
