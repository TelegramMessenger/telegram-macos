# Stable lists (E-138)

> Mirrored to the engine repo as `docs/list-stability.md`. Edit it there first, then copy the change here.

For building a list, read the `lists` topic (`loomc docs lists`): it opens with a searchable, sectioned list and these rules.

1. A lazy list is `ScrollView { List { for item in items key item.id { … } } }`.
2. Give the `ScrollView` a height: `.grow()` in a `VStack` to take the rest, or `.frame(height:)`.
3. Each loop iteration may produce several views. The row's top element is the outermost view an iteration produces for the row; `.sticky`, `.reveal`, `.section`, `.moveDisabled` and the row's `.id` go on it.
4. Section headers: either pre-flatten the data with header records and mark them `.sticky()`, or compare with the previous item (`i == 0 || key(item) != key(list[i - 1])`).
5. Keep every record of one list on one key set.

The rest of this page is how the engine keeps a list stable.

Grids are lazy lists in a grid layout mode and keep every rule below per cell; see [grids.md](grids.md).

What the user is looking at in a Loom `List` never moves unless they move it. That holds while rows are inserted, removed, moved, measured or resized; while several animations overlap; while the user pans or flings; and while an animated scroll-to is in flight. This document describes how, and how it is tested.

## The rule

Before an update is applied, the engine picks an anchor for every vertical scroll view. It applies the update and lays it out, then corrects the scroll offset so that the anchor is back where it was. The correction happens in the same pass and the same Core Animation transaction as the layout, so no frame ever shows the uncorrected state.

Which anchor is picked depends on where the scroll view is:

| State before the update | Anchor | Effect |
|---|---|---|
| `ScrollView(anchor: .bottom)` at the bottom (`sticksToBottom`) | the bottom edge | the list stays pinned to the bottom and follows growing rows, typing rows and widgets smoothly |
| any other scroll view at offset 0 | the top edge | new rows at the top push the content down, as at the top of a settings list |
| a held position (`setScrollPosition`) | that row, at that distance from the viewport top | until the user scrolls or the host navigates |
| anything else | the topmost visible row that kept its key and its order | nothing on screen moves; rows above it absorb the change |

- **Candidates and order.** A candidate is a realised row at least 0.5 pt tall that intersects the viewport and is not the pinned sticky header. Candidates are kept as row elements, not indexes, because a keyed reconcile keeps the element of every row whose key survives.
- **Choosing the anchor.** After the update, each surviving candidate gets the rank of its new position. The anchor is the first candidate in a longest increasing subsequence of those ranks (`LoomListAnchor.stable`). A row that moved, for example the top row moved to the end, therefore never becomes the anchor, and its neighbours stay put.
- **Viewport during animations.** While a scroll animation is running, the viewport used to pick candidates is the presented one: the model offset plus the content layer's residual.
- **Clamping.** When content above the anchor shrinks and the offset clamps at 0 or at the bottom, the remaining difference animates. A held position whose target clamps is rebased to the row's actual place, so a later page load never yanks it.
- **When anchors are applied.** The same anchoring runs in every settle round: after an update, a scroll event and an idle prefetch pass. Rows realised above the viewport with heights other than the estimate are compensated in the pass that measures them.
- **Horizontal lists** keep the older index-and-offset anchor (`lazyAnchors`).

## Motion: every retarget is additive

Row-level geometry animations are additive residuals. Row level means layers placed directly in a scroll view's content, the rows of a `List` and the pinned sticky header. When a row's model frame changes in an animated update, the renderer sets the model to the target at once and adds:

- `position`, from `(old + shift) − new` to 0;
- `bounds.size.height` (and `width`), from `old − new` to 0;

each with the structural curve (easeOut 0.2 s) and its own key (`loom.residual.N`).

Here `shift` is the offset correction of the update. This is how animations run relative to the anchored frame:

- The anchor gets a residual of exactly 0 and does not move.
- Rows that slide relative to it animate from where they are on screen.
- Rendered rows whose model did not change in content coordinates are touched, so they get the shift as a residual too. One example is rows below the anchor when a row was moved from between them to above it.
- Layers that are fading out (removed rows) are shifted along with the content.

