<!-- From 25 December 2026, 14:00 UTC, until the full Telegram app runs on Linux and Windows, we take only work that brings that closer, refactoring that gives all platforms one implementation, and the removal of code we no longer need. Everything else waits until after the launch: https://github.com/TelegramMessenger/telegram-macos/issues/1244 -->
<!-- From 26 December 2026, 15:00 UTC, test every change in the real app before you send it, and confirm it below. We don't review requests that were only compiled. How to build and start the app with the sample account: "Tested in the real app" in the same issue. -->
## Key change

Describe the main change and the behavior it adds, fixes, or improves.

## Reason

Explain why this change was made and which problem it solves. Link a related issue if applicable.

## Architecture

New code works on the Mac, Linux and Windows from its first request. A few lines are enough:

- **Shared part:** which file or type holds the logic, and which existing one does it extend or replace?
- **Platform step:** what is left for each system, and why can't it be shared?
- **Other systems:** how does it work on each of them? If it is for one system only, say what exists only there.
- **Run on:** which systems you ran the full app on with this change. Name each system it wasn't run on; we test it there. What works on one system only has to be run on that system.

## Screenshot/video result (before/after)

### Before

Attach a screenshot or video of the previous behavior.

### After

Attach a screenshot or video showing the result in the same scenario.

If there is no visible result, explain why and provide relevant verification output instead.

### Desktop skin changes

If the change touches `skins/tdesktop` or how the Desktop skin looks, add:

- **Difference from Telegram Desktop.** What our screen did differently from the same screen in Telegram Desktop: layout, spacing, colours, controls, behaviour.
- **Three screenshots of the same scenario at the same size.** Telegram Desktop, ours before and ours after.
- **What now matches, and what still differs on purpose.** Give a reason for each difference you keep.


## Confirmation

Build the full app from today's `loom` with your change, start it with the sample account and use what you changed. A build that passes or green tests alone aren't enough.

- **System and commit:** Linux, Windows or macOS with its version, and the commit you built.
- **What you did in the app:** the steps, and what happened before and after.
- **What you didn't test.**

Refactoring and removed code: the app starts, and you opened and used the pages your change touches. Only tests, tools or documents: run or check what you changed and paste the result.

- [ ] I confirm that I ran the full app with this change and saw that it works, or, for tests, tools and documents only, that I ran or checked what I changed.
