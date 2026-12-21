# Dev Inspector

Dev Inspector is a local developer channel into a running **Debug** Telegram build. Agents and scripts use it to open screens, take screenshots, read the Loom element tree and, when allowed, click and type. It works on whatever session the app has logged in, so the screens show that account's real data.

- Server: `packages/Loom/Sources/LoomTools/Inspector/` (protocol, tree serializer, Unix socket server)
- App commands: `Telegram-Mac/packages-integration/hooks/DevInspectorInstall.swift`
- CLI: `tools/tgdev/tgdev` (Python 3, no dependencies)
- Tests: `packages/LoomTelegram/Tests/LoomTelegramUITests/DevInspectorTests.swift`

## Enabling

1. Run a Debug build on an isolated profile, never on the owner's: `TG_ISOLATED_PROFILE=<name> <DerivedData>/Build/Products/Debug/Telegram.app/Contents/MacOS/Telegram` (lowercase letters, digits and dashes). A new profile starts logged out; log in with a test account. Each isolated profile gets its own inspector, so several Debug apps can run side by side; run `tgdev` with the same `TG_ISOLATED_PROFILE` (or `TGDEV_PROFILE`) to reach yours.
2. Open **Settings → Developer → Dev Inspector** and turn on **Dev Inspector**. The choice is stored in the app's user defaults (shared by every Debug profile), and the server starts again on the next launch.
3. Turn on **Allow Input** only when a tool needs to click, press keys, type or scroll. It is off by default and switches off with the inspector.

When the server starts it writes `~/Library/Application Support/Telegram Desktop Dev/inspector.json` (mode 0600) with the socket path and a random 256-bit token. The socket lives in the app's temporary directory (`$TMPDIR/tgdev-<uid>/inspector.sock`, directory 0700, socket 0600). On an isolated profile the names are `inspector-<profile>.json` and `<profile>.sock`. The CLI finds the file itself: the profile's file when `TGDEV_PROFILE` or `TG_ISOLATED_PROFILE` is set, otherwise the newest `inspector.json`; set `TGDEV_INFO` to use another path. Turning the inspector off deletes the file and the socket.

## Safety

- The server and all its commands are compiled only with `DEBUG`. Release, beta and App Store builds contain no server code. `DevInspectorBuildTests` checks that every inspector source is wrapped in `#if DEBUG` and that the server class exists only in Debug builds.
- Off by default. Nothing listens until the Developer switch is on.
- Every request must carry the token from `inspector.json`. Connections from another user id are dropped before reading.
- Read-only by default: `click`, `key`, `type`, `scroll` and `fling` fail with `input_disabled` until **Allow Input** is on. `open`, `back` and `close` navigate but never send messages or change settings by themselves.
- Real account data: screenshots and trees contain the owner's chats. Keep the output local and delete screenshots you no longer need.
- Hidden chats are never exposed. `open` refuses peers hidden by Hidden Chats, links that resolve to a hidden peer do nothing, and `shot`, `tree`, `click` and `scroll` fail with `hidden_chat` while a hidden chat is the open chat.
- Secure Loom fields are redacted in the tree, and `wait --text` never matches them.

## Protocol

One request per connection: a JSON object followed by a newline, answered by one JSON object followed by a newline. Every answer has `ok`; failures add `error` (a code) and `message`. Commands run on the main thread.

```json
{"token": "…", "cmd": "tree", "depth": 4}
```

In `screens`, inspect each mounted controller’s `skin.status`. An `applied` screen uses the active skin’s prelude or replacement. An `unchanged` screen compiled identically or uses no changed components. An `inactive` result means no skin is selected. For `refusal`, `failure`, `fallback` or `not warmed`, read `skin.reason` to see why the screen kept its served document.

Coordinates are window points with the origin at the top-left of the window content, the same orientation as screenshots. Element frames are `[x, y, width, height]`. A screenshot is `scale` pixels per point.

## Commands

