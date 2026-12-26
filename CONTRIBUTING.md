# Contributing

This is one Telegram client for macOS, Linux and Windows. Shared code goes first, and each system adds only the step that exists there.

> **The first round ended on 25 December 2026 at 20:40 UTC.** New requests are still reviewed and landed as usual. The next round is announced in https://github.com/TelegramMessenger/telegram-macos/issues/1244.
>
> **From 25 December 2026, 14:00 UTC, until the full Telegram app runs on Linux and Windows, we take only work that brings that closer, refactoring that gives all platforms one implementation, and the removal of code we no longer need. Everything else waits until after the launch**: https://github.com/TelegramMessenger/telegram-macos/issues/1244
>
> **From 25 December 2026, 15:00 UTC, new code is written for the Mac, Linux and Windows at once.** One implementation holds the logic, and each system adds only the smallest step it needs. A request that adds something new for one system and leaves the others for later isn't taken, unless the thing exists only on that system, such as the Windows registry or a Linux desktop portal. Describe the architecture in the request: the shared part, the step for each system, and the existing code it extends or replaces.
>
> **From 26 December 2026, 02:10 UTC, the amount of Swift code only goes down.** A request that adds Swift removes at least as much in the same request, by cleaning up the code it touches. Nothing may get slower or break, and all existing tests still pass. See [Less Swift with every request](#less-swift-with-every-request).

> **From 26 December 2026, 15:00 UTC, every change is tested in the real app before it is sent.** Build the full app from today's `loom` with your change, start it with the sample account, use what you changed, and confirm it in the request. We don't review requests that were only compiled. How to build and start it: "Tested in the real app" in https://github.com/TelegramMessenger/telegram-macos/issues/1244.

Every pull request must use the [pull request template](.github/pull_request_template.md) and include the following information. Complete every section before requesting review.

**One open pull request per person in this repository**, also while it waits for our review (since 24 December 2026). Open the next one when it is merged or closed. Requests that were already open that day stay. Put small fixes that belong together into one request.

💬 **Join the contributors' group on Telegram: [t.me/macswift](https://t.me/macswift).**

## Test a screen

Run `tools/loom/loom drive <screen-id>` first. Work by element id or role and text. Never click coordinates. Use screenshots only to judge appearance. See the [screen driver](docs/loom/tools/dev-inspector.md#screen-driver) for setup on macOS, Linux and Windows.

## Less Swift with every request

Since 26 December 2026, 02:10 UTC, for every request opened after that:

- **Want to add code? Clean up first.** Your request removes at least as many Swift lines as it adds, tests included. Check it with `git diff --shortstat origin/loom...HEAD -- '*.swift'`.
- **What to remove:** the code you replace, a second copy for another system, code that nothing calls, a hook or a layer with one implementation, and screen logic in Swift that a `.loom` document can hold. Look first near the code you change.
- **What doesn't count:** moving code to another file or package, joining lines, shorter names, and code moved into another language only to leave Swift.
- **Nothing gets slower.** On a path that runs often, such as scrolling, layout, drawing or opening a chat, give the numbers before and after in Release.
- **Nothing breaks, and the same tests pass.** Don't delete, skip or loosen a test to save lines. A test goes only together with the code that it alone covered, or when another test checks exactly the same.
- **Say it in the request:** lines added, lines removed, and what went.
- **Can't find enough to remove?** Ask in the task, we'll name something. Fixes for security problems and crashes don't wait for this; we clean up ourselves.

Requests that were already open are reviewed by the old rules.

## Files allowed in contributor pull requests

Pull requests from forks targeting `master` may change Swift and Objective-C sources and headers, raster images and TGS animations, localization files, property lists, Xcode entitlements (`.entitlements`), Loom sources (`.loom`), Loom bytecode (`.loomb`), Loom mock data (`.mock.json`), and shared Xcode project and workspace metadata. Asset catalogs may also change their `Contents.json` files. All added or modified files must be regular, non-executable files. The policy checks the PR diff and the proposed merge result, including both paths of a rename and the paths of deleted files.

Remove changes to scripts, PDF and SVG assets, other compiled binaries, GitHub automation, or other files outside the allowlist before requesting review. The **Contributor PR files** status links to the workflow log, which lists the rejected paths. Review the contents of allowed files as part of the PR.

After the workflow has posted a status on GitHub, require **Contributor PR files** from GitHub Actions in the `master` branch ruleset and enable **Require branches to be up to date before merging**. The status applies to the exact test merge. Update the PR branch or rerun the workflow if GitHub generates a new test merge without a status. In **Settings → Actions → General**, require workflow approval for all external contributors so changes from forks cannot run a workflow before maintainer approval.

## Accessibility

Every new feature must include accessibility support and work with the screen reader of the system: VoiceOver on macOS, Orca on Linux, Narrator or NVDA on Windows. Verify the feature with the one you have as part of testing, and describe the accessibility verification in the pull request.

## Key change

Describe the main change and the behavior it adds, fixes, or improves. Keep each pull request focused on one change.

## Reason

Explain why the change was made: the problem it solves or the need it addresses. Link a related issue if one exists.

## Architecture

New code works on the Mac, Linux and Windows from its first request. A few lines are enough:

- **Shared part:** which file or type holds the logic, and which existing one does it extend or replace?
- **Platform step:** what is left for each system, and why can't it be shared?
- **Other systems:** how does it work on each of them? If it is for one system only, say what exists only there.
- **Run on:** which systems you ran the full app on with this change. Name each system it wasn't run on; we test it there. What works on one system only has to be run on that system.

## Screenshot/video result (before/after)

Attach screenshots or videos showing the behavior before and after the change. Label both clearly and use the same scenario so reviewers can compare the result.

If the change has no visible result, explain why screenshots or videos do not apply and include relevant verification output instead.

## Confirmation

Describe how you tested the change in the full app, including the steps performed, the expected result, and the actual result. A build that passes or green tests alone aren't enough. For refactoring and removed code, the app starts and you opened and used the pages your change touches. For changes to tests or tools only, paste their output. Include the system and its version, and the app version/build used for testing behavior changes. For documentation-only changes, describe the content and links you checked.

Check the confirmation in the pull request template only after you have tested the affected behavior and verified that it works properly. Disclose any testing limitations.

Pull requests with missing information or an unchecked confirmation are not ready for review.
