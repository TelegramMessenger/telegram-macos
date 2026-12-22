import json
import os
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parents[1] / "lint-swift-size"
measure = runpy.run_path(str(TOOL))["measure"]


class LintSwiftSizeTests(unittest.TestCase):
    def test_redirected_report_keeps_non_ascii_unit_in_baseline(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "tools").mkdir()
            sources = root / "packages" / "\u732b" / "Sources"
            sources.mkdir(parents=True)
            (sources / "Demo.swift").write_bytes(b"let a = 1\n")
            for encoding in ("cp1252:strict", "cp1251:surrogateescape", "utf-8:strict"):
                with self.subTest(encoding=encoding):
                    result = subprocess.run([sys.executable, "-B", str(TOOL), "--update-baseline"],
                                            cwd=root, env=dict(os.environ, PYTHONIOENCODING=encoding),
                                            capture_output=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    expected = "packages/\u732b:sources".encode(encoding.split(":")[0], "backslashreplace")
                    self.assertIn(expected, result.stdout)
                    baseline = json.loads((root / "tools/lint-swift-size.baseline.json").read_text())
                    self.assertEqual(baseline["units"], {"packages/\u732b:sources": 1})

    def test_json_stays_parseable_when_updating_baseline(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "tools").mkdir()
            (root / "Demo.swift").write_bytes(b"let a = 1\n")
            result = subprocess.run([sys.executable, "-B", str(TOOL), "--json", "--update-baseline"],
                                    cwd=root, capture_output=True, text=True, check=True)
            report = json.loads(result.stdout)
            baseline = json.loads((root / "tools/lint-swift-size.baseline.json").read_text())
            self.assertEqual(report["total"], 1)
            self.assertEqual(report["units"], baseline["units"])

    def test_quoted_paths_in_tree_and_worktree(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(directory.name)
        subprocess.run(["git", "init", "-q"], check=True)
        sources = Path("packages/Demo/Sources")
        sources.mkdir(parents=True)
        (sources / "Пример.swift").write_bytes(b"let a = 1\nlet b = 2\n")
        subprocess.run(["git", "add", "packages"], check=True)
        tree = subprocess.check_output(["git", "write-tree"], text=True).strip()
        (sources / "café.swift").write_bytes(b"let c = 3\n")
        for setting in ("true", "false"):
            with self.subTest(quotePath=setting):
                subprocess.run(["git", "config", "core.quotePath", setting], check=True)
                self.assertEqual(measure(tree), {"packages/Demo:sources": 2})
                self.assertEqual(measure(), {"packages/Demo:sources": 3})

    def test_json_from_subdirectory_of_non_ascii_checkout(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name) / "Проект"
        nested = root / "sub"
        nested.mkdir(parents=True)
        subprocess.run(["git", "init", "-q"], cwd=root, check=True)
        (root / "Demo.swift").write_bytes(b"let a = 1\nlet b = 2\n")
        env = os.environ.copy()
        env["PYTHONUTF8"] = "0"
        env["PYTHONCOERCECLOCALE"] = "0"
        env["LC_ALL"] = "C"
        env["LANG"] = "C"
        result = subprocess.run([sys.executable, "-B", str(TOOL), "--json"],
                                cwd=nested, capture_output=True, text=True, env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        report = json.loads(result.stdout)
        self.assertEqual(report["total"], 2)
        self.assertEqual(report["units"], {"Demo.swift": 2})


if __name__ == "__main__":
    unittest.main()
