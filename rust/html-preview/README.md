# HTML bubble summaries

`summarize(&[u8])` returns the plain text and widget flag together. Its reference is `HTMLBubblePolicy.HTMLPreview`. It reads at most 4 MiB, repairs broken UTF-8 as Swift does and scans the tags once. It does not render HTML or decide which documents may load.

## Comparing with Swift

Run `python3 compare.py OUT` with Python 3.10 or later, Swift and Rust. Choose an output directory outside the Cargo workspace. Use `--source PATH` for a separate copy of `HTMLPreview.swift`. The default run compares the examples, the byte limits and 20,000 generated cases with seed 4493. Use `--seed` and `--count` for another run.

Each input record has a little-endian 32-bit byte count followed by the bytes. Each answer has the same layout for UTF-8 text followed by one byte for the flag. The script keeps both programs' answers in OUT and compares every byte.

`--record` writes the answers of Swift into `tests/swift.txt`, which stores the input, text and widget flag separated by vertical bars. Control characters in the input use backslash escapes. Review changes when switching Swift or Foundation versions. The current answers come from Swift 6.4 on macOS 27.

How a letter joins a space or an entity comes from `telegram-characters`. Swift 6.2.3 on Windows has older tables and answers differently for 110 rare letters.

`cargo test --release -p telegram-html-preview` checks the saved examples and the size and repair rules without invoking Swift.
