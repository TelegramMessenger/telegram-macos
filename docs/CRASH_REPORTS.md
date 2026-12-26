# Crash reports

This guide covers how the app offers crash reports and how to use a symbolicated Mac stack to fix a crash. The recipe is `tgdocs how "fix a crash from a crash report"`.

## The flow

1. **The app finds the report.** `AppHooks.installCrashReportCard` in `packages/AppWiring` creates a `CrashReportStore` for Telegram. It checks `CrashReportStore.systemReports`: `~/Library/Logs/DiagnosticReports`, or on Windows the folder described below. It takes only this executable's `.ips` files newer than `crashReports.handledUntil.<environment>` in user defaults. The first launch sets that mark to the current time. The Mac app adds a separate store for Dictator.
2. **The chat list shows a card.** The `chatList.crashReportCard` action offers Telegram reports first. Clicking or dismissing the card marks that group as handled. A click also opens the crash bot (`crashReportsBotUsername`) and requests the file preview with the reports and a caption. The App Store sandbox hides system reports.
3. **The crash service symbolicates.** The service lives in the private deploy repository (`../deploy`, `crash-service/`, with its own README). Every deploy uploads the archive's dSYMs to a dSYM channel and indexes their UUIDs (`upload-dsym.sh`); the bot looks up each image UUID in that index, runs `atos` in a sandbox and posts `<report>.symbolicated.txt` with the raw `.ips` to the crashes channel. The post names the build, the channel (beta, stable, App Store) and the commit.
4. **Launch-time recovery.** Separately, `CrashRecoveryUI` arms a signal marker at launch (`armCrashMarker` in `Telegram-Mac/app/AppDelegate.swift`). A crash soon after launch shows the recovery window (`recovery.window.loom`), which offers an update or a local data reset. Both apps consume the marker once with `takeCrashMarker`. TelegramHost shows the same recovery document in its first window before opening accounts. A confirmed reset uses the same folder check and pending wipe as the passcode screen. On Windows `CrashSignalMarkerWindows.c` writes the marker in the unhandled-exception filter, the `SIGABRT` handler, the C library's handler for invalid parameters (`0xc0000409`) and a vectored handler that only looks for a damaged heap (`0xc0000374`). Any other fast fail (`0xc0000409`), such as a failed `/GS` check, ends the process before its own code runs, so it leaves no marker.

### On Windows

Windows writes no `.ips` file, so the app writes one itself. `armCrashMarker` also arms a report (`NextCrashReport.swift`), and after the marker the same handler lets a waiting thread write it (`CrashReportWindows.c`). It is in `%LOCALAPPDATA%\Telegram Crash Reports`, where `CrashReportStore` looks on Windows, and each start keeps only the five newest reports of its own program. It has the two JSON parts of an `.ips` file, with these differences:

- `threads[0]` is always the crashed thread (up to 256 frames, the others up to 64). Only it has a `queue`. If the process gets stuck while the other threads are read, the report with the crashed thread alone is already on disk.
- `exception.type` is the Windows exception code, and `0x00000000` after `abort`. `0xc0000409` is a wrong call into the C library, such as `fclose(NULL)`. `codes` has the kind of access and the address of a bad memory access.
- `usedImages[].uuid` and `age` are the ID of the image's PDB (`llvm-readobj --codeview` or `dumpbin /headers` shows it). An image that was linked without a PDB has only zeros there; `timestamp` and `size` from its header still tell builds apart.
- There are no registers, no memory contents and no folder names of images. The user's folder in `procPath` is `/Users/USER`.
- Any other fast fail leaves no report, just as it leaves no marker.
- Swift has its own crash handler, which prints a backtrace when `swift-backtrace.exe` is installed. At its first exception it takes the place of the filter that is there, so `armCrashSignalMarker` raises and catches one harmless exception first. That way the marker and the report are written before Swift's handler runs.

### On Linux

`armCrashMarker` arms a report on Linux too. After the marker the signal handler wakes a waiting thread, which writes it (`CrashReportLinux.c`), in the layout that Windows and Linux share (`CrashReportText.h`). It is in `Telegram Crash Reports` in `$XDG_DATA_HOME` (`~/.local/share`), readable for the user only. `threads[0]` is the crashed thread, and only it has a `queue`. For the rest:

- `exception.type` is the `si_code` of the signal. `codes` has the kind of access (0 read, 1 write, 8 execute) and the address of a bad memory access.
- `usedImages[].buildID` is the whole ELF build ID (`readelf -n` shows it), and `uuid` its first 16 bytes. An image without a build ID has an empty `buildID` and zeros in `uuid`.
- The stacks come from the unwind tables of the images (`CrashStackLinux.c`), and from frame pointers where an image has none. The images come from `/proc/self/maps` at the time of the crash, so libraries that were loaded later are in.
- `imageOffset` counts from the first byte of the image, which is the address in the file for a program or library that can be loaded anywhere: `addr2line -f -e <file with symbols> <imageOffset in hexadecimal>`. Every frame but the first is a return address, so look up one byte less.
- A stack ends at the last known image. When the crash itself lies outside the images, after a jump to a wrong address for example, the first frame has `imageOffset` 0 in the last entry of `usedImages`.
- A program outside the home folder is in `procPath` by its file name alone, so two copies outside the home folder with the same file name see each other's reports.
- The other threads are stopped one by one with `SIGPROF`. A thread that blocks this signal is in the report without frames.
- An overflowed stack leaves a marker and a report only on the thread that armed the marker, because only that thread has a second stack.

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

## Reports of the Linux and Windows app

The package is stripped. [`package.py`](../tools/package-app/README.md) keeps what it took off the programs in `<package>-symbols`, beside the package. Keep that folder for every package that you give away. It holds the paths of the sources on the build machine.

```
python3 -B tools/package-app/symbolicate.py <report>.ips <package>-symbols <unpacked package>
```

It needs `llvm-symbolizer` on `PATH`, and names Swift functions when `swift-demangle` is there too. An image is matched by the ID in the report, never by its name: `buildID` on Linux, the PDB's `uuid` and `age` on Windows. The unpacked package is for the libraries that `package.py` doesn't strip. A frame of an image that has no file with its ID says `no symbols`. The report comes from a stranger: the script limits its size and takes only numbers and well-formed IDs from it.

## From the stack to the fix

- `tgdocs where <Type>` or `tgdocs where <path>:<line>` finds the code and the owning module; `tgdocs module <Name>` gives its tests and the command to run one class.
- Check the patterns in [START_HERE §9](START_HERE.md#9-common-bugs-and-how-to-avoid-them): UI objects released on a background queue, exclusivity traps after code moved into a package (packages check exclusivity at run time, the app doesn't), APIs newer than macOS 10.13 without `#available`.
- Legacy UI code (LoomNative's legacy views) gets only the minimal crash fix.
- Add a test that crashes before the fix and passes after it. For a crash in a hosted view or list, add a `LoomUITests` or package snapshot test case.
