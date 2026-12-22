# Loom optimization backlog

> Mirrored to the engine repo as [docs/optimization-backlog.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/optimization-backlog.md). Edit it there first, then copy the change here.

These are ideas from performance reviews and their outcomes. Each entry says what was tried, what the numbers showed and what would change the decision. Before starting a perf task, read this page so nobody repeats a rejected experiment without a new angle. After a perf task that didn't land, add an entry.

Rules that apply to every entry:
- Release builds.
- Base and change runs alternate.
- Deterministic instruction counts from `tools/loom-bench` or `screen-lab --perf-side`, not wall time alone.
- Memory never goes up unless the owner approves a specific exception.
- "Within noise" means within run-to-run spread at a load below 15.

## Done: shared document preparation (2026-12-15)

Every new wallet card recompiled the card document's expressions: its two large expressions (3,265 and 6,566 kernel instructions) were interpreted 16 times and compiled again in each `WalletCardView`. The landed form is on the performance page ("Shared document preparation"): the init prop scan and the compiled kernels are cached per decoded document, and app-trust runtimes adopt a cached kernel at an expression's first evaluation.

Document-only work in a later view, Release `loom-bench --doc-open`, 6 views per document, 5 alternating runs with `LOOMBENCH_DOCSHARE=0` and `1` on one binary, M main-thread instructions (median of the later views):

| Document | Off | On | What the cache removed |
|---|---:|---:|---|
| `wallet.card` | 238.9 | 127.5 (−47%) | 16 interpretations and the compile of the two big expressions |
| `chat.input` | 1.733 | 1.554 (−10%) | the init walk over every prop |
| `chat.header.stack` | 0.854 | 0.777 (−9%) | the same walk |
| `chat.input.sendcluster` | 0.758 | 0.745 (−1.7%) | the same walk |
| `share.modal`, reopened | 13.55 | 13.55 | nothing: no compiled kernels, few props |

The other composer parts (`.glass`, `.iconbutton`, `.fieldbuttons`, `.accessory`) moved within ±0.5%, and the first view of every document within ±1.3%.

Variants:
- Sharing only the compile, with the kernel still adopted at the 16th evaluation: `wallet.card` 239 → 184 M. Adopting at the first evaluation: 127.5 M. It's limited to app trust so untrusted and user documents keep their warm-up and step metering (`DocumentCacheTests` compares `stats.evaluations`).
- Not cached: FastTrees, prop plans, static styles and expression fusion. With the cache on they are about 1% of the samples in a card's `LoomView.init` (`buildPropPlan` 4 and `fuse` 3 of 717). Loop and in-place kernels depend on runtime values.

Proof: 304 wallet card frames (`WalletCardRenderBaselineTests`, every case) are identical with the cache off and on. `DocumentCacheTests` compares nodes, values, styles, frames and state after events against an unshared runtime.

Memory: the card's two kernels are 395 KB by the estimate. Purging the cache with no view left frees 392 to 492 KB of malloc (5 runs; the floor matches the estimate).

Not done: keeping the wallet card view alive between opens. Rounds of show, detach and keep, then release, measured by process footprint:
- A detached card costs about 0 MiB more than a released one (+0.14, 0, −0.02, 0 MiB in 4 rounds). A shown one costs about 77 MiB.
- The card is still 40–50% of a warm wallet open after this change.

It isn't done for three reasons:
- Reusing a card carries per-open state into the next open: the intro animation, the selection and cursor, sticker players bound to the account, the collectibles stage and tip callbacks, and about 96 Loom state slots.
- No reset path is proven against the frame baseline.
- `WalletCard.swift` is changing in the wallet-open landing.

What would reopen it: after wallet-open lands, a pool of one card per account with a reset path, proved with the render baseline on a reopened card.

Found, not fixed: every card created and released leaves about 5.5 MiB more footprint (4 rounds: 131.1 → 136.6 → 142.1 → 147.6 MiB after release), the same with the cache off. Keeping one card alive would also stop that growth.

## Done: shared static styles, S1 (2026-11-28)

The Mac mini Codex experiment (`vmimpl` `4bec0cad64`, `TG_LOOM_STYLE_INTERN=1`) shared one appearance box for nodes whose props started with constant `tint`, `border*` or `shadow`, looked up in a 128-entry table on every instantiation. It cost peermedia2000 scroll +0.03 to +0.04 M instructions per screen. The landed form (performance page, "Shared static styles") is default on with no flag. Each repeated node keeps its whole leading constant prefix as one prebuilt `Style` on its prop plan, built the second time the node is instantiated. Later instances copy it instead of applying those props. There is no table lookup per instance, and nodes without a prefix skip one plan check.

