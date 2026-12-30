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

Scroll in the message pane with the wheel or trackpad. Each start resets the profile. Stress Lab and Stress Channel each start with 300 messages. The ticker requests ten batches per second and skips ticks while a write is pending. Rate 0 freezes updates. Hard mode combines video albums with captions, spoilers, replies, keyboards and paid reactions, and defaults to rate 100 unless you set `--rate` explicitly. For example, `--hard --rate 0` keeps the hard history but freezes updates. Use `--help` for the filter names. Add or remove one kind per run to isolate a problem.

Paid items start locked. Use `open --only purchased` or `open --only selfdestruct` to exercise capture protection separately. The renderer can refuse to draw these items in a captured window.

The default repeats the same two photo resources, which is useful for a warm-cache control. For a varied thumbnail working set, run
`tools/stress-chat/stress-chat open --only photos --count 240 --photo-pool 240 --rate 0`. The sample account cycles deterministically through the requested pool (1–512 JPEGs, shared by both histories); it does not change album grouping or replace videos. The first run renders the pool locally with ffmpeg, later runs validate and reuse it. Omit `--photo-pool` to return to the two-photo control without clearing the cache.

## Live checks

Use a Debug Xcode app or a Debug TelegramHost executable built with the sample account and GPUI capture support. On a Mac farm slot set `LOOM_HEADLESS=1`. The command opens a fresh offline profile, exercises both seeded histories in one process and stops it on exit. It uses the same cache as `open`, so finish any interactive lab in that cache first.

```sh
tools/stress-chat/stress-chat check
tools/stress-chat/stress-chat check --only delete-many
tools/stress-chat/stress-chat check --only photo,video --night --app PATH --output FOLDER
```

The scenarios in [checks.py](../tools/stress-chat/checks.py) use a fixed 131-message plan. Only `arrivals` releases the update timer while a draft is in progress. Use `--only` for a single check or a comma-separated subset. The launcher runs the subset in suite order. Counts, filters and rates from the load lab do not apply.

| Checks | Required observations |
| --- | --- |
| `open`, `scroll` | The last probe ends above the field, visible rows have content and adjoin, and successive wheel events reveal older probes before returning to the end. |
| `hosted` | The field has a separate editor, each tab has an icon slot, and the expected rows contain the animated sticker and a status emoji beside its sender. |
| `photo`, `video` | Opening an attachment shows its own caption in the gallery. Closing it restores the same history. |
| `menu`, `grow` | The Reply item highlights under the pointer. A wrapping draft expands the field, then clearing it restores its height. |
| `forward`, `delete`, `delete-many` | Forwarded text appears in Saved Messages. Cancel preserves the target messages and any selection. Delete removes the exact targets and leaves neighboring probes intact. |
| `resize`, `theme`, `switch` | History changes width, its dark appearance reverses, and rapid chat changes show the right title, controls and last probe. |
| `arrivals` | An incoming probe appears between two typing events and both parts of the draft arrive in one message. |
| `reply`, `text`, `send-photo`, `sticker` | A single matching row lands at the end and stays there. A reply includes its target. Native Mac also requires the new row's live flight keyframes to run from the field toward zero. |

[The drivers](../tools/stress-chat/live.py) use Dev Inspector on native Mac and the TelegramHost Debug event queue on desktop. Presses resolve visible elements, then send down, a short drag and up. The desktop command file is confined to the isolated sample root. Each check has a 17-second action budget with up to two more seconds for failure evidence. The suite stops issuing actions at 175 seconds.

The command exits nonzero on failure. Look in the printed directory for `checks.json` with timings, visible probes and errors. A failure also requests a PNG of the Mac window or relevant desktop Loom page. Screenshots are evidence only. Use `python3 -B -m unittest discover tools/stress-chat` to run the tool's unit tests.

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

Measurement samples at rest, then toward the oldest and newest messages at rates 0, 10 and 100. Use `--rate` for one run. Times are milliseconds between fresh samples. Drops estimate missed 120 Hz slots. CPU is process CPU time divided by elapsed time. Main-thread time comes from the first thread in macOS ps. RSS is peak sampled resident memory. `rust_batches` counts Loom redraws flushed during each phase, with about one second of delay. A direction stops after reaching its end or about 24 seconds. Comparison skips incomplete traversals. At nonzero rates, both runs must show a message beyond the initial count on the way back to compare that direction. Use the same photo fixture for both runs: omit `--photo-pool` in both or give the same pool size. Remeasure older baselines that do not record the photo fixture. Confirm performance claims in Release.

Run `python3 -B tools/stress-chat/check_history.py` to test pagination separately from speed. Each 300-message run allows up to 20 flings per direction and must reach message 1, return to the newest edge and show an arrival at rates 10 and 100. Pass one or more measurement JSON files to check the same endpoints under the measurement time limit. Together the files must cover both rates. If a rate appears in several files, every run at that rate must pass.

In a pull request include both revisions, OS, hardware, refresh rate, build configuration, exact command, report JSON, whether both ends were reached and the relevant three-frame folders. Mention any other work running on the machine.
