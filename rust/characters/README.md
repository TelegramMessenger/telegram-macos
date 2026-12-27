# telegram-characters

The rules for characters that Swift applies to every `String` and other modules need too.

- `cluster_end` finds the end of a `Character`.
- `is_same` compares two texts as `==` does, `canonical` gives the form with letters and marks apart, which can be the key of a map.
- `joins_the_last` and `joins_the_next` tell whether a letter changes the character beside it, `extends_the_last` leaves out joiners and marks with a width of their own, `combining_class` gives the order of marks.

The tables are the ones of Unicode 17, as in Swift 6.4. An older Swift may split newer letters differently.

## Tests

`cargo test --release` asks for every letter of Unicode and for 200,000 random texts, and compares the hash of all answers with the one Swift 6.4 gave on macOS 27. Foundation on Linux leaves 18 letters of Unicode 16 whole, although `==` takes them apart there too.
