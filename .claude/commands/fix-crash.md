---
description: Diagnose and fix a crash from a report or stack trace
argument-hint: "<report path or stack>"
---
# Fix a crash

$ARGUMENTS

1. Read [AGENTS.md](../../AGENTS.md) and run `tools/tgdocs/tgdocs how "fix a crash from a crash report"`. For raw reports, match the binary UUID to its dSYM before interpreting frames.
2. Trace the crashed thread to the first relevant app frame. Use `tools/tgdocs/tgdocs where LoomScreenRegistry` with the actual symbol, or supply a checkout-relative `path:line`. Match the source revision to the reported build.
3. Reproduce the failure, cover it with a regression test and fix the cause. Check similar call sites and [START_HERE §9](../../docs/START_HERE.md#9-common-bugs-and-how-to-avoid-them).
4. Run the relevant suite per [§7](../../docs/START_HERE.md#7-testing), `tools/tgcheck --changed` for Swift and `tools/tgprecommit`. Report the frame, cause, fix and evidence. Omit personal report data.