- **Settle passes (idle prefetch, scroll events).** Measuring rows realised above can move the offset in a pass that has no animation. Every re-walked row then gets `(old + shift) − new` as a 0.2 s residual (`compensateShifts`), so rows that only show through running residuals keep their place too.
- **Data-driven height changes animate.** An update that changes a measured row's height counts as structural and uses `structuralAnimation`, as a TableView `updated` row does (`LayoutEngine.rowsResized`). Rows measured for the first time don't count.

- **First motion stays implicit.** A row that is not moving yet and has no anchor shift gets the same non-additive animation (`position`, `bounds`) that old Loom and TableView use, with its starting value taken from its model. This keeps the cost of one animated update the same as old Loom. As soon as such a row is retargeted (by another update, an anchor shift, a settle correction or an instant model change), `Renderer.convertImplicit` turns the remaining part of that animation into an exact additive residual. From then on the rules below apply. Pinned sticky headers always use residuals.
- **Rows that are fading out** are not tracked. When an anchor shift happens, the content's sublayers that have no owner and a `retire` animation move along with the shift.

Because the model is always the target and every residual is relative, superposition makes three things hold without special cases:

- **Overlapping updates retarget.** A second update in the middle of an animation adds another residual. Positions stay continuous, and nothing restarts from a stale `presentation()`.
- **Growth keeps its top edge.** A row whose height animates while it also moves keeps its top edge exact. The position residual and half the height residual cancel.
- **Model jumps are invisible.** Instant model shifts do not disturb running residuals. Examples are idle measurement, user scroll, and width changes without animation.

The pinned header and rows realised for the first time get no residual.

## Content-layer residuals

The scroll view's content layer gets an additive `position` residual in three cases:

- **Bottom pin.** At the bottom pin the offset follows the new bottom. The content gets a residual of the old offset minus the new one, so rows above a growing reply slide up while the reply's bottom edge stays on the viewport's bottom edge.
  - A new last row slides in from below.
  - There is no residual when the content was empty before. The first population appears at the bottom without motion.
- **Animated scroll-to.** `scroll(_:toOffset:animated:)` animates.
  - The default is 0.35 s on TGClipView's curve.
  - Further than one viewport, it starts one viewport away from the target.
  - The model offset is the target at once. A chat that scrolls to the bottom is pinned immediately, so replies that stream in during the scroll extend the target instead of making the animation stop short (legacy G12).
- **`reveal(id:)`.** The near spring and the far curve are additive too, so updates that land during a reveal do not snap it.

- **Updates during a scroll animation.** An update that lands while a scroll-to or a reveal is running suspends it. The content freezes where it is shown, the update anchors in that viewport, and the scroll resumes from there toward its target, shifted by the anchor correction. To the bottom, the target is the new bottom. The resumed scroll takes the remaining time and uses easeOut. The motion stays continuous. A pinned sticky header can step to its push position at that moment, because headers are pinned for the model viewport.
- **Reading the presented offset.** The offset on screen is computed from Loom's own record of the content residuals, not from `presentation()`. Animations added in the current transaction are not in `presentation()` yet. `LoomResidualCurve` evaluates CABasicAnimation timing curves and CASpringAnimation the way Core Animation does: an overdamped spring runs as critically damped and stops at its duration. It matches Core Animation to within 0.01 pt in tests.
- **Many residuals on one layer.** A layer that collects two or more residuals has them folded into one, starting from where it is shown. The same goes for the content's bottom-pin residuals. Bursts of updates therefore don't pile up animations.

Each content residual records a *trail*: the span of offsets it passes through, kept until it ends. `realizeVisible` and the renderer's visible rect include the trail, so the rows being scrolled past exist.

The pinned sticky header gets the negated copies of navigation residuals (`loom.pin.*`). It stays under the top inset while the content scrolls beneath it, and it is pinned for the model viewport.

## Host-driven row motion (`LoomRowMotion`)

Some hosts own their list's diff and plan the motion of each update themselves, as TableView did. `LoomRowMotion` runs such a plan on a `LoomView`'s rows. One update is bracketed by `begin(view:removing:reshaping:targets:)` and `end(_:view:targets:)`; nested brackets merge into one motion.

