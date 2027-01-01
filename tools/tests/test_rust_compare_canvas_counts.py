import contextlib
import io
import runpy
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "rust" / "images" / "compare_canvas.py"
LARGE = 12


class CanvasComparisonTests(unittest.TestCase):
    def comparison(self, argv, reports):
        """reports: what the Rust program says for each batch, "checked refused unread size different"."""
        batches = iter(reports)
        code = 0
        out = io.StringIO()
        with TemporaryDirectory() as folder:
            def run(args, **kwargs):
                if "input" not in kwargs:
                    return subprocess.CompletedProcess(args, 0, b"")
                if Path(args[0]).name == "swift-canvas":
                    return subprocess.CompletedProcess(args, 0, b"swift")
                return subprocess.CompletedProcess(args, 0, next(batches).encode())

            with (
                patch.object(subprocess, "run", side_effect=run),
                patch.object(sys, "argv", [str(SCRIPT), folder, *argv]),
                contextlib.redirect_stdout(out),
                contextlib.redirect_stderr(io.StringIO()),
            ):
                try:
                    runpy.run_path(str(SCRIPT), run_name="__main__")
                except SystemExit as error:
                    code = error.code if error.code is not None else 0
        return code, out.getvalue()

    def test_read_pictures_are_compared(self):
        code, text = self.comparison(["--count", "3"], [f"{LARGE} 0 0 100 0", "3 1 0 50 0"])
        self.assertEqual(code, 0, text)
        self.assertIn("15 pictures", text)

    def test_unread_pictures_are_counted_but_allowed_beside_read_ones(self):
        code, text = self.comparison(["--count", "3"], [f"{LARGE} 0 0 100 0", "2 0 1 50 0"])
        self.assertEqual(code, 0, text)
        self.assertIn("1 not read", text)

    def test_a_batch_without_a_single_read_picture_is_not_a_success(self):
        for reports in ([f"0 0 {LARGE} 0 0", "3 0 0 50 0"], [f"{LARGE} 0 0 100 0", "0 0 3 0 0"]):
            with self.subTest(reports=reports):
                code, text = self.comparison(["--count", "3"], reports)
                self.assertNotEqual(code, 0)
                self.assertNotIn("0 differences", text)

    def test_nonpositive_counts_are_refused(self):
        for count in ("0", "-5"):
            with self.subTest(count=count):
                code, text = self.comparison(["--count", count], [f"{LARGE} 0 0 100 0"])
                self.assertNotEqual(code, 0)
                self.assertNotIn("0 differences", text)


if __name__ == "__main__":
    unittest.main()
