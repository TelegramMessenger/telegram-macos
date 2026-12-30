# The scheduler of the helper processes

`Session` decides what a helper process gets and when: the waiting list and its shares, the running requests, time limits, cancelling, restarts after a crash, leases and the next time to wake up. The app calls it through `rust/app/src/isolated_session.rs`; `packages/PlatformServices/Sources/PlatformServices/IsolatedSession.swift` is the Swift side.

**Messages don't cross the border.** The crate knows only their sizes. Swift keeps the bytes and the attachments, reads and writes the frames, and gives the crate the header of each frame. An effect names the request it is about, and `Send` carries the header of the frame to write. `Message` and an answered `Complete` belong to the frames that arrived, in order. `DropPosts` says how many waiting posts are gone.

The caller checks the operation and the message before `submit`, and the answer of the helper between `arrive` and `settle`.

## Tests

`tests/framed` puts frames and messages around the scheduler, as Swift does. `tests/swift_parity.rs` replays the runs recorded from the Swift scheduler of `1ee88d1038249e8e1a8d07c7df070874350f1fdf` (blob `28f330f1a6cc1260c70d7f62491e28e3b116f708`) and compares every byte, number and time.

```sh
cargo test --manifest-path rust/Cargo.toml -p telegram-isolated-session
ISOLATED_SWIFT_TRACES=/path/to/ordered-traces.tsv cargo test --manifest-path rust/Cargo.toml \
  -p telegram-isolated-session --release --test swift_parity -- --ignored --nocapture
```

The fixture holds the first 36 of 290 recorded runs. The full recording has 25,192 records and the SHA-256 `d6bcee544fa8ee6b8fac60db99fc1e5f71ee49b8685df596fc72a84b386ec335`.
