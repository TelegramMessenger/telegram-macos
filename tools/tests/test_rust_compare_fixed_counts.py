import contextlib
import io
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CRATES = {
    "animation-upload": 200000,
    "assistant-rules": 200000,
    "instant-page-theme": 200000,
    "call-state": 276480,
}
SENTINEL = b"last verified recording\n"


class FixedCountComparisonTests(unittest.TestCase):
    def run_comparison(self, crate, fault):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            path = root / "rust" / crate / "compare.py"
            record = path.parent / "tests" / "swift.txt"
            record.parent.mkdir(parents=True)
            record.write_bytes(SENTINEL)
            shutil.copyfile(ROOT / "rust" / crate / "compare.py", path)
            read_text = Path.read_text
            calls = 0

            def source_text(file, *args, **kwargs):
                if file.is_relative_to(root / "packages"):
                    file = ROOT / file.relative_to(root)
                return read_text(file, *args, **kwargs)

            def output(args, **kwargs):
                nonlocal calls
                calls += 1
                side = "swift" if calls == 1 else "rust"
                count = CRATES[crate]
                if fault == "both-short" or fault == side + "-short":
                    count -= 1
                elif fault == "both-extra" or fault == side + "-extra":
                    count += 1
                answer = b"answer\n" * count
                if fault == "mismatch" and side == "rust":
                    answer = b"changed\n" + answer[len(b"answer\n"):]
                return answer.decode() if kwargs.get("text") else answer

            code = 0
            with (
                patch.object(sys, "argv", [str(path), "--record"]),
                patch.object(Path, "read_text", source_text),
                patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0)),
                patch.object(subprocess, "check_output", side_effect=output),
                contextlib.redirect_stdout(io.StringIO()),
            ):
                try:
                    runpy.run_path(str(path), run_name="__main__")
                except (SystemExit, AssertionError, ValueError) as error:
                    code = getattr(error, "code", 1)
            self.assertEqual(calls, 2)
            return code, record.read_bytes().replace(b"\r\n", b"\n")

    def test_exact_counts_replace_the_record(self):
        for crate in CRATES:
            with self.subTest(crate=crate):
                code, record = self.run_comparison(crate, "")
                self.assertEqual(code, 0)
                self.assertNotEqual(record, SENTINEL)
                self.assertTrue(record)

    def test_incomplete_or_extra_replies_preserve_previous_record(self):
        for crate in CRATES:
            for fault in ("mismatch", "swift-short", "rust-short", "swift-extra", "rust-extra", "both-short", "both-extra"):
                with self.subTest(crate=crate, fault=fault):
                    code, record = self.run_comparison(crate, fault)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(record, SENTINEL)


if __name__ == "__main__":
    unittest.main()
