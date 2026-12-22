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

    def test_non_ascii_checkout_directory_from_subdirectory(self):
        with tempfile.TemporaryDirectory(prefix="Проект-") as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            sources = root / "packages/Demo/Sources"
            sources.mkdir(parents=True)
            (sources / "Demo.swift").write_bytes(b"let a = 1\nlet b = 2\n")
            (root / "tools").mkdir()
            (root / "tools/lint-swift-size.baseline.json").write_text(
                json.dumps({"total": 2, "units": {"packages/Demo:sources": 2}}), encoding="utf-8")
            env = dict(os.environ, PYTHONUTF8="0", PYTHONCOERCECLOCALE="0", LC_ALL="C")
            result = subprocess.run([sys.executable, "-B", str(TOOL), "--ci", "--json"],
                                    cwd=sources, env=env, capture_output=True, text=True, check=True)
            report = json.loads(result.stdout)
            self.assertEqual(report["total"], 2)
            self.assertEqual(report["units"], {"packages/Demo:sources": 2})
            self.assertEqual(report["grown"], [])
            self.assertEqual(report["new"], [])


if __name__ == "__main__":
    unittest.main()
