import contextlib
import io
import runpy
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
# script, bytes of a case in the input, bytes of the reply to a case
SCRIPTS = {
    "assistant-motion/compare_policy.py": (24 * 8, 8 * 8),
    "canvas-strokes/compare_manipulation.py": (13 * 8, 17 * 8),
}


class ReplyLengthTests(unittest.TestCase):
    def run_comparison(self, name, fault, cases=5):
        script = ROOT / "rust" / name
        into, outof = SCRIPTS[name]
        main = runpy.run_path(str(script))["main"]
        g = main.__globals__
        row = [0.0] * (into // 8)
        runs = []

        def run(args, **kwargs):
            runs.append(args)
            if args[0] == "cargo" or args[0] == "swiftc":
                return subprocess.CompletedProcess(args, 0, b"")
            count = len(Path(args[-1]).read_bytes()) // into
            reply = bytes(count * outof)
            if fault == "both-short":
                reply = reply[:-outof]
            elif fault == "both-empty":
                reply = b""
            elif fault == "swift-short" and Path(args[0]).name.startswith("reference"):
                reply = reply[:-outof]
            return subprocess.CompletedProcess(args, 0, reply)

        argv = [str(script)] + (["--count", str(cases)] if "policy" in name else [])
        changes = {"cases": (lambda count, seed: iter([row] * count)) if "policy" in name else (lambda count: [row] * cases)}
        out = io.StringIO()
        code = 0
        with (
            patch.dict(g, changes),
            patch.object(sys, "argv", argv),
            patch.object(subprocess, "run", side_effect=run),
            contextlib.redirect_stdout(out),
            contextlib.redirect_stderr(io.StringIO()),
        ):
            try:
                main()
            except SystemExit as error:
                code = error.code if error.code is not None else 0
        return code, out.getvalue()

    def test_complete_replies_are_compared(self):
        for name in SCRIPTS:
            with self.subTest(name=name):
                code, text = self.run_comparison(name, "")
                self.assertEqual(code, 0)
                self.assertIn("all the same", text)

    def test_equally_short_or_empty_replies_are_not_the_same(self):
        for name in SCRIPTS:
            for fault in ("both-short", "both-empty", "swift-short"):
                with self.subTest(name=name, fault=fault):
                    code, text = self.run_comparison(name, fault)
                    self.assertNotEqual(code, 0)
                    self.assertNotIn("all the same", text)

    def test_nonpositive_count_is_refused(self):
        for count in (0, -1):
            with self.subTest(count=count):
                code, text = self.run_comparison("assistant-motion/compare_policy.py", "both-empty", count)
                self.assertNotEqual(code, 0)
                self.assertNotIn("all the same", text)


if __name__ == "__main__":
    unittest.main()
