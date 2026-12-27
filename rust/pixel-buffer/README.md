# Pixel buffers

`Layout::pixels` and `Layout::black_overlay` take one decoded picture, as in
`PlatformServices/PlatformPixelBuffer.swift`. Pass the full byte slice including
the leading offset and the padding of the last row. Channels are premultiplied.
The output has tightly packed RGBA8 rows in the source colour space. The caller
keeps dimensions, scale, colour space and native image identity.

- Packed RGBA8 without an opaque override borrows its slice. At the eventual
  switch this case can stay in Swift without crossing the language boundary.
- BGRA8 swaps red and blue. RGBA16 takes the high byte of each little-endian
  channel. Opaque storage forces alpha to 255. Floating-point pixels yield
  `None` as in Swift.
- Dimming and pattern masks use one pass over the original rows. The opacity
  is clamped and rounded through single precision. Full mask opacity uses
  truncated squared coverage. A dimming alpha that rounds to zero returns
  `Overlay::Original` so the caller can reuse the input image.
- The 64 MiB output ceiling applies to overlays. Plain conversion follows the
  validated layout without imposing that extra ceiling.

`Layout::wallpaper_rgb_sums` takes the BGRA8 rows of a wallpaper as in
the portable branch of `themeAverageColor`. It sums the stored red, green
and blue bytes in that order, ignoring alpha and row padding. Divide each
total by `width * height * 255` in floating point. Other formats, invalid rows
and a divisor that would overflow Swift's `Int` return `None`.

Run `cargo test --locked --offline -p telegram-pixel-buffer` in `rust/`.
Each line of `tests/swift.txt` contains the format, width, height, row stride,
offset, opaque flag, opacity, input bytes and three Swift answers (plain, dim,
mask). Byte strings are hexadecimal. A dash means no result. The recorder is
in the pull request text. This crate has no application callers yet.
