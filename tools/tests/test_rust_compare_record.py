import contextlib
import importlib.util
import io
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CRATES = ("caption-wire", "morph-plan", "editor-geometry", "isolated-frame", "preview-ranges")
SENTINEL = b"last verified recording\n"


class ComparisonRecordingTests(unittest.TestCase):
    def run_comparison(self, crate, actual, expected=("answer1", "answer2")):
        path = ROOT / "rust" / crate / "compare.py"
        spec = importlib.util.spec_from_file_location("comparison", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        if crate == "caption-wire":
            module.sources = lambda _: {}
        with tempfile.TemporaryDirectory() as directory:
            record = Path(directory) / "record.tsv"
            record.write_bytes(SENTINEL)
            args = [str(path), str(Path(directory) / "out"), "--cases", "2", "--record", str(record)]
            with (
                patch.object(sys, "argv", args),
                patch.object(module, "case", side_effect=["case1", "case2"]),
                patch.object(module.subprocess, "run"),
                patch.object(module.subprocess, "check_output", return_value=""),
                patch.object(module, "run", side_effect=[list(expected), list(actual)]),
                contextlib.redirect_stdout(io.StringIO()),
                self.assertRaises(SystemExit) as result,
            ):
                module.main()
            return result.exception.code, record.read_bytes().replace(b"\r\n", b"\n")

    def test_equal_answers_replace_record(self):
        for crate in CRATES:
            with self.subTest(crate=crate):
                code, record = self.run_comparison(crate, ["answer1", "answer2"])
                self.assertEqual(code, 0)
                self.assertEqual(record, b"case1\tanswer1\ncase2\tanswer2\n")

    def test_failed_comparisons_preserve_record(self):
        for crate in CRATES:
            for expected, actual in (
                (["answer1", "answer2"], ["bad", "answer2"]),
                (["answer1", "answer2"], ["answer1"]),
                (["answer1", "answer2"], ["answer1", "answer2", "extra"]),
                (["answer1"], ["answer1", "answer2"]),
                (["answer1", "answer2", "extra"], ["answer1", "answer2"]),
                (["answer1"], ["answer1"]),
            ):
                with self.subTest(crate=crate, expected=expected, actual=actual):
                    code, record = self.run_comparison(crate, actual, expected)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(record, SENTINEL)


if __name__ == "__main__":
    unittest.main()