| Command | Arguments | Result |
|---|---|---|
| `ping` | | `pid`, `input` (whether Allow Input is on) |
| `windows` | | `windows`: `id`, `title`, `class`, `frame` (screen), `content`, `key`, `main`, `scale` |
| `screens` | | `navigation` (`depth`, `top` controller class), `modals`, `loom` (visible Loom screens with `screen` id, `window`, `frame` and `skin` containing the active skin id, status and any reason), `hiddenChatOnScreen`, `chat` (the open chat's peer id, absent for hidden chats) |
| `tree` | `window`, `depth` (64), `limit` (2000), `legacy` | `loom`: one entry per visible Loom view with `screen`, `title`, `frame` and `elements` (`kind`, `id`, `depth`, `frame`, `text`, `value`, flags `tappable`, `disabled`, `focused`, `offscreen`, `secure`). `views`: AppKit view classes, frames and accessibility identifiers, added with `legacy` or when the window has no Loom view |
| `shot` | `window`, `id` (Loom element) or `axid` (view accessibility identifier) | `png` (base64), `width`, `height`, `scale`. Without `id`/`axid` it is the whole window at backing scale |
| `open` | `route` | See routes below |
| `back` | `window` | Closes the top modal, otherwise pops the main navigation |
| `close` | `window` | Closes the top modal; `not_found` when there is none |
| `wait` | `id` and/or `text`, `timeout` (5, max 30), `window` | `found: true`, or `timeout` |
| `click` | `id`, `axid` or `point` `[x, y]`; `button` (`right`), `count` (1–3), `modifiers` | Posts mouse down/up events to the app queue for the window |
| `key` | `key` such as `return`, `escape`, `tab`, `up`, `k`, `cmd+k`, `cmd+shift+n` | Posts key down/up |
| `type` | `text` | Posts one key down/up per character into the focused responder |
| `scroll` | `id`, `axid` or `point`; `dy`, `dx` in points | Sends a precise scroll-wheel event through `window.sendEvent` |
| `fling` | `id`, `axid` or `point` (default: window center); `direction` (`up` reveals older content above, `down`), `velocity` (pt/s, 8000), `finger` (ms, 80), `hz` (120), `decay` (momentum factor per ms, 0.9967), `stop` (pt/s where momentum ends, 30), `delay` (ms); `sample`, `settle` (ms, 700), `probe` (comma-separated substrings of a layer's class or of the view that owns it) | A trackpad fling in real time: may-begin, began and changed events whose speed ramps up to `velocity`, ended, then momentum events decaying by `decay` until `stop`. Finger events go through `window.sendEvent`; momentum events go to the view the gesture hit, because AppKit drops synthetic momentum events in `sendEvent`. Answers when the momentum ends with `log` (`[scheduled, delivered, dy, phase, momentum]`, trace-clock seconds) and, with `sample`, `samples` taken each event tick until `settle` after the end: `[time, model offset, presented offset, content height, rows, probes, stale, frame divisor]`. Rows are the scroll's visible content sublayers `[id, minY, maxY, painted]` and probes the matching layers `[id, minX, minY, maxY, inScrollContent]`, all window coordinates from the presentation tree. `stale` is 1 when Core Animation returned the same cached presentation as the previous sample. A fling that starts during another one interrupts it |
| `mock` | `action` (`list`, `open`, `reload`), `name`, `presentation` (`modal`, `page`) | `list`: `mockups` (`name`, `path`, `data`, `open`) and `folder`. `open`: opens `mockups/<name>.loom`; `reload`: recompiles it in place. Presentation only, allowed without Allow Input. See [mockups.md](mockups.md) |
| `stubs` | `limit` (50, max 200) | `stubs`: the latest calls served by Debug library stubs, oldest first (`function`, `kind`, `arguments`, `screen`, `mock`, `warning`, `line`), and `declarationsChanged` (the checkout's `TelegramLibraries.json` differs from the build). See [add a library function live](../screens/app-data.md#recipe-add-a-library-function-live) |

Input events are real `NSEvent`s routed through `NSApplication` and the window, so hit testing, first-responder handling and key equivalents run as for a person. Click an input field before typing into it.

### Routes

| Route | Opens |
|---|---|
| `tg://…`, `https://t.me/…` | Any link through the app's link handler (wallet, gifts, invoices, stickers, settings sections, …) |
| `@username` | `https://t.me/username` |
| `chat:<peer>` | The chat |
| `message:<peer>:<id>` | The chat scrolled to a cloud message |
| `profile:<peer>` | Peer info |
| `select` | Toggles message selection in the open chat; then `tgdev click` on messages selects them (context menus don't open while the app is in the background) |
| `settings`, `settings/<section>` | `tg://settings[/section]` |

`<peer>` is a Postbox peer id (`PeerId.toInt64()`) or `user:<id>`, `group:<id>`, `channel:<id>` with the API id. A Bot API style negative id (`chat:-7770100`) is neither and stops a Debug build on a Postbox assertion; write `chat:group:7770100`.

## CLI

```sh
tools/tgdev/tgdev ping
tools/tgdev/tgdev windows
tools/tgdev/tgdev screens
tools/tgdev/tgdev open settings/privacy
tools/tgdev/tgdev open @durov
tools/tgdev/tgdev wait --id send --timeout 10
tools/tgdev/tgdev tree --depth 6
tools/tgdev/tgdev tree --element text --question "why here" --tokens 800
tools/tgdev/tgdev tree --legacy --json > tree.json
tools/tgdev/tgdev shot -o /tmp/window.png
tools/tgdev/tgdev shot --id balance -o /tmp/balance.png
tools/tgdev/tgdev click send
tools/tgdev/tgdev click --point 120,300 --count 2
tools/tgdev/tgdev type "Hello"
tools/tgdev/tgdev key cmd+k
tools/tgdev/tgdev scroll --id list --dy -400
tools/tgdev/tgdev fling --point 650,450 --direction up --velocity 12000 --sample --probe AvatarImageLayer --events fling.json
tools/tgdev/tgdev back
tools/tgdev/tgdev mock list
tools/tgdev/tgdev mock open example --modal
tools/tgdev/tgdev mock reload example
tools/tgdev/tgdev stubs --limit 20
```

Every command takes `--window <id>` from `tgdev windows`; the default is the key window. `--json` prints the raw answer; `tree` otherwise prints an indented outline. Errors go to stderr with exit code 1.

## Agent workflow

For a headless comparison, run `tools/loom/loom tree input.text --element text --question "why here" --json` against the mock. The [debugging guide](agent-debugging.md) explains the frame and source links. Read the [recording privacy notes](agent-debugging.md#local-time-travel) before starting a live recording. Live screens can contain account data.

1. `tgdev open <route>` and `tgdev wait --id <element>` until the screen is ready.
2. `tgdev shot -o before.png` and `tgdev tree` to find element ids and frames.
3. Edit the screen's `.loom` file in the checkout. [Live reload](live-reload.md) applies it to the open screen.
4. `tgdev wait --id <changed element>` (or a short pause) and `tgdev shot -o after.png`; compare.
5. With Allow Input on, `tgdev click <id>` / `type` / `key` to walk a flow, taking a shot after each step.

Use `back` or `close` to leave the screen as it was.

To build a new screen from a design picture, start with a [mockup](mockups.md) instead of a real screen.
