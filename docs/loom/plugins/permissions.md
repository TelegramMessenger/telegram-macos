# Plugin permissions

The install sheet explains each requested grant and shows the developer’s stated reason. Required switches start on and installation requires every required grant. Optional switches start off. An installed plugin can call `await plugin.request("messages.read")` from a foreground action to ask for a grant in its manifest. Revoking a grant ends the plugin's open sessions. The next opening uses the new grants. Disabling ends its sessions and background work while retaining its data. Removing deletes the data.

| Grant | What it allows |
| --- | --- |
| Telegram `*.read` | Read the corresponding Telegram data category through the [Telegram API](../engine/telegram-api.md). Categories are derived from the build's read and event bindings (`chats.read`, `messages.read`, `contacts.read`, `profile.read`, `stickers.read`, `stories.read`, `stars.read`, `gifts.read`, `calls.read`, `stats.read`, `themes.read`, `bots.read`, `localization.read`). |
| `messages.write` | Propose message mutations (`sendText`, `reply`, `forward`, `react`, `markRead`, `saveDraft`, `pin`, `unpin`, `scheduleMessage`, `createPoll`, `undo`). Each admitted proposal opens an app-rendered confirmation sheet showing the target and content before execution. |
| `drafts.write` | Narrow scoped grant to propose `telegram.write.saveDraft` only (never sends or deletes messages; app-confirmed). |
| `messages.markRead` | Narrow scoped grant to propose `telegram.write.markRead` only (foreground-only, app-confirmed). |
| `chats.write` | Propose chat mutations (`addToFolder`, `mute`, `unmute`, `undo`). Each admitted proposal opens an app-rendered confirmation sheet before execution. |
| `chats.mute` | Narrow scoped grant to propose foreground app-confirmed `telegram.write.mute` / `unmute`. |
| `chats.mute.scheduled` | Narrow scoped grant allowing `plugin.authorizeMuteSchedule(peerIds, startMinute, endMinute)` (host-confirmed policy sheet) that saves the chosen chats and local hours. The policy scopes foreground proposals. Each mute or unmute still needs its own approval. Revocation clears the policy. |
| `store` | Read the plugin’s account-scoped local namespace. Writes go through an app-owned review sheet. Cloud sync remains a [design](cloud-store-design.md). |
| `network:<host>` | Use `await network.get(url)` for one declared HTTPS host. |
| `links:<destination>` | Ask to open a URL at a declared destination. Each host, `telegram`, or `*` has its own switch. |
| `ui.page` | Push the plugin's own `page` into the main navigation after a user action. The app draws an orange provenance badge above the page. |
| `ui.modal` | Present one plugin `modal` window after a user action. Only one plugin window can be open at a time. |
| `clipboard` | Write text to the clipboard on a direct foreground click or key activation. |
| `assets.3d` | Display integrity-checked 3D models bundled with the plugin in foreground views. The installer lists this grant and its publisher reason in the risk review. |
| `audio` | Play sound effects and music (`import audio`, `.sound`, `.audio`) and bundle `.wav`, `.caf`, `.m4a` and `.aac` files under `assets/`. Bundled files are decoded in the sandboxed AudioDecodeService; revoking the grant silences the plugin. |
| `notifications` | Use `plugin.notify(text)` (action or async returning `bool`) for non-modal attributed notices and `plugin.scheduleNotification` / `cancelNotification` / `scheduledNotifications()` for up to 32 host-managed local reminders. |

`plugin.openChat` requires `chats.read` or `messages.read` and checks current chat visibility. `plugin.openURL` shows the full URL and host in an app-owned confirmation sheet. It accepts public HTTP and HTTPS URLs and the Telegram username route `tg://resolve?domain=…`. Telegram username resolution also checks chat visibility before opening. `plugin.copyText` accepts up to 16 KiB of text on a direct foreground mouse or keyboard activation, at most once per second. The plugin API exposes clipboard writes only.

Telegram confirms persistent plugin data changes, chat badges, and scheduling or cancelling local reminders. It shows the requested changes in one sheet when a foreground action proposes several together. Immediate and scheduled notices share a per-account rate limit of one per second and a per-plugin limit of one per 30 seconds. Telegram supplies the notification heading, which starts with “Plugin ·” followed by the plugin’s name.

`chats.read` or `messages.read` allows the host to expose `peerId` in a context. `messages.read` is required for `messageId` and for `newMessage`, `messageEdit`, `messageDelete`, and `reaction` handlers; `chats.read` is required for `readState`, `typing`, and `chatListChange`; `calls.read` for `call`; `stories.read` for `storyPosted`. The app supplies active Hidden Chats visibility to the Telegram read, event, and write brokers and keeps Secret Chats outside plugin contexts. Links and command arguments come from the user's activation.

Network requests use HTTPS GET, the default HTTPS port, no redirects or cookies, and a 128 KiB UTF-8 response limit. Background handlers cannot request new permissions, open panels, use the network capability, or execute writes. Treat each host grant as permission for a plugin to send information to that host.

Every Telegram write (`telegram.write.*`) requires all of:
1. A declared and granted write permission that covers the operation.
2. An active foreground plugin session (never background, never while Hidden Chats private space is unlocked, never targeting hidden or secret chats).
3. Admin rights for `pin` and `unpin`.
4. Explicit user approval in the app-rendered `plugin.writeConfirm` sheet (`trust: .app`), which shows the exact preview text, target chat, permission, and undoability. Approval mints a single-use host receipt bound to the proposal's structural digest; a plugin cannot auto-confirm or forge a receipt.
5. Per-plugin rate limits (including a cooldown after cancellation). All decisions (executed, cancelled, denied, rate-limited, failed, undone) are recorded in the write journal and mirrored into the plugin access journal. Undoable writes return a single-use `undoToken` valid for 5 minutes (reversing via `telegram.write.undo` also requires confirmation).

The journal keeps the latest 100 observations per plugin. Each observation records the operation, grant, time and grant decision. Repeated identical calls within one second coalesce. Journals store capability names and decisions, avoiding message text, peer IDs, store contents and full request URLs. An **Allowed** entry means the permission check passed. Error handling and data availability still apply to the operation.

A signed update requires a newer version from the same verified signer. Review the permissions for that version and choose each grant again.

The app checks the current write grant and chat visibility again on approval. Changing either while the sheet is open cancels the proposal. The app currently declines forwarding because the host cannot guarantee that the content shown will still match the messages Telegram forwards.
