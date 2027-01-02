# telegram-export-text

Writes the text of an exported chat, with the same bytes as the Swift files `ExportOverviewWriter`, `ExportHTMLAssets`, `ExportHTMLTemplate`, `ExportJsonWriter` and `ChatExportName` on macOS. It gets values and gives back bytes; creating folders and writing files is left to the caller. No outside packages, no unsafe code.

```rust
use telegram_export_text::Node::{Integer, Object, Text};
use telegram_export_text::{ExportName, JsonText, LengthUnit, list_page};

let page = list_page("Contacts", None, &entries);

let mut json = JsonText::new("Here is the data you requested.");
json.begin_chats("This page lists all chats.");
json.begin_chat("Friends", "private_group", 7);
json.message(&[Object(2), Text("text"), Text("Hi"), Text("id"), Integer(1)]);
file.write_all(json.bytes())?;
json.clear();

let name = ExportName::file("a/b.pdf", "12_", "txt");
let free = name.names(LengthUnit::Bytes).find(|name| !folder.join(name).exists());
```

| Function | What it does |
| --- | --- |
| `escape` | Makes a text safe for a page, an attribute, a string of a script or the address of a local file (`Marks`) |
| `index_page`, `profile_page`, `list_page`, `stories_page`, `chats_page` | The overview pages, written once into one buffer |
| `instant_page_html`, `instant_page_text` | The blocks of a rich message as the HTML of the page and as plain text, as `ChatExportHtmlWriter.swift` does; the caller draws pictures and videos |
| `userpic`, `Template::render`, `style`, `script` | The parts that the pages of messages use too |
| `JsonText` | The JSON file in parts, so that one message at a time is in memory; `messages` takes many at once and writes them on several threads |
| `ExportState`, `ExportSelection` | The steps of a running export: what an update or a cancel asks for, which messages are exported and which are the newest N, as `ExportState.swift` and `ChatExportSelection.swift` do |
| `ExportName` | Names for files and folders: `component` for one suffix, `names` for `x`, `x_2`, `x_3` and so on |

## What the caller can rely on

- No text becomes markup or script, and no name leaves its folder. Bidirectional control characters (`U+061C`, `U+200E`, `U+200F`, `U+202A`–`U+202E`, `U+2066`–`U+2069`) are replaced with `_` on every system, not only Windows, so an exported filename cannot reverse its visible extension; this intentionally changes 108 of the 6,212 recorded Swift hashes in `tests/swift/answers.txt` (2 letter-range entries and 106 name cases containing those characters). The prefix and the suffix of a name are the caller's own, the values of `Template::render` and the colors of `style` go in as they are.
- `escape` gives back the same text without a copy if there is nothing to change.
- A JSON value is a flat list of nodes: `List(2)` is followed by two values, `Object(2)` by two pairs of a `Text` and a value. Keys are sorted; the order is the one of Swift for small letters and `_`, which are all that the app uses.
- A value with a number that isn't finite, deeper than 512 levels or with missing nodes is written as `[]` or `{}`, as Swift does.
- Numbers have up to 17 digits, as on macOS. Foundation on Linux and Windows writes the same values with fewer.
- Which `LengthUnit` a volume has is asked by the caller. `fits_everywhere` says when it doesn't matter.

The templates are the files in `packages/ChatExportUI/Sources/ChatExport/Templates`, there is no second copy.

A text of somebody else that shares a line with the page's own words (a poll answer before its votes, a forwarded name, a sender before `via @bot`, a checklist item) and a poll question stand in `<bdi>`, so a right-to-left text keeps our words where they are. Swift didn't write these tags.

## Tests

`tests/swift/answers.txt` holds a hash of what Swift writes for every letter in use and for 6,000 random inputs, a part of them damaged. `EXPORT_TEXT_CASES` names a file for the inputs, `EXPORT_TEXT_ANSWERS` one with other answers, `EXPORT_TEXT_SEED` and `EXPORT_TEXT_COUNT` choose other inputs.

```sh
cargo test -p telegram-export-text
python3 rust/export-text/tests/swift/steps.py 1000000 1
cargo run --release -p telegram-export-text --example export_text_speed -- marks 100000000 5 /dev/null
python3 rust/export-text/tests/swift/instant_page.py 1000000 1
```
