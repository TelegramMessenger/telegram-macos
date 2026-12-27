# Table columns, button rows and block gaps of a rich message

A move of pure functions of `packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageV2Layout.swift`: `column_widths`, `justified_buttons`, `hugging_buttons` and `spacing`. The caller measures the text and the buttons. The app doesn't call this crate yet.

`column_widths` returns `None` for a cell outside the columns, more than 2^20 columns or cells, or a number beyond 2^32; the caller then uses the Swift function.

`compare.py` runs these functions, cut out of the app's file, beside the crate:

~~~sh
cargo build --release -p telegram-rich-rows --example rich_lines
python3 rich-rows/compare.py target/release/examples/rich_lines
~~~
