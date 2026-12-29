# Screen examples

This crate collects source uses for one package. Pass the screen strings in the order the caller wants and supply the same set of known components and libraries as the Swift generator. The caller retains the screen IDs. Each screen result can be associated with its input by position.

Use `prelude_components(prelude)` to collect component names from the expanded prelude. It borrows the names from the source and follows the Swift screen example generator’s line and identifier rules. Combine the names with the built-in views before calling `Vocabulary::new`. Library names still come from the registry.

A use refers to a shared key and carries the one-based first line, the byte range of that trimmed line in the original string, and the number of distinct lines that use that key. Records are in first-use order within a screen. The same name on one line contributes one count. A literal modifier can contribute both its name and its name plus literal.

The Rust scan handles ASCII source lines. The result lists the original byte ranges of other lines for the existing Swift scanner. A screen containing CRLF is marked for Swift as a whole, since Swift splits on a newline character. A consumer merges those Swift uses by source order and key before choosing excerpts. Grapheme clipping and serialization can use the same Swift code. The library refuses batches over 8,192 screens or 32 MiB, as well as excessive result sizes. A caller can use the original path on refusal.

~~~sh
cargo test --locked -p telegram-screen-examples
cargo test --locked --release -p telegram-screen-examples
cargo build --locked --release -p telegram-screen-examples --example scan-packets
~~~

The comparison example uses local standard input and output, with one request frame per package after the vocabulary frame. It makes the byte transfer and reconstruction part of the measured comparison. The Swift reference driver in the pull request checks every per-screen use and the complete generated index.
