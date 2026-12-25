<!-- From 25 December 2026, 14:00 UTC, until the full Telegram app runs on Linux and Windows, we take only work that brings that closer, refactoring that gives all platforms one implementation, and the removal of code we no longer need. Everything else becomes a draft until after the launch: https://github.com/TelegramMessenger/telegram-macos/issues/1244 -->
## Key change

Describe the main change and the behavior it adds, fixes, or improves.

## Reason

Explain why this change was made and which problem it solves. Link a related issue if applicable.

## Architecture

New code works on the Mac, Linux and Windows from its first request. A few lines are enough:

- **Shared part:** which file or type holds the logic, and which existing one does it extend or replace?
- **Platform step:** what is left for each system, and why can't it be shared?
- **Other systems:** how does it work on each of them? If it is for one system only, say what exists only there.
- **Run on:** which systems you ran it on. If you have no machine for one of them, write the code for it anyway and say that it wasn't run; we test it.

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

Describe the testing steps, expected result, and actual result. Include the macOS version and app version/build used for behavior changes, or the content and links checked for documentation-only changes. Disclose any testing limitations.

- [ ] I confirm that I have tested the affected behavior and verified that it works properly, or verified the content and links for a documentation-only change.
