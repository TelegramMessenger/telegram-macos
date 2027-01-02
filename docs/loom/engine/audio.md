# Loom audio

> Mirrored to the engine repo as [docs/audio.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/audio.md). Edit it there first, then copy the change here.

Sound effects, music and positional sound for Loom documents and games. `LoomAudio` is a SwiftPM target in `packages/Loom`. The sound of a page lives in Rust, once for all systems: `rust/bridge/src/page/audio.rs` reads the modifiers and actions of a page, `rust/bridge/src/sounds.rs` loads and keeps the clips, and the crate `rust/audio-mixer` holds the sessions, voices, music and the mix. The system gives only the [sound card](#sound-card). The Swift target says which sounds a program has and whether its page may be heard, and on macOS it pulls the mix. `LoomAudioPayload` is the PCM payload format that untrusted audio is decoded into; its container decoders run in the dependency-free Rust crate `rust/audio-payload`, with the Swift target keeping only the public payload value and bridge adapter. The host installs `LoomAudio` once with `LoomAudio.install()`, next to `Loom2D.install()` and `Loom3D.install()`.

## Syntax

```swift
import audio
state level = 1
state paused = false
state jumps = 0
state speed = 0

Physics {
    Circle().fill(.accent).frame(width: 24, height: 24).body(.dynamic).id("hero")
        .sound("builtin:engine", loop: true, volume: 0.6, pitch: 0.8 + speed / 20)
    Rect().fill("orange").frame(width: 40, height: 40).id("coin").sound("builtin:coin", trigger: level)
}
.audio(music: level == 1 ? "builtin:music1" : "builtin:music2", crossfade: 2, paused: paused, listener: "hero")

on collide(a, b, speed) { audio.playOn(a, "builtin:hit", min(1, speed / 400)) }
on key(code, down) { if code == "space" && down { jumps += 1; audio.play("builtin:jump", 0.8, 0, 1 + random(jumps) * 0.1) } }
```

- `.sound(name, loop:, volume:, pitch:, pan:, playing:, trigger:, spatial:, range:, voices:, fade:)` on any view or 3D node is an emitter. With `loop: true` it plays while `playing` is true and stops with a `fade` when it turns false or the view goes away; `volume` and `pitch` follow state every frame. Without `loop` it is a one-shot played when the view appears and every time `trigger` changes. `spatial: true` (the default) places it at the view or node relative to the listener; `voices` caps how many copies of this sound play at once (4 by default, the oldest is stolen).
- `.audio(music:, musicVolume:, loopMusic:, crossfade:, volume:, effectsVolume:, paused:, listener:, range:, rolloff:, spatial: .panning | .hrtf, voices:)` once per document configures it: the music track (changing the name crossfades over `crossfade` seconds, `""` fades it out), master, music and effects bus volumes, pause, the listener element or 3D node id, the distance at which positional sound is silent, the attenuation curve and the voice limit (clamped to the trust limit).
- `import audio` actions: `audio.play(name, volume?, pan?, pitch?)`, `audio.playAt(name, [x, y] | [x, y, z], volume?, pitch?)`, `audio.playOn(id, name, volume?, pitch?)`, `audio.start(key, name, volume?, pitch?, id?)` (a keyed loop, restarted by the same key), `audio.stop(key, fade?)`, `audio.set(key, volume, pitch?)`, `audio.music(name, fade?, volume?, loop?)`, `audio.stopMusic(fade?)`, `audio.volume("master" | "music" | "effects", value)`, `audio.pause()`, `audio.resume()`, `audio.stopAll()`, `audio.preload([names])`. Queries: `audio.duration(name)` (seconds or `nil` until loaded), `audio.playing(key)`, `audio.voices()`.
- Sound names: `builtin:blip`, `coin`, `jump`, `hit`, `laser`, `explosion`, `powerup`, `step`, `engine`, `hum` (effects, synthesized once and cached) and `builtin:music1`, `builtin:music2` (8 s loops) work everywhere. User documents and plugins also use the sounds of their package (`view.sounds`, see below); app screens also use clips registered with `LoomAudio.register(name:clip:)` / `registerPayload` and the host's `LoomAudio.soundLoader`.

## Engine

- One `Engine` serves all pages. A page with `.sound`, `.audio` or `audio.*` gets a `Session` with its voices, two music decks, volumes, limits and fades. After every step and every presented frame the page tells its session which sounds it declares, where they are seen and where the listener is. The session ends with its page, so a page that is closed or replaced is silent at once.
- Clips keep their samples as Float32 at their own rate and channel count. `sounds.rs` keeps at most 24 MiB of them, oldest out first; a clip that plays stays until it ends. The sounds of a host belong to its scope (`LoomAudioAssetSource.audioAssetScope`) and leave with the last page of that scope, the others leave with the last page that has sound. Payloads up to 384 KiB are read at once, larger ones in the background; a one-shot that arrives more than 350 ms late is dropped instead of playing out of time.
- When a session is at its voice limit the oldest voice of the same sound, then the oldest voice overall, is stolen; per-sound limits (`voices:`) are applied first. A stereo clip is mixed down when it plays at a place.
- Music: two decks alternate; a new track starts on the idle deck and both ramp over the crossfade. The built-in tracks resolve their notes per eighth-note block at 120 BPM. Each block contains 12,000 frames at 48 kHz, and the oscillators and envelopes use the original sample clock.
- Positional sound: in 2D views (`Physics`, ordinary views) the listener is the `listener:` element or the view's centre; a voice is panned by its horizontal offset and attenuated with a smoothstep curve to `range` (the view's larger side by default). A body, a view that a camera or a scroll moves and a node of the first `Scene3D` are heard where they are seen. In `Scene3D` the listener is the camera (its eye, forward and up), or the `listener:` node, and voices get quieter with inverse-distance rolloff; with a `range:` (of the sound or of `.audio`) they fade to silence at that distance. `spatial: .hrtf` renders the voices of a `Scene3D` for headphones: through Apple's node on macOS, through [a filter of our own](#binaural-sound-on-linux-and-windows) elsewhere. Everything else keeps the panning.
- Pause: `.audio(paused: true)`, `audio.pause()`, a paused `Physics` / `Scene3D`, and the view being hidden or off screen all pause the session; one-shot end times and fades are shifted so they resume where they were. The card rests 4 s after no session needs it (idle, paused and closed sessions do not) and starts again on demand. Loops and music that can't start yet, because the card doesn't render, stay wanted; one-shots are dropped after 2 s. `audio.stop`, `audio.stopAll`, `audio.set` and a newer `audio.start` of the same key also apply to a sound that is still loading.

