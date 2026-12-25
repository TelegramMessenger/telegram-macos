# Crash reports

How a crash gets from a user's Mac to a symbolicated stack, and how to turn it into a fix. The recipe is `tgdocs how "fix a crash from a crash report"`.

## The flow

1. **The app finds the report.** `CrashReportStore` (`packages/FeatureScreensUI/Sources/AppRecovery/CrashReportStore.swift`) scans `~/Library/Logs/DiagnosticReports` for this executable's `.ips` files that are newer than the handled mark (`crashReports.handledUntil.<environment>` in user defaults; the first launch sets the mark to now). A second store watches Dictator's reports. Both are created in `Telegram-Mac/packages-integration/hooks/ChatListUIHooksInstall.swift`.
2. **The chat list shows a card.** The `chatList.crashReportCard` app action (registered in `Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift`) feeds the "Telegram quit unexpectedly" card. Clicking it opens the crash bot (`crashReportsBotUsername`) with the reports attached; clicking or dismissing marks them handled. The App Store build is sandboxed, so it never sees the system reports and shows no card.
3. **The crash service symbolicates.** The service lives in the private deploy repository (`../deploy`, `crash-service/`, with its own README). Every deploy uploads the archive's dSYMs to a dSYM channel and indexes their UUIDs (`upload-dsym.sh`); the bot looks up each image UUID in that index, runs `atos` in a sandbox and posts `<report>.symbolicated.txt` with the raw `.ips` to the crashes channel. The post names the build, the channel (beta, stable, App Store) and the commit.
4. **Launch-time recovery.** Separately, `CrashRecoveryUI` arms a signal marker at launch (`armCrashMarker` in `Telegram-Mac/app/AppDelegate.swift`). A crash soon after launch shows the recovery window (`recovery.window.loom`), which offers an update or a local data reset. On Windows the marker is written by the unhandled-exception filter and the `SIGABRT` handler in `CrashSignalMarkerWindows.c`; a fast fail (`0xc0000409` outside `abort`, `0xc0000374`) ends the process before either runs, so it leaves no marker.

### On Windows

Windows writes no `.ips` file, so the app writes one itself. `armCrashMarker` also arms a report (`CrashReportWindows.swift`), and after the marker the same handler lets a waiting thread write it (`CrashReportWindows.c`). It is in `%LOCALAPPDATA%\Telegram Crash Reports`, where `CrashReportStore` looks on Windows, and each start keeps only the five newest reports of its own program. It has the two JSON parts of an `.ips` file, with these differences:

- `threads[0]` is always the crashed thread (up to 256 frames, the others up to 64). Only it has a `queue`. If the process gets stuck while the other threads are read, the report with the crashed thread alone is already on disk.
- `exception.type` is the Windows exception code, and `0x00000000` after `abort`. `codes` has the kind of access and the address of a bad memory access.
- `usedImages[].uuid` and `age` are the ID of the image's PDB (`llvm-readobj --codeview` or `dumpbin /headers` shows it). An image that was linked without a PDB has only zeros there; `timestamp` and `size` from its header still tell builds apart.
- There are no registers, no memory contents and no folder names of images. The user's folder in `procPath` is `/Users/USER`.
- A fast fail leaves no report, just as it leaves no marker.
- Swift has its own crash handler, which prints a backtrace when `swift-backtrace.exe` is installed. At its first exception it takes the place of the filter that is there, so `armCrashSignalMarker` raises and catches one harmless exception first. That way the marker and the report are written before Swift's handler runs.

## Where the dSYMs come from

- `buildbox/build-mac.sh` copies `Telegram.app.dSYM` and `SharedCore.framework.dSYM` out of the archive and zips them as `<app>.DSYM.zip`.
- `buildbox/preserve-symbols.sh` keeps each pipeline's archive dSYMs on the runner; `buildbox/symbols.sh beta|stable` uploads them through the deploy repository. `buildbox/harness-dsyms.sh` does the same for Dictator.
- TelegramCore, Postbox, LoomNative and NetworkPrimitives are linked into `SharedCore.framework`, so their frames need `SharedCore.framework.dSYM`, not the app's.

## Symbolicate a raw report yourself

1. Find the build: the report's `app_version` and `build_version` (or the `CFBundleVersion` in its header). The bump commit is `git log --oneline --grep "Bump the build number to <build>" origin/beta`; the build contains it and the commits before it.
2. Get the dSYMs of that build (the dSYM channel post for the build, or a local archive) and check that the UUIDs match: `dwarfdump --uuid Telegram.app.dSYM SharedCore.framework.dSYM` against the `uuid` of each entry in the report's `usedImages`.
3. Each frame has an `imageIndex` and an `imageOffset`. With `base` from `usedImages[imageIndex]`:
   ```
   atos -arch arm64 -o Telegram.app.dSYM/Contents/Resources/DWARF/Telegram -l <base> <base + imageOffset> …
   ```
   Use `x86_64` for Intel reports and the SharedCore DWARF for SharedCore frames.
4. With access to the deploy repository, `python3 crash-service/crashbot.py --process <file>.ips --dry-run` does all of this without posting.

A local Debug build needs no step: ReportCrash symbolicates with the local dSYM.

## From the stack to the fix

- `tgdocs where <Type>` or `tgdocs where <path>:<line>` finds the code and the owning module; `tgdocs module <Name>` gives its tests and the command to run one class.
- Check the patterns in [START_HERE §9](START_HERE.md#9-common-bugs-and-how-to-avoid-them): UI objects released on a background queue, exclusivity traps after code moved into a package (packages check exclusivity at run time, the app doesn't), APIs newer than macOS 10.13 without `#available`.
- Legacy UI code (LoomNative's legacy views) gets only the minimal crash fix.
- Add a test that crashes before the fix and passes after it. For a crash in a hosted view or list, add a `LoomUITests` or package snapshot test case.
