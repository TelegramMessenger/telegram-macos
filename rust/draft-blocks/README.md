# telegram-draft-blocks

`convert` splits a draft into the blocks and runs used by the article editor.
Pass the original UTF-16 units and the marks in message order. All ranges
exclude their upper bound. Offsets follow NSString, even inside a surrogate
pair. Decode each text range separately, replacing unpaired surrogates.

- Swift keeps the entities. Each returned mark index refers to that input array.
  Use `Ignored` for unsupported marks, including mentions outside CloudUser.
  For links, mentions and dates, give equal Swift link strings the same
  `equality_key`. A merged run retains the first spelling of the link.
- Read blocks in order. A quote precedes its children. Advance to
  `children.end` after reading them. A code block has one plain run over
  its text. Swift reads collapse state and language from the source marks.
- Paragraphs refer to the flat run array. Use `Run::has` to read styles.
  Replace an emoji run with U+FFFC. Use its mark and alt text range together
  as the instance key within a draft. An emoji can span several styles or
  lines. Code and quote boundaries start new instances.

`cargo test -p telegram-draft-blocks` compares the result with Swift.
Each line of `tests/swift.txt` contains UTF-8 bytes in hex, the input marks
(kind, lower bound, upper bound) and the serialized Swift blocks and runs.
The recorder is in the pull request. Random cases use seed 4493.

Run `cargo run --release --example blocks_speed -- q745 100` for 745
paragraphs with every fourth paragraph quoted. Use p10 for ten formatted
paragraphs or p0 to read guidelines.md from the current directory. A repeat
count of zero prints the result for comparison.

## From editor blocks to message text

Call `outgoing::compose` once with concatenated UTF-8 bytes and a flat
sequence of `Part` values in document order. Only `Run` and `Code` consume
bytes. Their `end` is the exclusive byte offset from the start of the buffer.
Do not insert separators into the input.

- Emit `Paragraph` even for an empty paragraph, then its runs. Skip formula
  and button runs. Use emoji alt text (empty if missing) instead of the
  placeholder, even when the file ID cannot be parsed. Set `emoji` only for
  an ID parsed by Swift as Int64. Set `link` when a link is present. Style
  bits are `1 << style as u8`, as in `Run::has`.
- Emit one `Code` for the raw text of all its runs, ignoring their attributes.
  Surround quote children with `Quote` and `EndQuote`. Omit other blocks.
- The result owns the joined text and the ordered attributes before
  ChatTextInputState sorts them. Ranges are half-open UTF-16 offsets.
  `Emoji`, `Link` and `Pre` index three separate Swift arrays, each starting
  at zero. Append a file ID for every emoji flag, a link for every link flag
  and an optional language for every code block, including empty inputs.
  Swift resolves these payloads, generates instance IDs and builds entities.

Invalid UTF-8, cuts inside a scalar, backwards or incomplete ranges, unknown
styles, misplaced runs and unbalanced quotes return `None`. So does failure
to reserve storage or a sum of byte and part counts above `u32::MAX`.
On any refusal or packing failure, keep the original blocks and run the
whole Swift conversion on them. A successful empty message is distinct.

`tests/outgoing.txt` records Swift results. Each row has four fields separated
by `|` — input bytes in hex, parts, output bytes in hex and ordered spans.
The recorder and timing commands are in the pull request. Run
`cargo run --release -p telegram-draft-blocks --example outgoing_speed -- 0`
with rows on stdin to compare and print replies. A positive repeat count
prints microseconds per call including conversion to and from numeric records.
