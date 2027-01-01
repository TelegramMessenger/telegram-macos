# telegram-document-records

The messages between the app and the helper process that opens documents, and the contact cards that the helper reads.

- `Request` and `Reply` are what is asked and answered. `Text`, `Inline` and `Contact` are the answers, `Page`, `RasterFrame`, `NaturalFrame`, `Preview`, `Favicon` and `Wallpaper` belong to pictures and PDF pages.
- `read_marks`, `Subject` and `Metadata` read the records that are written as JSON, with the rules of Swift's `JSONDecoder`.
- `contact` and `cards` read vCard 2.1, 3.0 and 4.0.
- `Markdown` checks a prepared text and its tree, `is_safe_link` and `host` check a link.
- `crop` cuts a subject out of its picture.

A record is read from bytes that may come from a broken or hostile process. It is checked while it is read, and only a valid one can be made. Texts, pictures and files stay in the message: the record points into it, only a JSON text with escapes is copied. The bytes are the ones Swift writes.

Sizes that a caller needs are in `limits`. Three of them are stricter than in Swift:

- `cards` takes 256 KB, as `contact` does.
- The 16 MB for the strings of a prepared text include the hints of its code, counted in every run like links.
- `crop` gives only a subject that can be sent, so none with a side over 4,096.

## Tests

`cargo test --release` compares 56,500 examples with the answers of Swift recorded in `tests/swift.hashes`. Many of them are cut or damaged. `tests/limits.rs` checks every limit from both sides, `tests/damage.rs` cuts records at every byte and changes every byte to every value.

`python3 compare.py OUT` builds the Swift reference and the crate independently. It needs Git history through [the Swift implementation](https://github.com/TelegramMessenger/telegram-macos/commit/a12b576316b31f77e4b8670e3c0385fdd161de5f). Each build stages the Swift sources in a fresh directory. Use `--revision` for another revision with the same Swift APIs and original vCard URL rule. The comparison rejects imports of TelegramRust because those versions call the Rust code under test for contact cards, links and cropping.

The reference applies [the URL correction](https://github.com/TelegramMessenger/telegram-macos/pull/9460) to the Swift contact reader. It keeps semicolons in URL fields while rejecting an empty prefix. It also gives an `x-apple:` profile its user name, gives an address its region and postcode, and leaves out an address without any part. A formatted postal address (`LABEL`) does not replace the address type. It shows the number of a phone written as a `tel:` address. Before matching messenger accounts, it decodes percent escapes once in `IMPP` names with the `xmpp:`, `skype:`, `aim:`, `msnim:`, `ymsgr:` or `x-apple:` scheme. It leaves names starting with `//` alone. It matches vCard group names without regard to ASCII case when looking up custom labels. Only the property header signals a quoted-printable soft break. The historical Swift character sets are unchanged. The Rust tests in `tests/limits.rs` cover [Windows-1255 and Windows-1256](https://github.com/TelegramMessenger/telegram-macos/pull/9436) separately.

`--seed` and `--share` choose the examples. `--time` measures both implementations. The [original answers came from Linux](https://github.com/TelegramMessenger/telegram-macos/pull/4700). The fixture now includes the URL correction above and [three seed 1 records](https://github.com/TelegramMessenger/telegram-macos/commit/83dd0ecd6d4d21f105f88aa4f98d2d1c79ab909e) updated to follow [Mac Shift JIS decoding](../encodings/README.md) on every platform.

`--record` replaces the fixture with local Swift answers alone, which can undo intentional changes even on Linux. Run `python3 compare.py OUT --seed 1 --share 1` first and review the differences.