Style fixture (`loom-bench --styles`), Release, 7 alternating pairs against the parent, 10 runtimes of 441 elements:

| Fixture | Instructions per runtime | Retained malloc, 10 live runtimes |
|---|---:|---:|
| Repeated palette (5 constant props, `rare` box) | 4.417 → 1.197 M (−72.8%) | 3,615 → 2,829 KiB (−21.8%); rare boxes 400 → 20 |
| One plain constant (`padding`) before an expression | 2.184 → 2.117 M (−3.0%) | +37.7 KiB (+1.2%) |
| Two plain constants | 2.500 → 2.128 M (−14.7%) | +39.2 KiB (+1.3%) |
| Unique colours, no prefix (expression first) | 5.032 → 5.062 M (+0.5%, pairs +0.3 to +0.9%) | +1.7 KiB (+0.04%) |

Engine scenes, Release `loom-bench` against the parent `2a19da62e7`, alternating pairs at one-minute load 15–65. Scroll: 9 pairs, 400 inputs of 37 pt, `LOOMBENCH_SETTLE=1 LOOMBENCH_PREFETCH_SLICE=10`, M instructions per screen; the A/A band is the largest paired difference in 7 same-binary pairs. Open and update: `--perf <scene> 10`, 7 pairs, M main-thread instructions per window; memory is the paired change in malloc bytes in use per open window.

| Scene | Scroll (A/A band) | Open | Update | Malloc per window |
|---|---:|---:|---:|---:|
| history1000 | 7.261 → 7.245, −0.17% (±0.041) | −0.12 (A/A ±0.39) | −0.04 | +4 KiB (range −15 to +19) |
| chatrows5000 | 21.165 → 21.100, −0.40% (±1.08, bimodal) | −2.9 (A/A ±10.5) | −0.07 | −22 KiB |
| members10k | 40.071 → 39.823, −0.61% (±0.056) | −0.32 (A/A ±0.24) | −0.19 | −10 KiB |
| peermedia2000 | 19.744 → 19.474, −1.36% (±0.032) | −0.68, every pair (A/A ±0.23) | −0.02 | −2 KiB |
| grid500 | 8.102 → 7.969, −1.52% (±0.029) | −0.09 (A/A ±0.59) | −0.02 | −7 KiB |

Every scroll pair of members10k, peermedia2000 and grid500 was faster. Peak footprint moved −0.26 to +0.43 MB against an A/A spread of ±1.2 MB. 24 windows opened and closed (`--perf <scene> 24`, 5 pairs): peermedia2000 open −0.69 M per window (−0.83%, every pair), malloc +5.2 KiB per window (+0.26%, every pair: the prebuilt styles of one runtime); members10k open −0.84 M (−0.86%), malloc −64 KiB per window (within its ±75 KiB spread). All views were released in both builds, and footprint and malloc after closing all 24 moved within their spread.

The plain-constant rows pay about 3.8 KiB per runtime for 10 prebuilt styles that share no box. The unique row has no prefix to share. Its +0.5% did not go away when the copy moved out of `evaluateProps` (+0.8% inline, +1.35% when the element was created from the prebuilt style), so it is treated as a code-layout cost of the larger `evaluateProps`.

Variants that lost: copying through `Element.updateStyle` cost more than applying one plain constant (+1–2%), and creating the element from the prebuilt style raised the no-prefix path by 1.35%. What would reopen the design: a screen where many sites run their prefix only twice (the prebuilt style then costs memory without saving work), or a cheaper no-prefix path in `evaluateProps`.

## One commit per scroll frame and a static layer tree (2026-11-28)

The baseline measured core-animation commits and raster uploads at about 60% of scroll time and engine work at about 15%. Scroll steps averaged about 1.3 commits each.

