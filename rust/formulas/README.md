# telegram-formulas

Reads formulas written as in TeX and lays them out. A string goes in, one flat list of glyphs, texts and lines comes out, with the same numbers as in Swift.

`read` is the reader of messages, `read_for_authoring` refuses a line break that would not be drawn. Every list of atoms lives in one arena, the names and signs in one string.

`Font::read` takes the file of the font once and keeps the sizes of its glyphs and its table of mathematics. `render` reads a formula and places it in one size:

- `drawing` has the width, ascent and descent, the size of the picture in points and the shapes in the order of drawing. It is missing when there is nothing to draw or the picture would be too large.
- A shape is a line, a text or a sign, such as a bracket. A text is a range in `text` and in `letters`, each letter is as far to the right as the letters before it are wide. A sign is a range in `pieces`, a tall one has several above each other. So the whole answer is a few buffers without a tree.
- Letters give their width in units of the font, everything else is in points, with `y` upwards from the lower edge.
- `foreign` lists the texts with letters that the font lacks. A system that draws them in another font measures them and calls `render` again with these sizes, in the same order. Without them, the empty box of the font is used.

The limits are the ones of Swift: 64 levels of nesting, 100,000 cells in a table, a picture of 8,192 points in width and height and 4 million square points. New are limits of 16 MB for one formula and 1 MB for the font.

## Tests

`cargo test --release` compares 30,000 formulas with the trees and 42,000 with the layouts of Swift recorded in `tests`.

`python3 compare.py OUT` builds the Swift module of this repository and the crate into the folder `OUT` and compares them on the same formulas and on 100,000 random ones. `--seed` and `--count` choose others, `--time` measures both, `--revision` takes the Swift module from an older commit.

The characters follow the tables of `../characters`, the ones of Unicode 17, as in Swift 6.4. An older Swift may split newer letters differently.

## Origin

Translated from [SwiftMath](https://github.com/mgriebling/SwiftMath) by Mike Griebling, which was translated from [iosMath](https://github.com/kostub/iosMath) by Kostub Deshmukh, with the changes made in Telegram. Both are under the MIT licence, see `LICENSE`.
