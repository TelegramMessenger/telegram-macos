# telegram-hls-playback

Reads the two things a streamed video gets from strangers: the list of its parts (`HLSMediaPlaylist.swift`) and the times inside a part (`HLSFragmentTiming.swift` of `packages/HLSPlayback`). The answers, refusals and limits are the ones of Swift. No unsafe code, no files, no threads. The app doesn't call this crate yet.

## Times of a part

`part_timing(bytes, length)` gets the first bytes of a part and the length of the whole part. A part begins with its boxes, and the pictures and sound after them aren't needed, so 16 KB of a part of 5 MB are enough.

| Answer | What the caller does |
| --- | --- |
| `Known` | takes the start and length of sound and picture and the codec |
| `Unknown` | asks FFmpeg, as today: a damaged part, or a shape that Telegram's servers don't make |
| `NeedsBytes(count)` | asks again with at least `count` bytes from the start |

`count` is always more than the caller gave and never more than `length`. A caller that starts with 16 KB and at least doubles what it holds each time asks again at most 12 times for the largest part the app reads, 64 MB, and gets the answer it would get for the whole part. A track has at most 65,536 samples in a part.

## List of parts

`read_playlist(text, add)` calls `add` for each part in order and returns the rest of the playlist, or the first error with its tag. Parts that were already added before an error are worth nothing. Characters, spaces and equal names follow the rules of Swift's `String`, and durations those of `Double(_:)` in Swift 6.4, hexadecimal numbers included.

The rules of the list come from hls.js v1.7.3 (`src/loader/m3u8-parser.ts`, `src/loader/fragment.ts`), Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0, as `HLSMediaPlaylist.swift` says of itself.

## Tests

- `tests/fragment.rs` and `tests/playlist.rs` have the cases and expectations of the Swift tests.
- `tests/swift.rs` makes 20,000 parts and 20,000 playlists, many of them damaged, and compares the answers with `tests/swift.txt`, which the Swift code wrote.

~~~sh
cargo test -p telegram-hls-playback
cargo run --release -p telegram-hls-playback --example playback_speed -- part.mp4
~~~
