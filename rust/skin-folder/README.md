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

## Component reference

`components::reference(source, docs)` takes the expanded, bundled Telegram source and the text of `prelude.md`. It returns components in source order with one-based lines, borrowed definitions, parameters and summaries, plus the constants and their roles. `Reference::markdown` writes the complete components topic. The caller retains the two input strings. If a character beside `content` needs a Unicode word classification that the scanner cannot decide, the caller must keep both inputs and use Swift for the whole reference.

`tests/components.rs` checks the output of `LoomPreludeComponents.parse`, `parseConstants` and `markdown` from `PreludeComponents.swift`.

## Skin contract catalog

`contracts::parse` reads the app’s bundled UTF-8 `contracts.json` once. Keep the text alive while using the catalog.
The dictionary key names a contract. Use `component` for its preview name, `path` for the chain from child to base,
`forwarding` for the declarations appended to the prelude and `markdown` for the contract table.

Swift decodes contracts and links independently. A bad field empties its entire table while the other table can still
load. Use the original Swift reader on `None`. This includes a missing or invalid root, non-NFC dictionary keys
and numbers with a decimal point or exponent. The catalog uses integer literals for versions and event arities.
Passing other spellings through the folder writer’s floating-point conversion can round them. The compiler still checks the contract rules.

`cargo test --release --test contracts` compares the declarations and table with the Swift output in `tests/contracts.txt`.