| Idea | Result | Status |
|---|---|---|
| 1 · Queue the bitmap deliveries (text, flattened rows, images, image-name invalidations) and the idle prefetch passes while a scroll frame clock runs, and apply them with the next scroll step in one transaction | Commits per wheel event: 2.1–2.2 → 1.0. Main instructions per screen 1–11% lower, process instructions 3–12% lower, footprint within noise (see performance.md) | Done |
| 1 · Release replaced row bitmaps after the commit on a `utility` queue | `CA::Transaction::commit` no longer frees them, and history1000 main instructions per screen fell another 3 points. At load 40–55 the utility queue starved: members10k peak footprint rose 8 MB and settled back 2.5 s later | Runs at `userInteractive` instead: footprint within noise over 5 alternating pairs |
| 1 · Open the run-loop's implicit transaction (`CATransaction.setValue(nil, forKey:)`) so every explicit transaction in a pass nests and commits once | Would merge commits without queueing anything. But `presentation()` then returns the previous commit for every change in the pass, so animations that start from presented values would start from the wrong place anywhere in the app | Not done. Only scroll frames nest, and only when they have queued work or move something |
| 1 · Join the run loop's implicit transaction from the scroll frame instead of committing it explicitly, so AppKit's display pass shares the commit | screen-lab `--wheel-scroll`: commits per frame unchanged (drawn history 1.23 / 1.86, members10k 1.07 / 1.83, chatlist5000 1.15 / 1.88, history1000 0.97 / 1.18 at 2400 / 16k pt/s). The leftover commits at 16k pt/s are separate wakeups from the hosts' own deliveries (avatars, media, native views), not the display pass. loom-bench's engine-only scenes commit exactly 1.00 times per event at the same speed | Reverted. Next step: route those host deliveries through `LoomFrameCommit` |
| 1 · Route host deliveries through `LoomFrameCommit`: `ImageLayer` and inline-emoji images that a host source hands over after `loadImage` returned apply in the next scroll frame, and `LoomView.performOnScrollFrame(_:)` queues other host layer changes | An in-process trace (swizzled `CATransaction` and `CALayer` setters, run-loop observer) found the extra commits in chatlist5000 and members10k were avatar deliveries from `ImageDecodeMainDelivery` turns, each setting `contents` in its own implicit transaction. screen-lab `--wheel-scroll` at 2400 / 16k pt/s: chatlist5000 1.14 → 0.94 / 1.87 → 0.95, members10k 1.05 → 0.92 / 1.85 → 0.93 commits per frame; main instructions per frame 0–4% lower; footprint within spread; settled and mid-fling frames match pixel for pixel | Done (see performance.md) |
| 1 · Draw live text (`LiveTextLayer`) inside the frame's transaction with `displayIfNeeded()`, so Core Animation has nothing to display during the commit | The drawn history's leftover 0.86 commits per frame at 16k pt/s are a retried `CA::Context::commit_transaction` inside the frame's one `CA::Transaction::commit`, only in frames that display live text during the commit. Drawing it in the frame moved the display out of the commit, but the retry stayed (1.86 → 1.77, one traced run). chatlist5000 displays live text during the commit too, without a retry | Reverted. The retry came from the bubble masks the same frames freed (next row) |
| 1 · Pool bubble masks: a recycled row hands its `LoomSlicedImageMask` to `Renderer.slicedMasks` (up to 64) instead of dropping it, and the next bubble mask comes from there | An lldb trace with watchpoints on the transaction's pending lists found every retry was `CA::Layer::destroy` → `add_deleted_id` from inside the commit, for masks whose last reference was the transaction's (119 of 119 freed layers at 16k pt/s). screen-lab `--wheel-scroll` at 2400 / 16k pt/s: drawn history 1.23 → 0.94 / 1.87 → 0.95 commits per frame, main instructions per frame −1% / −2%; other scenes unchanged; footprint within spread; settled and 17 of 20 mid-fling frames match pixel for pixel, the other 3 differ as much as two base runs | Done (see performance.md) |
| 1 · history1000: AppKit frees a hosted view's content layer inside the commit | Same retry, 0.2 commits per frame at 16k pt/s: legacy `TableRowView`s hosted in that history draw during the commit, and `NSViewBackingLayerContents` replaces and drops its `ContentLayer` there | Not done: the views are legacy rows. Drawing them before the commit would not help either, since the transaction still holds the last reference to the dropped layer |
| 1 · Run prefetch continuation passes in the same frame | Not needed: with one pass per frame, loom-bench idle passes per step fell 0.16–0.19 → 0.13–0.16, and steps took the list window more often (history1000: 99 → 134 of 400) | Not done |
| 2 · Static layer tree: attach rows ahead by velocity and batch detaches until the scroll ends | The tree already changes in only 3–15 of 325 display frames (0.02–0.05 layers attached, 0–0.02 detached per frame, loom-bench `--wheel`). With idea 1, the steps that change it fall from 45–74 to 35–62 of 400 at 37 pt per step. peermedia2000, a grid, is the busiest: 15% of steps. Velocity-ahead prefetch was rejected on `bb00c70ad6`, and `keepMargin` caps how far ahead layers can exist. A step costs 0.07–0.10 M instructions. The rest of the frame is prefetch, deliveries and the commit | Not done. Reopen if a scene shows tree changes in more than about 10% of frames |
## Rejected by measurement (2026-11-23)