- **Policy from a document.** `LoomRowMotion.Policy(document:)` reads `meta duration`, `meta curve` and `meta resizeTolerance`, and two state tables the document computes: `entryDirectives` (128 entries) and `clippingDirectives` (32). Without a document the motion is 0.2 s easeOut and does nothing.
- **Targets.** The host maps each row id to a `Target`: `LoomRowMotion.drawnTarget(of:view:root:presented:)` collects a row element's top-most render layers and the layers of the hosted `Media` views inside it, and `hostedTarget(_:root:presented:)` takes a hosted view that is the row.
- **Begin.** Captures every target's presented frame (in-flight motion and scroll glides included), the frames of its drawn and hosted layers, and the inner layers of rows in `reshaping`. Rows in `removing` are snapshotted. While a bracket is open the view keeps rows a viewport beyond its edges (`renderMargins.keep`), and restores the margin one duration after the end.
- **End.** The plan (`LoomRowMotionPlan`: `slides`, `resizes`, `fadeIn`, `fadeOut`, `enterOffset`, `anchor`, `clips`) and the row's facts index `entryDirectives`: bit 1 slides, 2 resizes, 4 the row was captured, 8 it has an enter offset, 16 it is hosted, 32 it fades in, 64 it also faded out. The directive says whether the row starts from its captured frame (1), enters from its offset (2) and fades in (4). Rows then get additive position animations (`tableRowResize.position`, or `historyRowEnter.position` when entering), hosted rows that resize get a bounds animation, inner layers of reshaped rows keep their place on screen, and a resized row whose `clippingDirectives` entry is true is revealed through a mask that follows its height. The anchor row's shift is applied to every target so it doesn't move.
- **Exits.** A row in `fadeOut` that has no target after the update fades out as its snapshot, above the rows, and the ghost goes when a row with the same id comes back.
- **Viewport slides.** `slideViewport(by:duration:timing:)` slides the view's layer additively (key prefix `loom.viewportSlide.`), and `followViewportSlides(_:)` makes another view (a floating header, an overlay of avatars) carry the same slides with the same start, including the ones running when it starts following.

Everything is added in the caller's transaction: no timers and no per-frame work.

## User input

- **Freezing.** `scrollByUser` (the scroll-wheel path) freezes navigation motion first. The presented offset becomes the model, and residuals and reveals are dropped. The part of the presented offset outside the scrollable range stays as a short residual, so nothing jumps.
- **Finger tracking.** The event's delta then moves the content by exactly that amount. Rows keep their own residuals.
- **Bottom pin.** `sticksToBottom` is re-evaluated whenever the offset changes, whether by the user, a clamp or an anchor correction. A user scroll that leaves the bottom unpins the list, and reaching the bottom pins it again.

## Elastic overscroll

A drag past an edge marks the scroll `elasticOffsets`, so an overscrolled offset survives layout.
- **Kept through layout.** Above the top the offset stays negative. Past the bottom it keeps its distance from the new bottom.
- **Kept by anchoring.** Anchoring corrects an overscrolled offset without clamping it.
- **Host sync.** Corrected offsets are pushed to the host before they are pulled back from it, and a document resize keeps the clip view's overscrolled origin.
- **Testing.** The harness drives rubber bands and bounces through the clip view (`LoomClipView.unconstrained`). A real trackpad bounce still needs an on-screen check.

## Drag reorder and reveal on lazy rows

- `.onMove` works on a lazy `for` (`List`, `List(.horizontal)`, `LazyGrid`). The dragged row is found by its data index (`row.locals.last`), not its position in `children`, and the hole under the pointer comes from a binary search on `rowOffsets` (`Element.lazyIndex(atMain:)`, or `gridIndex(at:)` in a grid). The move range stops at section headers and at realised rows with `.moveDisabled`. The VoiceOver Move Up / Move Down actions use the same data index. Before this, `reorderItem(containing:)` ignored lazy lists, so lists made lazy in 8932204e3f (stickers.installed, stickers.customEmoji) lost drag reordering.
- `LoomView.reveal(id:)` realises an unrealised row whose subtree carries that `.id` before scrolling to it (`LoomRuntime.realizeRow(withId:)`). It evaluates the row template's `.id` expressions per item, following `if` branches, and is O(items) for a reveal only. The row is laid out at its estimated (or hinted) offset, and anchoring keeps it in place as its neighbours are measured.
- `LoomView.contentOffset(of:in:)` gives the content y of the row carrying `.id` inside one scroll, realising it first the same way. Hosts that scroll a section to the top use it instead of `element(id:)`, which searches the whole tree and can return a tab with the same id (entertainment.emojies names its pack tabs and its pack sections `pack_<id>`).
- `ScrollView(.horizontal, reveal: id)` over a lazy `List(.horizontal)` realises the column carrying `id` before layout when it isn't realised (`LoomView.realizeRevealedRows`, `Element.unrealisedRevealId`), so the strip can reveal a selection far outside the realised range.

