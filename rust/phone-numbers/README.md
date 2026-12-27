# telegram-phone-numbers

Reads a phone number as people type or paste it and writes it in the international form of its country.

- `PhoneNumber::new` reads up to 249 UTF-16 units with the calling code first: separators, letters of a keypad, Arabic, Persian and full-width digits, extensions, `tel:` links. `None` means that the text isn't such a number.
- `international` gives `+7 999 123-45-67`, `region_code` the country, `calling_code` the number after the plus.

The rules of a country are read when its first number comes and stay in memory. `src/table.rs` holds them in the form of `PhoneNumberTable.swift`. `python3 -B tools/phone-numbers` writes both files from the metadata of libphonenumber, whose license is in `LICENSE`.

## Tests

`cargo test --release` compares 4,855 texts with the answers of Swift 6.4.4 in `tests/swift.txt`: a number of every calling code, the cases of `PhoneNumbersTests` and 4,000 random texts. `cargo run --release --example phone_speed` measures.
