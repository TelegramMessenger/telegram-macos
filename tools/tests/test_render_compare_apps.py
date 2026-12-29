import runpy
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "render-compare" / "apps.py"
FILMS = ("photo.jpg", "photo.png", "video.mp4", "animation.mp4")
ASSETS = (*FILMS, "audio.m4a", "sticker.tgs")

with patch.dict(sys.modules, {"mac": types.SimpleNamespace()}):
    sample_media = runpy.run_path(str(SCRIPT), run_name="render_compare_apps")["sample_media"]


class RenderCompareAssetsTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.folder = self.root / "build"
        self.media = self.folder / "seed"
        self.media.mkdir(parents=True)
        for name in ("Resources/notifies/110.m4a", "Resources/tgs/birthday_cake.tgs"):
            asset = self.root / name
            asset.parent.mkdir(parents=True, exist_ok=True)
            asset.write_bytes(b"fixture")
        self.calls = []
        self.generated = FILMS
        self.environment = patch.dict(sample_media.__globals__, ROOT=self.root, HERE=self.root, PACKED=False, run=self.generate)
        self.environment.start()
        self.addCleanup(self.environment.stop)

    def generate(self, *command):
        self.calls.append(command)
        if command[0] != "clang":
            destination = command[-1]
            self.assertNotEqual(destination, self.media)
            for name in self.generated:
                (destination / name).write_bytes(b"new")

    def complete(self, media):
        media.mkdir(exist_ok=True)
        for name in ASSETS:
            (media / name).write_bytes(b"old")

    def test_partial_or_empty_seed_is_regenerated_and_complete_seed_is_reused(self):
        (self.media / "photo.png").write_bytes(b"old")
        self.assertEqual(sample_media(self.folder), self.media)
        self.assertEqual(len(self.calls), 2)
        self.assertTrue(all((self.media / name).stat().st_size for name in ASSETS))
        self.assertEqual(sample_media(self.folder), self.media)
        self.assertEqual(len(self.calls), 2)
        (self.media / "audio.m4a").write_bytes(b"")
        self.assertEqual(sample_media(self.folder), self.media)
        self.assertEqual(len(self.calls), 4)
        self.assertTrue(all((self.media / name).stat().st_size for name in ASSETS))

    def test_incomplete_generation_does_not_replace_existing_assets(self):
        self.complete(self.media)
        (self.media / "audio.m4a").unlink()
        self.generated = tuple(name for name in FILMS if name != "video.mp4")
        with self.assertRaisesRegex(SystemExit, "video.mp4"):
            sample_media(self.folder)
        self.assertEqual((self.media / "photo.png").read_bytes(), b"old")
        self.assertFalse((self.media / "audio.m4a").exists())

    def test_incomplete_packed_seed_is_rejected_without_building(self):
        packed = self.root / "seed"
        self.complete(packed)
        with patch.dict(sample_media.__globals__, PACKED=True):
            self.assertEqual(sample_media(self.folder), packed)
            (packed / "video.mp4").unlink()
            with self.assertRaisesRegex(SystemExit, "video.mp4"):
                sample_media(self.folder)
        self.assertEqual(self.calls, [])
