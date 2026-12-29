# file-rules

The rules of the desktop file dialogs as `DesktopFileRules` in `PlatformServices/DesktopFileRules.swift` has them: the
filter of the file types and the name a save dialog suggests. The app does not call this crate yet.

`compare.py <build folder>` builds that Swift code and this crate and compares their answers.
Use `--count 0` for only the fixed cases. With a positive count, seed 1 also tests every Unicode scalar.
Both programs read the same batch from `cases.in`. The build folder keeps the last batch and its answers.
`--record` replaces `tests/recorded.txt` with the fixed cases only after the whole run agrees.
