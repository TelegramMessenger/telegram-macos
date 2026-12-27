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
- The 64 MiB output ceiling applies to overlays and resized pictures. Plain
  conversion follows the validated layout without imposing that extra ceiling.
- `Layout::resized` is `PlatformImage.pixels(width:height:)` for a picture that
  keeps its colour space. BGRA8 and RGBA8 rows are averaged where they lie, and
  the channels are put in order in the small result. RGBA16 is expanded first.
  The averages come from `picture-filters`.

Run `cargo test --locked --offline -p telegram-pixel-buffer` in `rust/`.
Each line of `tests/swift.txt` contains the format, width, height, row stride,
offset, opaque flag, opacity, input bytes and three Swift answers (plain, dim,
mask). Byte strings are hexadecimal. A dash means no result. Line n of
`tests/resized.txt` is the hash of Swift's answer for the picture made from seed
n, or 0 for no answer. The recorders are in the pull request texts. This crate
has no application callers yet.
