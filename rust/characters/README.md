# telegram-characters

The rules for characters that Swift applies to every `String` and other modules need too.

- `cluster_end` finds the end of a `Character`.
- `is_same` compares two texts as `==` does, `canonical` gives the form with letters and marks apart, which can be the key of a map. `composed` gives the short form, NFC.
- `joins_the_last` and `joins_the_next` tell whether a letter changes the character beside it, `combining_class` gives the order of marks.
- `extends_the_last` is true for a mark that hides the letter before it from Foundation's search, such as `text.contains("\u{fffc}")`.

The tables are the ones of Unicode 17, as in Swift 6.4. An older Swift may split newer letters differently.

## Tests

`cargo test --release` asks for every letter of Unicode and for 200,000 random texts, and compares the hash of all answers with the one the standard library of Swift 6.4.4 gave. Foundation differs from it. On macOS 27 it leaves U+105C9 and U+105E4 whole, which `==` takes apart. On Linux it leaves all 20 letters of Unicode 16 whole, searches with the marks of Unicode 15 and composes some texts wrongly, for example 가 with U+11A8.