## Opening at an anchor

`LoomView.setScrollPosition(LoomScrollPosition(key:offset:))` opens a list with the row of key `key` at `offset` points below the viewport top. Hosts use it for an unread marker, a search result or a saved position, and `scrollPosition()` returns the current one for navigation to save.

- The position is applied after the first layout of the update and again after every settle round. Rows around the target are therefore realised and measured before the first render, and frame 0 already shows the row at its place.
- The position stays held until the user scrolls or the host navigates. Measurements above the row, and pages loaded above or below it, are compensated in the same transaction.
- Finding an unrealised row by key evaluates the `for`'s key expression once per item (`LoomRuntime.lazyIndex`). It starts from the last index found.
- **Clamping.** When the held row cannot reach its place because the content above or below is too short, the hold is rebased to where the row ended up. This is checked only after the update has settled, since intermediate passes still hold estimated heights.

## Host-known row heights

A lazy list estimates the height of a row it has not realised from the first row it measured, and corrects the offsets when the row is realised. Until some row is measured or hinted, a realisation round realises only the first row it needs; the settle loop measures it and the next round fills the viewport by that height, so a list of tall rows no longer realises every row the 44 pt default would fit (`LazyFirstRowProbeTests`). A host that already knows every row's height sets `LoomRuntime.rowHeightHint`, a closure from the list's `for` element and an item to a height (or nil). The runtime asks it for every row it has not measured: when the list is built, on a full keyed reconcile and for the rows an incremental edit adds. A hinted height counts as measured, so offsets, the content height and the scroll range are exact before any row is realised, and scrolling through unrealised rows never compensates. A realised row is still measured; if the hint was wrong, the measured height wins and the change animates like any data-driven resize. The chat history (`ChatLoomHistoryList`) passes the TableRowItem heights it already puts in each row record (`RowHeightHintTests`).

## Chat history: the model, row motion and the insert signal

`ChatLoomHistoryModel` owns the history items and row heights. `ChatHistoryPositionBridge` translates history changes and scrolling requests into position engine inputs. `ChatLoomHistoryListHost` applies the model’s updates to the bottom-anchored Loom list. ChatController and the rows use `ChatHistoryViewport`.

Row motion follows NSTableView instead of a generic structural animation: every merge or animated height change captures the presented frame of each realised row (`LoomRowMotion` with the `chat.history.row-motion` policy, in-flight animations included), publishes without structural animation, and adds 0.2 s ease-out additive position animations (and bounds animations for resizes) from the captured frames to the new ones on the row layers. At the bottom of the chat, a newly sent row slides up by its own height and fades in. Rows removed with the effectFade animation fade out as a snapshot.

