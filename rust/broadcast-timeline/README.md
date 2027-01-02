# The clock of live broadcasts

What a listener or a viewer of a live broadcast gets and when. The app calls it through `rust/app/src/broadcast_timeline.rs`; the Swift side is `BroadcastPlaybackController.swift` in `packages/TelegramCallsCore/Sources/BroadcastPlayback`, one for a listener and for a viewer. It asks the system for what an order says and brings the answer back. No sound and no picture crosses the border, only times, sizes and numbers.

| Part | What it decides |
|---|---|
| `Listener` | When a part of one second starts, when it ends, what waits behind it, and when the sound stalls |
| `LevelBitrates` | The bits a second of each quality: the mean of its last ten parts, or a usual value before the first |
| `edge_ms`, `target_latency_ms`, `live_sync_position_ms` | How far behind the live edge a player starts |
| `Stream` | Where the next part of a stream goes in the player |
| `Handoff` | Which sound plays while a listener becomes a speaker |
| `player::Player` | Which second is loaded next and in which quality, when it is given to the app, and when a slow load is given up |
| `session::Session` | When a listener's player starts and stops, which answers it still hears, and what the call shows |
| `viewer::Viewer` | Which seconds of a live stream stand in the app's player, and when it jumps over a broken one |

`Listener::queued` is the queue that the clock plays from. The player reads it to load a waiting part again in a better quality. `Listener::advance` answers every event that is due, in order.

## The player

`Player::step` takes one event and a look at the world (the clock, the kind of network, the estimate of its speed and the time of an answer) and answers one order. The caller carries it out and asks with `Event::Continue` until the answer is `Order::Rest`. It need not ask after an order with which `is_done` holds: the answer would be `Order::Rest`. An answer may come while an order is carried out: its own orders go first, then the rest of the earlier ones. `Event::Name`, `Event::Channel` and `Event::Speaker` only tell the player something: they answer `Order::Rest` and leave the orders that wait.

A channel that is named twice is loaded twice, as in the Swift: `Order::Load` comes again with the same id and quality. The quality is the one chosen for the last mention, or, once the speed is known, for the mention with the highest limit. Each answer and each timer of that id counts, and `Order::Cancel` ends the newest of them.

| Limit | Value |
|---|---|
| A part, and the earliest it is asked for | 1 s, when its end is not past the live edge |
| The distance from the live edge | 3 s, and 1 s more after a stall |
| What the server keeps | 30 s: after a longer rejoin the player starts again at the edge |
| Seconds that load at once | 2 |
| Ahead of the playhead, with what is loading | 30 s |
| Loaded before a listener starts, and after a stall | 1 s, 2 s |
| Loaded before a stream starts, and after a stall | 2 s, 2 s |
| A part that is not ready, the live edge without an answer | asked again after 0.1 s, after 1 s, without an end |
| A slow load | looked at every 0.1 s; sound is never given up |
| The quality of a stream | medium or full |
| The choice of the quality | without a wait, else with a wait of up to 1 s |

Each is held by a test in `tests/player.rs`.

The speed of the link belongs to all players of the app, and the time of an answer goes with it, so both stay outside, in `Line` of [`rust/hls-playback`](../hls-playback/README.md) with their limits. The player gets them with every call. It answers `Order::Answered` and `Order::Sample` with what it saw, and asks with `Order::Slow` whether a load should go on in a lower quality. `rust/app/src/broadcast_timeline.rs` keeps the `Line` next to the player and carries these three orders out itself; Swift gets only the orders that need the app. Every play of a listener has a new `Line`, and the loads before it are forgotten.

## The session of a listener

`session::Session` holds the `Handoff` and the player of one listener. `Session::step` takes an `Event` and answers an `Order` of `steps`, as `Viewer::step` does, and works like `Player::step`: one event goes in, one order comes out, and `Event::Continue` inside `Event::Player` asks for the next one until `Order::Rest`.

- Every play has a new player and a number. The orders of the player carry the number, and its answers bring it back. For Swift both are one id: the number in the upper 32 bits, the id of the player in the lower. An answer with the number of an earlier play says nothing, and the speakers told before it go with it. Names, channels and `Event::Continue` are heard with any number.
- The names and the channels told before a play are told again to its player. `Order::Clear` forgets them, and the app tells its channels anew.
- `Order::Keep` comes first after a part that is heard: the app keeps what the part brought until it is given or thrown away. The bridge does not hand it out alone, it marks the order after it with `keeps`. `Order::Clear` throws away all that is kept. It comes after a play has cancelled its requests.
- The tick of the handoff is a timer with the id 0. The player counts from 1.
- `Order::State` comes last, and only when the state is not the one told before.
- After the player asked to join again, a `none` without keep is not heard. Every other mode goes to the handoff. The wait ends with the next `broadcast`, which goes on with the same player, or with the end of the play.
- After `Event::Stop` the cancels and `Order::Clear` still come, but no state and no tick.

