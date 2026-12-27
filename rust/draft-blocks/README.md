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
