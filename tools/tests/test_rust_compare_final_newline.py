import contextlib
import io
import json
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CRATES = ("canvas-editing", "news-anchors", "news-rail", "sticker-outline")
SENTINEL = b"last verified answers\n"


class FinalNewlineTests(unittest.TestCase):
    def run_command(self, name, fault, arguments=None):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            script = root / "rust" / name / "compare.py"
            golden = script.parent / "tests/swift.txt"
            golden.parent.mkdir(parents=True)
            golden.write_bytes(SENTINEL)
            shutil.copyfile(ROOT / "rust" / name / "compare.py", script)
            module = runpy.run_path(str(script))
            main = module["main"]
            if name != "sticker-outline":
                main.__globals__["swift_program"] = lambda _: Path("swift-answers")
            calls = []

            def run(args, **kwargs):
                calls.append(args)
                if args[0] == "swiftc" or args[:2] == ["cargo", "build"]:
                    return subprocess.CompletedProcess(args, 0)
                if args[:2] == ["cargo", "metadata"]:
                    return subprocess.CompletedProcess(args, 0, json.dumps({"target_directory": str(root / "target")}))
                side = "swift" if Path(args[0]).name == "swift-answers" else "rust"
                n = len(kwargs["input"].splitlines())
                output = "answer\n" * n
                if fault in (side + "-tail", "both-tail"):
                    output += "partial reply without newline"
                if fault == side + "-missing":
                    output = output[:-1]
                return subprocess.CompletedProcess(args, 0, output)

            if name == "sticker-outline":
                argv = [str(script), str(root / "output"), "--count", "2"]
                if arguments is not None:
                    argv = [str(script), str(root / "output"), *arguments]
            else:
                argv = [str(script), "2", "--record", "2"]
                if arguments is not None:
                    argv = [str(script), *arguments]
            with patch.object(sys, "argv", argv), patch.object(subprocess, "run", side_effect=run), patch.object(subprocess, "check_output", return_value=""), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                try:
                    code = main()
                except SystemExit as exc:
                    code = exc.code
            return code, golden.read_bytes(), calls

    def test_complete_replies(self):
        for name in CRATES:
            with self.subTest(crate=name):
                code, fixture, calls = self.run_command(name, "")
                self.assertEqual(code, 0)
                self.assertTrue(calls)
                if name != "sticker-outline":
                    self.assertNotEqual(fixture, SENTINEL)

    def test_malformed_final_line(self):
        for name in CRATES:
            for fault in ("swift-tail", "rust-tail", "both-tail", "swift-missing", "rust-missing"):
                with self.subTest(crate=name, fault=fault):
                    code, fixture, _ = self.run_command(name, fault)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(fixture, SENTINEL)

    def test_invalid_counts_do_not_build(self):
        for name in CRATES:
            invalid = (["--count", "0"], ["--count", "-1"]) if name == "sticker-outline" else (["0", "--record", "1"], ["-1"], ["2", "--record", "-1"])
            for arguments in invalid:
                with self.subTest(crate=name, args=arguments):
                    code, fixture, calls = self.run_command(name, "", arguments)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(fixture, SENTINEL)
                    self.assertFalse(calls)


if __name__ == "__main__":
    unittest.main()