| Idea | Result | What would reopen it |
|---|---|---|
| GPU text atlas (glyph atlas drawn by Metal) | No win over per-layer CPU raster plus Core Animation; more memory (branch `loom-gpu-prototype`) | A text-heavy scene where CA layer count, not raster, is the bottleneck |
| Metal-drawn list | No win; it loses native CA compositing and the responsive scrolling path (same branch) | Same as the atlas |
| IOSurface zero-copy raster | Text-size bitmaps cost 1.50x their logical bytes vs 1.24x with calloc (tiny ones 2.38x vs 1.30x), and allocation is 1.6–4.7x slower (16 KB page rounding) | Only for row-size bitmaps (1.04x), if they ever dominate memory |
| Compressing off-screen rows (drop bitmaps far behind the scroll direction) | Saves about 1.6 MB of about 85 MB dirty; main CPU per screen +11% (members), +10% (history) | Row bitmaps becoming a large share of memory |
| Row recycling (pooling realized row elements) | mainCPUPerScreen 1.12–1.53x worse; scroll instructions flat; memory mixed | A rebind that evaluates far less than a fresh build, plus no pooling of rows that get evicted at once |
| Off-main keyed list ops as the default for every screen | When a host really publishes off main, ops cost more main time than a full set (fixed since, see below). Behind `TG_LOOM_OFFMAIN_LIST_OPS=1` | The "first publish on main, later off main" host model plus cheaper op application (in progress) |

## Rejected: purgeable Loom bitmap caches (2026-11-25)

| Idea | Result | What would reopen it |
|---|---|---|
| Loom image caches (decoded images, flattened rows, text and vector rasters) demote unheld bitmaps of 8 KB+ to volatile `PurgeableImageStore` regions on a 2 s sweep; a hit pins, a purged entry re-renders (a473c6ff7b + 503f07f7a4, reverted) | 7 alternating Release pairs. CPU flat: history fixed main +0.001 M/frame [band 0.005], members10k 0.000 [0.002], chatlist10000 −0.001 [0.005]; chat open 241 vs 240 M instructions. Footprint not lower: chat open A/B ×6 then 8 s idle +0.5 MB (pair spread −8 to +14 MB). Even with every demoted region purged at once (`TG_LOOM_PURGE_ON_DEMOTE`) idle footprint moved only −0.3 MB. Footprint after idling equals footprint just after close in both builds, so these caches hold little memory once a chat closes. Forced purge while scrolling: no CPU change, dropped frames 2 vs 1 over 7 pairs (history) and 0 vs 0 (members10k) | A scene where `LoomCaches.imageBytes + textBytes` stays above ~10 MB after its screen closes |

## Rejected in the open and update review (2026-11-24)

| Idea | Result | What would reopen it |
|---|---|---|
| Review item 2 · implicit estimated offsets with block deltas | Three alternating Release pairs at `d19c9cc29b` measured the head-height edit at 0.489M → 0.547M instructions (+11.9%), history1000 scroll 6.06M → 6.92M instructions/screen (+14.2%), members10k scroll +3.4%. The isolated anchor test exceeded 90 s. | Keep random offsets cheap and avoid materializing the dense array through the accessor. Beat the existing vectorized suffix update and pass anchor tests. |
| Review item 9 · first-viewport-only realization with a seeded fixed height | Three alternating Release pairs at `d19c9cc29b` measured first-frame work at 27.316M → 29.517M instructions (+8.1%) despite 23 → 18 realized rows. Both reached 46 rows after idle. History1000 warm-open footprint rose 15.1%. | Reduce first-frame instructions and settled footprint while preserving top and bottom anchors. |

## Behind a flag, not the default

| Feature | Flag | Status |
|---|---|---|
| Lazy hosted glass | `TG_LOOM_LAZY_GLASS=1` | gifts500 memory 47→29 MB and frames 2x better, but scroll CPU +11–13%. Gift cards now use baked glass (`look: "baked"`), which beats both. Keep the flag for other glass-heavy screens; turn it on only once attach/park costs no more scroll CPU |
| Off-main keyed list ops | `TG_LOOM_OFFMAIN_LIST_OPS=1` | See above |

## Parked as within noise or unproven

