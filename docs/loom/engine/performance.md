# Performance

> Mirrored to the engine repo as [docs/performance.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/performance.md). Edit it there first, then copy the change here.

The notes on the update path, document preparation and lazy layout below were written for the Swift runtime. The runtime is now in Rust (`rust/runtime` in the engine), so the Swift type names in them are not in the sources.

- **Fine-grained reactivity.** Each expression records the state slots it reads. A change re-evaluates only the dependent properties, and the property-value cache drops changes that produce the same value. Paint-only changes skip layout.
- **Update path (E-093).** An update repaints only what changed:
  - `opacity` changes mark `Dirty.opacity` and `scale`/`rotation`/`offsetX`/`offsetY` changes mark `Dirty.transform`. The renderer then sets only that layer property (`paintMotion`) instead of the full `paint` (background, border, shadow, gradient, path, mask, box, configure, shader). Layers with a shader or a surface, and layer classes other than plain, image and text, still take the full paint.
  - A layer element whose frame moved gets `Dirty.moved` from `LayoutEngine.place`; it is repositioned, not repainted. A layerless container passes a reposition (`shallow` forcing) to its children only when it moved itself, so a change inside a stack no longer repaints or revisits the stack's untouched siblings. A hard force (first render, a recycled layer, a host change) still repaints.
  - Inherited font and colour changes re-mark the text descendants only when a font or `foreground` value of the container actually changed.
  - A text element remembers the style stamp its layout was validated at (`Element.styleStamp`, bumped by every `mark`, and `textStamp`). Measuring an unchanged text again skips building and hashing its `TextKey`; a changed text builds the key once per measure, not once for the estimate and again for the box.
  - Animated property changes read the old value with `value(forKey:)` (no key path parsing).
  - Relayout boundaries (E-117): a changed element inside a VStack row stops invalidating at the row when the VStack is laid out and no baseline-aligned HStack reads through the row. Layout re-measures the row under its old proposal first; when its size is the same it is re-placed in its old frame and its 1000 siblings are not visited, otherwise its ancestors are invalidated as before. A text without height, maxHeight, box or counter reuses its size for any proposed height of the same width, so an HStack's place pass does not measure its texts again. A text inside such a row's HStack is its own boundary when its cached size is its natural one: if the new text has the same size only the text is re-placed (a ticking `"\(n) s"` in 1000 rows no longer re-lays any row); if not, the HStack is re-measured under its old proposal and that text skips the text boundary for its next 3 marks. An element with a finite fixed width or height (no margin or percent box) reuses its size for any proposal that differs only in that dimension, so a ZStack's children (a progress bar's `Rectangle().frame(height: 3)`) are not measured again between the ZStack's measure and place passes. A ZStack whose children are all intrinsic (fixed width and height, texts without width, height, max sizes, box or counter, images, toggles, spinners and progress rings, or such ZStacks) answers any proposal at least as wide as its natural (infinite-width) measurement with that measurement, so an HStack's probes and place pass do not measure it again. A text in a ZStack that sits in such an HStack row is its own boundary on the same terms as a text directly in the HStack: an avatar badge that ticks without changing size re-places only the badge text (CoreBench `hot` badge, 1000 rows: 12.1M -> 4.0M instructions per frame).
  - Hot numeric expressions (`(phase + i) % 3 == 0 ? 1 : 0.4`) run over a flat array of plain nodes without boxing values (FastTree scalar path), with the interpreter's results and step counts; the scalar part is a flat register program (one loop, no recursion). The update path walks a per-node list of the expression and binding props only, and operand or single-binary expressions are read in place from the expression table. The update walk and the stack and overlay loops visit children without retaining them (`Element.withEach`) and skip the children loop of leaves.
  - Row locals (E-117): each `for` row and each `let` owns one `LocalScope`, a reference-counted buffer holding the outer locals, the item and index (or the bound values). Every element under it references that same scope (`Element.scope`, a `let`), so a changed item is written once into the row's scope instead of into every element of the row, a keyed reconcile compares and updates rows in place without building a locals array per row, and the evaluator reads locals through a pointer instead of retaining an array per evaluation. A scope changes size only while a `let` evaluates its values one by one; nested scopes copy their outer prefix when the outer row changes.
