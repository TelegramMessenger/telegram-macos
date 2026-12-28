# Stress chat

Build Debug with Xcode or [TelegramHost](../packages/TelegramHost/README.md#build-and-run). For a TelegramHost Release build add `--sample-account` to `build.py`. Install Python 3.9 or newer and put ffmpeg on PATH with libx264, libvpx-vp9, libopus and libwebp or cwebp. The lab creates an isolated offline account and caches synthetic media under `.build/stress-chat`. Set `STRESS_CHAT_CACHE` to change the folder.

Run from the repository root. The tool looks for a local Xcode Debug build and the default TelegramHost build directories. Use `--app PATH` to select a specific app bundle or executable. On Windows use `python tools/stress-chat/stress-chat` in place of the command name.

```sh
tools/stress-chat/stress-chat open
tools/stress-chat/stress-chat open --app PATH --channel --night --count 600 --rate 0
tools/stress-chat/stress-chat open --app PATH --only photos,stickers
tools/stress-chat/stress-chat open --app PATH --without albums,round
tools/stress-chat/stress-chat open --app PATH --hard
tools/stress-chat/stress-chat stop
```

Scroll in the message pane with the wheel or trackpad. Each start resets the profile. Stress Lab and Stress Channel each start with 300 messages. The ticker requests ten batches per second and skips ticks while a write is pending. Rate 0 freezes updates. Hard mode requests rate 100 and combines video albums with captions, spoilers, replies, keyboards and paid reactions. Use `--help` for the filter names. Add or remove one kind per run to isolate a problem.

Paid items start locked. Use `open --only purchased` or `open --only selfdestruct` to exercise capture protection separately. The renderer can refuse to draw these items in a captured window.

## Capture and compare

Use the Xcode Debug app for live Dev Inspector commands. Keep the window visible. Use the same window size, theme, count, filters and rates between runs.

```sh
tools/stress-chat/stress-chat fling --direction up --velocity 14000
tools/stress-chat/stress-chat glitches --app PATH --output captures
tools/stress-chat/stress-chat glitches --replay captures/run-EXAMPLE
tools/stress-chat/stress-chat measure --app PATH --output old.json
tools/stress-chat/stress-chat measure --app PATH --output new.json --compare old.json
```

`fling` needs an open lab. Use `--direction down` to return. The other live commands launch and stop their own sessions. Glitch capture exercises slow drag, momentum, reversal, typing, resizing, arrivals and rest. Open `report.json` and review the before, during and after images for each suspect message. Recording adds load and can miss changes between samples. Replay reads the saved trace and frames on any platform. Run `python3 -B -m unittest discover tools/stress-chat -p test_glitches.py` to check the detectors against injected faults and quiet frames.

On a Mac without a display, prefix the command with `LOOM_HEADLESS=1`. This measures host timer intervals and model positions. Capture advances the input in 100 ms steps. Headless times include composition overhead. Late-frame detection needs a window and is disabled for stepped captures. Recipes and gestures are fixed. To repeat an analysis exactly, replay the recorded run.

Measurement samples at rest, then toward the oldest and newest messages at rates 0, 10 and 100. Use `--rate` for one run. Times are milliseconds between fresh samples. Drops estimate missed 120 Hz slots. CPU is process CPU time divided by elapsed time. Main-thread time comes from the first thread in macOS ps. RSS is peak sampled resident memory. `rust_batches` counts Loom redraws flushed during each phase, with about one second of delay. A direction stops after reaching its end or about 24 seconds. Comparison skips incomplete traversals. Confirm performance claims in Release.

Run `python3 -B tools/stress-chat/check_history.py` to test pagination separately from speed. Each 300-message run allows up to 20 flings per direction and must reach message 1, return to the newest edge and show an arrival at rates 10 and 100. Pass one or more measurement JSON files to check the same endpoints under the measurement time limit. Together the files must cover both rates. If a rate appears in several files, every run at that rate must pass.

In a pull request include both revisions, OS, hardware, refresh rate, build configuration, exact command, report JSON, whether both ends were reached and the relevant three-frame folders. Mention any other work running on the machine.
