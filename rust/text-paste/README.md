# Formatted paste

`paste(&runs)` converts the checked spans of one paste to text, UTF-16 style ranges
and attachment indices, like `RichTextPasteCore/PastedText.swift`. The caller supplies
valid UTF-8, sets the two line flags for nonzero styles and keeps the attachment data.
The document helper still owns parsing, validation and size limits.

Empty spans and trimmed outer newlines contribute no marks or attachments. Adjacent
pieces of a link join by exact URL bytes before the label check. Bold, italic and
strikethrough keep their individual span ranges inside the link, and underline on a
link is dropped. The comparison tries the target as written, then at most one percent
decoding. Invalid UTF-8 cannot match a valid label. Retained links borrow the original
target and follow all other styles.

Run `cargo test --locked -p telegram-text-paste` in `rust/`. Each line in
`tests/swift.txt` holds the input runs, output text, ordered styles and attachment
indices separated by pipes. Strings are UTF-8 in hex. A dash means no link.
The style answers include bold, italic and strikethrough on
linked spans for the current behavior.
The request includes the Swift recorder. The `paste_speed` example takes the line
count and repeat count. Zero repeats print the entire answer for comparison.
