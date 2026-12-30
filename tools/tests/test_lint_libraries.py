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

loader = importlib.machinery.SourceFileLoader("lint_libraries", str(TOOLS / "lint-libraries"))
spec = importlib.util.spec_from_loader("lint_libraries", loader)
lint = importlib.util.module_from_spec(spec)
loader.exec_module(lint)

LIBRARY = "packages/ToyUI/Sources/ToyUI/ToyLoomLibrary.swift"
CI_KEYS = ("CI_MERGE_REQUEST_DIFF_BASE_SHA", "CI_COMMIT_BEFORE_SHA", "CI_DEFAULT_BRANCH",
           "GITHUB_BASE_REF", "GITHUB_EVENT_PATH")


class Repo:
    def __init__(self, test):
        temporary = tempfile.TemporaryDirectory()
        test.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.git("init", "-q")
        (self.root / "tools").mkdir()

    def write(self, relative, text):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text if isinstance(text, str) else json.dumps(text), encoding="utf-8")

    def library(self, lines):
        self.write(LIBRARY, "".join(f"let value{index} = {index}\n" for index in range(lines)))

    def baseline(self, lines):
        self.write(lint.BASELINE, {"files": {LIBRARY: {"lines": lines}}})

    def git(self, *arguments):
        return subprocess.check_output(["git", "-c", "user.name=tmacos", "-c", "user.email=", *arguments],
                                       cwd=self.root, text=True, env=dict(os.environ, TZ="Asia/Dubai"))

    def commit(self, message="fixture"):
        self.git("add", ".")
        self.git("commit", "-qm", message)
        return self.git("rev-parse", "HEAD").strip()

    def event(self, payload):
        path = self.root / "event.json"
        path.write_text(json.dumps(payload), encoding="utf-8")
        return str(path)

    def run(self, *arguments, environment=None):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), patch.dict(os.environ, {**dict.fromkeys(CI_KEYS, ""), **(environment or {})}):
            code = lint.main(["--root", str(self.root), *arguments])
        return code, out.getvalue()


def environment(**values):
    return patch.dict(os.environ, {**dict.fromkeys(CI_KEYS, ""), **values})


class BaseRevisionTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repo(self)
        self.repo.baseline(1)
        self.repo.library(1)
        self.first = self.repo.commit("first")
        self.repo.library(2)
        self.second = self.repo.commit("second")

    def test_an_explicit_base_wins_and_must_exist(self):
        with environment(CI_COMMIT_BEFORE_SHA=self.first, GITHUB_BASE_REF="loom"):
            self.assertEqual(lint.base_revision(self.repo.root, self.second), self.second)
            with self.assertRaises(RuntimeError):
                lint.base_revision(self.repo.root, "missing-revision")

    def test_gitlab_bases_are_used_only_when_they_exist(self):
        with environment(CI_MERGE_REQUEST_DIFF_BASE_SHA=self.first, CI_COMMIT_BEFORE_SHA=self.second):
            self.assertEqual(lint.base_revision(self.repo.root, None), self.first)
        with environment(CI_MERGE_REQUEST_DIFF_BASE_SHA="f" * 40):
            self.assertEqual(lint.base_revision(self.repo.root, None), "HEAD")
        self.repo.git("update-ref", "refs/remotes/origin/main", self.first)
        with environment(CI_COMMIT_BEFORE_SHA="0" * 40):
            self.assertEqual(lint.base_revision(self.repo.root, None), self.first)

    def test_github_events_supply_the_push_and_pull_request_base(self):
        with environment(GITHUB_EVENT_PATH=self.repo.event({"before": self.first, "after": self.second})):
            self.assertEqual(lint.base_revision(self.repo.root, None), self.first)
        with environment(GITHUB_EVENT_PATH=self.repo.event({"pull_request": {"base": {"sha": self.first, "ref": "loom"}}})):
            self.assertEqual(lint.base_revision(self.repo.root, None), self.first)
        with environment(GITHUB_EVENT_PATH=self.repo.event({"before": "0" * 40})):
            self.assertEqual(lint.base_revision(self.repo.root, None), "HEAD")

    def test_an_unreadable_or_foreign_event_file_is_ignored(self):
        path = self.repo.root / "event.json"
        for text in ("not json", json.dumps([])):
            path.write_text(text, encoding="utf-8")
            with environment(GITHUB_EVENT_PATH=str(path)):
                self.assertEqual(lint.base_revision(self.repo.root, None), "HEAD")
        with environment(GITHUB_EVENT_PATH=str(self.repo.root / "missing.json")):
            self.assertEqual(lint.base_revision(self.repo.root, None), "HEAD")

    def test_github_base_ref_uses_the_remote_branch(self):
        self.repo.git("update-ref", "refs/remotes/origin/loom", self.first)
        with environment(GITHUB_BASE_REF="loom"):
            self.assertEqual(lint.base_revision(self.repo.root, None), self.first)

    def test_origin_loom_is_the_fallback_and_head_the_last_resort(self):
        self.repo.git("update-ref", "refs/remotes/origin/loom", self.first)
        with environment():
            self.assertEqual(lint.base_revision(self.repo.root, None), self.first)
        self.repo.git("update-ref", "-d", "refs/remotes/origin/loom")
        with environment():
            self.assertEqual(lint.base_revision(self.repo.root, None), "HEAD")


