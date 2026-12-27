# telegram-skin-folder

Converts a skin folder to one source file and back, as LoomSkinFolder does in LoomTelegram.

| Item | Meaning |
| --- | --- |
| `Files` | Relative names and UTF-8 texts after the caller reads the folder |
| `Versions` | Current component contract versions, by name |
| `pack` | Join the files into sorted `.tgskin` JSON. Explicit versions take precedence. |
| `split` | Extract the sources and try the editable parts. Keep the metadata in `skin.json` if the parts would change it. |

The caller keeps file access, path checks, the 4,096-file and byte limits, and compilation. Splitting checks source names before constructing paths. It checks the metadata by packing the parts again. Source texts pass through unchanged.

## Tests

`cargo test --release` compares both directions and errors with `tests/swift.txt`. Each group gives input files or a package, then the expected package, files or error. Fields are tab-separated with backslash escapes.

`cargo run --release --example folder_speed -- DIR pack 10` checks the result and prints nanoseconds per conversion. Use `split` for the other direction. The Swift recorder in the pull request prepares `DIR` with `input/`, `output/`, `versions` and the packed `skin`.

Use a repeat count of zero to compare once without timing.
