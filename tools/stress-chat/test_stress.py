import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import fixtures


MEDIA_NAMES = {"photo.jpg", "photo.png", *(f"face{n}.jpg" for n in range(12)),
               "video.mp4", "animation.mp4", "round.mp4", "sticker.webm", "sticker.webp",
               "voice.ogg", "audio.m4a", "sticker.tgs", "readings.csv"}


class FixtureTests(unittest.TestCase):
    def test_interrupted_media_index_is_rebuilt(self):
        with tempfile.TemporaryDirectory() as name:
            folder = Path(name)
            index = folder / "stress-v2"
            with patch.object(fixtures.shutil, "which", return_value=None):
                for broken in (b'{"photo.jpg":', b'["photo.jpg"]', b'\xff'):
                    index.write_bytes(broken)
                    with self.assertRaisesRegex(ValueError, "Install ffmpeg"):
                        fixtures.media(folder)
                for asset in MEDIA_NAMES:
                    (folder / asset).write_bytes(b"abc")
                complete = {asset: 3 for asset in MEDIA_NAMES}
                index.write_text(json.dumps(complete))
                fixtures.media(folder)

    def test_incomplete_valid_media_index_cannot_prepare_a_stress_history(self):
        with tempfile.TemporaryDirectory() as name:
            folder = Path(name)
            index = folder / "stress-v2"
            for asset in MEDIA_NAMES:
                (folder / asset).write_bytes(b"abc")
            complete = {asset: 3 for asset in MEDIA_NAMES}
            rows = fixtures.history(300)
            with patch.object(fixtures.shutil, "which", return_value=None):
                for invalid in ({"photo.jpg": 3}, dict(complete, **{"video.mp4": 0}),
                                {k: v for k, v in complete.items() if k != "voice.ogg"}):
                    with self.subTest(index=invalid):
                        (folder / "stress.json").unlink(missing_ok=True)
                        (folder / "video.mp4").write_bytes(b"" if invalid.get("video.mp4") == 0 else b"abc")
                        index.write_text(json.dumps(invalid))
                        with self.assertRaisesRegex(ValueError, "Install ffmpeg"):
                            fixtures.prepare(folder, rows)
                        self.assertFalse((folder / "stress.json").exists())
                index.write_text(json.dumps(complete))
                (folder / "video.mp4").unlink()
                with self.assertRaisesRegex(ValueError, "Install ffmpeg"):
                    fixtures.prepare(folder, rows)
                (folder / "video.mp4").write_bytes(b"abc")
                fixtures.prepare(folder, rows)
                self.assertEqual(len(json.loads((folder / "stress.json").read_text())["rows"]), 300)

    def test_failed_media_index_replacement_leaves_the_previous_index(self):
        with tempfile.TemporaryDirectory() as name:
            folder = Path(name)
            index = folder / "stress-v2"
            index.write_text('{"photo.jpg":3}')
            def render(command, **kwargs):
                Path(command[-1]).write_bytes(b"fixture")
            with patch.object(fixtures.shutil, "which", return_value="ffmpeg"), patch.object(fixtures.subprocess, "run", side_effect=render):
                error = OSError("interrupted")
                with patch.object(Path, "replace", side_effect=error), self.assertRaisesRegex(OSError, "interrupted"):
                    fixtures.media(folder)
            self.assertEqual(index.read_text(), '{"photo.jpg":3}')
            self.assertFalse(any(item.is_dir() for item in folder.iterdir()))

    def check_plan_retry(self, previous, failure=None):
        with tempfile.TemporaryDirectory() as name:
            folder = Path(name)
            for asset in MEDIA_NAMES:
                (folder / asset).write_bytes(b"x")
            (folder / "stress-v2").write_text(json.dumps({asset: 1 for asset in MEDIA_NAMES}))
            expected = {item.name: item.stat().st_size for item in folder.iterdir()}
            plan = folder / "stress.json"
            rows = fixtures.history(300)
            if previous:
                fixtures.prepare(folder, fixtures.history(10))
            original = plan.read_bytes() if previous else None
            other = folder / "tmp-other-job"

            def interrupt(data, stream):
                stream.write("{")
                raise failure("interrupted")

            if failure:
                other.write_bytes(b"keep")
                before = set(folder.iterdir())
                for _ in range(2):
                    fault = (patch.object(fixtures.os, "replace", side_effect=failure("interrupted"))
                             if failure is PermissionError else patch.object(json, "dump", interrupt))
                    with fault, self.assertRaisesRegex(failure, "interrupted"):
                        fixtures.prepare(folder, rows)
                    self.assertEqual(set(folder.iterdir()), before)
                    self.assertEqual(plan.read_bytes() if plan.exists() else None, original)
                    self.assertEqual(other.read_bytes(), b"keep")
            for _ in range(2):
                fixtures.prepare(folder, rows)
                self.assertEqual(json.loads(plan.read_bytes()),
                                 {"rows": rows, "sizes": expected, "content": fixtures.CONTENT})
                if failure:
                    self.assertEqual(other.read_bytes(), b"keep")

    def test_interrupted_plan_write(self):
        self.check_plan_retry(False, OSError)
        self.check_plan_retry(True, OSError)

    def test_cancelled_plan_write(self):
        self.check_plan_retry(False, KeyboardInterrupt)
        self.check_plan_retry(True, KeyboardInterrupt)

    def test_failed_plan_replacement_does_not_leave_a_file_in_the_next_seed(self):
        self.check_plan_retry(False, PermissionError)
        self.check_plan_retry(True, PermissionError)

    def test_repeated_plan_only_includes_seed_inputs(self):
        self.check_plan_retry(False)

    def test_history(self):
        first = fixtures.history(300)
        self.assertEqual(first, fixtures.history(300))
        self.assertEqual(len(first), 300)
        self.assertTrue({"photos", "albums", "videos", "voice", "round", "gifs", "stickers", "polls", "stream"} <= {item["kind"] for item in first})
        self.assertEqual(set(range(2, 11)), {sum(row.get("album") == index for row in first) for index in {row["album"] for row in first if "album" in row}})
        self.assertEqual(len({row["author"] for row in first}), 12)
        self.assertFalse(any(row["kind"] == "albums" and "album" not in row for row in first))

    def test_entity_ranges_use_telegram_utf16_offsets(self):
        rows = fixtures.history(300)
        custom = next(row for row in rows if row["kind"] == "custom")
        self.assertEqual(len(custom["entities"]), 32)
        self.assertEqual(custom["entities"][-1], {"start": 93, "end": 95, "_rawValue": 18, "f": 8820001})
        for row in rows + fixtures.history(10, hard=True):
            for entity in row.get("entities", []):
                text = row["text"].encode("utf-16-le")[entity["start"] * 2:entity["end"] * 2].decode("utf-16-le")
                expected = fixtures.CONTENT["blocks"].get(row["kind"]) if text == row["text"] else None
                self.assertEqual(expected or fixtures.CONTENT["entities"][text],
                                 {k: v for k, v in entity.items() if k not in ("start", "end")})
        self.assertEqual({e["_rawValue"] for row in rows for e in row.get("entities", [])}, set(range(1, 21)))
        self.assertEqual(fixtures.history(2, hard=True)[0]["entities"][0]["f"], 8820001)

    def test_filters(self):
        for count in (1, 2, 77, 300):
            self.assertEqual(len(fixtures.history(count, only=["albums"])), count)
        self.assertEqual({row["kind"] for row in fixtures.history(300, only=["photos", "stickers"])}, {"photos", "stickers"})
        self.assertFalse(any(row["kind"] == "videos" for row in fixtures.history(300, without=["videos"])))
        with self.assertRaises(ValueError):
            fixtures.history(300, only=["typo"])

    def test_hard(self):
        rows = fixtures.history(300, hard=True)
        self.assertTrue(all(row["kind"] == "albums" and row["video"] and row["hard"] and row["reactions"] == 20 for row in rows))
        for i in range(0, len(rows), 10):
            group = rows[i:i + 10]
            self.assertEqual(len({row["album"] for row in group}), 1)
            self.assertEqual(len({row["author"] for row in group}), 1)
            self.assertEqual(sum(bool(row.get("text")) for row in group), 1)
            self.assertTrue(any(row.get("spoiler") for row in group))
            self.assertIn("🪐", group[0]["text"])

    def test_default_history_covers_the_recipes(self):
        rows = fixtures.history(300)
        self.assertEqual(set(fixtures.KINDS) - {"selfdestruct", "purchased"}, {row["kind"] for row in rows})
        self.assertEqual(set(range(1, 21)), {row["reactions"] for row in rows})

    def test_unknown_or_empty_filters_fail(self):
        for only, without in (([], ["bad"]), (["photos"], ["photos"]), ([], fixtures.KINDS)):
            with self.assertRaises(ValueError):
                fixtures.history(20, only, without)


    def test_capture_history_keeps_protected_media_separate(self):
        self.assertFalse(any(row.get("style") == "selfDestruct" for row in fixtures.history(300)))
        for kind in ("selfdestruct", "purchased"):
            self.assertEqual({item["kind"] for item in fixtures.history(20, only=[kind])}, {kind})
