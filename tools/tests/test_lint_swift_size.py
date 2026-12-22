import contextlib
import importlib.machinery
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True

loader = importlib.machinery.SourceFileLoader("lint_swift_size", str(TOOLS / "lint-swift-size"))
spec = importlib.util.spec_from_loader("lint_swift_size", loader)
lint = importlib.util.module_from_spec(spec)
loader.exec_module(lint)


class LintSwiftSizeTests(unittest.TestCase):
    def setUp(self):
        self.original_cwd = os.getcwd()
        self.directory = tempfile.TemporaryDirectory()
        self.root = self.directory.name
        subprocess.run(["git", "init", "-q", self.root], check=True)
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.com")
        os.chdir(self.root)
        self.write("packages/Feature/Sources/Feature/Example.swift", "let a = 1\nlet b = 2\n")
        self.git("add", ".")
        self.git("commit", "-q", "-m", "base")

    def tearDown(self):
        os.chdir(self.original_cwd)
        self.directory.cleanup()

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.root, capture_output=True, text=True, check=True)

    def write(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as handle:
            handle.write(text)

    def set_quote_path(self, enabled):
        self.git("config", "core.quotePath", "true" if enabled else "false")

    def test_measure_non_ascii_and_spaced_paths(self):
        self.write("packages/Feature/Sources/Feature/Пример.swift", "let a = 1\nlet b = 2\nlet c = 3\n")
        self.write("packages/Feature/Sources/Feature/with space.swift", "let x = 1\nlet y = 2\n")
        self.write("packages/Feature/Sources/Feature/extra file.swift", "let z = 1\n")
        self.git("add", "packages/Feature/Sources/Feature/Пример.swift", "packages/Feature/Sources/Feature/with space.swift")
        self.git("commit", "-q", "-m", "unicode")
        for quote_path in (True, False):
            with self.subTest(quotePath=quote_path):
                self.set_quote_path(quote_path)
                self.assertEqual(lint.measure(), {"packages/Feature:sources": 8})
                self.assertEqual(lint.measure("HEAD"), {"packages/Feature:sources": 7})

    def test_ci_json_detects_growth_with_non_ascii_name(self):
        self.write("tools/lint-swift-size.baseline.json", json.dumps({"total": 2, "units": {"packages/Feature:sources": 2}}))
        self.write("packages/Feature/Sources/Feature/Пример.swift", "let a = 1\nlet b = 2\nlet c = 3\n")
        for quote_path in (True, False):
            with self.subTest(quotePath=quote_path):
                self.set_quote_path(quote_path)
                output = io.StringIO()
                errors = io.StringIO()
                with contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors), patch.object(sys, "argv", ["lint-swift-size", "--ci", "--json"]):
                    code = lint.main()
                self.assertEqual(code, 1)
                report = json.loads(output.getvalue())
                self.assertEqual(report["total"], 5)
                self.assertEqual(report["grown"], [["packages/Feature:sources", 2, 5]])
                self.assertEqual(report["new"], [])


if __name__ == "__main__":
    unittest.main()
