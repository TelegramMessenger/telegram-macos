import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parents[1] / "lint-loom-check"
SCREEN = "packages/Demo/Sources/Demo/Loom/demo.loom"
LOOP = "This for loop builds every row at once and its collection has no compile-time bound"
SEARCH = "count goes through the whole list rows again for every item of the loop at {}:5. Work it out once"


class LoomCheckTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="lint loom ")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.env = dict(os.environ)
        if os.name == "nt":
            self.env["PATH"] = str(Path(os.environ["SystemRoot"]) / "System32") + os.pathsep + self.env["PATH"]
        subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)
        self.write(SCREEN, 'Text("a")\n')
        self.write("packages/Loom/rust/compiler/src/codegen/growing_lists.rs", "")
        self.write("tools/loom/loom", '#!/bin/sh\ncat "$(dirname "$0")/report.json"\n').chmod(0o755)

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8", newline="\n")
        return path

    def lint(self, *issues, options=("--ci",)):
        rows = [{"file": str(self.root / SCREEN), "line": line, "column": 3, "severity": severity, "message": message} for line, severity, message in issues]
        self.write("tools/loom/report.json", json.dumps({"ok": True, "issues": rows}))
        result = subprocess.run([sys.executable, "-B", TOOL, "--root", self.root, *options], capture_output=True, encoding="utf-8", env=self.env)
        self.assertEqual(result.stderr, "")
        return result.returncode, result.stdout

    def test_only_what_is_recorded_passes_and_the_record_only_shrinks(self):
        self.assertIn("is missing", self.lint((4, "warning", LOOP))[1])
        two = [(4, "warning", LOOP), (9, "warning", LOOP)]
        self.assertEqual(self.lint(*two, options=["--update-baseline"])[0], 0)
        self.assertEqual(self.lint((40, "warning", LOOP), (90, "warning", LOOP))[0], 0)
        code, text = self.lint(*two, (12, "warning", SEARCH.format(12)))
        self.assertEqual(code, 1)
        self.assertIn(f"{SCREEN}:12:3 count goes through", text)
        self.assertNotIn(f"{SCREEN}:4:3", text)
        self.assertIn("1 recorded finding gone", self.lint(two[0])[1])
        self.assertEqual(self.lint(two[0], options=["--update-baseline"])[0], 0)
        self.assertEqual(self.lint(*two, options=["--update-baseline"])[0], 1)
        self.assertEqual(self.lint(two[0])[0], 0)

    def test_an_error_always_fails(self):
        self.lint(options=["--update-baseline"])
        self.assertEqual(self.lint()[0], 0)
        code, text = self.lint((2, "error", "unknown name x"))
        self.assertEqual(code, 1)
        self.assertIn(f"{SCREEN}:2:3 unknown name x", text)

    def test_a_check_that_gives_no_report_fails(self):
        self.write("tools/loom/loom", "#!/bin/sh\necho broken >&2\nexit 1\n")
        result = subprocess.run([sys.executable, "-B", TOOL, "--root", self.root, "--ci"], capture_output=True, encoding="utf-8", env=self.env)
        self.assertEqual(result.returncode, 1)
        self.assertIn("broken", result.stdout)

    def test_failed_report_with_empty_issues_is_rejected(self):
        self.write("tools/loom/report.json", json.dumps({"ok": False, "error": "failed", "issues": []}))
        result = subprocess.run([sys.executable, "-B", TOOL, "--root", self.root, "--ci"], capture_output=True, encoding="utf-8", env=self.env)
        self.assertEqual(result.returncode, 1)
        self.assertIn("failed", result.stdout)

    def test_duplicate_warning_never_overwrites_error(self):
        self.lint(options=["--update-baseline"])
        code, text = self.lint((2, "error", "unknown name x"), (2, "warning", "unknown name x"))
        self.assertEqual(code, 1)
        self.assertIn("1 error", text)

    def test_relative_issue_path_is_resolved_against_root(self):
        self.lint(options=["--update-baseline"])
        sub = self.root / "sub"
        sub.mkdir()
        self.write("tools/loom/report.json", json.dumps({
            "ok": True,
            "issues": [{"file": SCREEN, "line": 2, "column": 1, "severity": "error", "message": "boom"}],
        }))
        result = subprocess.run([sys.executable, "-B", TOOL, "--root", self.root, "--ci"], cwd=sub, capture_output=True, encoding="utf-8", env=self.env)
        self.assertEqual(result.returncode, 1)
        self.assertIn(f"{SCREEN}:2:1 boom", result.stdout)
        self.assertNotIn(f"sub/{SCREEN}", result.stdout)


if __name__ == "__main__":
    unittest.main()
