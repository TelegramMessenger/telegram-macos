# Focus on the Loom chat list

[Setup and manual checks](../../../docs/focus-filters.md)

### Before

Ordinary empty folder with **Edit Folder**

![Ordinary empty folder](before.png)

### After

The same folder when Focus hides all chats

![Folder with Focus active](after.png)

## Earlier verification

Telegram 13.5.0 (283875), macOS 26.7.3 and Xcode 26.6, after syncing with `loom` at `8e160022`

- [Loom comparison](https://github.com/zkelo/telegram-macos/actions/runs/51853540184/job/160311727305) — 40/41 passed here and 38/39 on the original Loom screen and fixtures. Both new Focus scenarios passed. The same system notice test failed on both versions, expecting one `account.dismissNotice` call and getting zero
- [macOS adapters](https://github.com/zkelo/telegram-macos/actions/runs/51853540184/job/160311727733) — 38 checks passed for pins, pagination, archive privacy, folder membership, delivery and catalog recovery. The pinned GitLab dependency required sign-in, so the isolated checks used public Telegram-iOS at `4334a025` without changing the app pin
- [Extension](https://github.com/zkelo/telegram-macos/actions/runs/51853540184/job/160311727651) — verified Debug and Release builds, both Release architectures, metadata, version matching, English and Russian strings, extension replacement and catalog access after locking. The package test build exceeded its five-minute limit
- [Package tests](https://github.com/zkelo/telegram-macos/actions/runs/51855262887) — 57/57 passed on a separate run with a longer timeout
- [Linux](https://github.com/zkelo/telegram-macos/actions/runs/51853540184/job/160311727548) — portable rules, picker search, project checks and localization generation passed

The full signed app, System Settings with a live account, VoiceOver playback and large-account performance still need verification
