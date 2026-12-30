# file-rules

This crate implements file type filters and suggested save names for desktop file dialogs.
On Linux and Windows the app uses this crate for suggested names. Filters still run in Swift.

Run `python3 compare.py <build folder>` from this directory to compare the Rust crate with the original Swift rules.
The comparison needs `DesktopFileRules.swift` and `PlatformDownloadName.swift` in local Git history at
`34873a411a2d95a35e00ca648d99abdb007d7808`, the last revision before #8724 restored the Rust call.
Use `--count 0` for only the fixed cases. With a positive count, seed 1 also tests every Unicode scalar.
Both programs read the same batch from `cases.in`. The build folder keeps the last batch and its answers.
`--record` replaces `tests/recorded.txt` with the fixed cases only after the whole run agrees.
