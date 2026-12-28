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

    def test_failed_revision_blob_read_is_not_counted_as_empty(self):
        from unittest.mock import patch

        listing = subprocess.CompletedProcess([], 0, stdout=b"100644 blob 0\tpackages/P/A.swift\0")
        with patch.object(subprocess, "run", side_effect=[
            listing,
            subprocess.CalledProcessError(128, ["git", "show"]),
        ]):
            with self.assertRaises(SystemExit) as ctx:
                measure("HEAD")
        self.assertEqual(ctx.exception.code, 1)

    def test_revision_skips_swift_symlinks_like_worktree(self):
        from unittest.mock import patch

        tree_listing = subprocess.CompletedProcess([], 0, stdout=b"120000 blob 0\tpackages/P/A.swift\0")
        worktree_listing = subprocess.CompletedProcess([], 0, stdout=b"packages/P/A.swift\0")
        with patch.object(subprocess, "run", side_effect=[tree_listing, worktree_listing]), \
                patch("os.path.isfile", return_value=True), \
                patch("os.path.islink", return_value=True):
            self.assertEqual(measure("HEAD"), {})
            self.assertEqual(measure(), {})


if __name__ == "__main__":
    unittest.main()
