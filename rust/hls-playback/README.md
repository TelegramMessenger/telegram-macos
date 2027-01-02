# The player of adaptive video

The rules of a video that Telegram stores in several qualities, each cut into segments: what a playlist says, how fast the network is, which quality to load next, when to give up a load, and what stays in the player. The rules come from hls.js 1.7.3, through the Swift that Telegram for iOS has (`submodules/HLSPlayback`). Its `docs/native-hls-player.md` explains where they differ from hls.js and why.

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
| `line` | The network of a live broadcast, and when a part of it gives way to a lower quality |
| `stats` | The stalls and the waits after a seek, for the log |

Nothing in the crate reads a clock, a file or the network. The time is an argument.

`rust/app/src/hls_playback.rs` is the one call from Swift: for the players, and for the media service, which alone reads the bytes of a segment.

`fragment` answers only for the shape of segments that the server sends. Any other shape is `None`, and FFmpeg times that segment.

## The app side

- `HLSSession` (`packages/TelegramMedia/HLSStreaming`) follows the orders of one player over MediaBox.
- `HLSVideoContent` there has what needs no player: the quality that the chat loads ahead, its opening, and the segments for the captions. The chat bubble, the media grid and the gallery ask `qualityKey`, so they load the quality that the player starts with.
- `packages/GalleryUI/Sources/GalleryPlayer/HLSNative` makes the parts: the header of the level and one segment in a temporary file. The media service times it.
- `HLSVideoNativeContentView` is the player of the gallery. It does not open a video without a playable quality, and the gallery then plays the original file.
- `rust/app/src/broadcast_timeline.rs` keeps the `line` of a live broadcast next to its player. No part of it crosses to Swift.
- `quality` of [`rust/broadcast-timeline`](../broadcast-timeline/README.md) is the choice of `abr` for a broadcast with several videos. Every video starts at its best quality. While a second of the broadcast does not fit the network, the first video above its lowest quality goes one down, the smallest first and the one in focus last. With one video and no sound the answer is that of `abr`.

What the code cannot show:

- Every byte goes through MediaBox, so a player joins the bytes that a preload already waits for, and a read from the disk never counts as a measure of the network.
- MediaBox ends a fetch of a range in the same way when it failed. So a load whose bytes are missing a moment after its fetch ended has failed, and is tried again. Preloads use `fetchedResourceRangeUntilOnDisk` for the same reason.
- `HLSNativePlayerSource` and the part store hop with `DispatchQueue.main.async`. `Queue.mainQueue().async` runs at once on the main thread, and the player calls its source from inside its own update.
- `ChunkMediaPlayerV2` draws no frame while it is paused, so the gallery keeps its own preview of a frame.

The log has three topics: `HLSNative` tells each step of a video, `HLSStart` is one line at the first frame, and `HLSSession` is one line when the player goes away.

## Differences from the Swift

The signs of a playlist (`#`, `:`, `,`, `@`, `=`) are looked for as bytes, as in hls.js and RFC 8216. The Swift looked for whole characters, so a sign with a combining mark after it was not that sign. Names of files are equal when their bytes are. The server sends neither.

The log had a line for each load that a seek cancels, and sometimes one more for a load that had just ended and was not cancelled. That line is gone.

## Tests

```sh
cargo test --manifest-path rust/hls-playback/Cargo.toml --locked
```

`tests/player` plays videos over a simulated disk and network, one case for each rule of `player`. `tests/swift.txt` holds what the Swift player did in seven random playbacks, event by event: `E` is an event, and the lines after it are its orders (`F` fetch, `C` cancel, `T` timer, `M` make, `R` remove, `B` show, `K` look, `H` hurry, `L` log) and the level on screen (`S`). Numbers with a fraction are the bits of a `Double`.

`tests/hlsjs.txt` holds the answers of hls.js itself. They are made in telegram-ios (`submodules/HLSPlayback/Tools/hlsjs-goldens`), never by hand.
