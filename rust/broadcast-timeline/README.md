# The clock of live broadcasts

What a listener of a live broadcast hears and when. The app calls all of it but `player::Player` through `rust/app/src/broadcast_timeline.rs`; the Swift side is `BroadcastTimeline.swift` and `BroadcastHandoffCoordinator.swift` in `packages/TelegramCallsCore/Sources/CallRules`. No sound and no picture crosses the border, only times, sizes and numbers.

| Part | What it decides |
|---|---|
| `Listener` | When a part of one second starts, when it ends, what waits behind it, and when the sound stalls |
| `LevelBitrates` | The bits a second of each quality: the mean of its last ten parts, or a usual value before the first |
| `edge_ms`, `target_latency_ms`, `live_sync_position_ms` | How far behind the live edge a player starts |
| `Stream` | Where the next part of a stream goes in the player |
| `Handoff` | Which sound plays while a listener becomes a speaker |
| `player::Player` | Which second is loaded next and in which quality, when it is given to the app, and when a slow load is given up |

`Listener::queued` is the queue that the clock plays from. The app reads it to load a waiting part again in a better quality. `Listener::advance` answers every event that is due, in order.

## The player

The app still plays with `BroadcastPlaybackController.swift`; these are its rules, for the change that connects them.

`Player::step` takes one event and a look at the world (the clock, the kind of network and the estimate of its speed) and answers one order. The caller carries it out and asks with `Event::Continue` until the answer is `Order::Rest`. An answer may come while an order is carried out: its own orders go first, then the rest of the earlier ones.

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
| A sample of the link | at least 50 ms long; the first estimate is 500 kbit/s |
| The time of an answer | at least 5 ms, 100 ms before the first |

Each is held by a test in `tests/player.rs`. The estimate of the link belongs to all players of the app, so it stays outside: the player gets it with every call, answers `Order::Sample` with what it measured, and asks with `Order::Slow` whether a load should go on in a lower quality.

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

The player is held by `tests/player.rs` and by `tests/player.txt`, recordings of `BroadcastPlaybackController.swift`: what happened (`>`, or `>>` inside an order) and what it ordered (`<`). `examples/replay.rs` gives any such recordings to the crate and prints where the orders differ.
