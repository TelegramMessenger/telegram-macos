# Real-time plugins

A multiplayer plugin (a chat room, a shared board, other players walking around a farm) needs updates as they happen, not on the next poll. Plugin engine 1.9.0 gives it two ways:

| | WebSocket to your own server | Long poll through the plugin's bot |
| --- | --- | --- |
| How | `socket.connect` to a `wss://` URL on a host the manifest declares | `bot.call` to an endpoint listed in the manifest bot's `longPoll`, which answers when something happens or after about 25 seconds |
| Latency | one network trip, both ways | one network trip down; each event ends the call, so the next event waits for a new call |
| Who the user is | your server has to find out: get a short-lived ticket from your bot first (below) | Telegram signs every call with the user's init data |
| Server | yours: any WebSocket server behind TLS on port 443 | the bot's Telegram Serverless endpoints; nothing else to run |
| Cost while idle | one open connection and a ping every 25 seconds | one HTTP request every 25 seconds per open view |
| Limits | 2 sockets per plugin, 64 KiB and 60 messages a second in, 16 KiB, 30 messages and 128 KiB a second out | 4 calls at a time and 20 per 10 seconds per plugin, 64 KiB up, 512 KiB down, 30 seconds per long-poll call |
| Review | "Keep a live connection to *host*" | "Call @bot" |

Use a WebSocket for anything that moves several times a second (positions, cursors, typing) or that many people watch at once. Use the long poll when the plugin already has a bot, events are rare (a message in a room, someone visiting a farm) and running a server isn't worth it.

## WebSockets

Declare each host as a `socket:<host>` permission and the engine version:

```json
{
  "minimumEngineVersion": "1.9.0",
  "permissions": [
    { "id": "socket:chat.example.com", "required": true, "reason": "Talk with the other people in the room as they write." }
  ]
}
```

The host is an exact lowercase public DNS name, like `network:` hosts; a plugin declares at most 4. The install review shows each as **Keep a live connection to chat.example.com** with Telegram's explanation, *Open a WebSocket to chat.example.com while the plugin is open, send it messages and receive its messages as they arrive*, and counts it as a place the plugin can send data to, so a plugin that also reads messages is rated critical. The user can turn each host off in the plugin's details.

```loom
import socket
state room = [:] from socket.connect("room", "wss://chat.example.com/rooms/lobby", "json")
```

**`socket.connect(name, url, format?)`** is a source: the socket is open while the view that declares it is open, and the state slot follows it. `name` (1–32 letters, digits, `-` or `_`) is how `socket.send` and `socket.close` find it; each view's names are its own. `url` is a `wss://` URL on a declared host, on the default port 443, without user, password or fragment. `format` is `"text"` (the default) or `"json"`. An empty `url` keeps the socket disconnected (`state` `idle`), and changing `url` or `format` closes the socket and opens a new one, so `socket.connect("room", joined ? url : "")` connects only while `joined` is true. The slot holds:

| Field | Meaning |
| --- | --- |
| `state` | `idle` (no URL), `connecting` (also while waiting to reconnect), `open` or `closed` |
| `reason` | why it isn't open: `network`, `timeout`, `tooLarge`, `flood`, `redirect` or `server` while reconnecting; `plugin`, `server`, `denied`, `undeclared`, `invalidURL`, `invalid`, `limit`, `duplicateName`, `unavailable`, `unsupported` or `background` when closed; `""` while open |
| `code` | the WebSocket close code of the last drop (`1006` when the network failed), `0` before any |
| `attempt`, `retryIn` | consecutive failed connections and the seconds until the next try |
| `messages` | the newest messages, at most 32 and 256 KiB together, oldest first |
| `last` | the newest message, or `nil` |
| `received` | how many messages arrived since the view opened |

Each message is `{seq, at, kind, …}`: `seq` counts from 1 for the view, `at` is the arrival time in milliseconds since 1970, and `kind` is `"text"` with `text`, `"json"` with the parsed `value`, `"invalid"` with the `text` that wasn't valid JSON, or `"binary"` with `base64`. With `format: "json"` Telegram parses each text frame in its sandboxed asset service (64 KiB, 8,192 values, 24 levels), never in the app; with `"text"` the document can still call `jsonParse(message.text)`. The slot changes once per message, so `on change(name)` runs for every message: read `room.last` there, or skip what `seq` says you've seen.

**`socket.send(name, value)`** sends a string as a text frame and any other value as JSON text (sorted keys), on the open socket `name`. As an action it drops what can't go; `await socket.send(name, value)` returns `true` once the frame is handed to the network and `false` when it was refused: the socket isn't open, the frame is empty or over 16 KiB, or it would pass 30 messages or 128 KiB in the last second (or 256 KiB still waiting to go out). Binary frames are received but not sent; send base64 in text.

**`socket.close(name)`** closes the socket with code 1000 for good (`state` `closed`, `reason` `plugin`). To connect again, change its `url`.

### Reconnecting

When the connection drops, the socket goes back to `connecting` with `reason` set and tries again after 1, 2, 4, 8, 16, 32 and then every 60 seconds, each up to a quarter longer at random, so a server that restarts isn't hit by every client at once. A connection that stayed open for 10 seconds starts the count again. Opening must finish within 10 seconds, and a ping every 25 seconds finds dead connections. The server ends a socket for good by closing it with code 1008 or a code from 4000 to 4999 (`state` `closed`, `reason` `server`, `code` the server's code): use it for a banned user or a room that no longer exists, and an ordinary close (1000, 1001) for a restart.

Telegram also closes every socket while it is hidden (`reason` `background`) and opens them again when it is shown, and closes them with their views when the user turns a grant off or plugins become unavailable (Lockdown Mode, passcode lock, the private space). A socket whose host grant is off reports `denied`; after `await plugin.request("socket:chat.example.com")` returns `true` it connects.

