import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

import glitches
from glitches import Detector, Frame, Row


def sample(i, fault="", moving=False):
    shift = i * 4 if moving else 0
    rows = {}
    for n in (1, 2, 3):
        y = n * 65 + shift
        patch = bytes([25, 230, 87, 120] * 16)
        if n == 2:
            if fault == "row jump":
                y += 17
            if fault == "blank picture":
                patch = bytes([248] * 64)
            if fault == "black picture":
                patch = bytes(64)
            if fault == "flash":
                patch = bytes([195, 18, 227, 212] * 16)
        rows[n] = Row(n, "videos", y, 60, patch)
    pins = {"photo:2": (2, 174 + shift, 130 + shift), "date:1": (1, 70 + shift, 65 + shift)}
    if fault in ("avatar drift", "date drift"):
        pins["photo:2" if fault == "avatar drift" else "date:1"] = (2, 114, 130)
    return Frame(i / 120, f"{i}.jpg", rows, pins, 400)


class DetectorTests(unittest.TestCase):
    def findings(self, frames):
        detector = Detector()
        for frame in frames:
            detector.add(frame)
        return detector.findings

    def test_quiet_and_smooth(self):
        for moving in (True, False):
            self.assertEqual(self.findings([sample(i, moving=moving) for i in range(25)]), [])

    def test_sticky_positions(self):
        frames = [sample(i) for i in range(4)]
        for i, frame in enumerate(frames):
            frame.pins["date:1"] = (0, 77, -500 + i * 30)
            frame.pins["photo:2"] = (2, min(355, 328 + i * 30), 290 + i * 30)
        self.assertEqual(self.findings(frames), [])

    def test_model_lag_when_pixels_follow_the_avatar(self):
        from glitches import WIDTH, HEIGHT
        for bubble_follows in (False, True):
            frames = [sample(i) for i in range(3)]
            for i, frame in enumerate(frames):
                dy = 10 if i == 1 else 0
                frame.bounds = [0, 0, WIDTH, HEIGHT, WIDTH, HEIGHT]
                frame.rows[2].x, frame.rows[2].width = 60, 240
                frame.pins["photo:2"] = (2, 174 + dy, 130)
                y = 130 + (dy if bubble_follows else 0)
                frame.pixels = bytes(240 if y <= j // WIDTH < y + 60 else 16 for j in range(WIDTH * HEIGHT))
            self.assertEqual(any(hit["fault"] == "avatar drift" for hit in self.findings(frames)), not bubble_follows)

    def test_text_growth_displaces_following_rows(self):
        for jump in (0, 13):
            frames = [sample(i) for i in range(3)]
            for i, frame in enumerate(frames):
                frame.rows[0] = Row(0, "text", 0, 60, frame.rows[1].patch)
                if i > 0:
                    frame.rows[2].height += 16
                    frame.rows[3].y += 16 + jump
            hits = self.findings(frames)
            self.assertEqual([item["id"] for item in hits if item["fault"] == "row jump"], [3] if jump else [])

    def test_independent_faults(self):
        for fault in ("row jump", "blank picture", "black picture", "flash", "avatar drift", "date drift"):
            with self.subTest(fault=fault):
                hits = self.findings([sample(0), sample(1, fault), sample(2)])
                hit = next(hit for hit in hits if hit["fault"] == fault)
                self.assertEqual(hit["id"], 2)
                self.assertEqual(hit["images"], ["0.jpg", "1.jpg", "2.jpg"])

    def test_one_blank_tile_in_a_healthy_album(self):
        frames = [sample(i) for i in range(3)]
        for i, frame in enumerate(frames):
            frame.tiles[(12, 0)] = Row(12, "albums", 50, 50, bytes(64) if i == 1 else frame.rows[1].patch)
        hit, = self.findings(frames)
        self.assertEqual((hit["id"], hit["fault"]), (12, "black picture"))

    def test_tile_blank_from_first_sighting(self):
        frames = [sample(i) for i in range(80)]
        for frame in frames:
            frame.tiles[(15, 0)] = Row(15, "photos", 45, 60, bytes([255] * 80))
        hit, = self.findings(frames)
        self.assertEqual((hit["id"], hit["fault"]), (15, "blank picture"))

    def test_entire_history_disappears(self):
        frames = [sample(i) for i in range(5)]
        for frame in frames[1:]:
            frame.rows.clear()
        hit, = self.findings(frames)
        self.assertEqual(hit["fault"], "blank history")
        self.assertEqual(hit["images"], ["0.jpg", "1.jpg", "2.jpg"])

    def test_row_missing_for_one_frame(self):
        frames = [sample(i) for i in range(3)]
        del frames[1].rows[2]
        hit, = self.findings(frames)
        self.assertEqual((hit["id"], hit["fault"]), (2, "blank row"))

    def test_missing_row_tracks_the_history_in_both_directions(self):
        for step in (4, -4):
            with self.subTest(step=step):
                frames = [sample(i) for i in range(3)]
                for i, frame in enumerate(frames):
                    frame.offset = 200 + step * i
                    for row in frame.rows.values():
                        row.y += step * i
                del frames[1].rows[2]
                hit, = self.findings(frames)
                self.assertEqual((hit["fault"], hit["id"]), ("blank row", 2))
                self.assertEqual(hit["images"], ["0.jpg", "1.jpg", "2.jpg"])

    def test_scrolling_gap_needs_a_visible_unoccupied_row(self):
        for case in ("offscreen", "replacement", "reflow", "no offset"):
            with self.subTest(case=case):
                frames = [sample(i, moving=True) for i in range(3)]
                for i, frame in enumerate(frames):
                    if case != "no offset":
                        frame.offset = 200 + 4 * i
                missing = frames[1].rows.pop(2)
                if case == "offscreen":
                    frames[1].offset = 50
                elif case == "replacement":
                    frames[1].rows[4] = Row(4, "text", missing.y, missing.height, missing.patch)
                elif case == "reflow":
                    frames[2].rows[2].y += 16
                self.assertNotIn("blank row", [hit["fault"] for hit in self.findings(frames)])

    def test_row_missing_across_several_frames(self):
        for step in (0, 4, -4):
            for count in (2, 5):
                with self.subTest(step=step, count=count):
                    frames = [sample(i) for i in range(count + 2)]
                    for i, frame in enumerate(frames):
                        frame.offset = 200 + step * i
                        frame.gesture = "turn-up" if i < 2 else "turn-down"
                        for row in frame.rows.values():
                            row.y += step * i
                    for frame in frames[1:-1]:
                        del frame.rows[2]
                    hit, = self.findings(frames)
                    self.assertEqual((hit["fault"], hit["id"]), ("blank row", 2))
                    self.assertEqual((hit["gesture"], hit["time"]), ("turn-up", round(1 / 120, 4)))
                    self.assertEqual(hit["images"], ["0.jpg", "1.jpg", f"{count + 1}.jpg"])

    def test_gap_must_stay_visible_and_empty_until_the_row_returns(self):
        for case in ("offscreen", "replacement", "reflow", "no offset", "blank history", "never returns"):
            with self.subTest(case=case):
                frames = [sample(i, moving=True) for i in range(5)]
                for i, frame in enumerate(frames):
                    frame.offset = 200 + 4 * i
                for frame in frames[1:-1]:
                    del frame.rows[2]
                if case == "offscreen":
                    frames[2].offset = 50
                elif case == "replacement":
                    frames[2].rows[4] = Row(4, "text", 138, 60, b"")
                elif case == "reflow":
                    frames[-1].rows[2].height += 10
                elif case == "no offset":
                    frames[2].offset = None
                elif case == "blank history":
                    frames[2].rows.clear()
                else:
                    del frames[-1].rows[2]
                self.assertNotIn("blank row", [hit["fault"] for hit in self.findings(frames)])

    def test_unpaced_captures_are_not_display_timing(self):
        frames = [sample(i * 120) for i in range(4)]
        for frame in frames:
            frame.paced = False
        self.assertEqual(self.findings(frames), [])

    def test_reversal_and_lateness(self):
        frames = [sample(i, moving=True) for i in (0, 1, 4, 2, 5)]
        for i, frame in enumerate(frames):
            frame.time = i / 120
        self.assertIn("reverse", [hit["fault"] for hit in self.findings(frames)])
        self.assertIn("late frame", [hit["fault"] for hit in self.findings([sample(0), sample(6), sample(7)])])

    def test_restart_and_freeze(self):
        for fault in ("animation stopped", "animation restarted"):
            frames = [sample(i) for i in range(85)]
            for i, frame in enumerate(frames):
                step = min(i, 12) if fault == "animation stopped" else (i if i < 16 else i - 16)
                frame.rows[2].patch = bytes([step * 10 % 250, 255, 5, 170] * 16)
            self.assertIn(fault, [hit["fault"] for hit in self.findings(frames)])

    def test_missing_row(self):
        for fault in ("blank", "black"):
            frames = [sample(0), sample(1, fault + " picture"), sample(2)]
            for frame in frames:
                frame.rows[2].kind = "text"
            self.assertIn(fault + " row", [hit["fault"] for hit in self.findings(frames)])


class ReplayTests(unittest.TestCase):
    def test_static_stickers_keep_picture_checks_without_motion_warnings(self):
        import shutil

        if not shutil.which("ffmpeg"):
            self.skipTest("This test encodes injected frames with ffmpeg")
        w, h = glitches.WIDTH, glitches.HEIGHT
        checker = bytes(25 + 95 * ((i // 12 + i // w // 12) % 2) for i in range(w * h))
        with tempfile.TemporaryDirectory() as path:
            frames = Path(path)
            fade = b"".join(bytes(value + step * 7 for value in checker) for step in range(13))
            subprocess.run(["ffmpeg", "-loglevel", "error", "-filter_threads", "1", "-f", "rawvideo", "-s", f"{w}x{h}",
                            "-pix_fmt", "gray", "-i", "pipe:0", "-threads", "1", "-start_number", "0", str(frames / "%d.jpg")],
                           input=fade + bytes(w * h), check=True)
            plan = [dict(kind="stickers", style=style) for style in ("static", "animated", "video")] + [dict(kind="stickers")]
            rows = [[n, 52 * n - 48, 48, 20, 0, 120, 48] for n in range(1, 5)]
            tiles = [[5, 212, 48, 20, 0, 120, 48, False]]
            images = [min(i, 12) for i in range(70)] + [0, 0, 13, 0, 12, 0]
            samples = [[i / 120] + [0] * 7 + [dict(rows=rows, tiles=tiles, image=f"{image}.jpg", bounds=[0, 0, w, h, w, h])]
                       for i, image in enumerate(images)]
            detector = Detector()
            for frame in glitches.decode(samples, frames, plan):
                detector.add(frame)
            for n in range(1, 6):
                faults = {hit["fault"] for hit in detector.findings if hit["id"] == n}
                expected = {"black picture", "flash"}
                if n in (2, 3, 4):
                    expected.update(("animation stopped", "animation restarted"))
                self.assertEqual(faults, expected, n)

    def test_incomplete_capture_is_rejected_before_decoding(self):
        import tempfile
        from pathlib import Path
        from unittest.mock import patch
        import glitches

        def group(name, count=3, rows=True):
            meta = dict(image="frame.jpg", rows=[[1]] if rows else [], bounds=[0, 0, 384, 288, 384, 288])
            return name, [[i / 120] + [0] * 7 + [meta] for i in range(count)]

        with tempfile.TemporaryDirectory() as path:
            folder = Path(path)
            (folder / "frames").mkdir()
            (folder / "frames" / "frame.jpg").touch()
            drag = group("drag")
            for groups, error in [
                ([], "No gestures"),
                ([group("drag", 2)], "Missing captured frames during drag"),
                ([group("drag", rows=False), drag], "The history did not open before drag"),
                ([drag, group("idle", 1)], "Missing captured frames during idle"),
                ([drag, group("resize")], "Window width did not change during resize"),
            ]:
                with self.subTest(error=error), patch.object(glitches, "decode", side_effect=AssertionError("decoded incomplete capture")):
                    with self.assertRaisesRegex(ValueError, error):
                        glitches.analyze(folder, dict(groups=groups, plan=[], source="injected"))
            self.assertFalse((folder / "report.json").exists())

    def test_sampler_sources_are_checked_before_decoding(self):
        def samples(*flags):
            items = []
            for i, flag in enumerate(flags):
                meta = dict(image="frame.jpg", rows=[[1]])
                if flag is not None:
                    meta["headless"] = flag
                items.append([i / 120] + [0] * 7 + [meta])
            return items

        with tempfile.TemporaryDirectory() as path:
            folder = Path(path)
            (folder / "frames").mkdir()
            (folder / "frames" / "frame.jpg").touch()
            for source, flag in [("window", False), ("headless", True), ("window", None), ("headless", None),
                                 ("injected", True), ("archive", False)]:
                frames = [sample(i) for i in range(3)]
                with self.subTest(source=source, flag=flag), patch.object(glitches, "decode", return_value=frames) as decode:
                    glitches.analyze(folder, dict(source=source, plan=[], groups=[("drag", samples(flag, flag, flag))]))
                    decode.assert_called_once()
            report = folder / "report.json"
            previous = report.read_bytes()
            for source, expected in [("window", False), ("headless", True)]:
                other = not expected
                for groups in [
                    [("drag", samples(expected, other, expected))],
                    [("turn-up", samples(expected, expected, expected)), ("turn-down", samples(other, other, other))],
                    [("idle", samples(other, other, other))],
                ]:
                    gesture = groups[-1][0]
                    with self.subTest(source=source, gesture=gesture), patch.object(glitches, "decode") as decode:
                        with self.assertRaisesRegex(ValueError, f"Sampler source mismatch during {gesture}"):
                            glitches.analyze(folder, dict(source=source, plan=[], groups=groups))
                        decode.assert_not_called()
                        self.assertEqual(report.read_bytes(), previous)

    def test_window_turn_rejects_backwards_time_before_decoding(self):
        with tempfile.TemporaryDirectory() as path:
            folder = Path(path)
            (folder / "frames").mkdir()
            (folder / "frames" / "frame.jpg").touch()
            meta = dict(image="frame.jpg", rows=[[1]], headless=False)
            times = (0.3917, 0.4000, 0.4083, 0.4082, 0.4250, 0.4333)
            samples = [[t] + [0] * 7 + [meta] for t in times]
            groups = [("turn-up", samples[:3]), ("turn-down", samples[3:])]
            with patch.object(glitches, "decode") as decode:
                with self.assertRaisesRegex(ValueError, "turn-up to turn-down"):
                    glitches.analyze(folder, dict(source="window", plan=[], groups=groups))
                decode.assert_not_called()

    def test_late_decode_failure_preserves_previous_evidence(self):
        with tempfile.TemporaryDirectory() as path:
            folder = Path(path)
            (folder / "frames").mkdir()
            samples = []
            for i in range(7):
                image = f"{i}.jpg"
                (folder / "frames" / image).write_bytes(bytes([i]))
                samples.append([i / 120] + [0] * 7 + [dict(image=image, rows=[[1]])])
            trace = dict(groups=[("drag", samples[:4]), ("idle", samples[4:])], plan=[], source="injected")

            def drag(jump):
                return [sample(i, "row jump" if i == jump else "") for i in range(4)]

            def evidence():
                return {p: p.read_bytes() for p in folder.rglob("*") if p.is_file()}

            with patch.object(glitches, "decode", side_effect=[drag(1), [sample(i) for i in range(4, 7)]]):
                glitches.analyze(folder, trace)
            saved = evidence()
            self.assertEqual(saved[folder / "0001-drag-2" / "during.jpg"], bytes([1]))
            with patch.object(glitches, "decode", side_effect=[drag(2), ValueError("bad frame")]):
                with self.assertRaisesRegex(ValueError, "bad frame"):
                    glitches.analyze(folder, trace)
            self.assertEqual(evidence(), saved)

    def test_failed_publication_preserves_previous_report_and_frames(self):
        import shutil

        with tempfile.TemporaryDirectory() as path:
            folder = Path(path)
            (folder / "frames").mkdir()
            samples = []
            for i in range(4):
                image = f"{i}.jpg"
                (folder / "frames" / image).write_bytes(bytes([i]))
                samples.append([i / 120] + [0] * 7 + [dict(image=image, rows=[[1]])])

            def replay(jump):
                frames = [sample(i, "row jump" if i == jump else "") for i in range(4)]
                with patch.object(glitches, "decode", return_value=frames):
                    glitches.analyze(folder, dict(groups=[("drag", samples)], plan=[], source="injected"))

            def evidence():
                return {p: p.read_bytes() if p.is_file() else None for p in folder.rglob("*")}

            replay(1)
            item = folder / "0001-drag-2"
            (item / "notes.txt").write_text("reviewed")
            saved = evidence()
            self.assertEqual(saved[item / "during.jpg"], bytes([1]))
            copy, replace = shutil.copyfile, Path.replace

            def fail_copy(src, dst):
                if dst.name == "after.jpg":
                    raise OSError("copy failed")
                return copy(src, dst)

            def fail_report(src, dst):
                if dst == folder / "report.json":
                    raise OSError("publish failed")
                return replace(src, dst)

            for owner, operation, failure in ((shutil, "copyfile", fail_copy), (Path, "replace", fail_report)):
                with self.subTest(operation=operation), patch.object(owner, operation, failure):
                    with self.assertRaisesRegex(OSError, "failed"):
                        replay(2)
                    self.assertEqual(evidence(), saved)
            replay(2)
            self.assertEqual((item / "during.jpg").read_bytes(), bytes([2]))
            self.assertEqual((item / "notes.txt").read_text(), "reviewed")

    def test_turn_and_independent_gesture_boundaries(self):
        import json

        def replay(frames, names=("turn-up", "turn-down"), split=3):
            with tempfile.TemporaryDirectory() as path:
                folder = Path(path)
                (folder / "frames").mkdir()
                samples = []
                for frame in frames:
                    (folder / "frames" / frame.image).touch()
                    samples.append([None] * 8 + [dict(image=frame.image, rows=list(frame.rows))])
                groups = [(names[0], samples[:split]), (names[1], samples[split:])]
                with patch.object(glitches, "decode", side_effect=[frames[:split], frames[split:]]):
                    glitches.analyze(folder, dict(groups=groups, plan=[], source="injected"))
                report = json.loads((folder / "report.json").read_text())
                self.assertEqual(report["frames"], len(frames))
                return report["findings"]

        for i, name in ((2, "turn-up"), (3, "turn-down")):
            with self.subTest(frame=i):
                frames = [sample(j) for j in range(6)]
                del frames[i].rows[2]
                hit, = replay(frames)
                self.assertEqual((hit["gesture"], hit["fault"], hit["id"]), (name, "blank row", 2))
                self.assertEqual(hit["images"], [f"{j}.jpg" for j in (i - 1, i, i + 1)])
                self.assertEqual(replay(frames, ("fling-up", "fling-down")), [])
        for steps in ((0, 2, 4, 2, 0, -2), (0, 2, 4, 6, 4, 2)):
            frames = [sample(j, moving=True) for j in steps]
            for i, frame in enumerate(frames):
                frame.time = i / 120
            self.assertEqual(replay(frames), [])
            self.assertEqual(replay(frames, ("drag", "fling-up")), [])
        frames = [sample(j, moving=True) for j in (0, 2, 0, 2, 4, 6)]
        for i, frame in enumerate(frames):
            frame.time = i / 120 + (2 if i >= 3 else 0)
            frame.image = f"{i}.jpg"
        hits = replay(frames, ("drag", "fling-up"))
        self.assertEqual([hit["fault"] for hit in hits], ["reverse"])
        hit = hits[0]
        self.assertEqual((hit["gesture"], hit["time"]), ("drag", round(2 / 120, 4)))
        self.assertEqual(hit["images"], ["1.jpg", "2.jpg", "3.jpg"])
        frames = [sample(j) for j in range(6)]
        frames[3].rows.clear()
        hit, = replay(frames)
        self.assertEqual((hit["gesture"], hit["fault"]), ("turn-down", "blank history"))

        frames = [sample(j) for j in range(6)]
        frames[2].rows[2].y += 17
        frames[2].time += 0.05
        for frame in frames[3:]:
            frame.time += 2
        hits = replay(frames, ("drag", "fling-up"))
        self.assertCountEqual([hit["fault"] for hit in hits], ["row jump", "late frame"])
        for hit in hits:
            self.assertEqual((hit["gesture"], hit["id"], hit["time"]), ("drag", 2, round(frames[2].time, 4)))
            self.assertEqual(hit["images"], ["1.jpg", "2.jpg", "3.jpg"])
        frames[2].paced = False
        frames[2].rows[2].y -= 17
        frames[2].rows[2].patch = bytes([195, 18, 227, 212] * 16)
        self.assertEqual(replay(frames, ("drag", "fling-up")), [])
        for fault in ("blank picture", "black picture"):
            with self.subTest(fault=fault):
                frames = [sample(i, fault if i == 2 else "") for i in range(6)]
                hit, = replay(frames, ("drag", "fling-up"))
                self.assertEqual((hit["gesture"], hit["fault"], hit["id"]), ("drag", fault, 2))
                self.assertEqual(hit["images"], ["1.jpg", "2.jpg", "3.jpg"])
        frames = [sample(i) for i in range(6)]
        for i in (1, 2, 3):
            frames[i].tiles[2, 0] = Row(2, "albums", 130, 60, bytes(64))
        self.assertEqual(replay(frames, ("drag", "fling-up")), [])
        frames[1].tiles[2, 0].patch = frames[1].rows[2].patch
        hit, = replay(frames, ("drag", "fling-up"))
        self.assertEqual((hit["gesture"], hit["fault"], hit["id"]), ("drag", "black picture", 2))
        self.assertEqual(hit["images"], ["1.jpg", "2.jpg", "3.jpg"])
        for fault, last in (("animation restarted", 16), ("animation stopped", 55)):
            with self.subTest(fault=fault):
                frames = [sample(i) for i in range(last + 4)]
                for i, frame in enumerate(frames):
                    step = min(i, 6) if fault == "animation stopped" else i % last
                    frame.rows[2].patch = bytes([step * 16, 255, 5, 170] * 16)
                self.assertEqual(replay(frames, ("drag", "fling-up"), last), [])
                for frame in frames[last + 1:]:
                    frame.time += 2
                hits = replay(frames, ("drag", "fling-up"), last + 1)
                self.assertEqual([hit["fault"] for hit in hits], [fault])
                hit = hits[0]
                self.assertEqual((hit["gesture"], hit["id"], hit["time"]), ("drag", 2, round(last / 120, 4)))
                self.assertEqual(hit["images"], [f"{i}.jpg" for i in (last - 1, last, last + 1)])
        for start, expected in ((2, [("avatar drift", 2), ("date drift", 1)]), (3, [])):
            with self.subTest(pins_move_at=start):
                frames = [sample(j, moving=True) for j in range(6)]
                for frame in frames[start:]:
                    frame.pins = {key: (n, y + 18, anchor) for key, (n, y, anchor) in frame.pins.items()}
                hits = replay(frames, ("drag", "fling-up"))
                self.assertCountEqual([(hit["fault"], hit["id"]) for hit in hits], expected)
                for hit in hits:
                    self.assertEqual(hit["gesture"], "drag")
                    self.assertEqual(hit["images"], ["1.jpg", "2.jpg", "3.jpg"])
        for blank in ((2,), (2, 3, 4, 5), (3,)):
            with self.subTest(blank=blank):
                frames = [sample(j) for j in range(6)]
                for frame in frames[3:]:
                    frame.time += 2
                for j in blank:
                    frames[j].rows.clear()
                hit, = replay(frames, ("drag", "fling-up"))
                self.assertEqual(hit["fault"], "blank history")
                self.assertEqual(hit["gesture"], "drag" if blank[0] == 2 else "fling-up")
                self.assertEqual(hit["images"], [f"{i}.jpg" for i in range(blank[0] - 1, blank[0] + 2)])

    def test_replay(self):
        import json
        import shutil
        import subprocess
        import tempfile
        from pathlib import Path
        import glitches

        if not shutil.which("ffmpeg"):
            self.skipTest("This test encodes an injected frame with ffmpeg")
        w, h = glitches.WIDTH, glitches.HEIGHT
        size = [0, 0, w, h, w, h]
        checker = bytes(32 + 196 * ((i // 12 + i // w // 12) % 2) for i in range(w * h))
        with tempfile.TemporaryDirectory() as path:
            folder = Path(path)
            frames = folder / "frames"
            frames.mkdir()
            for name, pixels in (("normal", checker), ("black", bytes(w * h))):
                subprocess.run(["ffmpeg", "-loglevel", "error", "-filter_threads", "1", "-f", "rawvideo", "-s", f"{w}x{h}",
                                "-pix_fmt", "gray", "-i", "pipe:0", "-frames:v", "1", "-threads", "1", str(frames / (name + ".jpg"))],
                               input=pixels, check=True)

            def trace(inject):
                group = []
                for i in range(8):
                    image = "black.jpg" if inject and i == 4 else "normal.jpg"
                    row = [1, 10, 160, 20, 10, 210, 120, False]
                    group.append([i / 120, 0, 0, 0, [], [], 0, 1, dict(rows=[row], image=image, bounds=size)])
                return dict(source="injected", plan=[dict(kind="photos")], groups=[("drag", group)])

            glitches.analyze(folder, trace(False))
            report = folder / "report.json"
            self.assertEqual(json.loads(report.read_text())["findings"], [])
            glitches.analyze(folder, trace(True))
            first = report.read_bytes()
            hit = json.loads(first)["findings"][0]
            self.assertEqual(hit["fault"], "black picture")
            evidence = folder / hit["folder"]
            self.assertEqual((evidence / "during.jpg").read_bytes(), (frames / "black.jpg").read_bytes())
            for label in ("before", "after"):
                self.assertEqual((evidence / (label + ".jpg")).read_bytes(), (frames / "normal.jpg").read_bytes())
            glitches.analyze(folder, trace(True))
            self.assertEqual(first, report.read_bytes())

            photo = frames / "black.jpg"
            intact = photo.read_bytes()
            half = intact[:len(intact) // 2]
            for damaged in (intact[:-2], half, half + intact[-2:]):
                with self.subTest(length=len(damaged)):
                    photo.write_bytes(damaged)
                    with self.assertRaises(ValueError):
                        glitches.analyze(folder, trace(True))
                    self.assertEqual(report.read_bytes(), first)
                    self.assertEqual((evidence / "during.jpg").read_bytes(), intact)
            photo.write_bytes(intact)

            resized = trace(False)
            _, samples = resized["groups"][0]
            samples[0][8]["bounds"] = [0, 0, w, h, w + 8, h]
            resized["groups"] = [("resize", samples)]
            glitches.analyze(folder, resized)
            self.assertEqual(json.loads(report.read_text())["gestures"], {"resize": 8})


class DecodeTests(unittest.TestCase):
    def test_error_between_frames_is_raised_and_the_decoder_stops(self):
        self.check_decoder_stops({"image": "frame.jpg", "rows": []}, 1, KeyError, "bounds")

    def test_excess_output_is_rejected_while_the_writer_is_still_feeding_frames(self):
        size = [glitches.WIDTH, glitches.HEIGHT]
        meta = {"image": "frame.jpg", "rows": [], "bounds": [0, 0, *size, *size]}
        self.check_decoder_stops(meta, 2, ValueError, "more frames")

    def check_decoder_stops(self, meta, copies, error, message):
        start = subprocess.Popen
        decoders, hung = [], []

        def echo(command, **kwargs):
            # Stands in for ffmpeg: one large output frame for each large input frame.
            decoder = start([sys.executable, "-c", "import shutil, sys; shutil.copyfileobj(sys.stdin.buffer, sys.stdout.buffer)"], **kwargs)
            decoders.append(decoder)
            return decoder

        def stop_hung_decoder():
            hung.append(True)
            decoders[0].kill()

        with tempfile.TemporaryDirectory() as folder:
            frame = b"\xff\xd8" + bytes(glitches.WIDTH * glitches.HEIGHT - 4) + b"\xff\xd9"
            (Path(folder) / "frame.jpg").write_bytes(frame * copies)
            sample = [0, 0, 0, 0, [], [], 0, 1, meta]
            watchdog = threading.Timer(10, stop_hung_decoder)
            watchdog.start()
            try:
                with patch.object(glitches.subprocess, "Popen", side_effect=echo), self.assertRaisesRegex(error, message):
                    list(glitches.decode([sample] * 40, Path(folder), []))
            finally:
                watchdog.cancel()
        self.assertFalse(hung, "decode waited for a writer that could not finish")
        self.assertIsNotNone(decoders[0].poll())
