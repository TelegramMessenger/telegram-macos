# Loom audio

> Mirrored to the engine repo as [docs/audio.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/audio.md). Edit it there first, then copy the change here.

Sound effects, music and positional sound for Loom documents and games. `LoomAudio` is a SwiftPM target in `packages/Loom` built on `AVAudioEngine`; TGA1 is the PCM payload that untrusted audio is decoded into (see Plugin audio below). The host installs it once with `LoomAudio.install()`, next to `Loom2D.install()` and `Loom3D.install()`.

## Syntax

```swift
import audio
state level = 1
state paused = false
state speed = 0

Physics {
    Circle().frame(width: 24, height: 24).body(.dynamic).id("hero")
        .sound("builtin:engine", loop: true, volume: 0.6, pitch: 0.8 + speed / 20)
    Rect().frame(width: 40, height: 40).id("coin").sound("builtin:coin", trigger: level)
}
.audio(music: level == 1 ? "builtin:music1" : "builtin:music2", crossfade: 2, paused: paused, listener: "hero")

on collide(a, b, speed) { audio.playOn(a, "builtin:hit", min(1, speed / 400)) }
on key(code, down) { if code == "space" && down { audio.play("builtin:jump", 0.8, 0, 1 + random() * 0.1) } }
```

- `.sound(name, loop:, volume:, pitch:, pan:, playing:, trigger:, spatial:, range:, voices:, fade:)` on any view or 3D node is an emitter. With `loop: true` it plays while `playing` is true and stops with a `fade` when it turns false or the view goes away; `volume` and `pitch` follow state every frame. Without `loop` it is a one-shot played when the view appears and every time `trigger` changes. `spatial: true` (the default) places it at the view or node relative to the listener; `voices` caps how many copies of this sound play at once (4 by default, the oldest is stolen).
- `.audio(music:, musicVolume:, loopMusic:, crossfade:, volume:, effectsVolume:, paused:, listener:, range:, rolloff:, spatial: .panning | .hrtf, voices:)` once per document configures it: the music track (changing the name crossfades over `crossfade` seconds, `""` fades it out), master, music and effects bus volumes, pause, the listener element or 3D node id, the distance at which positional sound is silent, the attenuation curve and the voice limit (clamped to the trust limit).
- `import audio` actions: `audio.play(name, volume?, pan?, pitch?)`, `audio.playAt(name, [x, y] | [x, y, z], volume?, pitch?)`, `audio.playOn(id, name, volume?, pitch?)`, `audio.start(key, name, volume?, pitch?, id?)` (a keyed loop, restarted by the same key), `audio.stop(key, fade?)`, `audio.set(key, volume, pitch?)`, `audio.music(name, fade?, volume?, loop?)`, `audio.stopMusic(fade?)`, `audio.volume("master" | "music" | "effects", value)`, `audio.pause()`, `audio.resume()`, `audio.stopAll()`, `audio.preload([names])`. Queries: `audio.duration(name)` (seconds or `nil` until loaded), `audio.playing(key)`, `audio.voices()`.
- Sound names: `builtin:blip`, `coin`, `jump`, `hit`, `laser`, `explosion`, `powerup`, `step`, `engine`, `hum` (effects, synthesized once and cached) and `builtin:music1`, `builtin:music2` (8 s loops) work everywhere. User documents and plugins also use the sounds of their package (`view.sounds`, see below); app screens also use clips registered with `LoomAudio.register(name:clip:)` / `registerPayload` and the host's `LoomAudio.soundLoader`.

## Engine

- One shared `LoomAudioEngine` owns the `AVAudioEngine`. Each `LoomView` that uses audio gets a `LoomAudioSession` with its own mixer on a bus of the engine's main mixer: an effects mixer, a music mixer with two decks, and an `AVAudioEnvironmentNode` for positional voices. Nodes are connected lazily and source first (player, then its mixer, then the session mixer), which keeps a running engine from rendering half-connected graphs.
- Clips are preloaded into 48 kHz `AVAudioPCMBuffer`s (`LoomAudioClip`); a mono and a stereo variant are made once on demand. `LoomAudioLibrary` caches them by scope and name (LRU, 128 MiB). Payloads up to 384 KiB are converted inline, larger ones on a background queue; a one-shot that arrives more than 350 ms late is dropped instead of playing out of time.
- Voices are pooled `AVAudioPlayerNode`s scheduled with `scheduleBuffer` at the engine's next render time, so a sound starts within one IO buffer. Mono voices go through the environment node (pitch via the voice's rate, position in 2D or 3D); stereo voices through the effects mixer (pan via the player's pan). When the session is at its voice limit the oldest voice of the same sound, then the oldest voice overall, is stolen; per-sound limits (`voices:`) are applied first.
- Music: two decks alternate; a new track starts on the idle deck and both ramp over the crossfade. Ramps, fades, emitter positions and the listener are applied by the session's per-frame `update()`, which runs on the view's frame clock only while something plays, fades or moves, and allocates nothing (the test measures 8000 updates with moving voices).
- Positional sound: in 2D views (`Physics`, ordinary views) the listener is the `listener:` element or the view's centre; a voice is panned by its horizontal offset and attenuated with a smoothstep curve to `range` (the view's larger side by default). In `Scene3D` the listener is the camera (its eye, forward and up), or the `listener:` node, and voices use the environment node's 3D position with inverse-distance rolloff (`spatial: .hrtf` switches to HRTF rendering).
- Pause: `.audio(paused: true)`, `audio.pause()`, a paused `Physics` / `Scene3D`, and the view being hidden or off screen all pause the session's players; one-shot end times and fades are shifted so they resume where they were. The engine stops itself 4 s after the last session goes idle and restarts on demand or after a configuration change (a device switch).
- `LoomAudio.muted` silences every session (the editor and screenshot tools set it).

