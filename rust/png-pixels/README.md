# telegram-png-pixels

Reads the PNG pictures of website icons and the pictures inside an SVG. `decode` gives the width, height and premultiplied RGBA bytes, or `None` if the picture is refused.

| Argument | What the caller supplies |
| --- | --- |
| `bytes` | The whole file after checking the PNG signature, as for `IconPNG` |
| `pixel_limit` | The most pixels allowed, in addition to the limit of 8192 on each side |
| `frame` | The expected width and height in an icon file, otherwise `None` |
| `allows` | The caller's check of work and memory for this many pixels, before unpacking |
| `inflate_zlib` | Loom's unpacker with the exact byte count for all rows, including the filter bytes |

## Tests

`cargo test --release` compares the dimensions, every pixel byte and refusals with the answers of Swift in `tests/swift.bin`. The pictures use stored zlib blocks so the test can run without Loom.
