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

    def test_locked_folder_only_shrinks_even_when_its_unit_is_allowed(self):
        with tempfile.TemporaryDirectory() as directory:
            root, folder = Path(directory), "tools/portable-client/Hosts/ClientApp"
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            source, neighbour = root / folder / "Screen.swift", root / (folder + "Tests") / "ScreenTests.swift"
            for path, lines in ((source, 3), (neighbour, 1)):
                path.parent.mkdir(parents=True)
                path.write_bytes(b"let a = 1\n" * lines)
            allowed = {name: "Test" for name in ("tools/portable-client", folder)}
            (root / "tools/lint-swift-size.allow.json").write_text(json.dumps(allowed))
            baseline = root / "tools/lint-swift-size.baseline.json"
            baseline.write_text(json.dumps({"locked": {folder: 3}}))

            def run(*options):
                return subprocess.run([sys.executable, "-B", str(TOOL), *options], cwd=root, capture_output=True, text=True)

            def write(path, lines):
                path.write_bytes(b"let a = 1\n" * lines)

            def ceiling():
                return json.loads(baseline.read_text())["locked"]

            self.assertEqual(run("--update-baseline").returncode, 0)
            self.assertEqual(ceiling(), {folder: 3})
            self.assertEqual(run("--ci").returncode, 0)
            write(source, 4)
            write(neighbour, 0)
            result = run("--ci")
            self.assertEqual(result.returncode, 1)
            self.assertIn(f"{folder} has 4 lines, its ceiling is 3", result.stderr)
            self.assertIn("link the package and use its code, or move the shared logic into a package", result.stderr)
            self.assertNotIn("the total grew", result.stderr)
            run("--update-baseline")
            self.assertEqual(ceiling(), {folder: 3})
            write(source, 2)
            run("--update-baseline")
            self.assertEqual(ceiling(), {folder: 2})
            write(neighbour, 9)
            self.assertNotIn("Hosts", run("--ci").stderr)
            write(neighbour, 0)
            self.assertEqual(run("--ci").returncode, 0)
            moved = root / "tools/portable-client/Hosts/ClientScreens/Screen.swift"
            moved.parent.mkdir()
            source.rename(moved)
            run("--update-baseline")
            result = run("--ci")
            self.assertEqual(result.returncode, 1)
            self.assertIn("tools/portable-client/Hosts/ClientScreens is new", result.stderr)
            moved.rename(source)
            baseline.write_text(json.dumps({**json.loads(baseline.read_text()), "locked": {folder: 2}}))
            self.assertEqual(run("--ci").returncode, 0)
            unlocked = json.loads(baseline.read_text())
            del unlocked["locked"]
            baseline.write_text(json.dumps(unlocked))
            self.assertEqual(run("--ci").returncode, 1)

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
