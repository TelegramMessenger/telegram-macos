import contextlib
import io
import json
import runpy
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]


class Run:
    def __init__(self, crate):
        self.script = ROOT / "rust" / crate / "compare.py"
        self.main = runpy.run_path(str(self.script))["main"]
        self.g = self.main.__globals__
        self.replies = 0

    def __call__(self, argv, changes, run):
        code = 0
        out = io.StringIO()
        with (
            patch.dict(self.g, changes),
            patch.object(sys, "argv", [str(self.script), *argv]),
            patch.object(subprocess, "run", side_effect=run),
            patch.object(subprocess, "check_output", return_value=b""),
            contextlib.redirect_stdout(out),
            contextlib.redirect_stderr(io.StringIO()),
        ):
            try:
                code = self.main() or 0
            except SystemExit as error:
                code = error.code if error.code is not None else 0
        return code, out.getvalue()


class NonPositiveCountTests(unittest.TestCase):
    def voice_pcm(self, count):
        run = Run("voice-pcm")
        with TemporaryDirectory() as folder:
            def stub(args, **kwargs):
                if "input" in kwargs:
                    run.replies += 1
                    return subprocess.CompletedProcess(args, 0, b"ok\n" * (kwargs["input"].count(b"\n") if count > 0 else 0))
                return subprocess.CompletedProcess(args, 0, b"")
            code, text = run([folder, "--count", str(count)], {}, stub)
        return code, text, run.replies

    def map_camera(self, count):
        run = Run("map-camera")
        def stub(args, **kwargs):
            return subprocess.CompletedProcess(args, 0, json.dumps({"target_directory": "/nowhere"}), "")
        changes = {"swift_program": lambda folder: Path(folder) / "swift", "answers": lambda program, cases: ["a"] * len(cases)}
        code, text = run([str(count)], changes, stub)
        return code, text, 0

    def png_pixels(self, count):
        run = Run("png-pixels")
        with TemporaryDirectory() as folder:
            def stub(args, **kwargs):
                if len(args) == 3:
                    run.replies += 1
                    size = len(Path(args[1]).read_bytes())
                    Path(args[2]).write_bytes(bytes(size))
                return subprocess.CompletedProcess(args, 0, b"")
            changes = {"build": lambda folder, revision: (Path(folder) / "swift", Path(folder) / "rust"), "case": lambda rng: b"x"}
            code, text = run(["--count", str(count)], changes, stub)
        return code, text, run.replies

    def test_positive_counts_still_compare(self):
        for name, count in (("voice_pcm", 3), ("map_camera", 3), ("png_pixels", 3)):
            with self.subTest(name=name):
                code, text, _ = getattr(self, name)(count)
                self.assertEqual(code, 0, text)
                self.assertRegex(text, r"3 (cases|files)")

    def test_nonpositive_counts_are_not_a_success(self):
        for name in ("voice_pcm", "map_camera", "png_pixels"):
            for count in (0, -2):
                with self.subTest(name=name, count=count):
                    code, text, replies = getattr(self, name)(count)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(replies, 0)

    def test_png_replies_with_trailing_bytes_are_refused(self):
        run = Run("png-pixels")
        with TemporaryDirectory() as folder:
            def stub(args, **kwargs):
                if len(args) == 3:
                    Path(args[2]).write_bytes(bytes(len(Path(args[1]).read_bytes())) + b"\x00\x00")
                return subprocess.CompletedProcess(args, 0, b"")
            changes = {"build": lambda folder, revision: (Path(folder) / "swift", Path(folder) / "rust"), "case": lambda rng: b"x"}
            code, text = run(["--count", "3"], changes, stub)
        self.assertNotEqual(code, 0)
        self.assertNotIn("no difference", text)


if __name__ == "__main__":
    unittest.main()
