# Quote slices

The crate projects the annotations of one folded chat message onto its paragraphs. It uses UTF-16 offsets and retains each surviving annotation's original index. Swift can use those indices to rebuild its text and presentation objects.

The splitter sees quote and code marks in position order. It sorts only the block marks when their starts arrive out of order and keeps the source order for equal starts. It trims one leading U+000A where the Swift splitter does. Empty ranges are dropped. Links, ordinary marks and runs are clipped to each slice in source order. An emoji is kept only when a slice contains its entire nonempty range. A run with an emoji follows that emoji into its slice and uses its new local ordinal.

## Prepared words

The input header contains UTF-16 length, a flag for an initial U+000A, and the counts of runs, marks, links and emojis in that order. Ranges use start and length.

| Input | Following words per item |
| --- | --- |
| Run | Start, length, zero for no emoji, or source emoji index plus one. An unrepresentable ID may use u32::MAX. |
| Mark | Start, length, zero for an ordinary mark. For quote and code use 1 + end-is-LF + 2 × start-is-LF. |
| Link and emoji | Start, length. |

Call project_words with a single prepared buffer, or project with its four borrowed slices. The first output word is the slice count. Each slice contains start and length, then four counted groups in emoji, run, link and mark order. Each returned item gives its source index, local start and length. Runs add the local emoji index plus one, or zero. An empty run group reconstructs as a plain Swift span. The word representation carries no strings or style payloads.

## Comparison

~~~sh
cargo test --offline --locked -p telegram-quote-slices
cargo test --offline --locked --release -p telegram-quote-slices
cargo build --offline --locked --release -p telegram-quote-slices --example quote_lab
python3 quote-slices/compare.py --rust target/release/examples/quote_lab --fixtures external-fixtures --out scratch/quote-slices --copies
~~~

Run from the rust workspace. On Windows use quote_lab.exe. The Rust tests contain 26 exact replies recorded from Swift. The comparison script checks the independently generated corpus against the recorded digests. Pass --swift with the external Swift reference executable to check the reconstructed Swift objects too. The corpus and generator are defined in the handoff for the original Swift function. [Reference Swift source](https://github.com/TelegramMessenger/telegram-macos/blob/ab2bb96c8262dabc99d47bcdf4d6d28e60b8d803/packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextSpansBlocks.swift#L226-L287)
