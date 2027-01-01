# The player of adaptive video

The rules of a video that Telegram stores in several qualities, each cut into segments: what a playlist says, how fast the network is, which quality to load next, when to give up a load, and what stays in the player. The rules come from hls.js 1.7.3, through the Swift of `packages/HLSPlayback`.

| Module | What it decides |
|---|---|
| `playlist` | The segments of one quality and their bytes in its file |
| `levels` | The order of the qualities, the one that the chat loads ahead, and the one that a video starts with |
| `estimator`, `store` | The speed of each kind of network, shared by every player, and the seconds that each of several running loads pays for |
| `abr` | The quality of the next segment, and whether a running load gives way to a lower one |
| `buffer` | What plays without a stop, what is on screen, and what is removed |
| `fragment` | When the sound and the picture of a segment start and how long they last, read from its MP4 boxes |
| `stats` | The stalls and the waits after a seek, for the log |

No rule reads a clock, a file or the network. The time is an argument.

`fragment` answers only for the shape of segments that the server sends. Any other shape is `None`, and FFmpeg times that segment.

## Differences from the Swift

The signs of a playlist (`#`, `:`, `,`, `@`, `=`) are looked for as bytes, as in hls.js and RFC 8216. The Swift looked for whole characters, so a sign with a combining mark after it was not that sign. Names of files are equal when their bytes are. The server sends neither.

## Tests

```sh
cargo test --manifest-path rust/hls-playback/Cargo.toml --locked
```

`tests/hlsjs.txt` holds the answers of hls.js itself. They are made in telegram-ios (`submodules/HLSPlayback/Tools/hlsjs-goldens`), never by hand.
