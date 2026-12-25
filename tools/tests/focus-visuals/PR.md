# Add macOS Focus filters for Loom chat lists and notifications

## Key change

Port [#128](https://github.com/TelegramMessenger/telegram-macos/pull/128#issuecomment-7931943040) to `loom` as requested, keeping it in draft during #1244

In **System Settings → Focus → Add Filter → Telegram** on macOS 13+, choose accounts, folders and individual chats, then allow or exclude them for notifications, the chat list or both

- Selected folders and individual chats are combined per account. Unselected accounts keep their normal behavior
- Search by name or Telegram ID. Saved selections survive restarts and the picker hides titles while Telegram is locked
- Filtering runs before pagination, keeps eligible pins and hides archive previews without changing unread counts
- Notifications check current folder membership before sound and delivery, and again on foreground presentation
- If settings become unreadable, an alert explains the fallback to normal notification settings. The chat list keeps its last valid selection

## Reason

A work Focus can keep project chats and their notifications available without showing every personal conversation in the same account

## Architecture

- **Shared part** — `FocusFilterCore` defines the selection rules. `ChatListFeed` combines them with existing predicates. `chatlist.list.loom` controls the caption, link and VoiceOver label
- **Platform step** — macOS supplies the App Intents extension, App Group access and notification criteria through PlatformMac. The extension inherits the app version and requires macOS 13. Telegram keeps its 10.13 minimum. Build setup uses the selected Xcode and stops on a failed submodule checkout
- **Other systems** — Apple Focus is macOS-specific. Hosts without these services stay unrestricted
- **Run on** — macOS and Linux in the fork. Windows untested

## Screenshot/video result (before/after)

### Before

Ordinary empty folder with **Edit Folder**

![Ordinary empty folder](https://raw.githubusercontent.com/zkelo/telegram-macos/369c0738c4fc7602e48a43363317b0be10f24c0a/tools/tests/focus-visuals/before.png)

### After

The same folder when Focus hides all chats

![Folder with Focus active](https://raw.githubusercontent.com/zkelo/telegram-macos/369c0738c4fc7602e48a43363317b0be10f24c0a/tools/tests/focus-visuals/after.png)

## Confirmation

Telegram 13.5.0 (283875), macOS 26.7.3 and Xcode 26.6, after syncing with `loom` at `8e160022`

- [Loom comparison](https://github.com/zkelo/telegram-macos/actions/runs/51853540184/job/160311727305) — 40/41 passed here and 38/39 on the original Loom screen and fixtures. Both new Focus scenarios passed. The same system notice test failed on both versions, expecting one `account.dismissNotice` call and getting zero
- [macOS adapters](https://github.com/zkelo/telegram-macos/actions/runs/51853540184/job/160311727733) — 38 checks passed for pins, pagination, archive privacy, folder membership, delivery and catalog recovery. The pinned GitLab dependency required sign-in, so the isolated checks used public Telegram-iOS at `4334a025` without changing the app pin
- [Extension](https://github.com/zkelo/telegram-macos/actions/runs/51853540184/job/160311727651) — verified Debug and Release builds, both Release architectures, metadata, version matching, English and Russian strings, extension replacement and catalog access after locking. The package test build exceeded its five-minute limit
- [Package tests](https://github.com/zkelo/telegram-macos/actions/runs/51855262887) — 57/57 passed on a separate run with a longer timeout
- [Linux](https://github.com/zkelo/telegram-macos/actions/runs/51853540184/job/160311727548) — portable rules, picker search, project checks and localization generation passed

The full signed app, System Settings with a live account, VoiceOver playback and large-account performance still need verification

- [ ] I confirm that I have tested the affected behavior and verified that it works properly, or verified the content and links for a documentation-only change.
