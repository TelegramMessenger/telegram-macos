# Extension points

Declare each contribution in `plugin.json`. Its `title` is attributed to the plugin in the panel chrome and settings. Users can activate a menu or header contribution to open its document. An installed plugin can declare multiple entries pointing to the same document.

| Point | Where it appears | Context fields |
| --- | --- | --- |
| `messageMenu` | Context menu for an eligible message | `peerId`, `messageId` |
| `chatMenu` | Chat or chat-list context menu | `peerId` |
| `chatHeader` | Up to two plugin buttons in the regular chat header when space permits | `peerId` |
| `chatInputAccessory` | Compact strip (max 44 pt height, `<= 64` live elements) directly above the regular chat input bar | `peerId`, `inputPrefix` |
| `sidePanel` | Chat menu or `plugin.openPanel(entryId, payload?)`. Opens in the chat's trailing slot when that chat is selected. | `peerId`, `messageId` (optional), `payload` (optional, `<= 4 KiB`) |
| `floatingPanel` | Chat menu, widget, or `plugin.openPanel(entryId, payload?)` | `peerId` (optional), `messageId` (optional), `payload` (optional, `<= 4 KiB`) |
| `settings` | An entry beneath the plugin in Settings | — |
| `chatListBadge` | A short label on visible Loom chat-list rows (dynamic per-chat labels via `plugin.setBadge`), with a document action in the chat menu | `peerId` when the action opens |
| `link` | `tg://plugin?id=<plugin-id>&route=<trigger>&payload=<optional>` with user confirmation | `route`, `payload` |
| `command` | `/trigger arguments` submitted in a regular chat with a non-bot peer | `name`, `arguments`, `peerId` |
| `widget` | Plugin card in the app's widget carousel; optional manifest `size`: `"compact"` (`290×156`) or `"medium"` (`290×320`); supports `plugin.openPanel(entryId, payload?)` | `peerId` (optional), `widgetSize` |
| `page` | A full page pushed into the main navigation, with Back. Requires `ui.page`. Opens from a chat menu entry or `plugin.openPage(entryId, payload?)` on a direct click or key press | `peerId` (optional), `payload` (optional, `<= 4 KiB`) |
| `modal` | One plugin window centred over the main window. Requires `ui.modal`. Opens from a chat menu entry or `plugin.openModal(entryId, payload?)` on a direct click or key press | `peerId` (optional), `payload` (optional, `<= 4 KiB`) |
| `overlay` | A transparent view drawn over a target without changing it; input, scrolling, keys and VoiceOver pass through. Requires `ui.overlay` and a `target` (see [Overlays](#overlays)) | `target`, `screen` (screen targets), `peerId` (chat, profile), `payload` (screen data, needs `messages.read`) |
| `newMessage` | Incoming/outgoing cloud message events, micro-batched over 1-second windows (up to 16 messages); optional `filter` (`all`, `incoming`, `outgoing`, `mentions`, `replies`, `media`, `text`, `private`, `groups`, `channels`, `bots`); requires `messages.read` | `peerId`, `messageId`, `messageIds`, `events`, `batchCount`, `event` |
| `messageEdit` | Message edit events; requires `messages.read` | `peerId`, `messageId`, `event` |
| `messageDelete` | Message deletion events (coalesced IDs); requires `messages.read` | `peerId`, `event` |
| `reaction` | Message reaction updates; requires `messages.read` | `peerId`, `messageId`, `event` |
| `readState` | Chat read watermark / unread counter updates; requires `chats.read` | `peerId`, `event` |
| `typing` | Peer typing/upload activity updates; requires `chats.read` | `peerId`, `event` |
| `chatListChange` | Chat list changes; optional `filter` (`root`, `archive`); requires `chats.read` | `peerId`, `event` |
| `call` | Call state events; optional `filter` (`all`, `incoming`, `missed`, `group`); requires `calls.read` | `peerId`, `event` |
| `storyPosted` | New story posted by a visible peer; requires `stories.read` | `peerId`, `event` |
| `timer` | Foreground account session, every 60 to 86,400 seconds | — |

In the document, declare `state context = [:]` and read fields such as `context.peerId`. The record always includes the extension's `point`. The chat composer supplies an accessory with the slash-command prefix only, while the normal composer is open in a visible chat. The host supplies the same record to `on invoke(input)`. Event background handlers also receive the typed `context.event` payload (gated on the extension point's required read permission). Telegram peer IDs use `peer:<namespace>:<id>` and message IDs use `message:<peerNamespace>:<peerId>:<messageNamespace>:<id>`. Read permissions control whether the broker supplies identifiers or event payloads. Background documents must implement `on invoke(input)`. Use `on change(slot)` to handle an asynchronous Telegram read. Foreground panels can also subscribe directly to live `telegram.events.*` streams and share live queries across plugins via `TelegramSharedSubscriptionHub`.

In the Telegram app, background delivery is wired for incoming notification messages, reaction notifications, deletions with a known chat, and incoming calls. Foreground streams also observe typing, read counters and stories for a selected peer, and visible changes to the chat list. The mock engine can publish every event type for testing.

Panels can be resized, pinned above the app, collapsed to their chrome, snapped to a display edge, and reopened with their last placement. Drag a floating panel into the selected chat's trailing edge or choose **Dock**. Drag the docked title area or choose **Undock** to detach it. A floating panel uses a separate AppKit window. The host reuses the same Loom view when docking and undocking. A chat change releases the previous chat's dock into a floating window.

The runtime suspends background work when the app is hidden, passcode-locked, in Lockdown Mode, or in the unlocked Hidden Chats space. It runs one background invocation per plugin at a time and rate-limits incoming message dispatch. Timer schedules restart on resume. Handlers are best effort and unprocessed events are dropped when a plugin is busy or suspended.

## Pages and modal windows

A `page` entry needs the `ui.page` permission and a `modal` entry needs `ui.modal`. Each permission is declared in the manifest with its own required flag and reason, appears in the install risk review and can be revoked in plugin settings.

A page or window opens only in response to the user. Choosing the entry in a menu, a header button, a confirmed plugin link or a slash command opens it. Inside the plugin's own foreground UI, `plugin.openPage` and `plugin.openModal` open it only while a direct mouse click or key press is being handled. The host issues a single-use gesture token for that input. The token belongs to one plugin and expires after one second. Background handlers (`newMessage`, `timer` and other events), timers and deferred actions never receive a token. Calls without a token are refused and recorded in the plugin's journal.

At most one plugin window is open at a time across all plugins. A plugin can't open another page or window within one second after its previous one closed.

The app draws the chrome of both surfaces outside the plugin's content: an orange **Plugin · <plugin name>** badge with the plugin's icon, the entry title and a **Close** button. The plugin's view sits below that chrome and is clipped to its own area, so it can't draw over, hide or restyle the badge. A page fills the navigation content area. A window uses the standard window chrome. It is at most 640 × 720 pt and is centred over the main window. Esc, the close button and Back are handled by the app. Plugins get no access to system alerts or sheets. A page or window never covers the app; drawing over the app is the `overlay` point, which never takes input.

Closing a page or window, or navigating away from a page, ends its session and releases its view. Disabling or removing a plugin, or revoking `ui.page` or `ui.modal`, closes its open pages and windows.

## Overlays

An `overlay` entry draws its document over a target without changing the target, for effects such as snow, confetti or a character running across the window. The view is transparent: the host clears the view background, the document root's background and the theme's background tokens, so only what the document draws shows. Hit testing returns the view below except over the overlay's interactive parts (see [Interactive parts](#interactive-parts)). The overlay never takes keyboard focus, VoiceOver ignores it, it pauses while the window is hidden or occluded, and it hides with Reduce Motion.

| `target` | Covers |
| --- | --- |
| `window` | The whole main window: both columns and the title area |
| `leftColumn` | The left column: the chat list with the folders sidebar, or whatever shows there instead (archive, contacts, calls, the settings list). It stays while that content changes |
| `rightColumn` | The right column: whatever is open there (a chat, a profile, a settings page or the empty placeholder). It stays while the user navigates and follows the column through resizes and single-column mode |
| `chatList` | The chat list itself |
| `chat` | The open chat; `context.peerId` is that chat |
| `profile` | The open profile; `context.peerId` is that peer |
| `screen:<screen id>` | One Loom screen or modal by id, for example `screen:audio.profileplayer` (the music player) |

Installing, updating, enabling, disabling, removing an overlay plugin or changing its permissions takes effect at once on targets that are already open; an update reloads the document inside the same overlay. A screen can share public state with overlays through `meta overlayContext = "slot.field …"` (at most 8 scalar fields, given to the overlay as `context.payload` only with `messages.read`).

Overlay documents use the overlay view profile: no text input, and the only add-on profile with `Particles` (literal options, at most 4 emitters with 4 cells, birthRate 60, lifetime 12 s, 500 live particles, SF Symbol images from a list, outside loops), the built-in shaders (2 views) and one `Scene3D`. A plugin declares at most 4 overlay entries and each target shows at most 2 overlays, with 256 live elements each.

### Reacting to events

An overlay reacts to Telegram events through a background entry of the same plugin. Declare, for example, a `newMessage` entry next to the `overlay` entry. Its `on invoke(input)` calls `plugin.overlay(name, payload)`, and every open overlay of that plugin receives `on overlay(name, payload)`:

```loom
on invoke(input) { plugin.overlay("arrived", ["peerId": input.peerId]) }
```

```loom
state runs = 0
on overlay(name, payload) { if name == "arrived" { runs += 1 } }
Text("✦").keyframes(x: [-40, 900], opacity: [1, 1, 0], times: [0, 0.9, 1], duration: 3, restart: runs)
```

A signal reaches only the calling plugin's open overlays and is dropped when none is open, so a plugin pays nothing per event without an overlay on screen. The payload is at most 4 KiB, records of chats the plugin can't see are removed, and a plugin sends at most 4 signals a second. The usual background rules still apply: the handler's permissions (`messages.read` for `newMessage`) and the event filters. Keyframes and other animations run in Core Animation, so an idle overlay costs nothing.

### Interactive parts

A view with `.onTap`, `.onDrag`, `.onHover`, `.onLongPress`, `.onDoubleTap`, `.onPress`, or a `Button`, takes the mouse inside its own frame; the rest of the overlay passes input to Telegram. To keep an overlay from hijacking clicks, a view takes the mouse only while all of these hold:

- it is visibly painted: a background, image or text at opacity 0.5 or more, its parents included;
- it is at most 360 × 360 pt, and all interactive views of the overlay together cover at most 25% of the target;
- it isn't moving: a position or transform animation on it or a parent passes the click through, so a view sliding under a resting pointer never steals a click meant for Telegram. Keep the clickable view still and animate a child inside it.

The overlay never takes keyboard focus. A click can open a chat at a message with `await plugin.openChat(peerId, messageId)`, which needs `messages.read` and, in an overlay, runs only while a click or key is being handled. A `newMessage` handler gets `peerId` and `messageId` in its input and can pass them to the overlay with `plugin.overlay`.

`.onDrag` moves a view with the pointer. `plugin.remember(key, value)` keeps a small value without asking the user (at most 8 keys of 512 bytes per plugin, stored with the plugin's data and kept across launches; `nil` forgets the key), and `plugin.recall(key, fallback)` is a live source for it. `.geometry($size)` on the root gives the overlay size, so the document can keep the view inside when the window shrinks:

```loom
state size = ["width": 0, "height": 0]
state pos = ["x": 24, "y": 24] from plugin.recall("pos", ["x": 24, "y": 24])
state drag = nil
ZStack(alignment: .topLeading) {
    Text("✦").font(size: 40).padding(8).background("#ffffffdd").cornerRadius(12)
        .offset(x: min((drag ?? pos).x, size.width - 60), y: min((drag ?? pos).y, size.height - 60))
        .onDrag {
            drag = ["x": pos.x + dx, "y": pos.y + dy]
            if ended { plugin.remember("pos", drag); drag = nil }
        }
}.fillWidth().fillHeight().geometry($size)
```

