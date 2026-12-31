import contextlib
import io
import runpy
import shutil
import subprocess
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "rust" / "neural-motion" / "compare.py"


class Writer:
    buf = b"\x01"


class EmptyRepliesTests(unittest.TestCase):
    def batch(self, swift, rust):
        main = runpy.run_path(str(SCRIPT))["run_batch"]
        g = main.__globals__
        self.addCleanup(shutil.rmtree, g["OUT"])

        def run(args, **kwargs):
            Path(args[2]).write_bytes(swift if Path(args[0]).name.startswith("swift") else rust)
            return subprocess.CompletedProcess(args, 0)

        out = io.StringIO()
        code = 0
        with (
            patch.dict(g, {"SWIFT_BIN": Path(g["OUT"]) / "swift_driver", "RUST_BIN": Path(g["OUT"]) / "rust_driver"}),
            patch.object(subprocess, "run", side_effect=run),
            contextlib.redirect_stdout(out),
        ):
            try:
                result = main("batch", Writer(), [])
            except SystemExit as error:
                code, result = error.code, None
        return code, result, out.getvalue()

    def test_equal_nonempty_replies_are_compared(self):
        code, result, text = self.batch(b"abc", b"abc")
        self.assertEqual((code, result), (0, 3), text)

    def test_two_empty_replies_are_not_a_match(self):
        code, result, text = self.batch(b"", b"")
        self.assertNotEqual(code, 0)
        self.assertIsNone(result)
        self.assertIn("empty reply", text)

    def test_one_empty_reply_is_not_a_match(self):
        for swift, rust in ((b"", b"abc"), (b"abc", b"")):
            with self.subTest(swift=swift, rust=rust):
                code, result, text = self.batch(swift, rust)
                self.assertNotEqual(code, 0)
                self.assertIsNone(result)


if __name__ == "__main__":
    unittest.main()
