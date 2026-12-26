# Voice speed and gain

This crate ports the PCM processor from Windows for step 1 of [#4627](https://github.com/TelegramMessenger/telegram-macos/issues/4627). Windows and Linux playback can share it when they switch to the Rust bridge.

## Streaming

- Create a `SoundSpeed` for 4,000 to 192,000 Hz and one or two channels. Input and output buffers contain interleaved signed 16-bit little-endian PCM.
- `input_len` returns the byte count needed to fill an output buffer at the given speed. A caller that pulls PCM can supply that many bytes and pad an ended source with silence.
- `render` returns the numbers of bytes consumed and produced. With short input it renders as many whole frames as it can and clears the remainder of the output. A grain waits for all its input. A caller with a queue retains input after `taken` and sends only the first `made` bytes. It can ask for a new input length if speed or output demand changes.
- `reset` discards pending samples and overlap state. Unity playback drains pending samples before passing through source PCM. `apply_gain` also works on a PCM buffer on its own.

## Swift comparison

The comparison builds the repository's `WindowsPCMProcessor.swift` in Release and feeds both implementations the same scripts. It checks PCM, padding and how many bytes the Swift source was asked to provide for each call. The scripts include mono and stereo, short and odd lengths, speed and gain changes, resets, and invalid floating-point controls. Cargo tests also check the pitch, gain, playback rate and streaming behaviors without Swift installed.

```sh
cargo test --locked -p telegram-sound-speed
python sound-speed/compare.py --count 4000
python sound-speed/compare.py --seed 4637 --count 1024 --record sound-speed/tests/swift.txt
python sound-speed/compare.py --time --sample-rate 44100
python sound-speed/compare.py --time --sample-rate 48000
```

Run these commands from `rust/`. The recorded file contains a fingerprint of each input script and its Swift answer, plus the first four answers in full. `compare.py` builds in a temporary directory. Use `--folder` to retain the executables, input and answer files.

The benchmark alternates implementations and uses ten minutes of synthetic speech-like PCM, in 20 ms stereo buffers. The total is the median of summed call durations. The longest call is the largest raw duration observed and includes scheduler interruptions. Rust includes `input_len` and `render`. Swift includes `render` and its read from the PCM source. The audio fingerprint is checked on every run.

## Signal processing

Candidates are compared in groups while the additions for each candidate keep Swift's order. When the correlation stride is four, the coarse energy can use sums of squared samples in `f64`. If two candidates could change order after Swift's `f32` rounding, the coarse pass recomputes energies and scores in Swift's order. The fine search always uses that order, including its tie behavior.

Scratch buffers are allocated by the constructor and reused by `render`. The Linux stream's gain ramp and audio transport belong to its caller. Caption resampling is separate from playback speed.