### What Rust asks the program

A page asks one question, the function `audio.source`: may this page be heard, what is the scope of its sounds and, when Rust doesn't have a sound yet, what are its bytes. `LoomAudio.install()` answers it from the view's `sounds`, or from `LoomAudio.soundLoader` for app-trusted documents. The bytes are a TGA1 payload and go to `loom_mixer_clip`, at once or later. While a page sounds, the Swift side also says four times a second whether the view is visible and still allowed (`loom_page_audio`).

A sound that isn't there is asked for once. Rust remembers it and asks nothing more, however many frames are drawn, until the name or the source changes. What the program answered (may this page be heard, which scope) is remembered in the same way, so an `audio.duration` or `audio.set` in every frame asks nothing. Before a step of a page that has asked, Swift compares the view's `sounds`, its `audioAllowed` and `LoomAudio.muted` with what it said last. Only when one of them is another does it tell Rust, with the same `loom_page_audio`. Then loops and declared music that were missing, and everything that still loads, are asked for once more from the new source; what the old one answers after that is thrown away. A source has to be a new object when it gets new files. `LoomAudio.muted = true` silences every page, with and without a source; loops go on after it is taken back, music doesn't.

### Sound card

The engine needs three things from a system: start, pause, and whether it renders (`Card` in `rust/audio-mixer/src/engine.rs`). The mix is interleaved 48 kHz stereo Float32. A render call allocates nothing and doesn't wait for the page: what the page asks for lies ready in a mailbox, and when the page is just putting something in, the buffer plays without it and the next one takes it.

- LoomDesktop plays through `cpal` (`Devkit/gpui/src/desktop/audio.rs`). A lost device is opened again; loops and music go on where they were.
- On macOS `SoundCard` pulls. `loom_mixer_sources` says how much is needed: nothing, the mix, or the mix and some lanes. The default output unit fills its buffers with `loom_mixer_render`. With `spatial: .hrtf` each voice of a `Scene3D` gets its own lane, up to 32: Rust renders it in mono with its volume and distance, and an `AVAudioEnvironmentNode` turns it with `.HRTFHQ`. macOS 10.13 and 10.14 can't pull lanes, so there the filter of Rust turns them.