class BaselineComparisonTests(unittest.TestCase):
    def grown_repo(self):
        repo = Repo(self)
        repo.baseline(1)
        repo.library(1)
        first = repo.commit("first")
        repo.library(2)
        repo.baseline(2)
        repo.commit("second")
        return repo, first

    def test_ci_compares_with_the_github_pull_request_base_instead_of_itself(self):
        repo, first = self.grown_repo()
        event = repo.event({"pull_request": {"base": {"sha": first, "ref": "loom"}}})
        code, output = repo.run("--ci", environment={"GITHUB_EVENT_PATH": event})
        self.assertEqual(code, 1, output)
        self.assertIn(f"{LIBRARY}: 2 lines, ceiling 1", output)

    def test_ci_compares_with_origin_loom_when_no_ci_variables_exist(self):
        repo, first = self.grown_repo()
        repo.git("update-ref", "refs/remotes/origin/loom", first)
        code, output = repo.run("--ci")
        self.assertEqual(code, 1, output)
        self.assertIn(f"{LIBRARY}: 2 lines, ceiling 1", output)
        code, output = repo.run("--ci", "--base", "HEAD")
        self.assertEqual(code, 0, output)

    def test_scan_masks_comments_and_string_literals(self):
        repo = Repo(self)
        repo.write(LIBRARY, 'let note = "args[0].text"\n// getGeneralValue("x")\nlet value = args /* gap */ [0].text\n')
        counts, uses = lint.scan(repo.root)
        self.assertEqual(counts[LIBRARY], {"lines": 3, "args-text": 1})
        self.assertEqual(uses[LIBRARY]["args-text"], [(3, "let value = args /* gap */ [0].text")])


import importlib.machinery
import importlib.util
from unittest.mock import patch


class LintLibrariesRegressionTests(unittest.TestCase):
    def test_directory_at_library_path_preserves_baseline_and_allowlist(self):
        repo = Repo(self)
        repo.library(lint.CAP + 1)
        repo.baseline(lint.CAP + 1)
        repo.write(lint.ALLOWLIST, {"allow": [{"path": LIBRARY, "reason": "Existing library"}]})
        repo.commit()
        baseline = repo.root / lint.BASELINE
        allowlist = repo.root / lint.ALLOWLIST
        original = (baseline.read_bytes(), allowlist.read_bytes())
        path = repo.root / LIBRARY
        path.unlink()
        path.mkdir()
        command = [sys.executable, "-B", str(TOOLS / "lint-libraries"),
                   "--root", str(repo.root), "--base", "HEAD", "--update-baseline"]
        result = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(f"{LIBRARY} is not a regular Swift file", result.stdout)
        self.assertEqual((baseline.read_bytes(), allowlist.read_bytes()), original)

        path.rmdir()
        path.symlink_to("Components.swift")
        result = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(f"{LIBRARY} points to a missing Swift file", result.stdout)
        self.assertEqual((baseline.read_bytes(), allowlist.read_bytes()), original)

        path.with_name("Components.swift").write_text("let value = 1\n", encoding="utf-8")
        subprocess.run(command, capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(baseline.read_text()), {"files": {LIBRARY: {"lines": 1}}})

        path.unlink()
        subprocess.run(command, capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(baseline.read_text()), {"files": {}})
        self.assertEqual(json.loads(allowlist.read_text()), {"allow": []})

    def test_sparse_checkout_is_not_a_library_deletion(self):
        repo = Repo(self)
        first = "packages/A/Sources/ALoomLibrary.swift"
        second = "packages/B/Sources/BLoomLibrary.swift"
        generated = "packages/Generated/Generated/XLoomLibrary.swift"
        repo.write(first, "let first = 1\n" * 2)
        repo.write(second, "let second = 2\n" * 5)
        repo.write(generated, "let generated = 3\n" * 9)
        code, out = repo.run("--update-baseline")
        self.assertEqual(code, 0, out)
        baseline = repo.root / lint.BASELINE
        original = baseline.read_bytes()
        self.assertEqual(set(json.loads(original)["files"]), {first, second})
        repo.commit()
        repo.git("sparse-checkout", "init", "--cone")
        repo.git("sparse-checkout", "set", "packages/A", "tools")
        self.assertFalse((repo.root / second).exists())
        for args in (("--ci",), ("--update-baseline",), ("--json",)):
            with self.subTest(args=args):
                code, out = repo.run(*args)
                self.assertNotEqual(code, 0, out)
                self.assertIn("sparse checkout", out)
                self.assertIn(second, out)
                self.assertEqual(baseline.read_bytes(), original)
        repo.git("sparse-checkout", "set", "packages/A", "packages/B", "tools")
        self.assertFalse((repo.root / generated).exists())
        self.assertEqual(repo.run("--ci")[0], 0)
        self.assertEqual(repo.run("--update-baseline")[0], 0)
        self.assertEqual(json.loads(baseline.read_bytes()), json.loads(original))
        (repo.root / second).unlink()
        self.assertEqual(repo.run("--update-baseline")[0], 0)
        self.assertEqual(json.loads(baseline.read_bytes())["files"], {first: {"lines": 2}})

    @staticmethod
    def _load():
        tool = Path(__file__).resolve().parents[1] / "lint-libraries"
        loader = importlib.machinery.SourceFileLoader("lint_libraries_reg", str(tool))
        spec = importlib.util.spec_from_loader(loader.name, loader)
        mod = importlib.util.module_from_spec(spec)
        loader.exec_module(mod)
        return mod

    def test_parse_baseline_rejects_boolean_counts(self):
        mod = self._load()
        with self.assertRaises(ValueError):
            mod.parse_baseline('{"files":{"x":{"lines":true}}}', "x")

    def test_allowlist_rejects_carriage_return_in_reason(self):
        mod = self._load()
        data = {"allow": [{"path": "packages/P/PLoomLibrary.swift", "reason": "a\rb"}]}
        with patch.object(mod, "load_json", return_value=data):
            with self.assertRaisesRegex(ValueError, "one-line reason"):
                mod.load_allowlist(".")


if __name__ == "__main__":
    unittest.main()