- **Short-circuit operators (2026-12-16).** `a && b`, `a || b` and `a ?? b` skip the right side once the left side decides the result (falsy, truthy, not nil) in the VM, FastTree (tree walk and scalar `decide` op) and kernels (lowered like a ternary). The compiler emits `shortCircuit(op, end)` (format 10) only when the right side does more than read one value; a constant, slot, local, field of either, or empty list or record keeps the eager `binary` op, its bytes and its fast paths. Static dependencies still include the right side. Release `loom-bench --doc-update` (5 alternating runs, main-thread instructions, median): `chatlist.list` with 400 chats, where `filling && i >= 0 && i < 12 && !topicRows()` scanned every row for every row, opens in 150.8 → 77.6 M (30.1 → 22.0 ms), takes a selection change in 36.4 → 16.9 M (7.0 → 3.9 ms) and a changed row in 115.4 → 4.7 M (16.0 → 1.4 ms); `settings.root`, `chat.header.stack`, `chat.input` and `chatlist.search` open and update within ±2%. Every bundled screen's `loom test` and `loom shot` (day and night) match the previous engine byte for byte.
- **Selector index (O(1) selection).** An expression like `selected == i` is indexed by the row's value. Changing `selected` touches two rows, not every row.
- **Shared static styles (S1).** A node's leading constant modifiers (`Rect().fill(.surface).frame(width: 40, height: 40).cornerRadius(20)`, a stack's `spacing` and `padding`) are applied once into a `Style` kept on the node's prop plan, the second time that node is instantiated. Every later element of the node starts as a copy of it and applies only the props after the prefix, in source order. The copies share its rare and nested copy-on-write boxes; a write to one element copies the box first, so siblings and the shared style never change. The prefix stops at the first expression, binding or action and at `loadMore`, `tooltip`, `binding` and `svg`, so a constant after a dynamic modifier still runs in its place. The shared style holds colour tokens, not resolved colours, so a theme switch recolours it like any other style. A node instantiated once never builds one, and a node whose first prop is dynamic has none. `LoomRuntime(…, sharesStaticStyles: false)` (internal, for tests) turns it off. Release `loom-bench`: scroll −0.61% (members10k), −1.36% (peermedia2000) and −1.52% (grid500) instructions per screen, peermedia2000 open −0.8%; `--styles` (40 rows × 10 bordered rects) opens with 73% fewer instructions and 22% fewer retained malloc bytes. Numbers and the variants that lost are in the optimization backlog (S1).
- **Historical Swift document preparation (2026-12-15).** Work that depends only on a document is done once per document, not once per view (`LoomDocumentCache`, `LoomCore/DocumentCache.swift`):
  - A runtime takes its node scan (pagers, focus, load-more, geometry bindings, paging and scroll opt-outs, drag thresholds, tab opt-outs, adjustables: the flags its init used to collect by walking every prop of every node) and the compiled kernels of its expressions from the cache.
  - Under app trust a later view of the same document adopts a cached kernel at that expression's first evaluation instead of interpreting it 16 times and compiling it again. Untrusted and user runtimes keep the interpreter's warm-up and its step metering and only skip the compile when they reach it. A failed compile is cached too, so later views skip the attempt.
  - Each view runs its own copy of a kernel: `Kernel.instance()` shares the immutable code, constants and operands and gives the copy its own registers, counters, scratch and deopt state, so a kernel that deopts in one view falls back there only. The cache keeps a register-free template.
  - The key is the decoded document (its `LoomDocumentFacts` box). Copies of a `Document` share an entry; a document whose nodes, root or expressions change gets a new one, so a live reload or a new decode never reuses the old kernels. An entry whose document nobody holds any more is dropped when the next document is added. `LoomScreenSource` keeps decoded screens (24 documents, 8 MB) and `WalletCardView.document` is static, so reopening a screen or making another card hits.
  - Nothing cached depends on trust, libraries or theme. Library resolution, FastTrees, prop plans, static styles, fused expressions, in-place and loop kernels stay per runtime: with the cache on they are about 1% of a wallet card view's samples, and loop kernels depend on runtime values.
  - Bounded: at most 32 documents and 4 MB, counted from the capacities of the kernels' arrays plus 256 bytes per document, least recently used first; `LoomCaches.purge()` (memory pressure) empties it. `LoomDocumentCache.statistics` reports documents, kernels, bytes, hits, misses and evictions; `isEnabled`, `documentLimit` and `byteLimit` are settable.
  - The lock is an `NSLock` around one dictionary; a compile runs outside it and the first published result wins.
  - Release `loom-bench --doc-open` (6 views of each document, one per window, 5 alternating runs with `LOOMBENCH_DOCSHARE=0` and `1` on one binary), main-thread instructions per view, median of the later views: `wallet.card` 238.9 → 127.5 M (−47%; 27.2 → 20.9 ms), `chat.input` 1.733 → 1.554 M (−10%), `chat.header.stack` 0.854 → 0.777 M (−9%), `chat.input.sendcluster` −1.7%; `chat.input.glass`, `.iconbutton`, `.fieldbuttons`, `.accessory` and `share.modal` (13.55 M per reopen) within ±0.5%. The first view of each document is unchanged (±1.3%). The card's two kernels are 395 KB by the estimate; purging the cache with no view left frees 392 to 492 KB of malloc (5 runs).
  - Wallet open (the `wallet-open` branch's `WalletHomeOpenBenchTests`, Release, 5 alternating runs with the cache off and on): warm open 403.8 → 297.6 M main-thread instructions, 49.0 → 41.7 ms main thread; the first open, which builds the first card, is unchanged (695 → 692 M).
- **Compact decoded documents.** Every bundled screen is decoded at runtime (`LoomScreenSource` caches), so the decoded `Document` is kept small:
  - `Node.children` is a `NodeChildren` collection: a run of consecutive child indices (81% of containers in the bundled screens, 73% have one child) is stored as its first index and count, anything else as an array, so most containers allocate nothing for their children. It is a `RandomAccessCollection`, `MutableCollection` and `RangeReplaceableCollection` that compares and hashes by its elements; `.array` gives an `[Int32]`.
  - `Node` (24 bytes, was 32), `Prop` (24, was 32) and `Expr` (64, was 112) put their one-byte fields last. An `Expr` keeps `wholeDeps` and `fieldDeps` in one box only when they differ from `deps` (23% of expressions), and its binary fast path in an indirect case.
  - Identical encoded property lists decode to one shared array in every document, not only from 1024 nodes up, through a table keyed by the encoded bytes with at most 16 probes per list. String tables that are plain ASCII skip the UTF-8 re-validation.
  - Release, `malloc` bytes retained per decoded copy (20 copies each): all 568 bundled screens 26.50 → 21.10 MB (−20.4%) and 336.6 → 316.6 M decode instructions (−5.9%); `peer.info.page` 585 → 461 KB, decode 9.87 → 7.80 M instructions; `chat.history.list.drawn` 977 → 750 KB, 15.43 → 11.84 M; the 44 settings screens 1.85 → 1.47 MB. `loom-bench` (7 alternating pairs) moved by no more than its noise: open −0.6…+0.3%, update −0.1…+0.1%, `--scroll` −0.1…+0.1% main-thread instructions on history1000, chatrows5000, members10k, peermedia2000 and grid500.
- **Lazy lists.** A `List` instantiates rows only near the viewport. Row heights come from the first measured row and are corrected as rows realise. Far rows are released.
  - A realised row whose height differs from its estimate updates its height and recomputes the offsets from that row on: one float pass, never a walk over every row (`LayoutEngine.listWalks` counts the full walks).
  - An update that edits the list (insert, delete, move, change) costs the size of the edit, not of the list: the old and new items are compared from both ends, only the edited range is keyed, and offsets after it shift with one vectorised add. The first measured row sets the height estimate and refills every offset with vDSP, without a walk.
  - When rows above the visible top get their real height, the scroll offset moves by the same amount, so visible rows never jump. This happens after a jump, a scroll-to-row, or when scrolling up into unmeasured rows. Native scroll hosts get the corrected offset.
- **Scroll events cost what enters or leaves the viewport (E-092).** A scroll event never walks every realised row (up to nine viewports of them):
  - stale rows are found from the realised index span (`Element.realizedSpan`, kept by realize and unrealize) and the keep window, not by scanning the rows;
  - layout of a lazy list measures and places only rows whose subtree changed (new rows, edited rows) plus the rows after a reflow; untouched rows keep their frames (`ScrollState.rowsPlaced`, reset by any outside write to the rows, offsets or heights);
  - realising a row adds its dependencies to its ancestors instead of recomputing the list's from every row;
  - the render walk of a scrolled list visits rows that changed, rows leaving the keep range and rows entering the create range, not the whole create range again;
  - containers between the root and the scrolled view are walked without forcing their children, so the scroll view is not repainted on every event.

  component-lab `sticky sweep-plain` / `sweep` (400 steps of 9 pt, main-thread counters): Debug 0.51-0.54x TableView's instructions and 0.60-0.69x its cycles (before: 0.96-1.03x and 0.77-1.07x); Release 0.18x instructions, 0.25-0.34x cycles (before 0.24-0.25x, 0.35-0.39x).
- **Rows kept around the viewport.**
  - Rows are realised up to `lazyMargin` ahead of the viewport, 0.5 viewports by default. A screen sets it with `meta lazyMargin = <viewports>`, a host with `LoomView.lazyMargin`. `meta lazyGridMargin = <viewports>` sets a separate distance for `LazyGrid`.
  - Rows beyond `lazyKeep` are released: 4 viewports by default, 1.5 in a grid.
  - Text is rasterised in batches on a background queue.
  - Equal strings share one bitmap.
- **One Core Animation commit per scroll frame (`LoomFrameCommit`).**
  - Every top-level `CATransaction.begin`/`commit` on the main thread is a separate commit to the render server. Only transactions nested in an open one share its commit. Before this change, a wheel event committed 2.1–2.2 times: once for the scroll step, once for the scroll indicator flash (an implicit transaction after the step's explicit one), once for each background text, flattened-row or image delivery, and once for each idle prefetch render.
  - While a view's scroll frame clock runs (display link with a fast subscriber), bitmap deliveries are queued. This covers `FlatRasterizer`, `TextRasterizer`, `LoomImagePipeline` and `LoomImageNames.invalidate`. The next frame applies them before its scroll step, in one transaction:
    - the wheel handler for gesture events that are not coalesced (the lift, edge steps);
    - the frame-clock tick for coalesced steady events and springs;
    - `applyScroll` for other scrolls, but never inside `update()`.
  - A tick with nothing to move drains the queue only when no wheel event has scrolled since the previous tick, because wheel events arrive between ticks and carry the queue. A bitmap that lands mid-frame shows one frame later.
  - With no scroll clock running, deliveries apply at once in their own transaction, as before. Nothing new wakes the main thread.
  - Host deliveries join the same frame. A host image source (`LoomPeerAvatars`, `ChatLoomBubbleImages`, any `LoomImageSource`) that hands an `ImageLayer` or an inline emoji its image after `loadImage` has returned (from `deliverOnMainQueue`, `ImageDecodeMainDelivery` or any other main-thread hop) is applied by the next scroll frame while a scroll clock runs. An image handed over inside `loadImage` (a cached one) still applies at once, and a queued image is dropped if the layer has been given another image since. Host code that removes layers while a list scrolls should pool them.
  - Inside a frame, `presentation()` reports the state of the previous commit for layers the frame has already changed. The queued work only swaps contents and builds rows ahead.
  - Row bitmaps (`FlatLayer` contents) replaced or dropped during scroll frames are held until the next frame. They are then released on a `userInteractive` queue, so `CA::Transaction::commit` no longer frees them (`release_objects` → `image_finalize` → `mach_vm_deallocate`).
  - A layer dropped during a frame must not be freed by the frame's commit. Core Animation retains every layer a transaction changes until its commit ends. When that retain is the last reference, `CA::Transaction::commit` destroys the layer after `CA::Context::commit_transaction` has run, which queues the layer's deletion for the render server (`CA::Layer::destroy` → `CA::Transaction::add_deleted_id`), and Core Animation then runs `commit_transaction` a second time to send it: two commits in one frame. A recycled row therefore hands its bubble mask (`LoomSlicedImageMask`) to the renderer's spare masks (`Renderer.slicedMasks`, up to 64) instead of dropping it, and the next bubble that needs a mask takes it from there. Engine code that removes layers while a list scrolls pools them or keeps them alive past the commit.
  - loom-bench `--wheel` (on-screen window, real display link, 120 Hz trackpad events, Release, 3 alternating runs):
    - commits per wheel event: 2.12–2.20 → 1.00–1.03 for steady 2400 pt/s and for 16k pt/s flings, and 1.83–1.86 → 0.91–0.93 for 2400 pt/s momentum;
    - main-thread instructions per screen: 1–11% lower;
    - whole-process instructions: 3–12% lower;
    - footprint within noise; idle wakeups unchanged, at 2–3/s, with no idle commits.
  - screen-lab `--wheel-scroll` with the real hosts (on screen, real backing stores, 120 Hz steady wheel events, 3 alternating runs; `LB_WHEEL_DIRECTION=-1` for the bottom-anchored histories):

    | Scene | Commits per display frame, 2400 / 16k pt/s | Main M instructions per frame, 2400 / 16k pt/s |
    |---|---|---|
    | chathistoryscroll10000drawn | 2.00 → 1.23 / 3.92 → 1.87 | 1.34 → 1.29 / 6.67 → 6.49 |
    | history1000 | 2.51 → 0.97 / 2.65 → 1.20 | 1.88 → 1.72 / 2.52 → 2.55 (within the base spread, 2.44–2.86) |
    | chatlist5000 | 2.15 → 1.15 / 3.70 → 1.88 | 0.97 → 0.90 / 3.93 → 3.79 |
    | members10k | 2.15 → 1.07 / 3.61 → 1.85 | 0.65 → 0.58 / 1.87 → 1.70 |

    After this change, the commits left at 16k pt/s came from host image deliveries and from Core Animation itself. A host image (avatars in chatlist5000 and members10k) arrived through its own run-loop wakeup (`ImageDecodeMainDelivery`) and set `ImageLayer.contents` in an implicit transaction, which committed apart from the frame. Routing those deliveries through the frame ("Host deliveries join the same frame" above) brought both lists to one commit per frame. screen-lab `--wheel-scroll`, Release, 3 alternating runs at load 20–25 against the landed `f842f459ef`:

    | Scene | Commits per display frame, 2400 / 16k pt/s | Main M instructions per frame, 2400 / 16k pt/s |
    |---|---|---|
    | chatlist5000 | 1.14 → 0.94 / 1.87 → 0.95 | 0.91 → 0.89 / 3.75 → 3.70 |
    | members10k | 1.05 → 0.92 / 1.85 → 0.93 | 0.56 → 0.56 / 1.66 → 1.60 |
    | chathistoryscroll10000drawn | 1.23 → 1.23 / 1.87 → 1.86 | 1.29 → 1.28 / 6.49 → 6.42 |
    | history1000 | 0.98 → 0.98 / 1.19 → 1.20 | 1.74 → 1.74 / 2.55 → 2.55 |

    Peak and settled footprint stayed within each scene's run-to-run spread, and the frame clock stopped after every run. `--fixed-scroll` with `LISTBENCH_FRAMES=1` and `LISTBENCH_SHOTS`, 20 frames per scene: members10k and chatlist5000 match the base pixel for pixel; the drawn history differs in the same 3 mid-fling frames, by the same 82–169 pixels, as two base runs do.

    The drawn history's second commit was a layer freed by the commit. Inside the frame's one `CA::Transaction::commit`, Core Animation runs `CA::Context::commit_transaction` again when the first pass leaves new work behind. An lldb trace with watchpoints on the transaction's pending lists, armed after the first `commit_transaction`, showed that work in every retried frame: `CA::Layer::destroy` → `CA::Transaction::add_deleted_id`, called from the commit itself. Every layer freed there was a `LoomSlicedImageMask` (119 of 119 at 16k pt/s). Row recycling set the bubble's mask to `nil`, the transaction held the last reference, and freeing it after the first pass queued a render-server deletion that needed a second pass. Live text was a bystander: the frames that recycle rows are the frames that draw new ones. Drawing that text inside the frame (`displayIfNeeded()`, 1.86 → 1.77) did not help for that reason. Pooling the masks ("A layer dropped during a frame" above) removes the retry. screen-lab `--wheel-scroll`, Release, 3 alternating runs at load 20–55 against `e80b6ff059`:

    | Scene | Commits per display frame, 2400 / 16k pt/s | Main M instructions per frame, 2400 / 16k pt/s |
    |---|---|---|
    | chathistoryscroll10000drawn | 1.23 → 0.94 / 1.87 → 0.95 | 1.29 → 1.28 / 6.55 → 6.43 |
    | history1000 | 0.97 → 0.97 / 1.19 → 1.20 | 1.74 → 1.72 / 2.53 → 2.54 |
    | chatlist5000 | 0.94 → 0.94 / 0.95 → 0.95 | 0.88 → 0.88 / 3.67 → 3.69 |
    | members10k | 0.93 → 0.92 / 0.93 → 0.93 | 0.56 → 0.55 / 1.60 → 1.62 |

    Peak and settled footprint stayed within each scene's run-to-run spread (drawn history at 2400 / 16k pt/s: peak 182.8 → 178.3 / 183.6 → 184.0 MB). chatlist5000 at 2400 pt/s, which runs none of the changed code, measured 72.0 → 74.1 MB peak over 7 alternating runs, with both sides spanning 70–82 MB. The frame clock stopped after every run. `--fixed-scroll` with `LISTBENCH_FRAMES=1` and `LISTBENCH_SHOTS`, 20 frames: 17 match the base pixel for pixel, including all 4 settled frames. The other 3 are the mid-fling frames in which two base runs also differ, by 6–130 pixels against 53–144 between base runs. Batched fixed-step commits per frame: 1.16 → 1.00.

    history1000 keeps about 0.2 extra commits per frame at 16k pt/s for the same reason, from AppKit. The AppKit views hosted in that history (mostly legacy `TableRowView`s, also the date header and separator labels) draw during the commit, and `NSViewBackingLayerContents` replaces its content layer as it draws; the commit then frees the old one (46 retries in 173 traced wheel events, every freed layer an AppKit `ContentLayer`).
  - Pixel parity: screen-lab `--fixed-scroll` on chathistoryscroll10000drawn with `LISTBENCH_SHOTS` captured 20 frames (ticks 8, 30, 90 and 180 of four flings, and each fling after it settles). Batched with `LISTBENCH_FRAMES=1`, 17 frames match the base pixel for pixel. The other 3 differ by about 100 pixels, the same frames and amount as two base runs differ from each other. All 4 settled frames match. Batched fixed-step commits per frame: 1.24 → 1.16.
  - loom-bench `--scroll` (`LOOMBENCH_SETTLE=1 LOOMBENCH_PREFETCH_SLICE=10`, `LOOMBENCH_FRAMES=1` batches like the frame clock):
    - commits per step: 1.23–1.38 → 1.00;
    - main M instructions per screen: history1000 7.29 → 6.13, chatrows5000 21.20 → 20.38, members10k 39.18 → 37.96, peermedia2000 19.78 → 18.81.
- **Adaptive frame pacing (`FramePacer` in the engine's `rust/animation-clock`).** On a screen of 80 Hz or more, each view's frame clock runs at the highest divisor of 120 Hz (120, 60, 40, 30, 24) whose budget its main-thread frame work fits, so a heavy scroll shows evenly spaced frames instead of 120 Hz with drops.
  - Frame work is the display-link delivery (every subscriber's tick and the frame's commit) plus wheel handling between frames. The pacer keeps O(1) state per clock: a Holt level and trend of the work, a decaying peak, bitmasks of the last 32 frames over 80% of the budget and of the last 64 late frames (missed vsync, work over the budget, or commit after the target).
  - A step down happens before frames are missed: when the work projected 150 ms ahead leaves less than 18% headroom for 4 frames running, when 4 of the last 32 frames used more than 80% of the budget (p90-style), or, as a backstop, when one frame in 8 of a warm window was late. The target is the highest rate whose budget the recent peak fits with the same margin, so a sudden 24 ms load goes straight to 30 Hz. A one-frame jump in work resets the trend, so a single spike or a stall projects nothing.
  - A step up goes one level at a time, after at least 2 s (and 30 frames) in which no frame missed or exceeded the higher rate's budget and at most one in ten used more than 55% of it. The first 16 frames at the higher rate are a probe: a late frame or one over 80% of the budget goes straight back down and doubles the next wait (up to 8 s). Every level is held at least 1 s before a step up and before a step down after a step up; further steps down follow after 0.25 s.
  - Scroll positions come from the summed event deltas and springs use the frame's real `dt`, so the scrolled distance per second does not depend on the rate; flings are timed by the render server.
  - macOS 14 and later set `preferredFrameRateRange` on the view's `CADisplayLink` (min = max = preferred); earlier systems reschedule the clock's timer at the paced rate. Serious or critical thermal state and Low Power Mode cap the clock at 60 Hz or below (notifications, no polling). `LOOM_FRAME_RATE=auto|120|60|40|30|24` (or `LoomView.frameRateMode`) forces a rate for testing; Debug builds log each step as `loom.frames`.
  - screen-lab `--wheel-scroll` (Release, on screen, 120 Hz ProMotion, steady 1500 pt/s wheel events, presentation modelled as in ListBench): `LB_WHEEL_LOAD_MS`, `LB_WHEEL_LOAD_RAMP` and `LB_WHEEL_LOAD_SECONDS` add a busy main-thread subscriber, `LB_WHEEL_PACING=1` records every frame through `LoomView.frameClockProbe` and prints interval histograms and per-rate jitter.
    - constant 10 ms load for 4 s (drawn history, chat list, members10k; 2–3 runs each, `LOOM_FRAME_RATE=120` as the base): the base presents 87–94 frames/s, intervals σ 3.8 ms, 92–114 dropped frames in 3.5 s. Auto settles at 60 Hz in 0.14–0.15 s (3–5 drops while settling), then 60.00 frames/s, σ 0.002 ms, no drops, and is back at 120 Hz 2.0 s after the load stops;
    - load ramped from 0 to 36 ms over 4 s (drawn history, 3 runs): the base drops its first frame at 0.83–0.87 s and 306–307 in 5 s (σ 10.5 ms). Auto steps to 60 Hz at 0.62 s, 0.22–0.25 s before the base's first drop, then to 40, 30 and 24 Hz at 1.4, 2.2 and 3.0 s: 120 and 60 Hz without drops (σ 0.00 ms), 40 Hz 6–8 drops (σ 4.5–5.2 ms), 30 Hz 1–2 (σ 1.8–3.5 ms), 24 Hz 43 (the ramp's top exceeds even the 41.7 ms budget), 53–54 in total. It climbs back one level per 2 s after the load ends;
    - 18 CPU-bound processes on all cores: the main thread keeps 120 Hz without drops and the pacer never steps;
    - scrolled distance at a fixed 120, 60, 40, 30 and 24 Hz: 1497.8–1499.2 pt/s for 1500 pt/s of input;
    - `FramePacingTests` replay ramps of 4, 8, 16 and 32 ms/s from 3 ms: the step comes 492, 308, 183 and 33 ms before the first frame over 8.3 ms; a ramp to 38 ms passes 60, 40, 30 and 24 Hz with no frame over its budget.
    - normal load (no extra work, 5 alternating pairs per scene against the base binary): main-thread M instructions per frame 0.926 → 0.932 (drawn history, runs 0.926–0.932 vs 0.920–0.943), 0.700 → 0.702 (chat list), 0.488 → 0.488 (members10k); display frames/s, commits per frame (0.95–0.97) and peak footprint unchanged; no rate change in any run, and the clock stops after every run.
- **Wheel and trackpad events.** `LoomView` gives the Rust page each event with its phase and its momentum phase. A list glides while the system's momentum events run.
- **The layer tree is static during scroll.** A scroll step moves the scroll layer. Rows are created ahead of the viewport, so most frames attach and detach nothing.
  - In loom-bench `--wheel` with `LOOMBENCH_LAYER_CHURN=1`, the tree changed in 3–15 of 325 display frames, attaching 0.02–0.05 layers and detaching 0–0.02 layers per frame.
  - In loom-bench `--scroll` (400 steps of 37 pt), batching frames cut the steps that changed the tree:

    | Scene | Steps that changed the tree | Attached / detached per step |
    |---|---|---|
    | history1000 | 52 → 37 | 0.10 / 0.08 → 0.07 / 0.05 |
    | chatrows5000 | 47 → 40 | 0.07 / 0.06 → 0.07 / 0.05 |
    | members10k | 45 → 35 | 0.08 / 0.05 → 0.07 / 0.04 |
    | peermedia2000 (grid) | 74 → 62 | 0.63 / 0.39 → 0.47 / 0.23 |

  - Most of a scroll frame's cost is the prefetch pass, the deliveries and the commit, not the step: a step costs 0.07–0.10 M instructions.
- **Row flattening.** A list row with no live controls (toggle, slider, text field, spinner) or animations is drawn on a background queue into one bitmap layer, cropped at the right edge of its content. A visible row that changes keeps its old bitmap until the new one is ready. A recycled row layer drops its bitmap, so a reused layer never shows another row's content.
- **Parallel synchronous drawing.** Bitmaps that must be in the current frame (first frame, theme switch, rows reached by a fast fling) are collected during the render walk and drawn concurrently across cores before the transaction commits; equal text keys are drawn once.
- **Layer economy.** Pure layout containers create no layers. Layers are pooled. Culling and recreation work by row index windows with hysteresis. In a non-lazy `ScrollView`, culling goes down through plain stack and grid containers (E-117.large-list.5): a child more than `keepMargin` away gets no layer and is created within `createMargin`, the same hysteresis as direct scroll children. A container that moves or changes its own style revisits its subtree, so culled descendants reappear without a scroll. LoomLab `--hot-bench large-2000`: 6006 -> 1236 layers, first frame 580M -> 196M main-thread instructions.
- **Hosted playback while scrolling.** Hosted players (`LoomHostedLayer.playsMedia`) start when they enter the viewport and stop half a viewport (at least 200 pt) past it. A view with `pacesHostedStartsWhileScrolling` (the emoji panel and reaction picker) paces starts while it has scrolled in the last 150 ms: a player starts once it has been visible for 80 ms, at most 4 start per scroll pass, and players stop as soon as they leave the viewport, so no more animations play during a scroll than at rest. When the scroll is fast enough to carry a cell out of the viewport within 280 ms of entering it, nothing new starts and the idle players are not scanned; they start when the scroll slows or stops. A cell the measured scroll velocity carries out within 250 ms is not started either, so no player is made for a cell that would leave before its first frame. Native controls that play media conform to `LoomNativePlaybackControl` (the sticker panel cells) and get the same viewport, dwell and budget through `setPlayable`; they used to play whenever they were in the window, including rows mounted below the viewport. The static first frame is shown from the start. Lottie frame and decode buffers come from a shared pool (`LottieFrameBufferPool`, 4 MB, emptied after 0.5 s idle) instead of a malloc per frame and per animation. `screen-lab --emoji-scroll-probe [emoji|reactions|stickers]` (`EMOJISCROLL_SPEED` pt per 120 Hz frame, `EMOJISCROLL_CHECK=1`) reports blank and still cells while scrolling.
- **Background text layout.** The text expressions of upcoming rows are evaluated on a background queue (the VM is pure), and their CoreText layouts are warmed in the shared cache before the rows are realised.
  - Warming happens at infinite width and at the widths each text template wrapped at in realised rows. The text system learns those widths in a small side table keyed by node, up to three per node.
  - So scrolling a list of wrapped text shapes nothing on the main thread.
  - Warm jobs use a theme snapshot and drop their results after a theme reset.
- **Parallel shaping.** When a layout has at least 16 texts that need new layouts (opening a screen, a large state change), they are shaped concurrently at infinite width before layout. Texts that then wrap are collected in one pass that uses estimated sizes, shaped together, and laid out again. The final frames equal a serial layout.
- **Text.** CoreText layouts are cached per string, font and width. A single-line fast path skips the typesetter. A box laid out at width W serves every width from its used width up to W, multi-line included, since greedy line breaking is monotonic; truncated multi-line boxes only serve their own width. The cache keeps 4,000 boxes and evicts the least recently used. Colour comes from the context, so a colour change does not relayout.

## See what is painted again

Settings > Developer > Show Redraws marks it in the running app, on the Mac, Linux and Windows, in every build that shows the page: green around each part that is painted again, red around a window that is painted or built again as a whole. It is off after each start. On the Mac the marks follow the commits of Core Animation, so the frames of an animation that Core Animation runs itself aren't marked. What else they leave out is in Loom's `Devkit/desktop/README.md`, at `LoomView.showsRedraws`.

## Numbers

10,000 contact rows, 420×720 window, release build, M5 Pro, three runs (`LoomLab --bench`):

| | Loom | Legacy TableView |
|---|---|---|
| Open to first frame | 7.5–11 ms | 170–173 ms |
| Change selection | 0.05–0.12 ms | 0.22–0.23 ms |
| Scroll event, median | 0.026–0.049 ms | 0.23–0.24 ms |
| Scroll event, worst | 0.085–0.24 ms | 0.87–6.2 ms |
| Main-thread time per scroll event (event + idle prefetch) | 0.10–0.18 ms | 0.23 ms |
| Memory | 9.6–10.3 MB | 75 MB |
| Layers / NSViews | 43 / 1 | 121 / 76 |

Since E-099 the bench also counts main-thread instructions (`thread_selfcounts`): a Loom scroll event is 242-243 K instructions (TableView 3.96-3.99 M), and the event plus everything the run loop does until the next one (idle prefetch, bitmap deliveries) is 3.13 M per event (before E-099 3.95 M; TableView 3.55-3.60 M). The event's wall time reads 0.087-0.098 ms since then although it runs fewer instructions: idle prefetch no longer runs right after every event, so the next event starts on a core that has been waiting.

The ranges are the spread between runs; the low ends come from runs without the legacy table running just before.

Other measurements:
- `settings.loom` (92 nodes) is 2,085 bytes as a binary. It compiles in 0.85 ms, decodes in 14 µs, and decodes plus instantiates in 45 µs.

## Measuring a change

`loomc bench <screen> --runs 5 --json` measures opening, updating and scrolling with the Rust runner. `loomc profile <screen>` measures opening, an update and fixed scroll steps with the process instruction counter.

## Memory over long runs

Caches that hold memory while a value keeps changing. Each is bounded (text layouts evict the least recently used, the image caches evict in insertion order under a count and a byte limit, glyph ink clears itself when full) and is emptied by `LoomCaches.purge()` and memory pressure:

| Cache | Limit |
|---|---|
| Text layouts (`TextSystem`, per string, font, width) | 4,000 boxes |
| Text bitmaps (`TextRasterizer`) | 4,000 images, 32 MB |
| Glyph ink (`LoomGlyphInk`) | 256 slots per font, 64 fonts, then cleared |
| Learned wrap widths | 3 per text node |
| Images (`LoomImagePipeline`) | 4,096 images, 64 MB; partial stages 1,024, 16 MB |
| `ImageLayer` tinted images | 512, 16 MB |
| Vector rasters | 512, 32 MB |
| Drawn boxes, progress paints, toggle knobs | 256 / 2 MB, 256 / 4 MB, 32 / 1 MB |

Measured on 2026-11-21 (Release, app trust, `--drain`), blocks and bytes relative to 200 warm-up updates:

| Scene | 10k | 100k | 1M |
|---|---|---|---|
| no change (`if n < 0 { n = 1 }`) | -345 | -329 | -369 (-3.3 MB) |
| slot write, Text unchanged | -4,152 | -4,094 | flat |
| `Text("\(n)")`, a new string every update | +46.5k, 11.0 MB | +46.5k, 11.0 MB | +46.5k, 11.0 MB |
| `Text("\(n % 100)")` | -1,281 | -2,244 | flat |
| `Text("\(n % 1000)").counter()` | +2,098 | +5,945 | +12,837 (+5,043, 142 KB after 1.5 s idle) |
| list row (`rows[n % 30].v = n % 97`, 30 rows) | +2,448 | +14,833 | +10,774 (0.57 MB) |

A `Text` showing a new string every update fills the text layout and bitmap caches and stays at their limits: about 11 malloc blocks and 2.7 KB per cached string, 11 MB at 4,000 strings. A counter driven 25,000 times a second holds its leaving digits until their fade ends, so the QuartzCore zone carries a few thousand animation blocks until the updates stop.

Without a run loop (a bench or test calling `handle` in a loop) work that the app runs on the next main-queue turn piles up instead: `FlatRasterizer.flush` deliveries, Core Animation's `async_collect_callback` releases of old backing stores, counter sweeps. That is not a leak; drain the main queue between updates (`CFRunLoopRunInMode(.defaultMode, 0, true)`) when measuring. `LoomView.handle` itself queues nothing (E-140).

Rasterizing off the main thread (`FlatRasterizer`, `TextRasterizer.flushBatch`, `LoomParallel.map`) uses `DispatchQueue.concurrentPerform`, and libdispatch keeps freed continuations in per-thread caches: 64-byte blocks (`_dispatch_apply_invoke`) that look like growth for the first ~10k list updates (about 20k blocks, 1.3 MB with many worker threads on a loaded 18-core Mac, `--scene list8`) and then stay flat. Count them as libdispatch's, not Loom's, when reading `--sizes`.

## Budgets

The budgets every change must keep are in the coordination repository (`engine/README.md`). In short:
- 120 fps scrolling on every screen;
- near-zero memory, CPU and energy at rest;
- screen open at most 25% of legacy;
- Element at most 592 bytes.