Every chat mode uses the model when the host is on: history, scheduled, pinned, preview, threads, topics, saved and monoforum sublists, custom links, and all custom contents (business greeting, away and quick replies, welcome messages, hashtag search, the HTML demo and the AI assistant). Drawn rows are allowed in all of them except log interactions (`ChatLoomDrawnRows.drawsMode`). In the AI assistant layout a drawn text bubble has no timestamp when the row hides it (`ChatLoomDrawnRows.hidesTimestamp`, the record's `time` spans are empty) and keeps the centred outgoing text offset; rows with a side action stay hosted until the row chrome draws them (`ChatLoomDrawnRows.assistantChrome`), and so do thinking rows and list-mode rows. HTML widgets find their feed space through `HTMLTwidgetHistory`, which both the TableView and the model implement.

In the AI assistant, `instantRowGeometry` updates row frames immediately while the position engine keeps the active prompt in view. Inserted rows can still fade in. The screen lab exercises assistant activity cards with `--chat-assistant-activity` and chat updates with `--chat-update-bench`.

Each drawn row record is `{h, ins, k, r}`. `ins` is 0 except in the publication that inserts the row with a legacy insert animation (an animated insert, a live arrival, or `appearAnimated`). It holds that publication's revision, and the next publication (scheduled on the next main-queue turn) clears it without restaging the row. Scroll realisation never sets it. Drawn kinds gate their insert transitions on `row.ins != 0`. The host uses a snapshot to fade out removed rows because they no longer have a record.

## `ScrollView(anchor: .bottom)`

Chat-like scroll views:

- open at the bottom;
- place short content at the bottom (`contentLead`);
- keep the bottom pin through layout (`Layout` sets the offset to the new maximum while `sticksToBottom`).

The prop is the existing `anchor`. On a `ScrollView` it does not change the layer's anchor point.

## Fixes found by the fuzz harness along the way

- **Stale unpinned header.** A sticky header that stopped being pinned was not re-placed. `applyPin` touched only the row's direct children, and the header's layer sits under an `if`. The header then stayed at its pinned place, over other rows.
- **Stale z order.** Recycled layers kept `zPosition = 1` from a pinned header and drew above their neighbours.
- **Rows never placed.** A measure-pass reflow of a lazy list could leave rows unplaced when the list's own size did not change. The list is now marked for the place pass.
- **Pinning to the wrong viewport.** During a scroll animation, sticky pins used the union of the model and animated rects instead of the model viewport.
- **"Still" rows with running animations.** Rows that slide outside the viewport at both ends move without animation, unless they already have a running animation. Their presented place may be inside the viewport.
- **Rows still on screen while the content is shifted.** The renderer's visible rect includes the offset the content is presented at (model offset plus content residuals), not only the trail recorded when each residual began. After an instant shift or a bounce, the trail can lie elsewhere, and rows under the pin animation were treated as "still" and jumped (elastic mid-resize at the bottom).
- **Resumed navigation replaying the update's shifts.** A scroll-to or reveal resumed after an update moved the scroll again with the update's `rowShifts` still set. Rows got the anchor correction a second time and jumped by the shift. The shifts are consumed by the update's render and cleared before the resume.
- **Rows measured while a navigation moves.** A scroll-to, a reveal or a resumed navigation moves the offset first and adds its content residual after the settle. Rows measured in that settle moved without animation, because the content did not count as moving yet. These moves are compensated like any scroll settle now.
- **Each layer takes the shift once.** A layer walked twice in one render (the pin re-walk of a header that was just unpinned) took the content shift twice and jumped by it. The renderer records which layers took the shift in the current render.
- **Navigations record the settled target.** A scroll-to, a reveal or a resumed navigation recorded the target from before its settle, so rows measured in the settle left it short and a scroll to the bottom stopped counting as one. It records the settled offset, and the bottom flag from before the settle.
- **Near or far after the settle clamp.** A scroll to the bottom decided whether it starts one viewport away (far) against the bottom from before the settle. Rows measured in the settle can shrink the content and clamp the target, so a scroll that ends within one viewport started from `target − viewport` and every row jumped. A scroll to the bottom within two viewports now decides after the settle; residuals are dropped and the far trail recorded only when it is still far.
- **Pinned header during a resumed navigation.** When an update or a resize interrupts a scroll-to, the resumed navigation re-pins the sticky header for the new model offset, and the content residual's pin counter (`loom.pin.*`) keeps it at the top. The renderer also gave the header a settle compensation residual for the same move, so it jumped by the remaining scroll distance. The pin walk takes no compensation while navigating; the unpin re-walk of the old header still does.
- **Pins in the render of an interrupted navigation.** An update during a scroll-to or a reveal suspends the navigation, renders at the presented offset, then resumes it. That render pinned sticky headers for the presented offset, and the resume unpinned them again. A header pinned and unpinned in one update took the settle compensation twice and jumped by it (20–485 pt in the sweep). The same flip-flop caused the header step between two reveals. The suspended render now pins for the resumed target (`Renderer.pinOffsets`), so the pin doesn't change inside one update.
- **Settle shifts move the trail.** A settle outside an update (a scroll, an idle prefetch pass) that moved the offset gave the rows the shift but left the content's trail and reveal origin where they were. A far scroll-to whose target the settle clamped then presented rows that were never realised, and a pan right after it measured them on screen. The trail and the reveal origin now move with the shift, and the rows they newly cover are settled in the same pass.
- **The update's settle holds the update's anchor.** An update picks its anchor among the visible rows (`applyPins`), then settles: rows that came into view are realised and measured. The settle pinned the first visible row instead, so rows measured between it and the anchor moved the anchor (6–46 pt after an instant delete of many rows). The settle inside an update now holds the row the update anchored on while it is still realised; settles outside an update still pin the first visible row.
- **A bottom-anchored list growing from no content.** A chat whose rows all have zero model height (the last one shrinking away) counted as empty, and an empty list that grows takes no shift: new rows simply appear. The shrinking row's layer then kept its old content position while the offset jumped to the new bottom (−571 pt). A list like that now gives its rows the shift like any anchored update.
- **Idle realisation inside the rendered rows.** An idle prefetch pass rendered only when it realised rows near the viewport. A row realised below the viewport but above other rendered rows (the rendered range can reach past the near margin) was measured and moved the rendered rows under it, and their layers stayed at the old place until the next render. The pass now renders when it realises a row inside the rendered range.
- **Harness: a header that pins in an update.** A sticky header pushed up by the next header pins fully when an update removes that header, and slides to its pin. The harness no longer judges the anchor's motion when the anchor is the pinned header after the update.
- **Timing overshoot.** Core Animation clamps a timing curve's output to [0, 1]. `LoomResidualCurve` now does too, so curves with control points above 1 (the far reveal curve) are evaluated as shown.

## Legacy TableView bugs that Loom lists don't have

The legacy code was `TableView.swift` (T), `TGClipView.swift` (C), the old table animation code (A) and ChatUI's `ChatController.swift`. The table and its animation interface have been removed. The component-lab scene `lists-stability` captures the first group side by side, with frames at 0/25/50/75/100 %.

```
component-lab lists-stability all --anim --both
```

1. **Rows above the viewport change and the content jumps.** The default `merge` state is `.none`, and it keeps the clip origin while inserted or resized rows above push everything down.
   - Repro: scroll to the middle, then merge an insert of 3 rows at index 2. Variants `insert-above` and `grow-above`.
   - Loom keeps the topmost visible row.
2. **`saveVisible` corrects after the slide animations have already started** (T:3957/3982 against T:4111). The rows animate from the uncorrected place, so there is a flicker.
   - Repro: `insert-above-saved`.
   - Loom corrects in the same pass, and the residuals are relative to the anchored frame.
3. **`saveVisible` breaks when the first visible row is deleted.** It looks rows up by their index in `visibleItems` (T:4098, T:2441) and gives up when no row qualifies, leaving no correction (T:4111).
   - Repro: `delete-first-visible`, or insert while a row is still fading in.
   - Loom takes the next row that kept its key and its order.
4. **Mixed rounding.** `visibleItems` uses unrounded rects and the anchor uses rounded ones (T:3739 against T:3177), so repeated merges drift by up to 0.5 pt each.
   - Loom anchors on model offsets, and only presentation is snapped.
5. **An animated scroll snaps when an update lands.** `cancelScrolling()` jumps to the destination on every `saveVisible` merge (C:267, T:3910).
   - Repro: start a reply jump, and receive a message during the 0.35 s scroll.
   - In Loom the scroll is an additive residual, so the update adds to it.
6. **`scroll(to:)` doesn't re-aim.** The target is computed once (T:4822), and the TGClipView destination is stale when rows change height mid-scroll (G12 in the AI-chat traces).
   - Loom's model offset is the target at once, and anchoring and the bottom pin keep it current.
7. **Pinned to the bottom, a row that grows or a new row doesn't follow.** The default merge keeps the offset.
   - Repro: `chat-grow-at-bottom`, `chat-append-at-bottom`.
   - `ScrollView(anchor: .bottom)` follows with a content residual, so a growing reply keeps its bottom edge on the viewport's bottom.
8. **Load-more at the top.** Without the right state, prepending 20 rows moves what the user reads.
   - Repro: `load-more-top`.
   - Loom anchors.
9. **Fixes are applied under the finger.** The resize anchor turns animation off while live scrolling, but the bounds fix still lands under the finger (T:4357, T:4434).
   - Loom applies a scroll event as exactly the finger delta, and corrections in the same pass are compensated.
10. **Sticky header out of date during an update.** It is not updated while `updating` (T:2000) and is refreshed only at the end of a merge (T:4287).
    - Loom pins in the same render and counters scroll residuals.
11. **Duplicate scroll states are dropped.** An empty transition with the same state is skipped (T:3878), so a second `.down(true)` after the user scrolled up does nothing.
    - Loom's `scroll(_:toOffset:animated:)` always applies.

## Testing

`Tests/LoomUITests/ListStabilityHarness.swift` (with `ListStabilityFuzzTests.swift`) is a seeded, headless fuzz harness.

**Fake clock.** `LoomView.content` runs with `speed = 0` and `timeOffset = t`. Frames are 1/120 s, and finished animations are removed as Core Animation would remove them.

**Streams it drives:**

| Stream | What it does |
|---|---|
| top-anchored | spacing 0 or 4, with or without sticky headers |
| chat | bottom-anchored |
| AI chat | a reply growing every few frames, typing rows, widgets that appear, resize and disappear, scroll-to-bottom overlapping updates, user pans, load-more at the top |
| open at anchor | measurements and page loads around a held row |
| fixture replay | the 16 `loom-list-trace/1` AI-chat traces from telegrammacos-47v (`Tests/Fixtures/ai-chat-*.json`) |

**Random operations:**

- inserts, deletes, moves and resizes above, inside and below the viewport;
- same-key replaces and width changes;
- pans, and flings with updates landing mid-fling;
- several updates within one frame;
- reveal and scroll-to-bottom.

**Invariants**, all at 0.5 pt:

- **Update instants.** At the instant of an animated update, every visible row keeps its presented y.
- **The anchor.** The anchor's model y does not change, the update adds no motion to it, and at rest its presented y equals the model.
- **Scrolling.** A pan or fling event moves every visible row by exactly the finger delta. The per-frame motion of the anchor during a fling equals the momentum delta.
- **Idle passes** never move a visible row.
- **Layers.** Every realised layer's model frame equals its element's frame, and every element frame equals its row offset.
- **At rest:**
  - presentation equals the model;
  - there are no gaps or overlaps;
  - no row in the viewport is missing;
  - the pinned header is at its pin, and no other layer has a sticky z order;
  - the bottom pin holds.
- **Opening.** Frame 0 of an open-at-anchor already shows the row at its target.

### AI-chat traces (`loom-list-trace/1`)

`ListStabilityHarness.replay(trace:)` adapts the trace format:
- **Updates.** Events with the same `t_ms` are one update, animated if any of its events is.
- **Gestures.** `scroll` events are spread over `duration_ms` at 120 Hz, and a fling's deltas decay by 0.9 per frame. `scroll_to_bottom` is `scroll(_:toOffset:animated:)`.
- **Spacing.** Traces replay at spacing 0, because the reading-space spacer is computed without spacing.
- **Windows** are `[from, to)`. A stable window that ends at a `scroll_to_bottom` doesn't judge that scroll.
- **Pin windows.** A `pinned_bottom` window is suspended once a user scroll leaves the bottom, until the list is at the bottom again. A trace can carry a pin window over a scroll-up.
- **Reading anchors.** A `reading_anchor` window is the host holding a position, as the position engine does for the AI assistant's active prompt. The adapter calls `setScrollPosition(key, y)` when the window starts and releases it when it ends. If a `pinned_bottom` window starts then, the host scrolls to the bottom (animated, 0.2 s).
- **Unreachable anchors.** A reading anchor that cannot be kept because the trace's spacer leaves no room is reported as a note, not a failure. There are none in the current traces.
- **Generator fix.** `ai-chat-traces.py` used to compute the spacer when each turn was generated. A reply that kept streaming above a newer send then shrank the newer send's spacer. The spacer is now recomputed in time order, from the latest send down.

### Known issues

None from the sweeps. Release sweeps (optimized test build, 120 steps, all five streams of 120 seeds each, plus the 16 AI-chat traces):

| Seeds | Code | Failing |
|---|---|---|
| 40001–40120 | E-138 as landed (49c200504a) | 14 of 600 (four classes) |
| 40001–40120 | E-138b, first fix | 0 of 600 |
| 50001–50120 | E-138b, first fix | 8 of 600 (two classes, both also failing on 49c200504a) |
| 50001–50120 | E-138b, second fix | 0 of 600 |
| 60001–60120 | E-138b, second fix | 2 of 600 (one class failing on 49c200504a, one harness false positive) |
| 70001–70120 | E-138b, final | 0 of 600 |

The next sweep should use fresh seeds (80001 on).

Nearby seeds share long stretches of operations (each class above shows up as near-identical op sequences across many seeds of one block), so a block's failure rate overstates how often a class occurs; count classes, not seeds.

Run more seeds with `LIST_FUZZ_SEEDS=2000 LIST_FUZZ_STEPS=200 swift test --filter ListStabilityFuzzTests`. To reproduce one stream with engine logs, use `LIST_DEBUG=<top|chat|aichat|open>:<seed> swift test --filter ListStabilityDebugTests/testDebugStream`.
