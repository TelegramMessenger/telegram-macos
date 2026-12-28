import importlib.util
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).with_name("appdiff.py")
spec = importlib.util.spec_from_file_location("appdiff", SCRIPT)
appdiff = importlib.util.module_from_spec(spec)
spec.loader.exec_module(appdiff)


class AppDiffTests(unittest.TestCase):
    def test_same_metadata_different_contents(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            first = root / "a.txt"
            second = root / "b.txt"
            same = root / "same.txt"
            first.write_bytes(b"A")
            second.write_bytes(b"B")
            same.write_bytes(b"A")
            for path in (first, second, same):
                os.utime(path, (1700000000, 1700000000))
            with patch.object(appdiff, "is_binary", return_value=False):
                self.assertEqual(appdiff.diff_file(folder, folder, str(first), str(second)), "not_equal")
                self.assertEqual(appdiff.diff_file(folder, folder, str(first), str(same)), "equal")

    def test_rejects_non_directory_operand(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            valid = root / "Valid.app"
            valid.mkdir()
            regular = root / "archive.zip"
            regular.write_bytes(b"archive")
            for invalid in (root / "Missing.app", regular):
                for pair in ((invalid, valid), (valid, invalid)):
                    with self.subTest(pair=pair):
                        result = subprocess.run([sys.executable, "-B", str(SCRIPT), *pair], capture_output=True, text=True)
                        self.assertNotEqual(result.returncode, 0)
                        self.assertIn(str(invalid), result.stderr)

    def test_content_difference_exits_nonzero(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            first = root / "A.app"
            second = root / "B.app"
            first.mkdir()
            second.mkdir()
            (first / "resource.txt").write_text("A", encoding="utf-8")
            (second / "resource.txt").write_text("BBB", encoding="utf-8")

            diff_result = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), str(first), str(second)],
                capture_output=True, text=True,
            )
            self.assertEqual(diff_result.returncode, 1)
            self.assertIn("resource.txt", diff_result.stdout)

            (second / "resource.txt").write_text("A", encoding="utf-8")
            same_result = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), str(first), str(second)],
                capture_output=True, text=True,
            )
            self.assertEqual(same_result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
