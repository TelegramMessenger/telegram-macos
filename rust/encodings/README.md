# telegram-encodings

Turns the bytes of old documents and contact cards into text.

- `utf8` and `utf16` read Unicode text and refuse a broken one.
- `CodePage` reads the code pages of RTF. An unknown code becomes U+FFFD.
- `Charset` reads the charsets that a contact card names: ISO 8859, Windows, KOI8, Mac Roman, Shift JIS, EUC-JP, GB 18030, Big5 and EUC-KR. An unknown or cut code refuses the whole text.

Both read Shift JIS, GB 18030, Big5 and EUC-KR from the same four tables in `src/tables`. Where the two differ, the difference is a line in `src/charsets.rs`: GB 18030 has newer letters in 101 places and codes of four bytes, EUC-KR has only the part from A1 to FE, and all charsets are read alike on every system, while a code page follows Windows there.

## Tests

`cargo test --release` compares with recorded answers of Swift.

- `tests/charsets.rs` reads every code of one and two bytes in all charsets, every code of four bytes in GB 18030 and of three in EUC-JP.
- `tests/encoding.rs` reads the code pages and the Unicode forms, whole, cut and damaged.
