# telegram-text-runs

Joins the formatting marks of one chat message before layout.

- `runs` takes the marks in the order in which `ChatTextSpans` applies them. Each range starts at `lower` and ends before `upper`, in UTF-16 units. Empty and reversed ranges do nothing. The caller clips the ranges to the message.
- `Style` holds the flags to set and the fields to replace. Equal inks and quotes must have equal indices. Zero is a valid index. An icon sets `reset` to clear the style before it sets its emoji.
- The last active mark for each field wins. Bold and italic together override the face. Adjacent runs join only when the full styles agree, before that choice of face.

## Detected links

`links::overlay` takes the message length, the existing runs with their kinds, the existing links and the detected links. All offsets are UTF-16. It ignores empty and out-of-bounds detections and returns `None` if a detection cuts through an emoji.

Each output run identifies the input run to copy, or `None` for the default style. Set the detected link color when `recolor` is true. Each output link indexes the original links followed by the detected links, including skipped entries in the numbering.

## Bold marks

`bold::bold` takes a text with `**` around its bold parts, the UTF-16 lengths of its spans and any ranges in it, such as links or formats. It returns the text without the marks and the pieces between them, cut where a span ends. A piece names its span, its place before (`source`) and after (`lower`, `upper`) and whether it is bold. The ranges that aren't empty come back moved, with their index. A last mark without a partner goes and makes nothing bold.

Two stars before a letter that extends them, such as U+0301 or U+200D, stay in the text, as in Foundation's search on the Mac. A text without marks is borrowed and keeps its spans, empty ones too. The answer is `None` if the lengths don't add up to the text.

`tests/bold.txt` holds answers of Swift. Set `BOLD_CASES` to a longer recording for more.

## Tests

`cargo test --release` compares the count and hash of the runs with the answers of Swift in `tests/swift.txt`. Each line gives the kind of message, its size or seed, the count and the hash. For code, the size counts the colours, with one more mark for the whole block.

`cargo run --release --example runs_speed -- code 4095 100` builds the marks, joins them and reads every field of every run 100 times. It prints the total time in nanoseconds and the line it checked.

## Profile text and pinned previews

`segments::pieces` takes the UTF-16 length and the layers of one text in application order. The text stays with the caller. Give equal faces and colors the same combined key, with zero for the default. Use object identity for links, stickers and quotes, and string equality for code languages.

For a profile, pass a base layer per nonempty span. Combine the two underline formats. A formatted date overrides a link. An embedded object that is not a sticker clears the previous sticker. Use a boundary for unrelated formats and omit missing locations.

For a pinned preview, Swift still rejects unsupported styles, filters invalid runs and placements and resolves plain runs, faces and ink. A run containing a drawn emoji has clear ink and no intrinsic strike. Use separate layers for strike marks, spoilers and placed emoji.

Each output piece includes the effective style and whether it continues the preceding piece. Decode each range separately before joining, since a boundary may split a surrogate pair. Register all placed emoji before taking the first 512 joined preview records. If a key or range cannot be represented, keep the original text and use the Swift calculation.

The test reads the saved answers in `tests/segments.txt`. Set `SEGMENT_CASES` to a longer recording for additional seeds.
