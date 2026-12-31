# Table layout in Instant View and rich messages

## Rows covered by a cell from above

A row can have no cells of its own and still need space. When a measured cell ends on that row, the reader now advances by the height still needed to fit the cell. A placeholder without a measurement does not make an empty row taller.

For example, a 100-point cell spans two rows. The second row has no cells of its own. A 40-point cell follows. With a one-point border, both layouts place the cells at y = 0.5 and 100.5 and report a total height of 141. The old reader placed both at 0.5 and reported 41.

The [approved correction](https://github.com/TelegramMessenger/telegram-macos/issues/4493#issuecomment-8263856848) changes five values in the [recorded Swift answers](tests/swift.txt). Line numbers start at one and cell indices at zero. Values below are in points.

| Line | Reader field | Before | After |
| --- | --- | ---: | ---: |
| 2 | Table height | 22 | 102 |
| 12 | Table height | 140.6 | 144.8 |
| 15 | Table height | 48.7 | 81.2 |
| 15 | Cell 2 y | 18.9 | 51.4 |
| 21 | Table height | 10.1 | 89.8 |

Each new value matches the rich message answer on the same line. The rich message answers stay unchanged. Line 5 keeps the old reader height because only an unmeasured placeholder ends on its empty row.

The comparison in [tests/swift.rs](tests/swift.rs) also checks the earlier [correction for spans that end together](https://github.com/TelegramMessenger/telegram-macos/pull/9348). It verifies the original height bits before applying those corrections.
