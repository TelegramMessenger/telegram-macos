# Extension points

Declare each contribution in `plugin.json`. Its `title` is attributed to the plugin in the panel chrome and settings. Users can activate a menu or header contribution to open its document. An installed plugin can declare multiple entries pointing to the same document.

| Point | Where it appears | Context fields |
| --- | --- | --- |
| `messageMenu` | Context menu for an eligible message | `peerId`, `messageId` |
| `chatMenu` | Chat or chat-list context menu | `peerId` |
| `chatHeader` | Up to two plugin buttons in the regular chat header when space permits; an optional `chats` list limits them to some chats (see [Chat header scope](#chat-header-scope)) | `peerId` |
| `chatInputAccessory` | Compact strip (max 44 pt height, `<= 64` live elements) directly above the regular chat input bar | `peerId`, `inputPrefix` |
| `sidePanel` | Chat menu or `plugin.openPanel(entryId, payload?)`. Opens in the chat's trailing slot when that chat is selected. | `peerId`, `messageId` (optional), `payload` (optional, `<= 4 KiB`) |
| `floatingPanel` | Chat menu, widget, or `plugin.openPanel(entryId, payload?)` | `peerId` (optional), `messageId` (optional), `payload` (optional, `<= 4 KiB`) |
| `settings` | An entry beneath the plugin in Settings | — |
| `chatListBadge` | A short label on visible Loom chat-list rows (dynamic per-chat labels via `plugin.setBadge`), with a document action in the chat menu | `peerId` when the action opens |
| `link` | `tg://plugin?id=<plugin-id>&route=<trigger>&payload=<optional>` with user confirmation | `route`, `payload` |
| `command` | `/trigger arguments` submitted in a regular chat with a non-bot peer | `name`, `arguments`, `peerId` |
| `widget` | Plugin card in the app's widget carousel; optional manifest `size`: `"compact"` (`290×156`) or `"medium"` (`290×320`); supports `plugin.openPanel(entryId, payload?)` | `peerId` (optional), `widgetSize` |
| `page` | A full page pushed into the main navigation, with Back. Requires `ui.page`. Opens from a chat menu entry or `plugin.openPage(entryId, payload?)` on a direct click or key press | `peerId` (optional), `payload` (optional, `<= 4 KiB`) |
| `chatListMenu` | An item in the Chats header compose (pencil) menu, after a separator, with the apps icon and the entry's `title`; it opens the entry as a page in the main (right) area, full width, with Back. Requires `ui.page` in the manifest; choosing it is the user's action. When `ui.page` is off, choosing the item first asks for it with the normal permission request and opens the page once it is allowed. Up to 3 items per plugin, the rest under "More from <plugin>". Shows as soon as the plugin is installed or enabled; not shown while the plugin is disabled | — |
| `emptyChat` | Fills the main (right) area while no chat is open, instead of Telegram's empty chat screen, for the one plugin the user chose (see [The empty chat area](#the-empty-chat-area)). Requires `ui.page`; at most one entry per plugin | — |
| `tab` | A tab in the main window's bottom tab bar, before Settings, that shows the entry's document (at most two plugin tabs in all). The icon is the SF Symbol named by the entry's optional `icon` (for example `"icon": "star.fill"`), drawn in the tab bar's grey and accent colours; without `icon`, or when the name isn't a symbol on the user's macOS, the tab shows the puzzle piece. The title is the tab's accessibility label | — |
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

In the Telegram app, background delivery is wired for incoming notification messages, reaction notifications, deletions with a known chat, and incoming calls. Foreground streams also observe typing, read counters and stories for a selected peer, and visible changes to the chat list. Tests can publish every event type with `TelegramEventBus.publish`.

Panels can be resized, pinned above the app, collapsed to their chrome, snapped to a display edge, and reopened with their last placement. Drag a floating panel into the selected chat's trailing edge or choose **Dock**. Drag the docked title area or choose **Undock** to detach it. A floating panel uses a separate AppKit window. The host reuses the same Loom view when docking and undocking. A chat change releases the previous chat's dock into a floating window.

A `floatingPanel` entry may include an optional `window` object. `width` and `height` set the initial size, `minWidth` and `minHeight` set the smallest size, `maxWidth` and `maxHeight` set the largest size, and `resizable: false` locks the panel to its minimum size. Values are finite points between 80 and 8192, and inconsistent bounds are rejected. Saved placement still wins over the initial size, and all values are clamped to the visible screen.

```json
{
  "id": "utility",
  "point": "floatingPanel",
  "document": "main",
  "title": "Utility",
  "header": "plugin",
  "window": {
    "width": 1000,
    "height": 740,
    "minWidth": 640,
    "minHeight": 480,
    "maxWidth": 1600,
    "maxHeight": 1200,
    "resizable": true
  }
}
```

Inside a foreground floating panel, a direct button or key action may call `plugin.closeWindow()`, `plugin.minimizeWindow()`, `plugin.maximizeWindow()`, `plugin.restoreWindow()` or `plugin.resizeWindow(width, height)`. These calls only affect that plugin's own panel and are ignored outside direct input. `state window = [:] from plugin.windowState()` exposes the live `width`, `height`, `minWidth`, `minHeight`, `maxWidth`, `maxHeight`, `maximized`, `minimized`, `focused`, `visible`, `docked` and `pinned` fields. The host identity badge and a reliable close control remain host-owned, including when `header` is `plugin`.

The runtime suspends background work when the app is hidden, passcode-locked, in Lockdown Mode, or in the unlocked Hidden Chats space. It runs one background invocation per plugin at a time and rate-limits incoming message dispatch. Timer schedules restart on resume. Handlers are best effort and unprocessed events are dropped when a plugin is busy or suspended.

## Chat header scope

A `chatHeader` button shows in every chat unless its entry has a `chats` list. Then it shows only in chats that match one of the items:

- a kind of chat: `users`, `bots`, `groups` (basic groups and supergroups) or `channels`;
- a chat id in the `peer:<namespace>:<id>` form that `context.peerId` uses, for example `peer:2:1234567890`.

```json
{ "id": "standup", "point": "chatHeader", "document": "main", "title": "Standup", "chats": ["peer:2:1234567890"] },
{ "id": "poll", "point": "chatHeader", "document": "main", "title": "Quick poll", "chats": ["groups", "channels"] }
```

The list holds 1 to 32 items without repeats, and only `chatHeader` entries accept it. Telegram decides where the button shows, without running the plugin, so the plugin never learns which chats the user opens.

Chat ids need care, because a click on a button that shows in only one chat would tell the plugin which chat the user is in. So:

- An entry that lists chat ids must declare `chats.read` or `messages.read`, the permissions under which `context.peerId` is supplied anyway. Kinds need no permission.
- While the user hasn't granted either permission, or after they revoke it, chat ids never match. Kinds still do.
- Hidden chats and the Hidden Chats space never show plugin buttons, whatever the list says.

Until Telegram knows the chat's kind (just after a chat opens), only chat ids can match. Older Telegram versions ignore the field and show the button in every chat.

## Pages and modal windows

A `page` entry needs the `ui.page` permission and a `modal` entry needs `ui.modal`. Each permission is declared in the manifest with its own required flag and reason, appears in the install risk review and can be revoked in plugin settings.

A page or window opens only in response to the user. Choosing the entry in a menu, a header button, a confirmed plugin link or a slash command opens it. Inside the plugin's own foreground UI, `plugin.openPage` and `plugin.openModal` open it only while a direct mouse click or key press is being handled. The host issues a single-use gesture token for that input. The token belongs to one plugin and expires after one second. Background handlers (`newMessage`, `timer` and other events), timers and deferred actions never receive a token. Calls without a token are refused and recorded in the plugin's journal.

At most one plugin window is open at a time across all plugins. A plugin can't open another page or window within one second after its previous one closed.

The app draws the chrome of both surfaces outside the plugin's content, so the plugin can't draw over, hide or restyle it. A page uses the app's navigation header: Back on the left, the entry title in the centre and a compact orange badge with the plugin's icon and name on the right; clicking the badge opens the plugin's details (publisher, version, permissions, access journal, Edit in Loom Developer, Uninstall) over the page. The plugin's view fills the content area below the header and is clipped to it. A window shows an orange **Plugin · <plugin name>** badge row with the entry title and a **Close** button above the clipped plugin view, inside the standard window chrome. It is at most 640 × 720 pt and is centred over the main window. Esc, the close button and Back are handled by the app. Plugins get no access to system alerts or sheets. A page or window never covers the app; drawing over the app is the `overlay` point, which never takes input. With `messages.compose`, a page or a tab can also show Telegram's composer as a second app-drawn strip below the plugin's view ([The composer](permissions.md#the-composer)).

Closing a page or window, or navigating away from a page, ends its session and releases its view. Disabling or removing a plugin, or revoking `ui.page` or `ui.modal`, closes its open pages and windows.

### Keeping a page in navigation

By default a page lives only while it's on screen: opening a chat from it (`plugin.openChat`, or a Telegram link through `plugin.openURL`) replaces the page with the chat, and anything else pushed over it ends its session. Set `"keepInNavigation": true` on a `page` or `chatListMenu` entry to keep the page in the navigation stack instead:

```json
{ "id": "terminal", "point": "chatListMenu", "document": "main", "title": "Terminal", "header": "plugin", "keepInNavigation": true }
```

- While such a page is on top, `plugin.openChat(peerId, messageId)` and Telegram links open the chat above it. Back (the header button, Escape or swipe) returns to the page with its state intact: the session keeps running while the page is covered.
- The page still ends when it leaves the stack: Back from the page itself, choosing a chat in the chat list (which replaces the whole stack), closing it, or disabling or removing the plugin.
- Other entry points reject the option. Older Telegram versions ignore it and close the page as before.

## The empty chat area

An `emptyChat` entry replaces Telegram's empty chat screen (the area on the right while no chat is open) with the entry's document, full size:

```json
{ "id": "home", "point": "emptyChat", "document": "main", "title": "Terminal", "header": "plugin" }
```

- **One plugin at a time.** The install review lists the entry like any other. Each plugin with an `emptyChat` entry gets a **Show when no chat is open** switch in its details. It starts on only when no other installed plugin has it on, and turning it on for one plugin turns it off for the others. Updates keep the user's choice.
- **Always recoverable.** Turning the switch off, disabling or removing the plugin, revoking `ui.page`, a budget fault (which turns the plugin off) or a session that ends by itself shows Telegram's own empty screen again at once; the pane never passes to another plugin by itself. The Hidden Chats space keeps its own empty screen and never shows a plugin there.
- **Keeps its state.** The session starts the first time the empty area appears and stays alive while a chat covers it, so coming back shows the same state (scrollback, attached chat, typed history). It ends when the plugin stops owning the area: the switch is turned off, the plugin is disabled, updated or removed, or `ui.page` is revoked. Reads keep running while the area is covered, so keep subscriptions few and anything that loops over all chats cheap.
- **Same rules as a page.** It needs `ui.page`; reads need their own permissions; `context` holds only `point` (`"emptyChat"`), with no chat. `"header": "plugin"` gives the whole area to the plugin under Telegram's floating plugin badge (there is no Back); the default keeps the app-drawn **Plugin · <name>** row. With `messages.compose` the composer works as on a page: commands while no chat is attached, and `plugin.composeTo(peerId)` from the user's action points it at a chat the plugin shows in the pane. `plugin.openChat(peerId)` opens the chat the normal way instead, which closes the pane. `plugin.openPage` opens a page above the area.

## Full height

Every surface where Telegram draws chrome above the plugin's content can give the whole surface to the plugin instead: set `"header": "plugin"` on its entry in `plugin.json`. This works for `page`, `chatListMenu`, `modal`, `tab`, `sidePanel`, `floatingPanel`, `settings` and `emptyChat` (`"app"`, the default, keeps Telegram's header). The plugin's view then starts at the top of the surface (under the window's titlebar and traffic lights on a page) and draws its own header; Telegram keeps only small floating glass controls in a 52 pt band at the top:

| Surface | Leading | Trailing |
| --- | --- | --- |
| `page`, `chatListMenu` | Back | the plugin badge |
| `modal` | Close | the plugin badge |
| `tab`, `emptyChat` | — | the plugin badge |
| `sidePanel`, `floatingPanel`, `settings` | — | Pin and Collapse (floating), Dock or Undock, Close (docked), then the plugin badge |

- The controls are Telegram's own views above the plugin's view: the plugin can't draw over them, restyle them or take their clicks, and every plugin's overlays are masked out of them. Back and Close work as in the app header, Escape and swipe-back still go back, and the badge opens the plugin's details. On a narrow surface the badge shrinks to the plugin's icon but never disappears.
- `state insets = ["top": 0, "leading": 0, "trailing": 0, "bottom": 0, "collapsed": false] from plugin.chromeInsets()` tells the document what to keep clear: `top` is the band's height, `leading` and `trailing` the widths the controls (and on a page the traffic lights) take, `collapsed` whether the badge shows only its icon. It updates on resize and is all zero under Telegram's own header. Lay a custom title bar out as `HStack { … }.padding(leading: 14 + insets.leading, trailing: 14 + insets.trailing).frame(height: max(36, insets.top))`.
- On `sidePanel`, `floatingPanel` and `settings` the band is also the panel's title bar. Telegram draws a small grab handle at its top, and a drag in the band moves the floating panel (or pulls a docked one out of the sidebar, like the title row) wherever neither Telegram's controls nor the plugin's buttons, fields or tappable views sit. The top 10 pt always drags, and the scroll wheel over the band still scrolls the plugin.
- The composer's strip and placed modes work the same way on a full-height surface.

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

Overlay documents use the overlay view profile: no text input, and the only add-on profile with continuous `Particles` (foreground entries get one-shot bursts, see [README](README.md#physics-and-particles-in-add-ons); overlays take literal options, at most 4 emitters with 4 cells, birthRate 60, lifetime 12 s, 500 live particles, SF Symbol images from a list, outside loops), the built-in shaders (2 views) and one `Scene3D`. A plugin declares at most 4 overlay entries and each target shows at most 2 overlays, with 256 live elements each.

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

