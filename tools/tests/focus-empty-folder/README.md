# Focus folder empty state

Run `python3 tools/tests/focus-empty-folder/run.py` from the repository root.
Pass `--telegram-ios-source /path/to/telegram-ios` to use an existing checkout.

The test compares the selected folder with the same folder before Focus
filtering. It checks when to display the Focus explanation instead of the
ordinary empty state. The [Loom screenshots](../focus-visuals/PR.md) show
both variants. Verify VoiceOver and the edit link in the running app.
