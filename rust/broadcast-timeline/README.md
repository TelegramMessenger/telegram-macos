# The clock of live broadcasts

What a listener of a live broadcast hears and when. The app calls the crate through `rust/app/src/broadcast_timeline.rs`; the Swift side is `BroadcastTimeline.swift` and `BroadcastHandoffCoordinator.swift` in `packages/TelegramCallsCore/Sources/CallRules`. No sound and no picture crosses the border, only times, sizes and numbers.

| Part | What it decides |
|---|---|
| `Listener` | When a part of one second starts, when it ends, what waits behind it, and when the sound stalls |
| `LevelBitrates` | The bits a second of each quality: the mean of its last ten parts, or a usual value before the first |
| `edge_ms`, `target_latency_ms`, `live_sync_position_ms` | How far behind the live edge a player starts |
| `Stream` | Where the next part of a stream goes in the player |
| `Handoff` | Which sound plays while a listener becomes a speaker |

`Listener::queued` is the queue that the clock plays from. The app reads it to load a waiting part again in a better quality. `Listener::advance` answers every event that is due, in order.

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
```

`tests/swift.txt` holds answers of the Swift that the app had before. The two comparisons build that Swift from the history of the repository and give it and the crate the same random cases.
