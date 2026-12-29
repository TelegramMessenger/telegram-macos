# clipboard-format

This crate handles Linux clipboard format names and text. `DesktopClipboardFormat` calls it through
TelegramRust to decode Latin-1 and UTF-16.

Run `python3 rust/clipboard-format/compare.py <build folder>` on Linux. It compares Rust with the Swift
implementation before the switch. The checkout needs the Git history through `6196563b`.

`--record` writes the fixed cases to `tests/recorded.txt` only if all answers agree. Foundation on
macOS can reject a percent escape such as `%A9` in a private format name where Linux inserts U+FFFD.
