# telegram-phone-numbers

Reads a phone number as people type or paste it and writes it in the international form of its country. `PhoneNumber::new` takes up to 249 UTF-16 units with the calling code first, `shown` keeps the digits as they were typed.

`python3 -B tools/phone-numbers` writes `src/table.rs` from the metadata of libphonenumber, whose license is in `LICENSE`. `tests/swift.txt` holds texts with the answers of Swift 6.4.4.
