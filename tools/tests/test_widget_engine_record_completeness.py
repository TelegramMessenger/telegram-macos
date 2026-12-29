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
RECORDS = b"0|00\n" * 180 + b"".join(f"{kind}|\n".encode() * 10 for kind in range(1, 24))


class WidgetEngineRecordingTests(unittest.TestCase):
    def run_command(self, replies, record=True):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            script = root / "rust/widget-engine-messages/compare.py"
            golden = script.parent / "tests/swift.txt"
            golden.parent.mkdir(parents=True)
            golden.write_bytes(SENTINEL)
            shutil.copyfile(ROOT / "rust/widget-engine-messages/compare.py", script)
            platform = root / "packages/PlatformServices/Sources/PlatformServices"
            engine = root / "packages/TelegramXPC/Sources/WidgetEngineContract"
            platform.mkdir(parents=True)
            engine.mkdir(parents=True)
            (platform / "IsolatedService.swift").write_text("public enum IsolatedFailureCode:\n}\n")
            (platform / "IsolatedPayload.swift").write_text("")
            for name in ("WidgetEngineLimits", "WidgetEngineConfiguration", "WidgetEngineInput", "WidgetEngineMessages", "WidgetEngineWire", "WidgetWireValue"):
                (engine / (name + ".swift")).write_text("    public static func encode(doubles: Int)\npackage enum WidgetEngineMessage<T> {}" if name == "WidgetEngineMessages" else "")
            calls = []

            def run(args, **kwargs):
                calls.append(args[0])
                return subprocess.CompletedProcess(args, 0)

            argv = [str(script)] + (["--record"] if record else [])
            with patch.object(sys, "argv", argv), patch.object(subprocess, "run", side_effect=run), patch.object(subprocess, "check_output", return_value=replies), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                try:
                    runpy.run_path(str(script), run_name="__main__")
                    code = 0
                except SystemExit as error:
                    code = error.code
            return code, golden.read_bytes(), calls

    def test_record_complete_answers_and_crlf(self):
        for replies in (RECORDS, RECORDS.replace(b"\n", b"\r\n")):
            code, fixture, calls = self.run_command(replies)
            self.assertEqual(code, 0)
            self.assertEqual(fixture, replies)
            self.assertEqual(calls, ["swiftc", "cargo"])

    def test_damaged_records_do_not_replace_previous_fixture(self):
        cases = {
            "empty": b"", "short": RECORDS[:-4], "long": RECORDS + b"0|00\n",
            "unterminated": RECORDS[:-1], "odd-hex": RECORDS.replace(b"0|00\n", b"0|0\n", 1),
            "not-hex": RECORDS.replace(b"0|00\n", b"0|xx\n", 1),
            "wrong-kind": RECORDS.replace(b"0|00\n", b"1|00\n", 1),
            "unknown-kind": RECORDS.replace(b"0|00\n", b"24|00\n", 1),
        }
        for name,replies in cases.items():
            for record in (False, True):
                with self.subTest(name=name, record=record):
                    code, fixture, calls = self.run_command(replies, record)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(fixture, SENTINEL)
                    self.assertEqual(calls, ["swiftc"])


if __name__ == "__main__":
    unittest.main()