| Idea | Numbers | Next step |
|---|---|---|
| `Span` / `MutableSpan` in element traversal and swipe simulation (the unsafe replacement) | whole-process instructions at load 30: members10k −0.2%, chatlist5000 −0.1%, gifts500 +0.8% | Being re-measured per phase with loom-bench; land if every phase is within ±1% |
| Flattening selectable text | Re-measured 2026-11-24 with real backing stores (3 alternating Release pairs): rows scroll instructions 183→133M (−28%) but memory 4.6→12.2 MB (+7.5 MB); bubbles scroll instructions 160→264M (+65%), memory 3.8→12.6 MB (+8.8 MB). The profile shows the bubble cost is real: `FlatLayer.display` on main rasterises the bubble background paths (`ripc_DrawPath`) on the CPU during the commit. The earlier "memory lower" result came from runs without real backing stores | Keep bubble backgrounds out of the flat store (leave them as composited layers), and make the flat backing store smaller or on-demand, then re-measure both fixtures |
| Theme switch: swap-remove theme binding slots, defer hidden-screen switches, defer off-screen recolor to scroll/idle prefetch (`058116077c`, worktree `tm-agy-bg2`, not on loom) | Release, 3 alternating runs at load 17–32 (component-lab `--theme-switch-side 2000`): flat sync 4.98→2.49 M instr, rich sync 9.26→4.45 M, hidden sync 24.4→0.02 M, slots 185→28 / 646→136, memoryKB 38416→38064, footprint −4%; but reveal of a hidden screen 1.54→24.1 M instr (the deferred work lands there), post-switch scroll flat 15.7→19.0 M / rich 20.8→26.2 M; text-scroll mainKInstrPerFrame 321→342 (+6.6%), memoryCreated +6.6%; fling mainKInstrPerFrame 337→364 (+7.9%) | Keep the tombstone pruning and hidden-screen coalescing, which are pure wins; make the deferred recolor cost no more than an eager one on reveal and scroll, and find the scroll-path cost of the `themeState` checks before re-measuring |
| Off-main lazy row preparation during idle prefetch (`fa8144720f`, on top of the theme commit) | Measured together with the theme commit: loom-bench chatrows5000 open 137.6→134.1 M instr, scroll/screen 19.96→19.42 M, update within 0.3%; but settle 0.59→3.56 M instr (settleMainCPU 0.145→0.466 ms); members10k within 1% except memory +2.7% | Measure alone on origin/loom; find why settle grows (adopting prepared rows may trigger an extra render pass) |
| "First publish visible-only on main, later off main" | first open +1–1.5M instructions on history, first-open memory up, members update +0.5% | Gate all new bookkeeping to slots that have an off-main publisher; convert the members host; measure with `LISTBENCH_PREPARE=1 members10k` |

## Done in review item 4 (2026-11-24)

Moved eager repeats into lazy lists across 19 screens. Loom now warns when a dynamic repeat has no static bound and builds all rows eagerly. The warning uses the rendered parent and points to the repeat in its source document, including imported components.

In the reviewed Release Settings Search fixture with 2,000 results, warm open fell from 281.013 to 31.260 M instructions and paired warm footprint fell 19.5 MiB. Warm settling added 0.136 M instructions, which the owner accepted. Scroll instructions fell from 96.743 to 7.727 M per screen. The first viewport and the viewport at offset 400 matched the eager version pixel for pixel.

One fresh gate run against `c2e1174cc8` used seven alternating A/B rounds per phase, each with a second baseline run. At one-minute load 17.86–33.55, warm open fell from 291.462 to 31.238 M instructions, paired warm footprint fell 19.0 MiB, and warm settling added 0.129 M instructions. Scroll fell from 96.213 to 7.623 M instructions per screen.

## Found by review, not done yet

From the open and update review (Codex Astra, 2026-11-24). Items 2 and 9 were rejected by measurement.
- 6: Sticky/section lists re-evaluate the header predicate for every row on a structural op. Partly done (2026-11-25): a whole-list replacement whose rows outside the edit span changed now patches the span and re-evaluates only the changed rows (peermedia2000 update op 16.7 → 10.7 M instructions). Still open: keyed ops on an index-reading predicate, and tracking the predicate's real dependencies.
- 7: A full set followed by keyed ops before the flush copies the array and scans for keys repeatedly. Take ownership and keep one key index.
- 8: Move-heavy diffs plan in quadratic time. Use an order-statistics index or a bulk permutation.

From the large-list scroll review (Codex Astra, 2026-11-24):
1. Cold rows block the scroll callback: realize, evaluate, layout from the root, up to six anchor rounds, synchronous raster. Prepare immutable row snapshots ahead of time, with async layout and apply on main, as Telegram iOS does.
2. Prefetch budgets rows, not elapsed time. History keeps a 1-viewport window with a 240 pt margin. Size the window by velocity × p95 preparation time.
3. Rich-text warming misses message-specific runs and widths; spoilers and selections draw synchronously. Shape each message's runs at its real width, and cache base ink apart from overlays.
4. One interactive child disables flattening for the whole row. Reuse bubble shells by template and flatten static regions around live children.
5. History rebuilds the full list on paging. Feed keyed ops from the history transition into `applyListOps`.
6. Height corrections scale with history length. Cache measurements by message revision and width, and batch corrections against one anchor.
7. Media decode has no viewport priority, and main drains all deliveries in one transaction. Use bounded workers, promote visible thumbnails and coalesce deliveries.
8. Every scroll offset does per-slot bookkeeping. Reconcile controls and playback only on row-boundary crossings.
9. In-flight bitmaps escape cache budgets after a fling reversal. Cap queued pixel bytes, deduplicate jobs and cancel them before raster.

