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


class StreamBatchTests(unittest.TestCase):
    def run_command(self, name, fault, *, count=2, scalar_count=2, bench=False):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            script = root / "rust" / name / "compare.py"
            golden = script.parent / "tests/swift.txt"
            golden.parent.mkdir(parents=True)
            golden.write_bytes(SENTINEL)
            shutil.copyfile(ROOT / "rust" / name / "compare.py", script)
            if name == "script-arguments":
                lib = script.parent / "src/lib.rs"
                lib.parent.mkdir()
                shutil.copyfile(ROOT / "rust" / name / "src/lib.rs", lib)
            main = runpy.run_path(str(script))["main"]
            env = main.__globals__
            env["swift_source"] = lambda: ""
            if name == "story-reveal":
                env["made"] = lambda n, seed: iter(["00;t;x\n"] * n)
            else:
                case = ("1:0", "t61", "")
                env["made"] = lambda n, seed: iter([case] * n)
                env["every_scalar"] = lambda: iter([case] * scalar_count)
            calls = []
            replies = []

            def run(args, **kwargs):
                if args[0] in ("swiftc", "cargo"):
                    calls.append("build")
                    return subprocess.CompletedProcess(args, 0)
                side = "swift" if Path(args[0]).name.startswith("swift-") else "rust"
                n = len(kwargs["input"].splitlines())
                replies.append((side, n))
                calls.append(side)
                index = sum(1 for s, _ in replies if s == side)
                prefix = "first" if index == 1 else "later"
                if bench:
                    row = "1.5\n"
                elif name == "story-reveal":
                    row = "first;second;\n"
                else:
                    row = "yes| P0,1\n"
                output = row * n
                if fault in (f"{prefix}-both-short", f"{prefix}-{side}-short"):
                    output = row * max(0, n-1)
                elif fault in (f"{prefix}-both-extra", f"{prefix}-{side}-extra"):
                    output += row
                elif fault in (f"{prefix}-both-unterminated", f"{prefix}-{side}-unterminated"):
                    output = output[:-1]
                elif fault == f"{prefix}-both-event-short":
                    output = "first;\n" * n
                elif fault == f"{prefix}-both-event-empty":
                    output = "first;;\n" * n
                elif fault == f"{prefix}-both-malformed":
                    output = "garbage\n" * n
                elif fault == f"{prefix}-{side}-mismatch":
                    output = ("different;second;\n" if name == "story-reveal" else "no| P0,1\n") * n
                return subprocess.CompletedProcess(args, 0, output)

            argv = [str(script), "--cases", str(count), "--record"]
            if bench:
                argv.append("--bench")
            stdout = io.StringIO()
            with patch.object(sys, "argv", argv), patch.object(subprocess, "run", side_effect=run), contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(io.StringIO()):
                try:
                    main()
                    code = 0
                except SystemExit as error:
                    code = error.code
                except (IndexError, ValueError) as error:
                    code = type(error).__name__
            return code, golden.read_bytes(), calls, replies, stdout.getvalue()

    def test_complete_replies(self):
        for name in ("story-reveal", "script-arguments"):
            with self.subTest(name=name):
                code, fixture, _, _, _ = self.run_command(name, "")
                self.assertEqual(code, 0)
                self.assertNotEqual(fixture, SENTINEL)

    def test_both_engines_must_answer_every_case(self):
        for name in ("story-reveal", "script-arguments"):
            for fault in ("first-both-short", "first-both-extra", "first-both-unterminated", "first-swift-short", "first-rust-extra"):
                with self.subTest(name=name, fault=fault):
                    code, fixture, _, _, _ = self.run_command(name, fault)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(fixture, SENTINEL)
        for fault in ("first-both-event-short", "first-both-event-empty"):
            with self.subTest(fault=fault):
                code, fixture, _, _, _ = self.run_command("story-reveal", fault)
                self.assertNotEqual(code, 0)
                self.assertEqual(fixture, SENTINEL)
        code, fixture, _, _, _ = self.run_command("script-arguments", "first-both-malformed")
        self.assertNotEqual(code, 0)
        self.assertEqual(fixture, SENTINEL)

    def test_later_failure_preserves_record(self):
        for name, count in (("story-reveal", 20001), ("script-arguments", 2)):
            for fault in ("later-both-short", "later-rust-mismatch"):
                with self.subTest(name=name, fault=fault):
                    code, fixture, _, _, _ = self.run_command(name, fault, count=count)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(fixture, SENTINEL)

    def test_nonpositive_comparison_counts(self):
        for name in ("story-reveal", "script-arguments"):
            for count in (0,-1):
                with self.subTest(name=name, count=count):
                    code, fixture, calls, _, _ = self.run_command(name, "", count=count)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(fixture, SENTINEL)
                    self.assertEqual(calls, [])

    def test_scalar_batching_preserves_generated_count(self):
        code, fixture, _, replies, output = self.run_command("script-arguments", "", scalar_count=100001)
        self.assertEqual(code, 0)
        self.assertEqual(replies, [("swift", 2), ("rust", 2), ("swift", 100000), ("rust", 100000), ("swift", 1), ("rust", 1)])
        self.assertIn("every scalar: 100001 calls, 100001 accepted", output)
        self.assertEqual(fixture, b"1:0\tt61\t\tyes| P0,1\n" * 2)

    def test_script_benchmark_requires_complete_replies(self):
        for fault in ("first-both-short", "first-rust-extra", "first-swift-unterminated"):
            with self.subTest(fault=fault):
                code, fixture, _, _, _ = self.run_command("script-arguments", fault, bench=True)
                self.assertNotEqual(code, 0)
                self.assertEqual(fixture, SENTINEL)


if __name__ == "__main__":
    unittest.main()
