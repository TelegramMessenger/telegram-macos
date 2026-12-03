---
description: Fix a crash from a crash report or stack trace
argument-hint: <crash report path, text or stack>
---
# Fix a crash

## Report
$ARGUMENTS

---

1. Run `tools/tgdocs/tgdocs how "fix a crash from a crash report"` and follow it. A raw `.ips` needs symbols first: `docs/CRASH_REPORTS.md`.
2. Read the crashed thread top down to the first frame in our code. For each frame: `tools/tgdocs/tgdocs where <Type or function>` or `tgdocs where <path>:<line>` (the lines around it and the owning module).
3. Match the build: the report's build number is a beta; if the lines moved, read the code at that commit.
4. Name the cause before changing code (common ones: a background queue releasing UI objects, `inout` exclusivity traps in packages, a force unwrap, an API newer than macOS 10.13, `docs/START_HERE.md` §9). Legacy TGUIKit code gets only the minimal fix.
5. Write a test that crashes before the fix (`tgdocs module <Name>` prints the test command), fix it, then `tools/tgcheck --changed` and `tools/tgprecommit`.
6. Report the cause with the frame that proves it, the fix, the test, and whether other call sites share the pattern.
