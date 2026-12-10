# Terminal

[Terminal](../../../tools/loom-plugins/terminal) is a sample plugin that turns a chat into a terminal: monospaced green-on-black scrollback of the open chat, a command prompt, and Telegram's own composer under it for the messages. It shows the three pieces a chat client built as a plugin needs: live reads, [keys](permissions.md#keys) for a command line, and [the composer](permissions.md#the-composer) for sending without a confirmation sheet per message.

## Install and open

Terminal is a `chatListMenu` entry (**Terminal** in the Chats header compose (pencil) menu) and a `page` entry that a chat's context menu shows; both open the same page in the main area, full height with its own green-on-black header (`"header": "plugin"`), under Telegram's floating Back button and plugin badge. Opened from a chat, it shows that chat and Telegram points the composer at it. The install review asks for `chats.read`, `messages.read` and `ui.page` (required) and `messages.compose` (optional). Without `messages.compose` the terminal falls back to its own command prompt and can only read.

```sh
swift run --package-path packages/LoomPlugins loom-plugin check tools/loom-plugins/terminal
swift run --package-path packages/LoomPlugins loom-plugin page-shot tools/loom-plugins/terminal terminal night /tmp/terminal.png --submit "/chats" --submit "/open avery"
```

`page-shot` opens the entry with the chrome and composer the app draws (a lab backend stands in for TelegramEngine) and submits each `--submit` line in Telegram's field as the user would.

![Terminal, night](screenshots/terminal-night.png)

## Commands

The terminal has one input line, Telegram's composer, drawn as `Avery Chen › …` (or `$ ›` before a chat is open) in the terminal's font:

| Typed | Does |
| --- | --- |
| text | Sends it to the open chat. The terminal never sees it. |
| `//text` | Sends `/text` to the open chat (bot commands). |
| `/help` | Lists the commands. |
| `/chats` | Lists up to 30 recent chats with their unread counts. Click a row to open it. |
| `/open <name, @username or number>` | Opens a chat: an exact username, then an exact title, then a title or username that starts with or contains the words. A number opens that row of `/chats`. Tab completes the name. |
| `/search <text>` | Searches the open chat and prints up to 20 hits; click one to open it in the chat. |
| `/close` | Closes the chat. |
| `/clear` | Clears the console. |
| `/page` | Opens the terminal as a page. |
| `/style glass` or `/style plain` | Switches the input line between Telegram's glass capsule and the plain terminal line. |

↑ and ↓ on an empty line or a command walk the command history; Tab completes `/open` and command names.

![Terminal, one input line](screenshots/terminal-chat-plain-night.png)
![Terminal, glass input line](screenshots/terminal-chat-glass-night.png)

The scrollback is `telegram.messages.history(peerId:, count: 60)`, live, newest at the bottom in a `ScrollView(anchor: .bottom)`. Each line is `HH:MM author> text`. A message without text, or with media, shows chips such as `[photo]`, `[file report.pdf]`, `[voice 0:12]`, `[video 1:05]`, `[video message 0:07]`, `[sticker]` and `[gif]`, read from the message's `media` records (`kind`, and for files `fileKind`, `fileName` and `duration`). Clicking a chip calls `plugin.openChat(peerId, messageId)`, which opens the message in the real chat.

## How it uses the platform

- **Full height**: both entries use `"header": "plugin"`. The terminal's header bar reads `plugin.chromeInsets()` and pads itself by `insets.leading` and `insets.trailing` so the title and the hints never sit under Back or the badge.
- **One input**: `Composer(style: "plain", font: "monospaced", size: 13, color:, placeholder:, accent:, commandPrefix: "/")` is the input line. `on composerCommand(text)` runs commands, `on composerKey(name, text)` handles ↑, ↓ and Tab and fills the line with `plugin.setComposerText(…)`, and `on composerInput(text)` keeps the line for completion. Messages never reach the terminal.
- **Opening a chat**: `/open` runs in `on composerCommand`, which is the user's action, so `plugin.composeTo(peerId)` points the composer at the chat; Telegram draws its name as the prompt.
- **Read state**: while the terminal is in front with a chat open, Telegram marks that chat read, as an open chat would.

Not covered yet: replies, edits, reactions, attachments, forum topics and `/open` of a chat outside the 100 most recent ones (`telegram.search.chats` is asynchronous, and the composer target can only change while the user's key press is handled).
