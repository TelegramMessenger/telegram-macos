# path-raster

Outlines of letters, strokes, coverage of pixels and blend modes, with the same bits as the Swift module `PathRaster`. SVG, PDF, formulas and the letters of skins draw with it. No dependencies, no unsafe code, no files, no threads.

## From a path to pixels

```rust
use path_raster::{Bend, Contours, Coverage, Ink, Lines, Rule, Stroke, Cap, Join};

let (width, height) = (64, 64);
let mut pixels = vec![0u8; width * height * 4];

let mut lines = Lines::new();
lines.start([8.0, 8.0]);
lines.line([56.0, 8.0], false);
let start = [56.0, 8.0];
lines.curve(&Bend::new(start, [56.0, 40.0], [40.0, 56.0], [8.0, 56.0], 0.04));
lines.close();

let mut coverage = Coverage::<16>::new(width, height);
let ink = Ink::new([0.2, 0.4, 0.6, 1.0]);
coverage.take(lines.contours(), Rule::NonZero);
let mut rows = coverage.rows();
while let Some(row) = rows.next_row() {
    ink.paint(&row, &mut pixels[row.row * width * 4..][..width * 4]);
}

let stroke = Stroke::new(2.0, 10.0, Cap::Round, Join::Round, 0.04);
let mut pieces = Contours::new();
let mut room = 1 << 20;
for line in lines.iter() {
    room -= stroke.outline(line, room, &mut pieces).min(room);
}
coverage.take(&pieces, Rule::NonZero);
```

Keep `Coverage`, `Lines` and `Contours` between shapes: they keep their memory.

| Type | What it does |
| --- | --- |
| `Contours` | Many polygons in one list of points, `from_parts` and `into_parts` for whole buffers |
| `Lines`, `Bend` | A path as lines. `Bend` divides a cubic curve into at most 400 parts by its tolerance |
| `Stroke` | Turns a line into polygons that cover its stroke, with caps, joins and a miter limit |
| `Coverage<LINES>` | How much of every pixel is covered, from `LINES` lines per row of pixels (a power of two up to 64) |
| `Row`, `Part` | One row: `Even` is a run with one cover, `Cells` has a cover per pixel |
| `Ink` | Paints a row with a premultiplied colour over premultiplied pixels of four bytes, like SVG does |
| `Blend`, `light` | The sixteen blend modes of PDF and CSS for one pixel, with red first or blue first (`bgr`) |
| `Outlines` | Outlines of TrueType letters: the first point, then three points for every curve, in units of the font size |
| `CharacterMap` | The letter for a character, formats 0, 4, 6 and 12 of `cmap` |
| `cff` | Index, dictionary, charset, numbers and line commands of compact fonts (CFF) |
| `STANDARD_NAMES` | The 391 names that every compact font knows |

## What a caller can rely on

- The number that `Coverage::take` returns is the work: the rows that every edge crosses, added up. Callers count it against their own limit before they ask for rows.
- A polygon with a point that is not finite is left out, like in Swift.
- Rows come from top to bottom and only where something is covered. The raster jumps to the next edge when there are no active edges. A cover can be a little above 1, `Ink` treats it as 1.
- `Stroke::outline` stops when it has made more points than `room`, and returns how many it made.
- `Outlines::outline` spends `room` (start with `Outlines::MOST_STEPS`) for every contour, point and part, goes eight parts deep, and returns `false` when something is missing or the room is used up. What could be read stays in the list. `room` can end below zero.
- `cff::index` asks `spend` before it reserves memory for its items.
- `cff::charset` gives at most 65536 letters, whatever number of letters the caller names. Like Swift it reads every unknown format as format 2, so a caller that needs a certain format checks the first byte.
- `Stroke::outline` takes points without a mark in `Line::inside_curve` as corners.
- No function panics on what a file contains.
- `Coverage` keeps 12 bytes per column, 32 bytes per edge, 16 bytes per piece, 4 bytes per point of the longest polygon and, with 16 lines, up to 280 bytes per piece that passes through the same row. A piece is a run of edges that go only up or only down. It counts at most 33554432 rows. A width above 33554432 gives an empty raster and reserves nothing. Callers check the size of a picture before they make a `Coverage`, because the 12 bytes per column are reserved at once.

## The same bits

A cover is a sum of `f32`, so the order of the additions decides its last bit. The crate adds the parts of a pixel in the order of Swift: line by line from the top, from left to right in a line. Everything else is free, and that is where the time is saved:

- A polygon is cut into pieces where it turns between up and down, so a piece crosses a line once and keeps its place in the order from row to row.
- The crossings of a piece with all lines of a row are computed at once, four lines at a time.
- Pieces that share no pixel in a row are handled one after another. A piece that stands alone needs no order at all.
- Two opposite pieces active on the same sample lines can fill the span between them directly when no other piece contributes to the winding there.
- Up to 16 pieces that share pixels go line by line through small tables. Each short piece fills only the sample lines it crosses. The group records which pieces start on each line, in their original order. Larger groups use one list that stays in order from line to line.
- Such a list is repaired by moving neighbours. When that takes more than eight moves per piece, the crossings are distributed into as many slots as there are pieces, so crossings in a wild order cost no more than a sort.

`tests/swift.rs` compares the crate with recorded answers of Swift: 3000 random shapes and strokes with their coverage and pixels, 1000 crowded, narrow or clipped shapes with 1 to 64 lines per row, all letters and characters of the four fonts in `skins/OfficialSkins/Fonts`, 2000 damaged fonts, 1000 cases with compact fonts and 320 with blend modes. One hash per case is in `tests/answers`, and 16 answers are there in full. The generator in `tests/cases` makes the same input from the same seed.

Arcs use the sine and cosine of the system. Where these differ in the last bit from the system that recorded the answers, the cases with arcs are compared by the 16 full answers, with a tolerance.

An edge with an infinite slope can yield NaN at its first sample. Rust places that crossing at the right edge before sorting. Swift sorts before clipping, so its coverage can differ in this case. For the polygons `[(1e308, 0.03125), (-1e308, 1), (2, 1)]` and `[(1, 0), (1, 2), (5, 2), (5, 0)]` in an 8 × 1 image with 16 samples and non-zero winding, the last three covers are 0.9375 in Rust and 1.0 in Swift.

```sh
cargo test --release -p path-raster
cargo run --release -p path-raster --example compare -- shapes 0 100
cargo run --release -p path-raster --example compare -- page 5
```

The second command prints the hashes of cases 0 to 99, the third one measures a page of 4000 letters. There are `shape`, `tangle`, `strokes`, `glyphs` and `page`, and shapes that are hard on purpose: `spikes`, `hatching`, `scribble`, `band`, `stack`, `weave` and `dust`.
