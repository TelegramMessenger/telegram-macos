import contextlib
import io
import os
import runpy
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CRATES = {"passcode-strength": 0, "rich-reveal": 2, "theme-design": 60}
SENTINEL = b"last verified recording\n"


class TopLevelComparisonRecordingTests(unittest.TestCase):
    def run_comparison(self, crate, fault):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            path = root / crate / "compare.py"
            record = path.parent / "tests" / "swift.txt"
            record.parent.mkdir(parents=True)
            record.write_bytes(SENTINEL)
            shutil.copyfile(ROOT / "rust" / crate / "compare.py", path)
            replies = 0

            def run(args, **kwargs):
                nonlocal replies
                feed = kwargs.get("input")
                if feed is None:
                    return subprocess.CompletedProcess(args, 0, b"")
                replies += 1
                selected = (fault.startswith("swift-") and replies == 1) or (not fault.startswith("swift-") and replies == 2)
                if crate == "passcode-strength":
                    at = count = 0
                    while at < len(feed):
                        count += 1
                        at += 4 + struct.unpack_from("<I", feed, at)[0]
                    self.assertEqual(at, len(feed))
                    unit = b"\0" * 9
                    changed = b"\1" + unit[1:]
                else:
                    count = len(feed.splitlines())
                    unit, changed = b"answer\n", b"changed\n"
                answer = unit * count
                if selected:
                    if fault == "mismatch":
                        answer = changed + answer[len(unit):]
                    elif fault.endswith("-short"):
                        answer = answer[:-len(unit)]
                    elif fault.endswith("-extra"):
                        answer += unit
                    elif fault == "rust-partial-tail":
                        answer += b"x"
                return subprocess.CompletedProcess(args, 0, answer)

            args = [str(path), str(root / "out"), "--count", str(CRATES[crate]), "--record"]
            with (
                patch.object(sys, "argv", args),
                patch.dict(os.environ, {"DUMP": ""}),
                patch.object(subprocess, "check_output", return_value=b""),
                patch.object(subprocess, "run", side_effect=run),
                contextlib.redirect_stdout(io.StringIO()),
                self.assertRaises((SystemExit, AssertionError)) as result,
            ):
                runpy.run_path(str(path), run_name="__main__")
            self.assertEqual(replies, 2)
            return getattr(result.exception, "code", 1), record.read_bytes().replace(b"\r\n", b"\n")

    def test_equal_answers_replace_the_record(self):
        for crate in CRATES:
            with self.subTest(crate=crate):
                code, record = self.run_comparison(crate, "")
                self.assertEqual(code, 0)
                self.assertNotEqual(record, SENTINEL)
                self.assertTrue(record)

    def test_failed_comparisons_preserve_the_record(self):
        for crate in CRATES:
            for fault in ("mismatch", "swift-short", "swift-extra", "rust-short", "rust-extra", "rust-partial-tail"):
                with self.subTest(crate=crate, fault=fault):
                    code, record = self.run_comparison(crate, fault)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(record, SENTINEL)


if __name__ == "__main__":
    unittest.main()
