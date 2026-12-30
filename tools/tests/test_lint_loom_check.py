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

    def test_interrupted_check_cannot_clear_findings_or_pass_ci(self):
        self.assertEqual(self.lint((4, "warning", LOOP), options=["--update-baseline"])[0], 0)
        baseline = self.root / "tools/lint-loom-check.baseline.json"
        before = baseline.read_bytes()
        failures = ["exit 1", "exit 7"]
        if os.name != "nt":
            failures.append("kill -TERM " + "$" * 2)
        for ending in failures:
            self.write("tools/loom/report.json", json.dumps({"ok": True, "issues": []}))
            self.write("tools/loom/loom", '#!/bin/sh\ncat "$(dirname "$0")/report.json"\necho "failed after report" >&2\n' + ending + "\n")
            for option in ("--ci", "--update-baseline"):
                with self.subTest(ending=ending, option=option):
                    baseline.write_bytes(before)
                    result = subprocess.run([sys.executable, "-B", TOOL, "--root", self.root, option],
                                            capture_output=True, encoding="utf-8", env=self.env)
                    self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                    status = -15 if ending.startswith("kill") else int(ending.split()[-1])
                    self.assertIn(f"check exited with status {status}", result.stdout)
                    self.assertIn("failed after report", result.stdout)
                    self.assertEqual(baseline.read_bytes(), before)
        self.write("tools/loom/report.json", json.dumps({
            "ok": False, "issues": [{"file": SCREEN, "line": 8, "column": 2,
                                     "severity": "error", "message": "unknown name x"}],
        }))
        self.write("tools/loom/loom", '#!/bin/sh\ncat "$(dirname "$0")/report.json"\nexit 1\n')
        result = subprocess.run([sys.executable, "-B", TOOL, "--root", self.root, "--ci"],
                                capture_output=True, encoding="utf-8", env=self.env)
        self.assertEqual(result.returncode, 1)
        self.assertIn(f"{SCREEN}:8:2 unknown name x", result.stdout)
        self.assertEqual(baseline.read_bytes(), before)
        self.write("tools/loom/loom", '#!/bin/sh\ncat "$(dirname "$0")/report.json"\nexit 7\n')
        result = subprocess.run([sys.executable, "-B", TOOL, "--root", self.root, "--update-baseline"],
                                capture_output=True, encoding="utf-8", env=self.env)
        self.assertEqual(result.returncode, 1)
        self.assertIn("check exited with status 7", result.stdout)
        self.assertEqual(baseline.read_bytes(), before)
        self.write("tools/loom/loom", '#!/bin/sh\ncat "$(dirname "$0")/report.json"\n')
        self.assertEqual(self.lint(options=["--update-baseline"])[0], 0)
        self.assertEqual(json.loads(baseline.read_text())["total"], 0)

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

    def test_a_report_of_the_wrong_shape_fails_in_one_line_and_keeps_the_baseline(self):
        self.assertEqual(self.lint((4, "warning", LOOP), options=["--update-baseline"])[0], 0)
        baseline = self.root / "tools/lint-loom-check.baseline.json"
        before = baseline.read_bytes()
        issue = {"file": SCREEN, "line": 2, "column": 1, "severity": "warning", "message": LOOP}
        reports = [[], None, "ok", 7, {"issues": {}}, {"issues": None}, {"issues": ["boom"]}, {"issues": [{**issue, "message": None}]}, {"issues": [{**issue, "line": "2"}, issue]},
                   *({"issues": [{name: value for name, value in issue.items() if name != missing}]} for missing in ("file", "severity", "message"))]
        for report in reports:
            for option in ("--ci", "--update-baseline"):
                with self.subTest(report=report, option=option):
                    self.write("tools/loom/report.json", json.dumps(report))
                    result = subprocess.run([sys.executable, "-B", TOOL, "--root", self.root, option], capture_output=True, encoding="utf-8", env=self.env)
                    self.assertEqual(result.stderr, "")
                    self.assertEqual(result.returncode, 1)
                    self.assertEqual(result.stdout, "error: tools/loom/loom check gave a report of the wrong shape\n")
                    self.assertEqual(baseline.read_bytes(), before)

    def test_a_root_that_is_not_a_folder_fails(self):
        for name in ("absent", "tools/loom/loom"):
            result = subprocess.run([sys.executable, "-B", TOOL, "--root", self.root / name, "--ci"], capture_output=True, encoding="utf-8", env=self.env)
            self.assertEqual((result.returncode, result.stderr), (1, ""))
            self.assertEqual(result.stdout, f"error: {os.path.abspath(self.root / name)} is not a folder\n")


if __name__ == "__main__":
    unittest.main()