## Limits

| | untrusted | user | app |
|---|---|---|---|
| Voices per view | 4 | 16 | 32 |
| Maximum volume | 0.5 | 1 | 1 |
| Emitters (`.sound`) | 8 | 64 | 256 |
| Music | no | yes | yes |
| Sources | builtins | builtins, package sounds | builtins, package sounds, registered, loader |

Decoded payload limits (`Limits` of the crate `loom-audio-payload`): `standard` 32 MiB file, 600 s, 240 MiB PCM; `plugin` 2 MiB file, 60 s, 24 MiB PCM; `untrusted` 512 KiB, 8 s, 4 MiB. Names are 1–200 bytes without `/`, `\` or a leading dot; names that failed to load are remembered so a missing sound costs one lookup.

## Payload format

TGA1 is the only audio data the engine accepts from outside the app: a 16-byte little-endian header (magic `TGA1`, version 1, 1 or 2 channels, a zero byte, sample rate 8000–48000, frame count) followed by planar Float32 samples. `Pcm::parse` of the crate `loom-audio-payload` rejects bad magic, versions, formats, truncated or trailing bytes, payloads over the limits and any sample that is not finite or exceeds ±4. `Container` of the same crate recognises WAV, CAF, M4A (`ftyp` with an audio brand) and ADTS AAC by their bytes.

## Plugin audio

A plugin package may contain `.wav`, `.caf`, `.m4a` and `.aac` files under `assets/`. Each file must be at most 2 MiB, sniff as its extension's container and not look executable; a package carries at most 32 sounds and 6 MiB of audio (48 MiB decoded), or 64 sounds and 12 MiB (96 MiB decoded) when it declares plugin engine 1.8.0. Using sounds needs the `audio` permission in the manifest.

The files are never decoded in the app. At import, each one is sent to `AudioDecodeService` (`packages/TelegramXPC/Sources/AudioDecodeServer`), a sandboxed helper with no network and no file access, which decodes it in Rust, the same on macOS, Linux and Windows: PCM WAV and CAF with 1 to 8 channels, AAC-LC and Apple Lossless in M4A or CAF, and AAC in ADTS. It takes 8 to 192 kHz; rates above 48 kHz are resampled to 48 kHz, and more than two channels are mixed to stereo (center and surrounds at 0.707, no LFE, scaled so that nothing clips). AAC and Apple Lossless must be mono or stereo: with 3 to 8 channels the sound is refused and the error names the rule. HE-AAC and HE-AAC v2 play only their AAC-LC core, at the core rate, so without the upper half of the spectrum. The reply is a TGA1 payload. The app checks that reply again with `telegram_sound_check` (`Pcm::parse`, plugin limits) before storing it, and keeps it as bytes, so a compromised service can only produce a valid, bounded PCM buffer. The service decodes one file at a time over the shared `IsolatedService` frames, with a 10 s time limit that ends the process. On Linux and Windows the same helper is a sandboxed process of `PlatformIsolation`; it decodes the same four formats in Rust.

At runtime the package's payloads are the view's `sounds` (`LoomAudioAssetSource`); a plugin without the `audio` grant gets no sound source, and its `audio.*` calls and `.sound` / `.audio` modifiers are rejected at validation.

## Tests

- `swift test --filter LoomAudioTests` in `packages/Loom`: payload format and fuzzing, the engine in offline manual rendering (voices, limits, stealing, pan, pitch, 3D attenuation, crossfades, pause and hide, allocation-free updates, sessions created while the engine runs), the plugin (emitters, triggers, trust, listener, pause with the game loop), the compiler and the gallery pages.
- `swift test --filter AudioDecodeXPCTests` in `packages/TelegramXPC`: real WAV, CAF and M4A files decode; malformed, truncated, mutated, oversized, non-audio and executable inputs are rejected without crashing.
- Gallery: Audio section (Sound effects, Music, Positional 2D, Positional 3D, Pause with the game).
