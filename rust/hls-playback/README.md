# The player of adaptive video

The rules of a video that Telegram stores in several qualities, each cut into segments: what a playlist says, how fast the network is, which quality to load next, when to give up a load, and what stays in the player. The rules come from hls.js 1.7.3, through the Swift of `packages/HLSPlayback`.

`player` is one playing video. The app tells it what happened (`Event`) and does what it answers (`Order`), in order: bring bytes to the disk, make a part, show the parts, wait. It owns the state of a playback, so the app keeps none.

| Module | What it decides |
|---|---|
| `player` | Which segment of which quality comes next, when a failed load is tried again, and when a level is avoided |
| `disk` | Which bytes of a file still have to come |
| `playlist` | The segments of one quality and their bytes in its file |
| `levels` | The quality that the chat loads ahead, and the one that a video starts with |
| `estimator`, `store` | The speed of each kind of network, shared by every player, and the seconds that each of several running loads pays for |
| `abr` | The quality of the next segment, and whether a running load gives way to a lower one |
| `buffer` | What plays without a stop, what is on screen, and what is removed |
| `fragment` | When the sound and the picture of a segment start and how long they last, read from its MP4 boxes |
| `stats` | The stalls and the waits after a seek, for the log |

Nothing here reads a clock, a file or the network. The time is an argument.

`fragment` answers only for the shape of segments that the server sends. Any other shape is `None`, and FFmpeg times that segment.

## Differences from the Swift

The signs of a playlist (`#`, `:`, `,`, `@`, `=`) are looked for as bytes, as in hls.js and RFC 8216. The Swift looked for whole characters, so a sign with a combining mark after it was not that sign. Names of files are equal when their bytes are. The server sends neither.

The log had a line for each load that a seek cancels, and sometimes one more for a load that had just ended and was not cancelled. That line is gone.

## Tests

```sh
cargo test --manifest-path rust/hls-playback/Cargo.toml --locked
```

`tests/player` plays videos over a simulated disk and network, one case for each rule of `player`. `tests/swift.txt` holds what the Swift player did in seven random playbacks, event by event: `E` is an event, and the lines after it are its orders (`F` fetch, `C` cancel, `T` timer, `M` make, `R` remove, `B` show, `K` look, `H` hurry, `L` log) and the level on screen (`S`). Numbers with a fraction are the bits of a `Double`.

`tests/hlsjs.txt` holds the answers of hls.js itself. They are made in telegram-ios (`submodules/HLSPlayback/Tools/hlsjs-goldens`), never by hand.
