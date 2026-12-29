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
SENTINEL = b"last verified answers\n"


class QuietOutput(io.StringIO):
    def reconfigure(self, **kwargs):
        pass


class RecordingRepliesTests(unittest.TestCase):
    def run_media(self, fault, extra=()):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            script = root / "rust/media-wire/compare.py"
            script.parent.mkdir(parents=True)
            shutil.copyfile(ROOT / "rust/media-wire/compare.py", script)
            record = root / "recorded.txt"
            record.write_bytes(SENTINEL)
            main = runpy.run_path(str(script))["main"]
            env = main.__globals__
            env["swift_source"] = lambda: ""
            env["requests"] = lambda seed, count: iter([(1, b"a"), (2, b"b")])
            env["large"] = lambda: iter(())
            env["values"] = lambda seed, count: iter(["first", "second"])
            phases = ["read-swift", "read-rust", "write-swift", "write-rust", "record"]
            calls = []

            def run(args, **kwargs):
                if args[0] in ("swiftc", "cargo"):
                    calls.append("build")
                    return subprocess.CompletedProcess(args, 0)
                if len(args) > 1 and args[1] in ("bench", "rewrite"):
                    phase = "benchmark"
                    output = b"1.25\n"
                else:
                    phase = phases.pop(0)
                    output = b"warmUp\nclose\n"
                calls.append(phase)
                if fault == phase + "-short":
                    output = output.split(b"\n", 1)[0] + b"\n"
                elif fault == phase + "-extra":
                    output += b"extra\n"
                elif fault == phase + "-unterminated":
                    output = output[:-1]
                elif fault == phase + "-bare-cr":
                    output = output.replace(b"\n", b"\r", 1)
                elif fault == phase + "-blank":
                    output = b"\nclose\n"
                elif fault == "swift-crlf" and phase in ("read-swift", "write-swift", "record"):
                    output = output.replace(b"\n", b"\r\n")
                elif fault == phase + "-mismatch":
                    output = b"different\nclose\n"
                return subprocess.CompletedProcess(args, 0, output)

            argv = [str(script), "--cases", "2", "--seeds", "1", "--record", str(record), *extra]
            with patch.object(sys, "argv", argv), patch.object(subprocess, "run", side_effect=run), contextlib.redirect_stdout(QuietOutput()), contextlib.redirect_stderr(io.StringIO()):
                try:
                    main()
                    code = 0
                except SystemExit as error:
                    code = error.code
            return code, record.read_bytes(), calls

    def run_news(self, fault):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            script = root / "rust/news-motion/compare.py"
            record = script.parent / "tests/swift.txt"
            record.parent.mkdir(parents=True)
            record.write_bytes(SENTINEL)
            shutil.copyfile(ROOT / "rust/news-motion/compare.py", script)
            main = runpy.run_path(str(script))["main"]
            main.__globals__["inputs"] = lambda: iter(["one", "two", "three"])
            main.__globals__["sources"] = lambda: ""
            calls = []

            def run(cmd, **kwargs):
                return subprocess.CompletedProcess(cmd, 0)

            def answers(cmd, **kwargs):
                side = "rust" if cmd[0] == "cargo" else "swift"
                calls.append(side)
                output = "a\nb\norder c\n" if side == "swift" else "a\nb\nc\n"
                if fault == side + "-unterminated":
                    output = output[:-1]
                elif fault == side + "-short":
                    output = output.split("\n", 1)[0] + "\n"
                elif fault == side + "-extra":
                    output += "extra\n"
                elif fault == side + "-bare-cr":
                    output = output[:-1] + "\r"
                elif fault == side + "-blank":
                    output = output[1:]
                elif fault == "swift-crlf" and side == "swift":
                    output = output.replace("\n", "\r\n")
                return output.encode()

            with patch.object(sys, "argv", [str(script), "--record"]), patch.object(subprocess, "run", side_effect=run), patch.object(subprocess, "check_output", side_effect=answers), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                try:
                    main()
                    code = 0
                except SystemExit as error:
                    code = error.code
                except IndexError:
                    code = "index-error"
            return code, record.read_bytes(), calls

    def test_complete_replies_and_independent_oracle(self):
        code, fixture, _ = self.run_media("")
        self.assertEqual(code, 0)
        self.assertEqual(fixture, b"1|61|warmUp\n2|62|close\n")
        code, fixture, _ = self.run_media("swift-crlf")
        self.assertEqual(code, 0)
        self.assertEqual(fixture, b"1|61|warmUp\n2|62|close\n")
        code, fixture, _ = self.run_media("read-rust-mismatch")
        self.assertEqual(code, 1)
        self.assertEqual(fixture, b"1|61|warmUp\n2|62|close\n")
        for fault in ("", "swift-crlf"):
            code, fixture, _ = self.run_news(fault)
            self.assertEqual(code, 0)
            self.assertEqual(fixture, b"one => a\ntwo => b\nthree order => c\n")

    def test_media_incomplete_frames_keep_existing_record(self):
        for phase in ("read-swift", "read-rust", "write-swift", "write-rust", "record"):
            for kind in ("short", "extra", "unterminated", "bare-cr", "blank"):
                with self.subTest(phase=phase, kind=kind):
                    code, fixture, _ = self.run_media(phase + "-" + kind)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(fixture, SENTINEL)
        for kind in ("extra", "unterminated"):
            with self.subTest(benchmark=kind):
                code, fixture, _ = self.run_media("benchmark-" + kind, ("--bench",))
                self.assertNotEqual(code, 0)
                self.assertEqual(fixture, SENTINEL)

    def test_media_count_refused_before_build(self):
        for count in ("0", "-1"):
            with self.subTest(count=count):
                code, fixture, calls = self.run_media("", ("--cases", count))
                self.assertNotEqual(code, 0)
                self.assertEqual(fixture, SENTINEL)
                self.assertEqual(calls, [])

    def test_news_checks_each_stream_before_transforming(self):
        for side in ("swift", "rust"):
            for kind in ("short", "extra", "unterminated", "bare-cr", "blank"):
                with self.subTest(side=side, kind=kind):
                    code, fixture, calls = self.run_news(side + "-" + kind)
                    self.assertNotEqual(code, 0)
                    self.assertNotEqual(code, "index-error")
                    self.assertEqual(fixture, SENTINEL)
                    if side == "swift":
                        self.assertEqual(calls, ["swift"])


if __name__ == "__main__":
    unittest.main()
