# Crash reports

How a crash gets from a user's Mac to a symbolicated stack, and how to turn it into a fix. The recipe is `tgdocs how "fix a crash from a crash report"`.

## The flow

1. **The app finds the report.** `CrashReportStore` (`packages/FeatureScreensUI/Sources/FeatureScreensUI/CrashReports/CrashReportStore.swift`) scans `~/Library/Logs/DiagnosticReports` for this executable's `.ips` files that are newer than the handled mark (`crashReports.handledUntil.<environment>` in user defaults; the first launch sets the mark to now). A second store watches Dictator's reports. Both are created in `Telegram-Mac/packages-integration/hooks/ChatListUIHooksInstall.swift`.
2. **The chat list shows a card.** The `chatList.crashReportCard` app action (registered in `Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift`) feeds the "Telegram quit unexpectedly" card. Clicking it opens the crash bot (`crashReportsBotUsername`) with the reports attached; clicking or dismissing marks them handled. The App Store build is sandboxed, so it never sees the system reports and shows no card.
3. A separate crash marker supports recovery on the next launch.

- TelegramCore, Postbox, LoomNative and MtProtoKit are linked into `SharedCore.framework`, so their frames need `SharedCore.framework.dSYM`, not the app's.

## Symbolicate a raw report yourself

1. Match the app version and build to your local archive.
2. Compare the UUIDs in the report with `dwarfdump --uuid` on the corresponding dSYMs.
3. Each frame has an `imageIndex` and an `imageOffset`. With `base` from `usedImages[imageIndex]`:
   ```
   atos -arch arm64 -o Telegram.app.dSYM/Contents/Resources/DWARF/Telegram -l <base> <base + imageOffset> …
   ```
   Use `x86_64` for Intel reports and the SharedCore DWARF for SharedCore frames.

A local Debug build needs no step: ReportCrash symbolicates with the local dSYM.

## From the stack to the fix

- `tgdocs where <Type>` or `tgdocs where <path>:<line>` finds the code and the owning module; `tgdocs module <Name>` gives its tests and the command to run one class.
- Check the patterns in [START_HERE §9](START_HERE.md#9-common-bugs-and-how-to-avoid-them): UI objects released on a background queue, exclusivity traps after code moved into a package (packages check exclusivity at run time, the app doesn't), APIs newer than macOS 10.13 without `#available`.
- Legacy UI code (LoomNative's legacy views) gets only the minimal crash fix.
- Add a test that crashes before the fix and passes after it. For a crash in a hosted view or list, add a `LoomUITests` or package snapshot test case.
