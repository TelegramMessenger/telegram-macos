# Lazy keyed grids (E-218)

> Mirrored to the engine repo as [docs/grids.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/grids.md). Edit it there first, then copy the change here.

`LazyGrid` is the lazy `List` laid out in columns. It replaces the pattern of a `List` of chunked `HStack` rows (`chunk3(items)`, `range(ceil(count / 32))`). In that pattern, inserting or removing one item re-keys every following row, and a cell can never slide to a slot in another row.

```
ScrollView {
    LazyGrid(columns: 3, spacing: 10, rowSpacing: 10) {
        for item in items key item.id {
            Tile(item: item).transition("grow|shrink").animation(.snappy)
        }.onMove { emit("move", from, to) }
    }
}
```

## Arguments

| Argument | Meaning |
|---|---|
| `columns: n` (or `LazyGrid(n)`) | n equal columns |
| `minCellWidth: w` | as many columns of at least `w` as fit: `floor((width + spacing) / (w + spacing))`, from 1 to 64 |
| `spacing` | gap between columns, default 8 |
| `rowSpacing` | gap between rows and around section headers, default `spacing` |
| `cellHeight: h` | uniform-height fast path: every cell is `h` tall, cells are measured with that height, and offsets are arithmetic |

`List(columns: 3)` is the same grid: a grid is a `List` whose style has `columns` or `minCellWidth`. Without one of them, `LazyGrid` is a compile error.

## Geometry

- The column width is `(width - spacing * (n - 1)) / n`. A cell with no fixed width is as wide as its column. A cell with `frame(width:)` keeps its width and sits at the column's leading edge. For pixel parity with a chunked `HStack(spacing: s)` of fixed-width tiles, make the grid exactly `n * tile + (n - 1) * s` wide: 3 tiles of 109 pt with spacing 10 need 347 pt, which gives x = 0, 119 and 238.
- A grid row is as tall as its tallest cell. Each cell sits at the top of its row with its own height.
- A section header is a row whose top element has `.section(cond)` or `.sticky(cond)`. It ends the current grid row, spans the full width, and the next cell starts again in column 0. Sticky headers pin as in `List`.

## How it works

The grid keeps the lazy list's model, so everything built for `List` applies per cell: keyed reconcile with incremental edits (`LazyEdit`), realisation near the viewport, idle prefetch and release, E-138 anchoring, `rowHeightHint`, residual motion and E-206 transitions.

- **One offset per item.** `rowOffsets[i]` is the top of the grid row that holds item `i`, so all the cells of one row share an offset, and the offsets are non-decreasing. Every consumer that binary-searches offsets (realisation, the renderer's row ranges, hit windows, anchors, held positions, sticky headers) works unchanged. The places that step back to the start of a row are grid-aware: `Element.gridRowStart(i)` is used when realising the first visible row (so a row straddling the top realises every column), in the renderer's row range and in the hit window.
- **Columns.** `Element.gridColumn(i)` is `(i - sectionStart) % columns`. The section start is found by binary search in `sectionRows`, so no per-item column array is stored. `GridGeometry` (columns, cell width, spacings, width) lives in the forEach's scroll state box, which is allocated only for lazy lists.
- **Layout** (`LayoutEngine.lazyGrid`, `LoomCore/LazyGrid.swift`):
  - It measures only the realised cells whose layout is dirty, or every realised cell when the width or geometry changed.
  - A cell whose measured height differs from the stored one, or a keyed edit (`reflowFrom`), refills the offsets from the start of the affected grid row to the end. This is O(n − first changed) arithmetic and creates no elements.
  - With `cellHeight` and no sections, the refill is one multiply per item.
  - It places the realised cells at or after the first changed row. Placement is O(realised).
- **Updates.** An insert or a delete at index `p` shifts every following cell by one slot, so later cells change column and, at row ends, row. The runtime keeps the realised cells by key, the layout refills the offsets from `p`'s row, and each kept cell gets its new frame. Unrealised cells exist only as offsets.

## Motion

Motion is per cell and comes from E-206:

- **Insert.** `.transition("grow|…")`, `springGrow`, `fade`, `bounce`: a cell whose key is new appears with its transition. Cells realised by scrolling do not animate in (`Renderer.realizedRow`).
- **Delete.** `.transition("…|shrink")`, `springShrink`, `fade`: the removed cell scales and fades in place while its neighbours move.
- **Move.** A kept cell whose frame changes moves from where it is shown to its new slot with the cell's `.animation(...)`: the presets `.spring`, `.snappy`, `.bouncy` and `.interactive`, a `.animation(spring: 0.4, bounce: 0.1)` record, or `animation(duration:curve:)` with an ease. The implicit action starts from the presentation value, so a second update during a move retargets from where the cell is, without a jump. Cells that cross row boundaries slide diagonally to their new row.
- **Without `.animation`,** cells follow the screen's `structuralAnimation`. They then animate like list rows: residual position animations relative to the anchored frame.
- **Off-screen cells.** Cells that move from outside the viewport to outside the viewport don't animate (the renderer's "still" rule), so a reflow costs layers only for the cells on screen.

## Drag reorder

`.onMove { from, to }` on the grid's `for` works on the lazy grid:

- **Starting a drag.** The drag starts after the pointer moves more than 4 pt. The lifted cell follows the pointer on both axes.
- **Picking the hole.** The hole is the slot under the pointer (`Element.gridIndex(at:)`: binary search on the offsets for the row, then the column from x).
- **Range.** A cell moves only within its section, so headers stay in place.
- **Reflow.** While dragging, `LoomRuntime.moveRow` reorders through `displayOrder`, and the other cells slide with the reorder curve. On drop, `onMove` gets `from` and `to`.
- **Accessibility.** The Move Earlier / Move Later accessibility actions use the same index.

## Tests

- `LoomUITests.LazyGridTests` covers:
  - layout and adaptive columns, row heights, section headers and sticky headers;
  - virtualisation, a row straddling the top, the uniform path and `rowHeightHint`;
  - kept layers moving across rows, shrink and grow, no animation for scroll-realised cells, retargeting;
  - anchor stability on an insert above, O(visible) edits on 30,000 cells;
  - drag reorder across rows, section-bounded move ranges, the eager fallback.
- `LoomTests.LazyGridLayoutTests` covers the core geometry, offsets, sections, incremental refills and the arithmetic path, without a view.

## Migrating a chunked grid

1. Replace `List { for row in chunk3(items) key row.id { HStack(spacing: s) { for item in row.items key item.id { Tile } } } }` with `LazyGrid(columns: 3, spacing: s, rowSpacing: v) { for item in items key item.id { Tile } }`.
2. Move the row's vertical padding to `rowSpacing`, plus a `Spacer` above and below the grid for the outer half-gaps.
3. Size the grid to `n * tile + (n - 1) * s` when the tiles have a fixed width.
4. Give the tile a `.transition` and an `.animation` if the legacy grid animated inserts, deletes or moves.