Each is held by a test in `tests/session.rs`.

## The viewer of a live stream

`viewer::Viewer` holds the player of one stream and the list of its films. The app keeps the files and knows them by number.

- The first `Event::Joined` starts the player, every other one goes on.
- `Order::Read` gives the part told before it to the reader. `Event::Read` brings the number back with the sound of the film, or says that the part cannot be played: its second is then a hole. Only the last reading of a second counts.
- `Order::Film` comes for every film that stands in the app's player after a change, in order, and `Order::Show` ends the list. `Order::Free` lets a file go.
- A report of the app's player counts after the first jump and when its place is a number. It goes to the rules first, then the played films leave, then a hole is looked for.

| Limit | Value |
|---|---|
| A played film leaves | more than 1 s after its end |
| A hole is remembered | until 2 s after its end |
| A player that waits jumps over a hole | from 1 s before its start until its end |
| It jumps to | the first film that starts at the end of the hole or later |

A place that does not fit into 64 bits of milliseconds counts as the nearest one that does.

Each is held by a test in `tests/viewer.rs` or in `src/viewer.rs`.

## From listener to speaker

The rule comes from `GroupInstanceCustomImpl` in tgcalls and keeps its habits:

- Leaving the broadcast with `keep_broadcast_if_was_enabled` keeps it playing while the call joins again. The call then shows that it is connected and in transition. Leaving it without that stops it at once.
- Entering the broadcast starts it and forgets that it was connected. A kept broadcast goes on and stays kept.
- `tick`, called at the start and every half a second, marks the broadcast as connected while it is the mode or is kept.
- Any change of the RTC connection, on or off, ends a kept broadcast.

Every step answers `Changes`: whether the broadcast plays now, and the network state that the call shows. The app calls back for what is in it and for nothing else.

## Tests

```sh
cargo test --manifest-path rust/broadcast-timeline/Cargo.toml --locked
python3 rust/broadcast-timeline/compare.py
python3 rust/broadcast-timeline/compare_handoff.py
cargo run --release --manifest-path rust/broadcast-timeline/Cargo.toml --example replay < rust/broadcast-timeline/tests/player.txt
```

`tests/swift.txt` holds answers of the Swift that the app had before. The two comparisons build that Swift from the history of the repository and give it and the crate the same random cases. They do not touch the player.

The player is held by `tests/player.rs` and by `tests/player.txt`, recordings of the Swift that the app had before (`BroadcastPlaybackController.swift`): what happened (`>`, or `>>` inside an order) and what it ordered (`<`). `examples/replay.rs` gives any such recordings to the crate and prints where the orders differ.

`tests/session.txt` holds recordings of a whole listener in the Swift that the app had before: `BroadcastListenerSession.swift` with its handoff and its player. `tests/session.rs` gives them to the session and carries its orders out as the app does, and `examples/replay.rs` reads them too. The estimate of the speed may differ in its last digits, everything else is the same. Each is named after the rule that it shows and has the same signs: what happened (`>`, or `>>` inside an order) and what the session asked the app for (`<`), in the order it asked. The clock is moved by hand and the network is made up, so these are not recordings of a real call.

After the kind of an event come the number of the network, the estimate of its speed and the time, then the words of the event itself. A number with a point is written by its bits. Timers, live edges and parts are numbered together, and an answer starts with the number of what it answers. `unread` is a part that came but could not be read. `audio` and `video` end with the number of the part that is given; `5.2` is the second answer to request 5. The videos of one second are sorted by name.

`tests/viewer.txt` holds recordings of a whole viewer of a live stream in the Swift that the app had before: `GroupCallStreamPlayer.swift` and `BroadcastStreamPlayerSource.swift` with their player of the rules. `tests/viewer.rs` and `examples/replay.rs` read them in the same way. They have the same signs, and timers, live edges, parts and readings are numbered together. In `read 9 4` the part that came with load 4 is given to the reader; the event `read 9 1 1.02` says that it is a film with so many seconds of sound, `read 9 0 -` that it cannot be played. `films` names every film that the app's player has after a change: its number, its start, its end and the start of its sound. `free` lets a film go, after everything else of its event. `play` is a report of the app's player: where it is, and 1 while it plays. At `close` the app lets go of the viewer without a stop.
