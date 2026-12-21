# Loom security model

> Mirrored to the engine repo as [docs/security.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/security.md). Edit it there first, then copy the change here.

The application accepts external Loom documents as UTF-8 `.loom` source. A valid filename, a plugin signature, an override signature, and membership in a plugin package provide no authority to load bytecode. Bundle resources compiled as part of the signed app, the current app compiler's private XPC replies, Telegram's own screen updates (below), and the app's own cache of those replies for the user prelude (HMAC-signed with the install's override key, keyed by the ABI) are the bytecode inputs to the app. Developer benchmarks and tests may decode their own build artifacts and fixtures.

## Downloaded first-party screens (Telegram)

Telegram ships fixes to its own screens between app builds through a channel (`LoomUpdates`, [files-and-overrides.md](../screens/files-and-overrides.md#downloaded-updates)). Those `.loomb` files run at app trust, and only because:
- CI signs every archive and the index with the app's own update key (Ed25519, the `SUPublicEDKey` that Sparkle updates use). The app verifies the signature over the exact archive bytes, and the archive's SHA-256 and size against the signed index, before it unpacks anything. Every file must then match its SHA-256 in the signed manifest, and every load re-checks it.
- An archive names one flavour, one app build (`CFBundleVersion`) and one Loom ABI: a hash of the host files a `.loomb` depends on (engine, native controls, library declarations, the app's Loom context), stamped into the app's Info.plist at build time. An archive for anything else is rejected, so bytecode runs only on the runtime it was compiled for.
- Revisions only go up; an older or repeated revision is rejected, and a revert is a newer revision.
- Each screen decodes with the bundled limits and must declare every state slot of the bundled screen it replaces. A screen the build doesn't have is installed only when the signed manifest marks it `added`. It opens only when every function it calls is implemented by the libraries it would run with. A screen marked `meta sensitive` (payments, wallet, plugin install) and the screens that must always work (`auth.*`, `passcode.*`, `proxy.*`, `recovery.*`, `settings.appupdate`) are never added or replaced. A screen that fails any check, fails to decode later, or was opening when the app died falls back to the bundled one. The manifest's English strings are bounded plain text that `l10n` shows.

This is not a way in for anyone else's bytecode. Plugins, widgets, chat attachments, overrides and every other outside input stay source-only: never accept an external `.loomb`. The update key gives a weaker chain than an app update, which also needs Apple's code signature; that is why sensitive and recovery-critical screens stay bundled.

## Trust and ownership

| Input | Compilation and execution |
| --- | --- |
| App-shipped screen | The build compiles source at app trust. The app loads the signed bundle resource. |
| Plugin source | `LoomCompilerClient.loadUserSource` checks extension and UTF-8 and compiles through LoomCompilerXPC at user trust. It returns a handle that creates a scoped runtime or view. |
| Chat attachment | The preview compiles at untrusted trust. It sees the host's library declarations, and the trust check rejects every call above untrusted access. It gets no save action, module resolver or user components. Its filename has no effect on trust, filesystem access, or ability to overwrite a bundled screen. |
| User override | The resolver validates and compiles source, then checks library access and the bundled state's required slots. Its cache is in-process and keyed by source, prelude, ID, and trust. Release reads overrides only from its own folder and only with the app's HMAC signature, so no other process can change a screen; Dictator's `loom_write_screen` writes there after one user confirmation. Locked screens (`LoomScreenResolver.lockedScreen`) and screens with `meta sensitive` never take an override. The explicit debug parity override directory is app-trusted developer input. |
| User prelude | A signed `components.loom` in the override folder follows the prelude in every override and in every served screen that isn't locked or `meta sensitive` ([files-and-overrides.md](../screens/files-and-overrides.md#user-prelude)). `LoomUserPrelude` compiles each served source off the main thread through LoomCompileService, at the override's trust with the sensitive functions refused, and takes the compiled bytes back undecoded (it reads only their header to refuse sensitive functions early). Before a copy is shown, `resolve` applies the override's checks: library access and the served document's state slots. A failure shows the served document. Release reads the source from the signed baseline or revision archive and checks each file and module against the archive's SHA-256 as it reads it. The compiled copies are cached on disk, HMAC-signed with the override key and keyed by source, effective prelude, trust and ABI; a copy that doesn't verify is never decoded, and a decoded one is checked against the state contract again. Without `components.loom`, nothing is read or compiled. |
| Telegram screen update | Compiled by CI at app trust. The app loads it only after the checks above, for its exact flavour, build and ABI; anything else falls back to the bundled screen. |

The plugin host creates one `LoomDocumentScope` for each instance and passes it to every panel, menu handler, and background runtime for that instance. Host identities and grant names are Swift inputs. Loom code can neither construct a scope nor select a destination plugin. A scope keeps weak runtime references. The host detaches a runtime when it retires that part and cancels work when the part leaves the screen. To apply grant revocation to an already-running part, the host cancels outstanding work and replaces the scoped runtime with a new grant set.

Loom values consist of data. Pure closures compile as lexical expression frames and have no runtime value representation. No source construct invokes Swift reflection, Objective-C dispatch, dynamic loading, native code, filesystem or process APIs. The plugin loader supplies no filesystem module resolver. Inline SVG is allowed at user trust and named SVG files require app trust. Custom Metal requires app trust at both compile time and rendering. Less trusted documents can choose only curated shaders.

A library call must refer to a declared function of the expected kind and meet its trust requirement. Plugin runtimes bind only exact host function names from the host's grant set, plus their scoped messaging and journal. A missing async grant fails with `"denied"`. Granted implementations still own argument validation and resource cleanup. They must treat arguments as untrusted data, enforce their own operation-specific grants, and avoid invoking untrusted URLs as commands or handing out native handles.

## Resource constraints

- Source loads are capped before UTF-8 conversion. The compiler bounds grammar nesting, operator and member chains, component expansion, action continuations, expression length, and module imports. LoomCompilerXPC uses a deadline and discards oversized responses.
- Restricted runtimes bound action operations and expression work, starting a fresh budget on each synchronous continuation turn. A budget error stops the turn and is available through `lastActionError`. A frame over the work budget marks the runtime as exceeded. Changes made before an action stops remain applied.
- Restricted state is charged against 16 MiB of logical values, including repeated references, keys, and strings. Individual strings are capped at 1 MiB. Collections have a depth and element limit. Async replies and captured continuation frames are checked before use. Restricted documents can declare at most 32 live sources.
- Pending calls and timers have trust-specific count, rate, and duration limits. A group charges each branch against the pending and rate limits. Timeout, explicit cancellation, and retirement invoke the host cancellation hooks. Replies after cancellation cannot resume the action.
- JSON input and output are capped at 64 KiB with a structural depth check before Foundation parsing, a nesting cap of 24, and a value budget of 8,192. The regex engine executes a bounded state machine without backtracking. The date parser accepts fixed-width timestamps with a bounded time-zone identifier.
- Each document scope queues at most 32 messages and attaches up to 16 runtimes. It accepts data payloads up to 16 KiB, stores at most 128 journal entries, and rate-limits both operations. Pending work is held only within that scope.

## Threats covered by the audit

| Threat | Control |
| --- | --- |
| Malformed or forged external program tables | Reject external bytecode before reading or decoding it in app load paths. Apply ordinary codec bounds to compiler output and signed bundles. |
| Privilege escalation via attachment names or imports | Keep external preview trust independent of its filename. Use declared library access and per-scope grants. |
| Native source injected through a shader declaration | Require app trust to compile or load custom Metal. |
| Process, filesystem, or runtime object access through a value | Keep native objects outside the Value model. Resolve plugin capabilities in the host and use only the trusted XPC source endpoint. |
| Unbounded parser, interpreter, or async work | Apply bounded inputs, expression and action budgets, scoped quotas, and timeouts. |
| A plugin page or window that imitates Telegram or system UI | Open surfaces only with a single-use, one-second user-gesture token. Allow one plugin window at a time. Draw an app-owned orange provenance badge outside the clipped plugin view. Expose no system alert or sheet API. |
| Cross-instance events or stale async replies | Use per-instance scope identity, weak destinations, and single-completion call tokens. |

These boundaries are enforced by Swift code in the compiler, decoder, runtime, renderer, and granted implementations. Their correctness is part of the security boundary. Fuzzing is regression evidence for that code. It cannot establish absence of exploitable defects in Swift, macOS, GPU drivers, or future host implementations.

## Verification

`tools/loom/fuzz.sh 600 OUT SEED` runs each of the compiler, runtime, JSON, regex, and date targets for 600 seconds and writes one log and failure corpus directory per target. Compiler and runtime run at user trust. Runtime takes generated valid programs and mutations, then compiles, decodes the compiler's output, and drives runtime operations. The compiler target also exercises tooling tokenization, formatting, and completion. Keep regressions as test fixtures with input and seed.

Version 8 adds data builtins and grouped-await bytecode. The encoder continues to select the previous format when a document uses only older features. Run `tools/loom/compile-screens.sh` (which compiles every screen into a scratch folder; `.loomb` files are build products, not committed) and `BundledDepthTests`/`BundledScreensTests` to verify compilation and decoding across the bundled corpus. There is no additional bytecode verifier in the external input path.
