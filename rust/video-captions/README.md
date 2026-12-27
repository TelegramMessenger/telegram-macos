# video-captions

The crate stage of TelegramMessenger/telegram-macos#4717. It turns interleaved signed 16-bit little-endian PCM into 16 kHz mono, chooses quiet positions and recognition ranges, and lays recognised words out in time and width. Widths come from the caller. App integration is a separate step.

```rust
use video_captions::{AudioWindow, Pcm, PcmBlock};

let window = AudioWindow::new(0.0..0.001, None).unwrap();
let mut output = vec![0.0; window.sample_range().len()];
let mut pcm = Pcm::new(Some(&window));
let block = PcmBlock {
    data: &[0, 64, 0, 192],
    channels: 1,
    sample_count: 2,
    sample_rate: 8000,
    pts: 0.0,
};
assert!(pcm.mix(block, window.origin(), &mut output));
assert_eq!(&output[..4], &[0.5, 0.5, -0.5, -0.5]);
```

Keep one `Pcm` per request. It retains a partial downsampling group across consecutive blocks and restarts the sample grid after a timestamp jump or a format change. An invalid frame leaves the pending samples and output buffer alone. `AudioWindow` applies the same seek margin, sample-grid rounding and duration limit as Swift.

`Chunks` describes the same 30-second schedule. `cut` checks the same nearby windows and sums each window in the same order. `recognized` provides a view and its start timestamp. `kept` yields the input words in the same order, using the rounded midpoint to assign a word on a cut to the following chunk.

`line_phrases` returns input word ranges with start and end times. Pass measured word widths and the measured space width. It keeps the order of the words and uses the workspace character tables for the punctuation boundaries that affect layout.

The 44.1 kHz integral-origin path uses the rational grid 441/160 only in a bounded region. In that region the floating-point product cannot cross a non-tie boundary. At a half-sample boundary the positive representation error in 44100 / 16000 moves away from zero, in the same direction as Swift's rounding. Fractional origins and other non-integral rates use the original floating-point grid.

Outputs whose whole group lies in one block are computed in parts of 256 input frames. Their boundaries come from a fixed-point grid with 23 fractional bits. A boundary close to a half is taken from the grids above, so every group has the same frames as in Swift.

```sh
cargo test --locked -p video-captions
cargo run --locked --release -p video-captions --example compare -- pcm 0 4096
cargo run --locked --release -p video-captions --example compare -- lines 0 2048 raw
cargo run --locked --release -p video-captions --example bench -- pcm 44100 6
```

The recorded Swift digests cover 8,192 deterministic cases. The comparison example can emit the complete little-endian answer stream, including PCM float bits, cut positions, recognition slices, strings and line timings. Degenerate PCM metadata is tested alongside valid input. At the API boundary, an unusable cut rate returns the supplied boundary, and non-finite chunk durations produce an empty schedule with one index.
