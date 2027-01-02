# telegram-palette-file

The reader of `packages/ColorPalette/Sources/ColorPalette/PaletteFile.swift`: the bytes of a palette file go in,
its values or the text of the refusal come out. `check_builtin` holds the checks of `builtinPalette`,
`patched` the reading of the colors in `PaletteFile.patched`.

`read_text` and `Sheet` read and write the `.palette` files people share. `Palette` and `media` are the rules of
`ColorPalette`: which colors follow an accent or a bubble over a picture, and what is replaced because it can't be read
on its background. `Key` lists the colors in the order of `PaletteColor`. A `Shade` carries the space of its numbers,
since `blended` answers in Generic RGB and the other rules read the numbers as they stand.
The `ColorPalette` object stays in Swift.

Two functions of the bridge take a number. For `telegram_palette_file_read` it is the kind of a file: 0 is JSON, 1 a
`.palette` file. For `telegram_palette_file_patched` it is a rule: 0 reads the hex colors of a patch, 1 keeps a palette
readable, 2 gives it an accent, 3 colors a bubble over a picture, 4 writes a `.palette` file. Rules 1 to 3 answer
with each new color once, then which of them every key takes, then the outgoing colors.

The expected answers in `tests/rules.rs` and `tests/text.rs` were recorded from the Swift code before it moved here.

Three differences. Nesting deeper than 128 levels is refused at once; a palette file has four. In a `.palette` file
a color whose alpha is `nan(1)` or ends with a NUL byte is left out. Swift turns the accent and the other
colors it gives a rule into sRGB before the call, except the ones in Generic RGB.

`python3 compare.py OUT` builds the Swift reader at `abe8be161dc45d21a405f7cf8e652b3e75714224`
from local Git history, before it began calling this crate. By default it checks the built-in palettes,
100,000 generated documents, 200,000 color patches and five numeric boundary cases.

Some Swift runtimes accept the prefix of a number before a NUL byte. The tool reports how many
answers change when Swift rejects NUL in alpha and darkening values. It compares every Rust answer
with that second run, following the rule in `a_zero_character_ends_no_number`.
