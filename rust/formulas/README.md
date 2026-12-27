# telegram-formulas

Reads formulas written as in TeX. A string goes in, one flat list of atoms comes out, or the same error as in Swift.

`read` is the reader of messages, `read_for_authoring` refuses a line break that would not be drawn. Every list of atoms lives in one arena, the names and signs in one string.

The limits are the ones of Swift: 64 levels of nesting and 100,000 cells in a table. New is a limit of 16 MB for one formula.

## Tests

`cargo test --release` compares 30,000 formulas with the answers of Swift recorded in `tests`.

`python3 compare.py OUT` builds the Swift reader of this repository and the crate into the folder `OUT` and compares them on the same formulas and on 100,000 random ones. `--seed` and `--count` choose others, `--time` measures both, `--revision` takes the Swift reader from an older commit.

The characters follow the tables of `../characters`, the ones of Unicode 17, as in Swift 6.4. An older Swift may split newer letters differently.

## Origin

Translated from [SwiftMath](https://github.com/mgriebling/SwiftMath) by Mike Griebling, which was translated from [iosMath](https://github.com/kostub/iosMath) by Kostub Deshmukh, with the changes made in Telegram. Both are under the MIT licence, see `LICENSE`.
