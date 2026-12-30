import contextlib
import io
import os
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[2] / "rust/models/usd_compare.py"


class USDRecordingTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.record = self.root / "answers.txt"
        self.app = self.root / "Swift app"
        self.loom = self.root / "Loom"
        for module in ("LoomPortableSIMD", "LoomSIMD", "LoomWireBytes", "LoomModelPayload"):
            self.source(self.loom / "Sources" / module / "Source.swift")
        self.reader = self.app / "packages/ModelPreviewUI/Sources/ModelPreviewReaders/USDReader.swift"
        self.inflate = self.app / "packages/BoundedInflate/Sources/BoundedInflate/BoundedInflate.swift"
        self.source(self.reader)
        self.source(self.inflate)

    def source(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("import Foundation\n", encoding="utf-8")

    def compare(self, modes, unsupported=False):
        self.builds = []

        def run(command, **kwargs):
            if "input" not in kwargs:
                self.builds.extend(command)
                return subprocess.CompletedProcess(command, 0)
            answer = "!unsupportedFormat" if unsupported and Path(command[0]).stem == "usd_compare" else "YQ=="
            return subprocess.CompletedProcess(command, 0, (answer + "\n") * len(kwargs["input"].splitlines()), "")

        argv = [str(SCRIPT), str(self.root / "out"), "--loom", str(self.loom), "--swift-app", str(self.app),
                "--modes", modes, "--random", "0", "--scenes", "0", "--skeletons", "0", "--compositions", "0",
                "--thin", "10000000", "--record", str(self.record)]
        error = io.StringIO()
        with (
            patch.object(sys, "argv", argv),
            patch.object(sys, "path", sys.path.copy()),
            patch.dict(os.environ),
            patch.object(subprocess, "run", side_effect=run),
            contextlib.redirect_stdout(io.StringIO()),
            contextlib.redirect_stderr(error),
        ):
            try:
                runpy.run_path(str(SCRIPT), run_name="__main__")
            except SystemExit as exc:
                return exc.code, error.getvalue()
        return 0, error.getvalue()

    def test_refuses_to_replace_other_platforms_answers(self):
        original = b"usda\t0\t61\t\t!emptyModel\nusdc\t0\t62\t\tlinux\twindows\tapple\n"
        self.record.write_bytes(original)
        code, error = self.compare("payload")
        self.assertNotEqual(code, 0)
        self.assertIn("multiple platforms", error)
        self.assertEqual(self.record.read_bytes(), original)

    def test_refuses_an_empty_recording(self):
        original = b"usda\t0\t61\t\t!emptyModel\n"
        for mode in ("layer", "payload"):
            with self.subTest(mode=mode):
                self.record.write_bytes(original)
                code, error = self.compare(mode, unsupported=True)
                self.assertNotEqual(code, 0)
                self.assertIn("no payload answers", error)
                self.assertEqual(self.record.read_bytes(), original)

    def test_records_a_separate_file_using_the_swift_checkout(self):
        code, error = self.compare("payload")
        self.assertEqual(code, 0, error)
        self.assertIn(self.reader, self.builds)
        self.assertIn(self.inflate, self.builds)
        lines = self.record.read_text(encoding="utf-8").splitlines()
        self.assertTrue(lines)
        for line in lines:
            self.assertEqual(line.split("\t")[4:], ["1:af63dc4c8601ec8c"])

    def test_refuses_a_reference_that_calls_rust(self):
        payload = self.loom / "Sources/LoomModelPayload/Source.swift"
        for path, bridge in ((self.reader, "TelegramRust"), (payload, "CLoomBridge")):
            with self.subTest(bridge=bridge):
                path.write_text(f"import {bridge}\n", encoding="utf-8")
                code, error = self.compare("payload")
                self.assertNotEqual(code, 0)
                self.assertIn(bridge, error)
                self.assertFalse(self.record.exists())
                self.source(path)


if __name__ == "__main__":
    unittest.main()