Architecture ideas for a Loom-drawn chat history:
- Display-ready message snapshots holding height, paint commands or pixels, and hit regions, keyed by revision, neighbours, width, scale and theme.
- Static bubble tiles with live overlays for selection, spoilers, playback and animated reactions. Tall messages are tiled.
- A paged height index with per-page prefix sums and a stable message-ID anchor.

## Done in the open and update review (2026-11-24)

Review item 5 caches eligible `filter` and `sortBy` projections for keyed list edits. It reevaluates inserted and updated rows, keeps source order for sort ties, and falls back to full evaluation for unsupported expressions or full input changes.

Release probe with 10,000 rows and 30 warm keyed patches per run. Seven alternating A/B rounds against `c2e1174cc8`, each with a second baseline run for the A/A band. The one-minute load was 106.77. The owner accepted increases of up to about 64 KiB for this item.

| Projection | Median M instructions/update | Instruction A/A band (M) | Paired warm footprint | Paired footprint after 30 updates |
|---|---:|---:|---:|---:|
| `filter` | 20.923 → 0.897 (−95.7%) | 0.036 | +48 KiB | −208 KiB |
| `sortBy` | 11.700 → 1.849 (−84.2%) | 0.042 | +32 KiB | −1,680 KiB |

## Prepared snapshots in the large-list hosts (2026-11-24)

Release ScreenLab at 120 Hz, seven alternating pairs per scene against `bb962f41cd`. Drops are totals. Work, instructions and footprint are medians. The largest observed one-minute load was 14.38. Prepared rows remain opt-in with `TG_LOOM_PREPARED_ROWS=1`.

| Scene | Fling drops | p95 work (ms) | Main M instructions/frame | Scrolled delta / peak (MiB) | Missed criteria |
|---|---:|---:|---:|---:|---|
| Drawn chat history 10k | 7 → 8 | 0.716 → 0.713 | 0.9237 → 0.9242 | 167.19 / 194.34 → 167.19 / 194.92 | Drops and peak footprint |
| Chat list 10k | 1 → 0 | 1.080 → 0.314 | 0.5121 → 0.5268 | 87.06 / 132.09 → 87.61 / 132.03 | Main instructions and scrolled footprint |
| Members 10k | 7 → 8 | 0.365 → 0.367 | 0.3128 → 0.3139 | 25.17 / 51.75 → 24.91 / 51.27 | Drops, p95 work and scroll callback instructions |
| Gifts 500 | 1 → 9 | 0.510 → 0.547 | 0.5978 → 0.6030 | 10.20 / 40.30 → 10.31 / 40.02 | Drops, p95 work, main instructions and scrolled footprint |

Median snapshot adoptions across the fixed-step runs were 137 for history, 44 for chat list, 62 for members and 25 for gifts. History’s scroll callback fell from 0.646M to 0.629M instructions per frame. Total main-thread instructions stayed within the A/A band. A height cache keyed by revision and width has yet to pass this gate.

## Large-list scroll patches not landed (2026-11-24)

Codex patches in `agent-scratch/codex/loom-scroll-review/`, measured against `origin/loom` 12ad4eb502 with Release loom-bench, 3 alternating runs (load 13–37), median instructions (M) and memory.

| Patch | Result | What would reopen it |
|---|---|---|
| 02 budget scroll prefetch | chatrows5000 scroll −4.5%, but settle instructions +123% (chatrows5000), +93% (grid500), +172% (members10k); listbench memory +6–23% | Keep the time-budgeted settle off non-history lists, then re-measure |
| 03 rich text at measured width | richhistory1000 −55% per screen, open −31%, update −9%; but richhistory listbench memory +77–102% (4.3→7.6 MB open, 6.7→13.6 MB end) and chatrows5000 scroll +3.7% | Bound the prepared-text cache so memory stays at base |
| 05 history transitions as keyed edits | Not measured: needs screen-lab chathistoryupdate/history1000 and the ChatLoomHistory lab (anchors, paging, jumps) | Run those, then land |
| 09 bound speculative raster | scroll +3.2% (chatrows5000), listbench per screen +5–7%, settle +22–33%, after +14–33% | Cheaper queue bookkeeping on the no-contention path |