### Mixer

- It mixes every session into interleaved 48 kHz stereo Float32 and ramps gains over 256 frames so that changes don't click.
- A clip that isn't at 48 kHz, or that plays at another pitch, goes through a windowed sinc filter (`resampler.rs`) of 16 samples. At normal pitch, tones up to a third of the clip's rate (15 kHz at 44.1 kHz) keep their level within 0.05 dB, and false tones stay below −80 dB. Closer to half the rate it gets worse: at 17 kHz a tone in a 44.1 kHz clip comes with false tones at −37 dB.
- When a clip has more than 48,000 samples for a second of output (a higher rate or pitch), the filter gets longer, with 20 samples times that ratio. What would fold back below 20 kHz stays below −80 dB. What folds back between 20 and 24 kHz is only weakened, and tones from 15 kHz up get quieter (up to 0.8 dB at 17 kHz and 7 dB at 20 kHz). There is a filter for every eighth of an octave, never wider than the ratio needs. A rising pitch uses the narrower filter from its first frame, and a falling one fades to the wider filter over 256 frames. Up to 1.0027 (4.7 cents) the ratio keeps the filter for normal pitch: high tones stay as loud, and tones from 17 kHz up come with a false tone up to 130 Hz below them (−43 dB at 18 kHz, −24 dB at 20 kHz). Each is built on the calling thread when a clip or pitch first needs it, and takes 16 to 40 KB. The ratio ends at 16 (192 kHz at pitch 4), and beyond that the pitch stops rising. A clip at 48 kHz and normal pitch is copied unchanged.
- A voice that is paused, stopped or given another clip plays on for 256 frames (5.3 ms) while it fades out, or for as many as its clip has left. The player is free at once, and `audio.playing` and the end of a sound don't wait for the fade. A resumed voice fades in from the frame where it was paused. A new clip begins at full level. The memory of an ended voice is freed about a quarter of a second later. The number of ending voices has no limit of its own: a player adds at most one for each block rendered during a fade. Closing a page or losing the card cuts the sound off.

### Binaural sound on Linux and Windows

`binaural.rs` in `rust/audio-mixer` gives each ear its own delay and filter from the angle between the source and that ear. It contains no measured data.

- Delay and head shadow are equations 2 to 5 of C. P. Brown and R. O. Duda, "A Structural Model for Binaural Sound Synthesis", IEEE Transactions on Speech and Audio Processing 6(5), 1998, with the values given there: a sphere of 8.75 cm radius, 343 m/s, αmin 0.1 and θmin 150°. The ears sit at ±90°. The pinna echoes of the paper are left out.
- A sphere sounds the same in front and behind. So a sound behind the ears loses high frequencies on both sides: a first-order shelf at 4 kHz, from 0 dB beside the head to −6 dB straight behind. These two numbers are our own choice, not a measurement.
- Every voice is heard 14 frames (0.3 ms) later than with panning, so that the nearer ear can be early. Direction changes glide over 2048 frames (43 ms), a change between `.panning` and `.hrtf` fades over 256 frames. Distance, rolloff and volumes work as with panning, and a sound in front is about as loud.
- What it can't do: above, below and in front sound alike, nothing is fitted to the ears of the listener, and there is no room. It is meant for headphones. On loudspeakers both ears hear both sides, so use `.panning` there.
- High sounds are up to 6 dB louder at the ear that faces the source, as around a real head. A loud sound beside the head can so peak 3 dB above panning and reach the ±1 limit of the output.
- The delay is interpolated between frames, which costs up to 0.3 dB at 8 kHz, 1.1 dB at 12 kHz and 3.3 dB at 16 kHz.

## Limits

| | untrusted | user | app |
|---|---|---|---|
| Voices per view | 4 | 16 | 32 |
| Maximum volume | 0.5 | 1 | 1 |
| Emitters (`.sound`) | 8 | 64 | 256 |
| Music | no | yes | yes |
| Sources | builtins | builtins, package sounds | builtins, package sounds, registered, loader |

