---
description: Check the current change and identify or run relevant tests
argument-hint: "[--base <rev>] [--run-tests]"
---
# Check the current change

$ARGUMENTS

1. Read [AGENTS.md](../../AGENTS.md) and [START_HERE §7](../../docs/START_HERE.md#7-testing). For markup alone, review live day and night shots and run `python3 -B tools/lint-loom-check --ci`. Skip builds and test runs.
2. For Swift, run `tools/tgcheck --changed`. Forward only `--base <rev>` to include commits. Packages default to Debug. Add `--flavour release` for beta, stable and App Store conditions. Report missing Debug dependencies. Check new API availability with `tools/tgcheck --1013 <package>`.
3. Run `tools/tgdocs/tgdocs how "check a change before committing"` for the applicable lints, then `tools/tgprecommit $ARGUMENTS`. With `--run-tests`, run relevant Xcode suites separately.
4. Fix failures in scope. Report passes, failures and skipped checks with reasons.
