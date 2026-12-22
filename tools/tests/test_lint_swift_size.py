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
    def test_non_ascii_checkout_root(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "Проект"
            sources = root / "packages/Demo/Sources"
            sources.mkdir(parents=True)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (sources / "Demo.swift").write_bytes(b"let a = 1\n")
            result = subprocess.run(
                [sys.executable, "-X", "utf8=0", TOOL, "--json"],
                cwd=sources, env=dict(os.environ, LC_ALL="C", PYTHONCOERCECLOCALE="0"),
                capture_output=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout)["units"], {"packages/Demo:sources": 1})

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


if __name__ == "__main__":
    unittest.main()
