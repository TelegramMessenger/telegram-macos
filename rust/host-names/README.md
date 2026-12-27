# telegram-host-names

Writes the name of a site as the network wants it: `пример.рф` becomes `xn--e1afmkfd.xn--p1ai`. A name that no site can have is refused.

`to_ascii` follows UTS #46 as the URL reader of Swift's Foundation does. It lowers the letters, joins letters and marks, checks every label for its signs, joiners and directions, and writes labels that are not ASCII in Punycode. A label that is already written as `xn--` is read and checked too.

The tables have the letters of Unicode 16, as in Swift 6.4. A label has at most 63 bytes, a name 253.

## Tests

`cargo test --release` puts 215,000 letters in nine places of a name, makes 400,000 random names, and compares the hash of all answers with the one Swift 6.4.4 gave.
