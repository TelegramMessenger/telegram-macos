# telegram-characters

The rules for characters that Swift applies to every `String` and other modules need too.

- `cluster_end` finds the end of a `Character`.
- `is_same` compares two texts as `==` does, `canonical` gives the form with letters and marks apart, which can be the key of a map.
- `joins_the_last` and `joins_the_next` tell whether a letter changes the character beside it, `combining_class` gives the order of marks.

The tables are the ones of Unicode 17, as in Swift 6.4. An older Swift may split newer letters differently.

## Tests

`cargo test --release` asks for every letter of Unicode and for 200,000 random texts, and compares the hash of all answers with the Swift 6.4 results from macOS 27, adjusted for U+105C9 and U+105E4. Swift considers each equal to its two parts even on systems where Foundation leaves it whole.
