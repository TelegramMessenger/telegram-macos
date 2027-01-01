# telegram-characters

The rules for characters that Swift applies to every `String` and other modules need too, with one exception for `cluster_end`.

- `cluster_end` finds the end of a `Character`.
- `is_same` compares two texts as `==` does, `canonical` gives the form with letters and marks apart, which can be the key of a map. `composed` gives the short form, NFC.
- `joins_the_last` and `joins_the_next` tell whether a letter changes the character beside it, `combining_class` gives the order of marks.
- `extends_the_last` is true for a mark that hides the letter before it from Foundation's search, such as `text.contains("\u{fffc}")`.

The tables are the ones of Unicode 17, as in Swift 6.4. An older Swift may split newer letters differently.

The exception: `cluster_end` joins consonants with all 20 [conjunct linkers of Unicode 17](https://www.unicode.org/Public/17.0.0/ucd/DerivedCoreProperties.txt). Swift knows only six of them, so it splits a Khmer `ក្ស` or a Myanmar `က္က`, and here each is one character. `NSString` keeps them whole too.

## Tests

`cargo test --release` asks for every letter of Unicode and for 200,000 random texts, and compares the hash of all answers with the one the standard library of Swift 6.4.4 gave. The random texts contain only one linker, U+094D, which Swift knows too. `tests/rules.rs` checks the 14 that Swift does not know. Foundation differs from it. On macOS 27 it leaves U+105C9 and U+105E4 whole, which `==` takes apart. On Linux it leaves all 20 letters of Unicode 16 whole, searches with the marks of Unicode 15 and composes some texts wrongly, for example 가 with U+11A8.

## Word ranges

`word_ranges` returns UTF-16 ranges relative to the original text, including when asked about a slice. `search_tokens` separates parts of names and addresses containing letters. `cloud_words` takes pairs of UTF-16 offsets and milliseconds. It returns absolute ranges and times in seconds. Offsets that go backwards or exceed the text give an empty list. Times that go backwards stay at the last time, as in Swift.

These functions follow the Linux and Windows path in `WordRanges.swift`. They handle common Latin, Cyrillic, Greek, Hebrew and Arabic text. If a function returns `None`, run the existing platform operation on the entire request. This includes dictionary segmentation such as Thai and Chinese, unsupported marks and malformed UTF-16. The Mac uses its own tokenizer.

`word_data.rs` uses the [Unicode 17 word break properties](https://www.unicode.org/Public/17.0.0/ucd/auxiliary/WordBreakProperty.txt), [Alphabetic](https://www.unicode.org/Public/17.0.0/ucd/DerivedCoreProperties.txt) and [numeric types](https://www.unicode.org/Public/17.0.0/ucd/extracted/DerivedNumericType.txt). The ranges cover a subset. Colon separates words as in Foundation. See [the Unicode license](LICENSE-Unicode.txt).