Decoded payload limits (`Limits` in `rust/audio-payload`): `STANDARD` 32 MiB file, 600 s, 240 MiB PCM; `PLUGIN` 2 MiB file, 60 s, 24 MiB PCM; `UNTRUSTED` 512 KiB, 8 s, 4 MiB. Names are 1–200 bytes without `/`, `\` or a leading dot; names that failed to load are remembered so a missing sound costs one lookup.

## Payload format

TGA1 is the only audio data the engine accepts from outside the app: a 16-byte little-endian header (magic `TGA1`, version 1, 1 or 2 channels, a zero byte, sample rate 8000–48000, frame count) followed by planar Float32 samples. `Pcm::parse` of the crate `loom-audio-payload` rejects bad magic, versions, formats, truncated or trailing bytes, payloads over the limits and any sample that is not finite or exceeds ±4. `Container` of the same crate recognises WAV, CAF, M4A (`ftyp` with an audio brand) and ADTS AAC by their bytes.

## Plugin audio

A plugin package may contain `.wav`, `.caf`, `.m4a` and `.aac` files under `assets/`. Each file must be at most 2 MiB, sniff as its extension's container and not look executable; a package carries at most 32 sounds and 6 MiB of audio (48 MiB decoded), or 64 sounds and 12 MiB (96 MiB decoded) when it declares plugin engine 1.8.0. Using sounds needs the `audio` permission in the manifest.

The files are never decoded in the app. At import, each one is sent to `AudioDecodeService` (`packages/TelegramXPC/Sources/AudioDecodeServer`), a sandboxed helper with no network and no file access, which decodes it in Rust, the same on macOS, Linux and Windows: PCM WAV and CAF with 1 to 8 channels, AAC-LC and Apple Lossless in M4A or CAF, and AAC in ADTS. It takes 8 to 192 kHz; rates above 48 kHz are resampled to 48 kHz, and more than two channels are mixed to stereo (center and surrounds at 0.707, no LFE, scaled so that nothing clips). AAC and Apple Lossless must be mono or stereo: with 3 to 8 channels the sound is refused and the error names the rule. HE-AAC and HE-AAC v2 play only their AAC-LC core, at the core rate, so without the upper half of the spectrum. The reply is a TGA1 payload. The app checks that reply again with `telegram_sound_check` (`Pcm::parse`, plugin limits) before storing it, and keeps it as bytes, so a compromised service can only produce a valid, bounded PCM buffer. The service decodes one file at a time over the shared `IsolatedService` frames, with a 10 s time limit that ends the process. On Linux and Windows the same helper is a sandboxed process of `PlatformIsolation`; it decodes the same four formats in Rust.

At runtime the package's payloads are the view's `sounds` (`LoomAudioAssetSource`); a plugin without the `audio` grant gets no sound source, and its `audio.*` calls and `.sound` / `.audio` modifiers are rejected at validation.

## Tests

- `cargo test --manifest-path rust/Cargo.toml -p loom-audio-payload`: portable import of WAVE, M4A, AAC, CAF, FLAC, MP3, Ogg Vorbis and AIFF, format and sample validation, damaged files, mutated payloads, and budget boundaries.
- `cargo test -p loom-audio-mixer` in `rust/`: sessions (limits, stealing, fades, music, pause, a card that starts late or is lost), the mix of up to 11 voices, the filter and both ears against their formulas, bit by bit, the ends of paused and stopped voices, loops, pitches and rates, and binaural voices against the exact solution for a plane wave around a rigid sphere.
- `cargo test -p loom-bridge --lib -- audio:: sounds::` in `rust/`: the sound of a page (actions, emitters, triggers, trust, places and listeners), files that arrive late, and pages that are hidden, replaced or closed.
- `swift test --filter LoomAudioTests` in `packages/Loom` on macOS: the compiler, the mix that the card pulls, binaural voices through Apple's node, and a page that is replaced or closed.
- `swift test --filter AudioDecodeXPCTests` in `packages/TelegramXPC`: real WAV, CAF and M4A files decode; malformed, truncated, mutated, oversized, non-audio and executable inputs are rejected without crashing.
- Demo gallery (the editor opens it, see [editor.md](../tools/editor.md)), Audio section: **Sound effects**, **Music and crossfades**, **Positional sound in 2D**, **Positional sound in 3D**, **Pause with the game**.
