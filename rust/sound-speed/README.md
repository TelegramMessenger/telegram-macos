# Voice speed and gain

This crate ported the PCM processor from Windows for step 1 of [#4627](https://github.com/TelegramMessenger/telegram-macos/issues/4627). The player's sound output of Windows uses it through `rust/windows-sound`.

## Streaming

- Create a `SoundSpeed` for 4,000 to 192,000 Hz and one or two channels. Input and output buffers contain interleaved signed 16-bit little-endian PCM.
- `input_len` returns the byte count needed to fill an output buffer at the given speed. A caller that pulls PCM can supply that many bytes and pad an ended source with silence.
- `render` returns the numbers of bytes consumed and produced. With short input it renders as many whole frames as it can and clears the remainder of the output. A grain waits for all its input. A caller with a queue retains input after `taken` and sends only the first `made` bytes. It can ask for a new input length if speed or output demand changes.
- `reset` discards pending samples and overlap state. Unity playback drains pending samples before passing through source PCM. After another speed it fades the end of the last grain into them, so the wave has no jump. `apply_gain` also works on a PCM buffer on its own.

## Tests

`tests/swift.txt` holds what the removed Swift processor of Windows answered for a set of scripts. Going back to unity, Swift jumped in the wave. The answers of the 67 scripts in which that differs are from this crate. `tests/swift.rs` checks the crate against it, and `tests/rules.rs` checks pitch, gain, playback rate and streaming.

```sh
cargo test --locked -p telegram-sound-speed
```

## Signal processing

Candidates are compared in groups while the additions for each candidate keep Swift's order. When the correlation stride is four, the coarse energy can use sums of squared samples in `f64`. If two candidates could change order after Swift's `f32` rounding, the coarse pass recomputes energies and scores in Swift's order. The fine search always uses that order, including its tie behavior.

Scratch buffers are allocated by the constructor and reused by `render`. The Linux stream's gain ramp and audio transport belong to its caller. Caption resampling is separate from playback speed.
