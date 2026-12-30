import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import fixtures


class PhotoPoolTests(unittest.TestCase):
    @staticmethod
    def render(command, check):
        assert check
        count = int(command[command.index("-frames:v") + 1])
        name = command[-1]
        for n in range(count):
            Path(name % n).write_bytes(b"\xff\xd8" + n.to_bytes(2, "big") + b"\xff\xd9")

    def test_reuse_prefix_verify_bytes_and_restore_default(self):
        with tempfile.TemporaryDirectory() as d, patch.object(fixtures, "media"), patch.object(
            fixtures.subprocess, "run", side_effect=self.render
        ) as render:
            root = Path(d)
            plan = root / "stress.json"
            rows = fixtures.history(7, only=["photos"])
            fixtures.prepare(root, rows, 7)
            first = json.loads(plan.read_bytes())
            self.assertEqual(first["rows"], rows)
            self.assertEqual(first["photoPool"], 7)
            self.assertEqual(first["sizes"], {f"photo-pool-v1/{n}.jpg": 6 for n in range(7)})
            fixtures.prepare(root, rows, 3)
            self.assertEqual(json.loads(plan.read_bytes())["photoPool"], 3)
            self.assertEqual(render.call_count, 1)
            asset = root / "photo-pool-v1/1.jpg"
            expected = asset.read_bytes()
            asset.write_bytes(b"\xff\xd8xx\xff\xd9")
            fixtures.prepare(root, rows, 7)
            self.assertEqual(asset.read_bytes(), expected)
            self.assertEqual(render.call_count, 2)
            fixtures.prepare(root, rows)
            repeated = json.loads(plan.read_bytes())
            self.assertNotIn("photoPool", repeated)
            self.assertFalse(any(key.startswith("photo-pool-v1/") for key in repeated["sizes"]))
            self.assertEqual(render.call_count, 2)

    def test_reject_invalid_size_and_do_not_publish_incomplete_generation(self):
        with tempfile.TemporaryDirectory() as d, patch.object(fixtures, "media"):
            root = Path(d)
            for count in (-1, fixtures.MAX_PHOTO_POOL + 1, True):
                with self.subTest(count=count), self.assertRaises(ValueError):
                    fixtures.prepare(root, [], count)
            fixtures.prepare(root, [])
            plan = root / "stress.json"
            old = plan.read_bytes()
            def truncated(command, check):
                Path(command[-1] % 0).write_bytes(b"\xff\xd8partial")
            with patch.object(fixtures.subprocess, "run", side_effect=truncated), self.assertRaises(ValueError):
                fixtures.prepare(root, [], 3)
            self.assertEqual(plan.read_bytes(), old)
            self.assertFalse((root / "photo-pool-v1/sha256.json").exists())
