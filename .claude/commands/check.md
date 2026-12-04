---
description: Typecheck, lint and list or run the tests that cover the current change
argument-hint: [--base <rev>] [--run-tests]
---
# Check the current change

Arguments: $ARGUMENTS

1. `tools/tgcheck --changed` (add `--base <rev>` for committed work): typechecks every touched Swift target in seconds against an existing Debug DerivedData, and the app target in the debug and release flavours when `Telegram-Mac/` files changed. Code under `#if !DEBUG`, `BETA`, `STABLE` or `APP_STORE` in a package is only checked with `--flavour release`. If it says no DerivedData has the dependencies, report that instead of starting an app build.
2. `tools/tgprecommit $ARGUMENTS`: forbidden files, comments in added code, UTF-16 strings, localization accessors, dependency and host lints, doc links. It ends with the tests that cover the change.
3. Run the listed `swift test` and `testcache.sh` commands (or pass `--run-tests`). xcodebuild suites (`run-tests.sh`) need a warm slot; run them only when the change is in that package's tested code.
4. For new AppKit or Core Animation API uses, `tools/tgcheck --1013 <package>`.
5. Fix what fails and report each check's result in one line.
