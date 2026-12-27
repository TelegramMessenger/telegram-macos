# telegram-rich-text-copy

Writes the HTML and RTF of one selection, as `RichTextCopy` does in InputView. The caller keeps the original text and the private clipboard data.

| `copy` | What it means |
| --- | --- |
| `text` | The selected text |
| `marks` | Half-open ranges in UTF-16 units and their styles, in the order supplied by the caller |
| `html`, `rtf` | Both strings, each with a separate 1 MiB allowance for encoded links |
| `is_styled` | Whether the clipboard should offer the two formats |

At each scalar the last mark of each style to start wins. Ties follow input order. A mark that starts inside a surrogate pair first applies to the next scalar.

## Tests

`cargo test --release` compares both strings with the answers of Swift in `tests/swift.txt` and checks the link limits.

`cargo run --release --example copy_speed -- 320 32` writes 320 lines 32 times. Use 4, 320 or 1200 for the mixed text and 20000 for the case with 40,001 marks. A repeat count of zero prints the two byte counts followed by the HTML and RTF.
