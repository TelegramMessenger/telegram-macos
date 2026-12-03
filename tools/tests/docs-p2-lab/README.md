# docs-p2 lab

Run the signed lab only on the driver:

```sh
IMAGE_LAB_SIGN_IDENTITY='the driver identity' tools/tests/docs-p2-lab/signed-run.sh /absolute/output/directory
```

The script takes exactly one output-directory argument. It builds the current DocumentService implementation, signs the existing `DocumentFastService` bundle with its app-sandbox-only entitlements, and runs the native baseline and isolated path in one signed process. It does not use the historical deferred application routes as the isolated implementation.

Six workloads cover small/document RTF, flat RTFD, native Markdown, Markdown including preparation, and native favicon pixels. The RTF expression, original Markdown preparation, WebsiteController favicon branch and SVG fallback sources are pinned to `8c4109ea0`; provenance and source hashes are written to `baseline-provenance.json`. The native Markdown initializer workload uses the same already-prepared bytes and nil base URL as the isolated operation. The preparation workload starts with the original bytes on both sides. The favicon baseline first uses `NSImage(data:)`, then the pinned prepared-SVG fallback with the host display scale; the helper follows the same order. Pixel extraction is timed on both sides. The lab host links a separate copy of the pinned SVG fallback sources, while the XPC service links the current implementation. Neither path caches parsed results.

`metrics.json` records the first pair and 30 alternating pairs for each workload. `budget.py` exits nonzero if the isolated median exceeds the same-run baseline median by more than 2 ms, the isolated p95 exceeds the baseline p95 by more than 5 ms, the first isolated request after prewarm takes more than 16 ms, parity differs, main run-loop heartbeat exceeds 20 ms, crash recovery fails, or a crashed payload can be dispatched again after client restart. These are parser-boundary timings: resource I/O, UI layout and image cache lookup are excluded symmetrically. SVG mismatch diagnostics record dimensions and a pixel prefix outside timing. The lab prewarms its helper client (without Vision) off the main thread before the first pair, as the app does at launch for `DocumentClient.fast`; `budget.json` prints raw first/median/p95 numbers, deltas and ratios. A real helper SIGABRT is injected only after its shared board identifies active parsing. The replay changes RTF to RTFD and reopens the poison journal. The runner also performs the complete document modules' x86_64 macOS 10.13 typecheck before signing.

Unsigned validation:

```sh
python3 -m unittest discover -s tools/tests/docs-p2-lab/tests -v
python3 tools/tests/docs-p2-lab/callers.py /tmp/docs-p2-callers
python3 tools/tests/docs-p2-lab/prepare.py /tmp/docs-p2-lab-build
```

Run DocumentXPC tests with SwiftPM's native build system and a scratch directory, then use its generated C module maps for the required deployment-target check:

```sh
python3 tools/tests/docs-p2-lab/typecheck.py /tmp/docs-p2-native/arm64-apple-macosx/debug /tmp/docs-p2-typecheck /tmp/docs-p2-callers
```

The last command invokes `xcrun swiftc -typecheck -target x86_64-apple-macos10.13` for the complete DocumentXPC and DocumentServer modules and the extracted caller fixtures. It emits SwiftSignalKit directly at 10.13 because this machine's SwiftPM silently builds it for 12.0. Caller fixtures exercise production method bodies with small surrounding UI doubles; they are not full feature-module builds.

See [inventory.md](inventory.md) for the initial inventory. The candidate listing includes bundled/local content; it is evidence for provenance review, not a claim that every candidate is external. A passing signed run and broader route coverage are still required.

The runner copies SwiftMath's resource bundle into the helper's `Contents/Resources` and runs `--resource-check` after signing and verification; SwiftMath resolves this packaged location before its SwiftPM fallback. Signed smoke checks cover formula pixels, formula presentation (reader color and text-size changes), assistant chat links, native SVG document colours/aspect ratio, paginated text tails, SVG favicons and Lockdown Markdown. Wallpaper parity carries the host display scale explicitly. The six pinned timing workloads keep their strict budgets; smoke checks do not add timing coverage for all UI routes.

Host Lockdown preprocessing is removed, reply/preview cache identity is shared and the remaining named external values are inserted only after trusted-template parsing. The favicon budget compares against the pinned WebsiteController branch; a wide red/blue fixture requires both colours, original dimensions and identical pixels.

The caller harness extracts the LocalAgent importer/forward planner and exercises the assistant history queue against production-sized admission. It also covers task/automation row lifetimes, formula media coding/presentation, publish feedback, JavaScript-dialog methods and alert wrappers, bot permission text, gift actions, forum/mono-forum titles, selected-draft paste failure and the lab proxy. The deployment-target checker covers SwiftMath, the extracted caller targets and both complete lab executables at x86_64 macOS 10.13. Full feature-module typechecks remain a separate requirement.

The runner executes the route/budget checks, the extracted caller suite and the 10.13 x86_64 checks before signing. It accepts exactly one directory argument and rejects any first-use, median or p95 slowdown. Source-audit failures are recorded while the runner keeps collecting runtime measurements, and either a source failure or a budget failure produces a nonzero exit. The composer isolation audit still fails: the synchronous composer parser and all 18 signed latency budgets remain unresolved, and no signed pass has been established.