## Prepared rows, adaptive prefetch and paged offsets on `bb00c70ad6`

Seven alternating Release pairs for `loom-bench history1000` and the standalone 10k offset trace, with 1-minute load below 15. The chat-history engine fixture uses plain Loom rows. The drawn history host acquires text and image resources on main and uses legacy rows for replies, media and reactions.

| Experiment | Result | What would reopen it |
|---|---|---|
| Adopt off-main row trees with measured geometry and shaped text | Waking prefetch on completion raised settle from 0.107M to 1.466M instructions. Adopting on the next existing pass reduced scroll from 5.575M to 4.636M instructions/screen, a 0.940M paired improvement against a 0.661M band. Settle stayed within its band (0.103M → 0.069M), and median footprint was 1,152 → 976 KiB. | Prepare drawn history resources before the scroll callback and measure the real screens. |
| Shift the prefetch window by velocity × p95 preparation latency, with separate time slices | On top of adoption on the next existing pass, fixed-step scroll rose from 4.754M to 6.339M instructions/screen. The paired increase of 1.964M exceeded the 1.517M A/A band. With paced 120 Hz input, instructions/frame stayed within noise and total fling drops were 3 → 7 across seven runs. | Reduce the cost of changing the prefetch window and measure with display-ready chat snapshots. |
| Page bases and local prefix offsets in the same allocation | The faster lookup variant took 217.3 → 220.5 instructions/iteration with reads only and 526.1 → 300.6 with a correction every 32 iterations. The read regression exceeded the 0.91-instruction A/A band. | Exercise the index through list layout, sticky lookups and keyed edits with the E-138 tests and a screen-level memory gate. |

## Astra’s screen-opening proposals (2026-11-24)

Astra’s report used `190735ebc38d`. The implementation worktree started at `0a81e89d19`. Pilot results and baseline timings below come from the report unless a later comparison is identified. Each candidate needs seven alternating optimized A/B pairs and a seven-round same-binary A/A baseline for the same route. Gate on main-thread instructions and physical footprint using the largest absolute paired A/A difference. Keep all loads and report wall time and p95 as supporting data.

