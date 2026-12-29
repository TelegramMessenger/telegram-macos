# telegram-palette-file

The reader of `packages/ColorPalette/Sources/ColorPalette/PaletteFile.swift`: the bytes of a palette file go in,
its values or the text of the refusal come out. `check_builtin` holds the checks of `builtinPalette`,
`patched` the reading of the colors in `PaletteFile.patched`.
Making a `ColorPalette` of the values stays in Swift.

One difference: nesting deeper than 128 levels is refused at once; a palette file has four.

`python3 compare.py OUT` builds the Swift reader at `abe8be161dc45d21a405f7cf8e652b3e75714224`
from local Git history, before it began calling this crate. By default it checks the built-in palettes,
100,000 generated documents, 200,000 color patches and five numeric boundary cases.

Some Swift runtimes accept the prefix of a number before a NUL byte. The tool reports how many
answers change when Swift rejects NUL in alpha and darkening values. It compares every Rust answer
with that second run, following the rule in `a_zero_character_ends_no_number`.