### Limits and safety

| | |
| --- | --- |
| Where | Foreground views: pages, tabs, panels, windows, settings, widgets and the other entries the user sees; never background handlers or overlays (such documents are refused at install) |
| Sockets | 2 open or reconnecting per plugin across all its views; the third reports `limit` |
| Incoming | 64 KiB per message and 60 messages a second; a bigger message or a faster stream cuts the connection (`tooLarge`, `flood`) and it reconnects with backoff |
| Outgoing | 16 KiB per message, 30 messages and 128 KiB a second, 256 KiB waiting |
| Network | `wss` on port 443 to declared hosts only; no redirects (a handshake that ends on another host is refused), cookies, stored credentials or caches; the system's TLS checks |
| Data | JSON is parsed in the sandboxed asset service; binary frames are handed over as base64 and never interpreted |
| Journal | each connection is recorded in the plugin's access journal as `socket.connect` under `socket:<host>`, allowed or refused |
| macOS | 10.15 and later; on 10.13 and 10.14 the slot reports `closed` with `reason` `unsupported` |

The socket sends no Telegram identity. To know who is connecting, let the plugin's bot hand out a ticket: an endpoint that `bot.call` reaches gets the verified user in `ctx.initData.user`, signs `{user, expires}` with a secret your WebSocket server shares, and the plugin connects with `wss://chat.example.com/ws?ticket=…`. Keep tickets short-lived (a minute) and single-use, and treat everything a client sends as untrusted.

### Example: a chat room

```loom
import socket
state context = [:]
state draft = ""
state room = [:] from socket.connect("room", "wss://chat.example.com/rooms/lobby", "json")

on send() {
    let sent = await socket.send("room", ["type": "say", "text": trim(draft)])
    if sent { draft = "" }
}

VStack(spacing: 8, alignment: .leading) {
    Text(room.state == "open" ? "Live" : (room.state == "connecting" ? "Reconnecting…" : "Offline")).font(size: 12).color(.secondary)
    ScrollView {
        VStack(spacing: 4, alignment: .leading) {
            for message in room.messages ?? [] key message.seq {
                if message.kind == "json" && message.value.type == "say" {
                    Text("\(message.value.from): \(message.value.text)").font(size: 14).fillWidth()
                }
            }
        }
    }.grow(1)
    HStack(spacing: 8) {
        TextField("Message", text: $draft).limit(500).fillWidth()
        Button("Send") { emit("send") }.disabled(room.state != "open" || trim(draft) == "")
    }
}.padding(16).fillWidth().fillHeight()
```

The server broadcasts `{"type": "say", "from": "Ann", "text": "hi"}` to everyone in the room, including the sender; the view shows the newest 32.

### Example: presence

Other players' positions arrive several times a second, so the plugin keeps only the newest snapshot and sends its own position at most ten times a second:

```loom
import socket
state context = [:]
state me = [0, 0]
state players = []
state pending = nil
state presence = [:] from socket.connect("presence", "wss://play.example.com/farm/42", "json")

on change(name) {
    if name == "presence" && presence.last?.kind == "json" && presence.last?.value.type == "players" {
        players = presence.last.value.players
    }
}

on move(x, z) {
    me = [x, z]
    if pending == nil {
        pending = after(0.1) {
            pending = nil
            socket.send("presence", ["type": "at", "x": me[0], "z": me[1]])
        }
    }
}

VStack(spacing: 6, alignment: .leading) {
    Text("\(count(players)) here").font(size: 13, weight: .semibold)
    for player in players key player.id {
        Text("\(player.name) at \(player.x), \(player.z)").font(size: 12).color(.secondary)
    }
}.padding(12)
```

## Long poll through the bot

List the endpoints that wait for events in the manifest's bot:

```json
"bot": {
  "username": "farm_game_bot",
  "origin": "https://app9248632448.tgcloud.ai",
  "key": "…",
  "longPoll": ["live"]
}
```

`bot.call` waits up to 30 seconds instead of 15 for these endpoints (1 to 4 names, without repeats; engine 1.9.0, since older apps would give up after 15 seconds). Everything else about the call stays the same: the signed request, the user's init data, 4 calls at a time and 20 per 10 seconds, so a plugin keeps one long poll running and has three calls left for everything else. The endpoint answers as soon as there is something new, or with nothing after about 25 seconds, and the plugin calls again at once:

```loom
import bot
state context = [:]
state since = 0
state visitors = []

on invoke(input) { emit("poll") }

on poll() {
    try {
        let update = await bot.call("live", ["since": since])
        since = update.since
        visitors = update.visitors
        emit("poll")
    } catch err {
        after(5) { emit("poll") }
    }
}

VStack(spacing: 6, alignment: .leading) {
    for visitor in visitors key visitor.id { Text(visitor.name).font(size: 13) }
}.padding(12)
```

Wait after a failure (`after(5)`), or a bot that is down turns the loop into 20 failed calls every 10 seconds until `LIMIT` stops it.

The bot side holds the request open until an event arrives. On Telegram Serverless that means an endpoint that waits: the platform's SDK reference (`docs/tgcloud-sdk.md` in a tgcloud project) documents `db`, `api`, `fetch` and `console`, but no timer and no wall-clock limit for an endpoint, so check both on your bot before relying on it. Without a timer an endpoint can only re-query the database in a loop, which costs a query per turn; if endpoints are cut off sooner than 25 seconds, return earlier (the plugin just calls again). When the platform can't hold requests open, answer at once and let the plugin call again after a few seconds: that is plain polling, which the farm's live presence does today with 3 seconds while busy and 16 while quiet.