| Proposal | Evidence and disposition | What would reopen it |
|---|---|---|
| 1 · Prioritize one history preload slot | Rejected the tested scheduler revision. With six median requests before the click on both sides, the intended peer remained second in the median request order. The 100 ms miss opened in 105.38 → 105.19 ms. Paired main instructions changed −0.247 M against 2.658 M, and paired peak rose 0.391 MiB against 0.953 MiB. Median total history requests increased 8 → 9. The first pilot’s artificial head start had improved 122.5 → 64.0 ms while adding 0.2 MiB at open and after close. | Establish a useful hit using the hover, keyboard or unread destination, then measure wrong guesses, cancellations and request count. |
| 2 · Paint Profile and Settings before optional data | Settings landed in `a52d3999b9`. Offline readiness went from 0/3 within 2 s to 3/3 in 8.2–51.8 ms. Two early Profile revisions exceeded the 0.234 MiB cold peak band with +0.250 and +0.313 MiB. The deferred Profile revision passed: ordinary cold/warm main instructions fell 498.62 → 455.49 M and 155.58 → 137.13 M. Paired ordinary cold peak changed −0.094 MiB against a 0.375 MiB band. With media tabs held 250 ms, Profile painted in 94.90/34.44 ms cold/warm, from 361.92/289.95 ms. Direct Files cold footprint changed by a paired +0.094 MiB against its 0.469 MiB band. | Keep the ordinary, held-tabs and direct Files routes in the gate when changing open order. |
| 3 · Anchor unread and restored openings | The final revision passed all eight route and renderer comparisons against the Settings HEAD. Native and drawn unread, topic and broadcast geometry passed 210/210 candidate opens. The restored-position checks passed 30 opens and reopens, 30 resizes, 30 chrome changes and 180 intermediate samples. On drawn topics, bounded off-main preparation brought paired warm instructions down 8.891 M and peak rose 0.578 MiB against a 0.844 MiB band. The prior resize and in-merge revisions had raised warm instructions 4.558 M and 4.238 M against a 2.950 M band on that route. | Preserve the anchor through the first merge, remainder and layout changes, including the native fallback and larger or formatted histories. |
| 4 · Start authorized history earlier | The earlier location publication and unused peer-data gate removal passed cached and injected 100 ms history-miss comparisons. On the delayed route, paired cold/warm instruction changes were +2.572/−0.027 M against bands of 29.357/19.728 M. Paired peak footprint was +0.031 MiB against 1.312 MiB. Both renderers kept all seven permitted messages in the ordinary floor fixture, suppressed the older focus target and matched the baseline behavior in restricted topics. | Repeat with a delayed peer-data emission and exercise stored drafts and cancellation in the same fixture. |
| 5 · Shape the opening viewport off main | The earlier unbounded exact-width cache reduced open instructions 31% and grew footprint 77–102%. The bounded plain-text revision passed. Cold/warm main instructions fell 1,524.345 → 1,430.872 M and 253.455 → 249.951 M. Paired footprint fell 0.250/0.375 MiB at open and 0.344/0.344 MiB after close. Paired peak changed +0.469 MiB against a 1.078 MiB band. | Keep the row, per-message byte and total-byte limits. Measure links, selection and first-wheel behavior before expanding eligibility. |
| 6 · Own the Stories session and prioritize the selected decode | Rejected the local photo revision. The correct image appeared on 21/21 candidate opens and 0/21 baseline opens. Cold/warm poster readiness was about 69/12 ms on the candidate, versus the 1 s baseline timeout. Paired cold/warm mount instructions rose 161.05/18.26 M against 22.89/0.21 M. Paired cold/warm peak footprint rose 8.44/9.49 MiB against 1.28/1.28 MiB, and after-close footprint rose 7.83/8.37 MiB against 0.63/0.66 MiB. Direct closes released the controller, while the pause and next checks remained unresolved. | Recheck the working viewer’s retained assets and decode contention, including animated close and selected Gallery photos. |
| 7 · Update member, gift and Stars records incrementally | Member updates, pinned gifts and offline Stars mounts passed. The displayed presence update passed 21/21 candidate opens at each size. Cold update instructions fell 5.882 → 3.604 M at 40 members and 18.035 → 6.569 M at 200. The 500-gift warm pin update fell 127.530 → 125.259 M instructions and paired warm peak fell 1.883 MiB. Offline Stars cold/warm mount instructions changed +0.224/+0.152 M against 3.188/0.544 M bands. Paired Stars peak fell 0.609/0.594 MiB. | Verify live balance and transaction changes with a funded account before changing the Stars invalidation rules. |
| 8 · Hand off the discussion preload | The shared initial view passed 21/21 resolved opens with the expected messages. The first revision still pushed after Back during a 200 ms metadata wait. The revision that disposes the request when the source leaves the stack suppressed that push and showed no messages for a deleted root. Paired cold/warm instructions changed +1.959/+1.025 M against 28.369/13.195 M bands. Open footprint fell 0.219/0.148 MiB, and peak fell 0.109 MiB on both. | Extend the probe to linked-group membership changes and compare unread badges and hole fetches in an unresolved discussion. |
| 9 · Publish the selected folder/search generation first | Folder switching and actionable local search both passed 21/21 candidate checks. A folder with a pinned archived peer also passed 21/21 switches and returns. Paired folder cold/warm instructions changed −0.770/−0.464 M and warm open footprint rose 0.070 MiB against 0.102 MiB. Paired local search cold/warm instructions changed +0.040/−0.124 M. Cold/warm open footprint fell 0.062/0.102 MiB and peak rose 0.500/0.555 MiB against 0.937/0.969 MiB. | Extend the generation checks to shared-folder updates and live remote search. |
| 10 · Create optional composer models on demand | The drawn opening gate passed. Paired cold/warm main instructions fell 12.709/1.120 M. Paired footprint fell 0.375/0.242 MiB at open and 0.344/0.242 MiB after close. Peak changed +0.187 MiB against a 1.453 MiB band. All five first-use checks started with the optional models absent and created them when the attachment UI was requested with bot-menu and send-as state. A marked Japanese text composition retained focus and both marked characters on all five candidate opens. | Exercise the bot menu and send-as buttons separately, along with read-only routes, when changing the creation triggers. |

## Accepted costs (owner decision, 2026-11-24)

| Change | Cost | Why it stays |
|---|---|---|
| Live chat-list swipe (a43593a57e) | chatlist5000 fixed-step scroll +0.0037 M instructions per frame (+0.9%, band ±0.0017); about 1 µs per frame | Each row needs its own layer before the swipe starts, or the swipe begins with a jump and three ChatListScrollOverlapTests fail. Creating the layer lazily measured worse (+0.0037 scroll, +0.30 update). Closing the swipe only when open, dropping the shouldScroll check and dropping the autoreleasepool each measured within noise. The owner accepted the cost for the live swipe. |
