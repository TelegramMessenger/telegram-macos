import json
import runpy
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACK = runpy.run_path(str(ROOT / "skins/pack.py"))
SPLIT = runpy.run_path(str(ROOT / "skins/split.py"))


class SkinPlatformTests(unittest.TestCase):
    def test_adaptive_sample_packs_and_splits_round_trip(self):
        folder = ROOT / "skins/examples/adaptive"
        self.assertEqual(PACK["check"](folder), [])
        packed = json.loads(PACK["pack"](folder))
        self.assertEqual(packed["manifest"]["platforms"], ["macos", "linux", "windows", "ios", "android"])
        self.assertEqual(packed["manifest"]["contracts"], {"ListCard": 1, "ListSectionHeader": 1})
        self.assertEqual(sorted(packed["variants"].keys()), ["desktop", "linux", "mobile"])
        self.assertEqual(packed["variants"]["desktop"]["style"]["tokens"]["cardCornerRadius"], 10)
        self.assertEqual(packed["variants"]["linux"]["style"]["tokens"]["cardCornerRadius"], 8)
        self.assertEqual(packed["variants"]["mobile"]["style"]["tokens"]["cardCornerRadius"], 18)
        with tempfile.TemporaryDirectory() as scratch:
            copy = Path(scratch) / "adaptive"
            copy.mkdir()
            (copy / "skin.json").write_bytes(PACK["pack"](folder))
            SPLIT["split"](copy)
            self.assertTrue((copy / "manifest.json").exists())
            self.assertTrue((copy / "style@desktop.json").exists())
            self.assertTrue((copy / "style@mobile.json").exists())
            self.assertTrue((copy / "style@linux.json").exists())
            self.assertTrue((copy / "palette@desktop.json").exists())
            self.assertTrue((copy / "palette@mobile.json").exists())
            self.assertTrue((copy / "components@desktop/ListCard.loom").exists())
            self.assertTrue((copy / "components@mobile/ListCard.loom").exists())
            self.assertEqual(json.loads(PACK["pack"](copy)), packed)

    def test_refuses_signature_mismatch_across_variants(self):
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch) / "bad"
            (folder / "components@desktop").mkdir(parents=True)
            (folder / "components@mobile").mkdir(parents=True)
            (folder / "manifest.json").write_text(json.dumps({
                "formatVersion": 2, "id": "bad", "name": "Bad", "author": "Test",
                "platforms": ["macos", "ios"], "version": "1.0.0",
                "minimumBuild": 0, "maximumBuild": 99999999, "minimumLoom": 9, "maximumLoom": 10,
            }) + "\n", encoding="utf-8")
            (folder / "components@desktop/ListCard.loom").write_text(
                "component ListCard(trailing = 1) {\n    VStack(spacing: 0) { content }\n}\n", encoding="utf-8"
            )
            (folder / "components@mobile/ListCard.loom").write_text(
                "component ListCard(trailing = 2) {\n    VStack(spacing: 0) { content }\n}\n", encoding="utf-8"
            )
            problems = PACK["check"](folder)
            self.assertTrue(any("signature differs" in problem for problem in problems), problems)

    def test_refuses_unknown_platform_and_variant_target(self):
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch) / "bad-platform"
            folder.mkdir()
            (folder / "manifest.json").write_text(json.dumps({
                "formatVersion": 2, "id": "bad-platform", "name": "Bad", "author": "Test",
                "platforms": ["macos", "beos"], "version": "1.0.0",
                "minimumBuild": 0, "maximumBuild": 99999999, "minimumLoom": 9, "maximumLoom": 10,
            }) + "\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                PACK["check"](folder)
            (folder / "manifest.json").write_text(json.dumps({
                "formatVersion": 2, "id": "bad-platform", "name": "Bad", "author": "Test",
                "platforms": ["macos"], "version": "1.0.0",
                "minimumBuild": 0, "maximumBuild": 99999999, "minimumLoom": 9, "maximumLoom": 10,
            }) + "\n", encoding="utf-8")
            (folder / "style@tablet.json").write_text("{}\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                PACK["pack"](folder)

    def test_distinct_platforms_groups_shared_variants(self):
        self.assertEqual(PACK["distinct_platforms"](ROOT / "skins/tdesktop"), ["macos"])
        self.assertEqual(PACK["distinct_platforms"](ROOT / "skins/examples/adaptive"), ["macos", "linux", "ios"])


if __name__ == "__main__":
    unittest.main()
