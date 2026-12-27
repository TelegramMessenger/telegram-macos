# telegram-palette-file

The reader of `packages/ColorPalette/Sources/ColorPalette/PaletteFile.swift`: the bytes of a palette file go in,
its values or the text of the refusal come out. `check_builtin` holds the checks of `builtinPalette`,
`patched` the reading of the colors in `PaletteFile.patched`.
Making a `ColorPalette` of the values stays in Swift. The app does not call this code yet.

One difference: nesting deeper than 128 levels is refused at once; a palette file has four.

`compare.py OUT` builds the Swift sources of the app beside this crate and compares 100,000 inputs.
