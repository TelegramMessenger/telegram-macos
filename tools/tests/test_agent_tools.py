import contextlib
import importlib.machinery
import importlib.util
import io
import ntpath
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/tgdocs"))


def load(name):
    loader = importlib.machinery.SourceFileLoader(name.replace("-", "_"), str(ROOT / "tools" / name))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


tgcheck = load("tgcheck")
tgprecommit = load("tgprecommit")
tgtest = load("tgtest")


class FakeChange:
    def __init__(self, entries, added=None):
        self.entries = entries
        self.added = added or {}
        self.mode = "paths"

    def paths(self, suffixes=None, include_deleted=False):
        return [e["path"] for e in self.entries if (include_deleted or e["status"] != "D") and (suffixes is None or e["path"].endswith(suffixes))]

    def added_lines(self, path):
        return self.added.get(path, [])

    def text(self, path):
        lines = dict(self.added.get(path, []))
        return "\n".join(lines.get(number, "") for number in range(1, max(lines, default=0) + 1))


class SilentReport(tgprecommit.Report):
    def add(self, name, status, details=()):
        if status == "FAIL":
            self.failed = True
        self.rows.append((name, status, list(details)))



class AffectedTestsTests(unittest.TestCase):
    def test_targets_that_this_system_does_not_build_are_left_out(self):
        found = [("packages/A", "ATests", "A", "run A"), ("packages/A", "ALinuxTests", "A", "run A on Linux"), ("packages/B", "BTests", "B", "run B"), (None, "CTests", "C", "run C")]
        with mock.patch.object(tgprecommit, "manifest_tests", {"packages/A": {"ATests"}, "packages/B": None}.get):
            self.assertEqual(tgprecommit.without_foreign_tests(found), [("A", "run A"), ("B", "run B"), ("C", "run C")])

    def test_a_package_without_a_manifest_hides_nothing(self):
        self.assertIsNone(tgprecommit.manifest_tests("packages/NoSuchPackage"))

    def test_manifest_tests_decodes_utf8_output(self):
        payload = '{"targets": [{"name": "ПроверкаTests", "type": "test"}]}'
        completed = subprocess.CompletedProcess([], 0, stdout=payload, stderr="")
        with mock.patch.object(tgprecommit.subprocess, "run", return_value=completed) as run:
            self.assertEqual(tgprecommit.manifest_tests("packages/Example"), {"ПроверкаTests"})
        self.assertEqual(run.call_args.kwargs.get("encoding"), "utf-8")
        self.assertEqual(run.call_args.kwargs.get("errors"), "replace")


class PrecommitTests(unittest.TestCase):
    def test_invalid_precommit_options_stop_before_change_selection(self):
        with mock.patch.object(tgprecommit, "Change") as change, contextlib.redirect_stdout(io.StringIO()):
            change.return_value.entries = []
            for args in (["--base="], ["--base", "--quick"], ["--bsae=HEAD"]):
                with self.subTest(args=args):
                    self.assertEqual(tgprecommit.main(args), 2)
            change.assert_not_called()

    def test_missing_base_is_not_a_clean_change(self):
        with tempfile.TemporaryDirectory() as root:
            tool = Path(root, "tools", "tgprecommit")
            tool.parent.mkdir()
            tool.write_bytes((ROOT / "tools/tgprecommit").read_bytes())
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            subprocess.run(["git", "add", "tools/tgprecommit"], cwd=root, check=True)
            subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.com",
                            "commit", "--no-gpg-sign", "-qm", "base"], cwd=root, check=True)
            command = [sys.executable, "-B", tool, "--base"]
            clean = subprocess.run(command + ["HEAD"], cwd=root, capture_output=True)
            self.assertEqual(clean.returncode, 0, clean.stderr)
            missing = subprocess.run(command + ["missing-base"], cwd=root, capture_output=True)
            self.assertNotEqual(missing.returncode, 0)
            self.assertIn(b"missing-base", missing.stderr)
            self.assertNotIn(b"Nothing to check", missing.stdout)

    def test_explicit_symlink_fails_the_same_forbidden_file_check(self):
        with tempfile.TemporaryDirectory() as root:
            tool = Path(root, "tools", "tgprecommit")
            tool.parent.mkdir()
            tool.write_bytes((ROOT / "tools/tgprecommit").read_bytes())
            source = Path(root, "notes.txt")
            source.write_text("notes")
            link = Path(root, "link.txt")
            try:
                link.symlink_to(source.name)
            except (OSError, NotImplementedError) as error:
                self.skipTest(str(error))
            env = dict(os.environ, PYTHONPATH=str(ROOT / "tools/tgdocs"))
            command = [sys.executable, "-B", tool]
            regular = subprocess.run(command + [source.name], cwd=root, env=env, capture_output=True)
            self.assertEqual(regular.returncode, 0, regular.stderr)
            linked = subprocess.run(command + [link.name], cwd=root, env=env, capture_output=True)
            self.assertEqual(linked.returncode, 1, linked.stdout + linked.stderr)
            self.assertIn(b"link.txt: a symlink", linked.stdout)

    def test_piped_diagnostics_preserve_unicode_paths_and_exit_codes(self):
        with tempfile.TemporaryDirectory() as root:
            tool = Path(root, "tools", "tgprecommit")
            tool.parent.mkdir()
            tool.write_bytes((ROOT / "tools/tgprecommit").read_bytes())
            env = dict(os.environ, PYTHONIOENCODING="cp1251:strict", PYTHONPATH=str(ROOT / "tools/tgdocs"))
            name = "例子.loomb"
            for exists, code, message in [(False, 2, "is not a file"), (True, 1, "never commit compiled")]:
                with self.subTest(exists=exists):
                    if exists:
                        Path(root, name).touch()
                    result = subprocess.run([sys.executable, "-B", tool, name], cwd=root, env=env,
                                            capture_output=True, timeout=30)
                    self.assertEqual(result.returncode, code, result.stderr)
                    output = result.stdout.decode("utf-8")
                    self.assertIn(name, output)
                    self.assertIn(message, output)
                    if exists:
                        self.assertIn("FAILED", output)

    def test_git_paths_survive_renames_and_untracked_files(self):
        with tempfile.TemporaryDirectory() as root, mock.patch.object(tgprecommit, "ROOT", root):
            def git(*args):
                subprocess.run(["git", "-C", root, *args], check=True)

            old, new, other = "До.swift", "Экран [1].swift", "Экран 1.swift"
            screen = "Меню.loom" if os.name == "nt" else "Меню\tнастройки\n.loom"
            compiled = "Экран.loomb"
            git("init", "-q")
            source = b"let first = 1\nlet second = 2\n"
            Path(root, old).write_bytes(source)
            Path(root, other).write_bytes(b"let value = 0\n")
            git("add", "--", old, other)
            git("-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-qm", "base", "--no-gpg-sign")
            git("mv", old, new)
            Path(root, new).write_bytes(source + b"// added\n")
            Path(root, other).write_bytes(b"let value = 1\n")
            Path(root, compiled).write_bytes(b"fixture")
            git("add", "-f", "--", new, other, compiled)
            Path(root, screen).write_bytes(b"Text(\"test\")\n")
            for quoting in ("true", "false"):
                git("config", "core.quotePath", quoting)
                for mode in ("staged", "worktree", "base"):
                    with self.subTest(quotePath=quoting, mode=mode):
                        change = tgprecommit.Change(mode, "HEAD", [])
                        self.assertCountEqual(change.paths(), [new, other, compiled] + ([] if mode == "staged" else [screen]))
                        self.assertCountEqual(change.paths((".swift",), include_deleted=True), [old, new, other])
                        rename = next(e for e in change.entries if e["path"] == new)
                        self.assertEqual((rename["status"], rename["old_path"]), ("R", old))
                        self.assertEqual(change.added_lines(new), [(3, "// added")])
                        report = SilentReport()
                        tgprecommit.check_forbidden(change, report)
                        self.assertTrue(report.failed)
                        self.assertIn(compiled, report.rows[0][2][0])

    def test_rename_to_markdown_still_checks_the_source_package(self):
        old = "packages/SettingsUI/Sources/SettingsUI/Old.swift"
        new = "docs/Example.md"
        change = tgprecommit.Change("paths", None, [])
        change.entries = [{"status": "R", "old_path": old, "path": new}]
        self.assertEqual(change.paths((".swift",)), [])
        with mock.patch.object(tgprecommit, "owning_modules", return_value=({}, {}, {})) as owners:
            tgprecommit.affected_tests(change)
            owners.assert_called_once_with([old])
        with mock.patch.object(tgprecommit, "run_tool") as run, mock.patch.object(tgprecommit, "MACOS", True):
            tgprecommit.typecheck_targets(change, SilentReport())
            self.assertEqual(run.call_args.args[1][-1], old)

        change.entries[0]["status"] = "C"
        self.assertEqual(change.paths(include_deleted=True), [new])

    def test_staged_strings_encoding_ignores_the_worktree_copy(self):
        for staged, worktree, failed in (("utf-8", "utf-16", True), ("utf-16", "utf-8", False)):
            with self.subTest(staged=staged), tempfile.TemporaryDirectory() as root, mock.patch.object(tgprecommit, "ROOT", str(Path(root).resolve())):
                subprocess.run(["git", "init", "-q", root], check=True)
                strings = Path(root, tgprecommit.STRINGS_PATH)
                strings.parent.mkdir(parents=True)
                strings.write_bytes('"a" = "b";\n'.encode(staged))
                subprocess.run(["git", "add", "--", tgprecommit.STRINGS_PATH], cwd=root, check=True)
                strings.write_bytes('"a" = "b";\n'.encode(worktree))
                change = mock.Mock(mode="staged")
                change.paths.return_value = [tgprecommit.STRINGS_PATH]
                report = SilentReport()
                tgprecommit.check_strings_encoding(change, report)
                self.assertEqual(report.failed, failed)

    def test_added_lines_preserve_leading_plus_signs(self):
        with tempfile.TemporaryDirectory() as root, mock.patch.object(tgprecommit, "ROOT", str(Path(root).resolve())):
            subprocess.run(["git", "init", "-q", root], check=True)
            path = "Operator.swift"
            Path(root, path).write_text("+++value\nlet next = value\n")
            subprocess.run(["git", "-C", root, "add", path], check=True)
            change = tgprecommit.Change("staged", "HEAD", [])
            self.assertEqual(change.added_lines(path), [(1, "+++value"), (2, "let next = value")])

    def test_added_lines_ignore_an_external_diff_tool(self):
        with tempfile.TemporaryDirectory() as root, mock.patch.object(tgprecommit, "ROOT", str(Path(root).resolve())):
            subprocess.run(["git", "init", "-q", root], check=True)
            subprocess.run(["git", "-C", root, "config", "diff.external", "echo"], check=True)
            path = "Value.swift"
            Path(root, path).write_text("let value = 1 // why\n")
            subprocess.run(["git", "-C", root, "add", path], check=True)
            change = tgprecommit.Change("staged", "HEAD", [])
            self.assertEqual(change.added_lines(path), [(1, "let value = 1 // why")])

    def test_comment_detection_ignores_strings_and_markers(self):
        def problem(text, suffix):
            return tgprecommit.comment_lines(text, suffix).get(1)

        self.assertEqual(problem("    let x = 1 // why", ".swift"), "comment")
        self.assertEqual(problem("// a note", ".loom"), "comment")
        self.assertEqual(problem("/* block */ let y = 2", ".swift"), "block comment")
        self.assertIsNone(problem('    let url = "https://telegram.org"', ".swift"))
        self.assertIsNone(problem("    text = \"a // b\" + c", ".swift"))
        self.assertIsNone(problem("    //TODOLANG", ".swift"))
        self.assertIsNone(problem("    label = \"Pin\" //TODOLOOM(chat.pin)", ".swift"))
        self.assertIsNone(problem("// swift-tools-version:5.9", ".swift"))

    def test_comment_check_reads_multiline_strings_and_block_comments(self):
        path = "packages/A/Sources/A/Page.swift"
        before = 'let page = """\nhello\n"""\n/*\nold\n*/\nlet last = 1\n'
        after = before.replace("hello\n", "hello\nsee https://telegram.org\n").replace("old\n", "old\nnew note\n") + "let pattern = /https?:\\/\\//\n"
        for mode in ("staged", "worktree"):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as root, mock.patch.object(tgprecommit, "ROOT", root):
                subprocess.run(["git", "init", "-q", root], check=True)
                source = Path(root, path)
                source.parent.mkdir(parents=True)
                source.write_text(before)
                subprocess.run(["git", "-C", root, "add", path], check=True)
                subprocess.run(["git", "-C", root, "-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base"], check=True)
                source.write_text(after)
                if mode == "staged":
                    subprocess.run(["git", "-C", root, "add", path], check=True)
                    source.write_text("\n\n" + after)
                report = SilentReport()
                tgprecommit.check_comments(tgprecommit.Change(mode, "HEAD", []), report)
                self.assertEqual(report.rows[0][2], [path + ":7: block comment: new note"])

    def test_forbidden_files(self):
        change = FakeChange([
            {"path": "packages/X/Sources/X/Loom/a.loomb", "status": "A", "old_mode": "000000", "new_mode": "100644"},
            {"path": "submodules/telegram-ios", "status": "M", "old_mode": "160000", "new_mode": "120000"},
            {"path": "submodules/tgcalls", "status": "M", "old_mode": "160000", "new_mode": "160000"},
            {"path": "packages/Loom", "status": "M", "old_mode": "160000", "new_mode": "160000"},
        ])
        report = SilentReport()
        tgprecommit.check_forbidden(change, report)
        self.assertTrue(report.failed)
        details = report.rows[0][2]
        self.assertTrue(any(".loomb" in d for d in details))
        self.assertTrue(any("symlink" in d for d in details))
        self.assertTrue(any("submodule pointer" in d and d.startswith("submodules/tgcalls") for d in details))
        self.assertFalse(any(d.startswith("packages/Loom:") for d in details))

    def test_linked_pin_warns_until_staged(self):
        entries = [{"path": "submodules/telegram-ios", "status": "M", "old_mode": "160000", "new_mode": "120000"},
                   {"path": "submodules/tgcalls", "status": "M", "old_mode": "160000", "new_mode": "160000"}]
        change = FakeChange(entries)
        change.mode = "worktree"
        report = SilentReport()
        tgprecommit.check_forbidden(change, report)
        self.assertFalse(report.failed)
        self.assertEqual(len([d for d in report.rows[0][2] if d.startswith("uncommitted, never stage it")]), 2)
        change.mode = "staged"
        report = SilentReport()
        tgprecommit.check_forbidden(change, report)
        self.assertTrue(report.failed)

    def test_comments_in_added_lines_only(self):
        change = FakeChange([{"path": "packages/A/Sources/A/File.swift", "status": "M", "old_mode": "100644", "new_mode": "100644"},
                             {"path": "packages/A/Tests/ATests/FileTests.swift", "status": "M", "old_mode": "100644", "new_mode": "100644"}],
                            {"packages/A/Sources/A/File.swift": [(3, "let a = 1"), (4, "// explain")],
                             "packages/A/Tests/ATests/FileTests.swift": [(1, "// 1. The behaviours this test asserts")]})
        report = SilentReport()
        tgprecommit.check_comments(change, report)
        self.assertTrue(report.failed)
        self.assertEqual(report.rows[0][2], ["packages/A/Sources/A/File.swift:4: comment: // explain"])

    def test_skin_gates_preserve_full_and_changed_checks_on_macos(self):
        screen = "packages/ChatUI/Loom/chat.loom"
        preview = "packages/ChatUI/Loom/chat.mock.json"
        verify = [sys.executable, "-B", os.path.join(tgprecommit.ROOT, "tools", "skins", "verify"), "--base", "HEAD"]
        cases = [(["skins/desktop/theme.json", screen], [], 1800), ([screen, preview], ["--changed", screen, preview], 900)]
        for paths, args, timeout in cases:
            with self.subTest(paths=paths), mock.patch.object(tgprecommit, "WINDOWS", False), \
                    mock.patch.object(tgprecommit, "MACOS", True), \
                    mock.patch.object(tgprecommit, "run_tool") as run:
                tgprecommit.check_skins(FakeChange([{"path": path, "status": "M"} for path in paths]), SilentReport())
                run.assert_called_once()
                self.assertEqual(run.call_args.args[1], verify + args)
                self.assertEqual(run.call_args.kwargs["timeout"], timeout)

    def test_skin_gates_select_builtin_off_macos_without_loom_bin(self):
        screen = "packages/EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.emoji.catalog.loom"
        verify = [sys.executable, "-B", os.path.join(tgprecommit.ROOT, "tools", "skins", "verify")]
        clean_env = {k: v for k, v in os.environ.items() if k != "LOOM_BIN"}
        for windows in (False, True):
            with self.subTest(windows=windows, loom_bin=False), \
                    mock.patch.object(tgprecommit, "WINDOWS", windows), \
                    mock.patch.object(tgprecommit, "MACOS", False), \
                    mock.patch.dict(os.environ, clean_env, clear=True), \
                    mock.patch.object(tgprecommit, "run_tool") as run:
                tgprecommit.check_skins(FakeChange([{"path": screen, "status": "M"}]), SilentReport())
                run.assert_called_once()
                self.assertEqual(run.call_args.args[1], verify + ["builtin", "--base", "HEAD", "--changed", screen])
                self.assertEqual(run.call_args.kwargs["timeout"], 900)
            with self.subTest(windows=windows, loom_bin=True), \
                    mock.patch.object(tgprecommit, "WINDOWS", windows), \
                    mock.patch.object(tgprecommit, "MACOS", False), \
                    mock.patch.dict(os.environ, {**clean_env, "LOOM_BIN": "/tmp/loomc"}, clear=True), \
                    mock.patch.object(tgprecommit, "run_tool") as run:
                tgprecommit.check_skins(FakeChange([{"path": screen, "status": "M"}]), SilentReport())
                run.assert_called_once()
                self.assertEqual(run.call_args.args[1], verify + ["--base", "HEAD", "--changed", screen])

    def test_deletions_trigger_the_relevant_generator_checks(self):
        l10n = [sys.executable, "-B", "tools/l10n", "gen", "--check", "--check-translations"]
        bindings = [sys.executable, "-B", "tools/loom-bindings", "--check"]
        for path, quick, expected in [
            ("packages/Example/Sources/Example/Strings+Example.swift", False, [l10n, bindings]),
            ("packages/Example/Sources/Example/LoomBindings+Example.generated.swift", True, [bindings]),
            ("packages/Example/Sources/Example/Loom/page.loom", False, [l10n]),
            ("TelegramLibraries.json", False, [bindings]),
            ("notes.txt", False, []),
        ]:
            with self.subTest(path=path, quick=quick), mock.patch.object(tgprecommit, "run_tool") as run:
                change = FakeChange([{"path": path, "status": "D"}])
                report = SilentReport()
                tgprecommit.check_l10n(change, report, quick)
                tgprecommit.check_loom_bindings(change, report)
                self.assertEqual([call.args[1] for call in run.call_args_list], expected)

    def test_a_test_only_change_skips_the_builds(self):
        change = FakeChange([{"path": "packages/FeatureScreensUI/Tests/FeatureScreensUITests/RemovedTests.swift", "status": "D", "old_mode": "100644", "new_mode": "000000"},
                             {"path": "packages/FeatureScreensUI/Package.swift", "status": "M", "old_mode": "100644", "new_mode": "100644"}])
        report = SilentReport()
        with mock.patch.object(tgprecommit, "run_tool") as build:
            tgprecommit.typecheck_targets(change, report)
            tgprecommit.check_1013(change, report)
        build.assert_not_called()
        self.assertEqual([row[1] for row in report.rows], ["skip", "skip"], report.rows)
        support = "packages/FeatureScreensUI/Tests/CrashSignalMarkerTestSupport/Removed.swift"
        self.assertEqual(tgprecommit.library_sources([support]), [support])

    def test_builds_skip_the_sources_of_a_removed_package(self) -> None:
        old = "packages/RemovedUI/Sources/RemovedUI/View.swift"
        new = "packages/SettingsUI/Sources/SettingsUI/View.swift"
        for entry, expected in [({"status": "R", "old_path": old, "path": new}, [[new], [new]]), ({"status": "D", "path": old}, [])]:
            with self.subTest(entry=entry), mock.patch.object(tgprecommit, "run_tool") as run, mock.patch.object(tgprecommit, "MACOS", True):
                change = tgprecommit.Change("paths", None, [])
                change.entries = [entry]
                tgprecommit.typecheck_targets(change, SilentReport())
                tgprecommit.check_1013(change, SilentReport())
                self.assertEqual([[a for a in call.args[1] if a.endswith(".swift")] for call in run.call_args_list], expected)

    def test_affected_tests_for_a_screen_and_a_package(self):
        change = FakeChange([
            {"path": "packages/SettingsUI/Sources/SettingsUI/Loom/passkeys.frozenaccount.loom", "status": "M", "old_mode": "100644", "new_mode": "100644"},
            {"path": "packages/PeerInfoUI/Sources/PeerInfoUI/GroupsInCommonUI/GroupsInCommonViewController.swift", "status": "M", "old_mode": "100644", "new_mode": "100644"},
        ])
        lines, runnable = tgprecommit.affected_tests(change)
        self.assertTrue(any(line.startswith("PeerInfoUI: packages/PeerInfoUI/Tests/run-tests.sh") for line in lines), lines)
        self.assertTrue(any("flow tests of the changed screens" in line and "FrozenAccountFlowTests" in line for line in lines), lines)
        self.assertTrue(runnable)

    def test_tests_run_without_a_shell_for_tgtest(self):
        command = "swift test --package-path packages/PeerInfoUI --filter PeerInfoUITests"
        tgtest_path = os.path.join(tgprecommit.HERE, "tgtest")
        for windows in (False, True):
            with self.subTest(windows=windows), mock.patch.object(tgprecommit, "WINDOWS", windows), \
                    mock.patch.object(tgprecommit, "coordination_tool", return_value=None), \
                    mock.patch.object(tgprecommit, "run_tool") as run:
                tgprecommit.run_tests([command], SilentReport())
            self.assertEqual(run.call_args.kwargs, {"timeout": 3600, "missing": "FAIL", "shell": False})
            name, invoked = run.call_args.args[:2]
            self.assertTrue(name.startswith("tests: "), name)
            if windows:
                self.assertEqual(invoked, [sys.executable, "-B", tgtest_path, "--package", "packages/PeerInfoUI", "PeerInfoUITests"])
            else:
                self.assertEqual(invoked, [tgtest_path, "--package", "packages/PeerInfoUI", "PeerInfoUITests"])

    def test_a_windows_change_runs_tests_without_the_coordination_cache(self):
        command = '../loom-ui-refactoring/tools/testcache.sh "$PWD" -- --filter PanelTests'
        with mock.patch.object(tgprecommit, "WINDOWS", True), \
                mock.patch.object(tgprecommit, "coordination_tool", return_value=r"C:\coordination\testcache.sh") as tool, \
                mock.patch.object(tgprecommit, "run_tool") as run:
            tgprecommit.run_tests([command], SilentReport())
        tool.assert_not_called()
        self.assertEqual(run.call_args.kwargs["shell"], False)
        invoked = run.call_args.args[1]
        self.assertEqual(invoked, [sys.executable, "-B", os.path.join(tgprecommit.HERE, "tgtest"), "PanelTests"])

    def test_a_missing_test_shell_fails_instead_of_skipping(self):
        with mock.patch.object(tgprecommit.subprocess, "run", side_effect=FileNotFoundError("/bin/bash")):
            for missing, status, passed in (("FAIL", "FAIL", False), ("skip", "skip", True)):
                with self.subTest(missing=missing):
                    report = SilentReport()
                    self.assertEqual(tgprecommit.run_tool("tests: x", ["/bin/bash", "-c", "x"], report, missing=missing), passed)
                    self.assertEqual([row[1] for row in report.rows], [status])

    def test_runs_on_explicit_paths(self):
        with tempfile.TemporaryDirectory() as root:
            tools = Path(root, "tools")
            tools.mkdir()
            for name in (
                "tgprecommit", "check-markdown-links.py", "lint-deps", "lint_deps.py", "lint_common.py",
                "checkout_links.py", "lint_deps_manifest.py", "swift_masking.py", "xcode_project.py",
            ):
                shutil.copy(ROOT / "tools" / name, tools)
            shutil.copytree(ROOT / "tools/tgdocs", tools / "tgdocs")
            Path(root, "Guide.md").write_text("[Guide](Guide.md)\n")
            package = Path(root, "packages", "Example")
            package.mkdir(parents=True)

            def run():
                return subprocess.run([sys.executable, "-B", "tools/tgprecommit", "--quick", "Guide.md"],
                                      cwd=root, env=dict(os.environ, PYTHONPATH=""), stdout=subprocess.PIPE, timeout=300)

            result = run()
            self.assertIn(b"ok    markdown links", result.stdout)
            self.assertIn(b"ok    dependency rules (tools/lint-deps)", result.stdout)
            self.assertEqual(result.returncode, 0, result.stdout)
            (package / "Package.swift").write_text("let package = Package(\n")
            result = run()
            self.assertIn(b"FAIL  dependency rules (tools/lint-deps)", result.stdout)
            self.assertIn(b"Example/Package.swift", result.stdout)
            self.assertEqual(result.returncode, 1, result.stdout)


class PackageDiscoveryTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name, "repo[1]")
        for checkout in (self.root, Path(directory.name, "repo1")):
            package = checkout / "packages" / "Example"
            tests = package / "Tests" / "ExampleTests"
            tests.mkdir(parents=True)
            (tests / "PanelTests.swift").write_text("final class PanelTests: XCTestCase {}")
            (package / "Package.swift").write_text('let package = Package(name: "Example", targets: [.target(name: "Panel")])')

    def test_tgtest_uses_the_literal_checkout_for_targets_and_classes(self):
        names = ["ExampleTests", "PanelTests"]
        with mock.patch.object(tgtest, "ROOT", str(self.root)):
            self.assertEqual(tgtest.locate(names), ({str(self.root / "packages" / "Example"): names}, []))

    def test_tgcheck_resolves_the_target_inside_the_literal_checkout(self):
        with mock.patch.object(tgcheck, "ROOT", str(self.root)):
            targets, problem = tgcheck.resolve("Panel")
        self.assertIsNone(problem)
        self.assertEqual([t["path"] for t in targets], ["packages/Example/Sources/Panel"])


class TgtestTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = directory.name
        self.package = os.path.join(self.root, "packages", "Example")
        tests = Path(self.package, "Tests", "ExampleTests")
        tests.mkdir(parents=True)
        (tests / "PanelTests.swift").write_text("final class PanelTests: XCTestCase {}")
        bridge = mock.patch.object(tgtest.subprocess, "call", return_value=0)
        bridge.start()
        self.addCleanup(bridge.stop)

    @mock.patch.object(tgtest, "run_package")
    def test_missing_class_stops_a_partial_plan(self, run):
        with mock.patch.object(tgtest, "ROOT", self.root), contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(tgtest.main(["PanelTests|MissingTests"]), 2)
        self.assertIn("MissingTests", output.getvalue())
        run.assert_not_called()

    @mock.patch.object(tgtest, "run_package")
    def test_invalid_options_stop_before_building(self, run):
        cases = (
            ("--workers", []), ("--workers", ["abc"]), ("--workers", ["0"]),
            ("--workers", ["-1"]), ("--workers", ["--serial"]),
            ("--package", []), ("--package", [""]), ("--package", ["--serial"]),
        )
        for option, values in cases:
            with self.subTest(option=option, values=values):
                with contextlib.redirect_stderr(io.StringIO()) as errors:
                    self.assertEqual(tgtest.main([option, *values]), 2)
                self.assertIn(option, errors.getvalue())
        run.assert_not_called()

    @mock.patch.object(tgtest.subprocess, "call", return_value=0)
    @mock.patch.object(tgtest, "run_package", return_value=True)
    def test_valid_options_reach_the_test_plan(self, run, bridge):
        Path(self.package, "Package.swift").write_text('// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: "Example")\n')
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(tgtest.main(["--workers", "3", "--package", self.package, "--serial", "PanelTests"]), 0)
        self.assertEqual(run.call_args.args[:5], (os.path.realpath(self.package), ["PanelTests"], 3, True, True))

    @mock.patch.object(tgtest, "run_swift_test", return_value=(0, 0))
    @mock.patch.object(tgtest, "run_swift_test_build", return_value=(0, 0, ""))
    def test_package_on_another_drive(self, build, run):
        package = r"D:\Packages\Example"
        with mock.patch.object(tgtest, "ROOT", r"C:\Checkout"), mock.patch.object(os.path, "relpath", ntpath.relpath):
            with contextlib.redirect_stdout(io.StringIO()) as output:
                self.assertTrue(tgtest.run_package(package, [], 2, True, True, self.root))
        self.assertIn(package, output.getvalue())
        self.assertEqual(build.call_args.args[0], package)
        self.assertEqual(run.call_args.args[0], package)
        self.assertEqual(os.path.dirname(run.call_args.args[2]), self.root)

    def locate(self, *names):
        with mock.patch.object(tgtest, "ROOT", self.root):
            return tgtest.locate(names)

    def add_test(self, package, target, source):
        tests = Path(self.root, "packages", package, "Tests", target)
        tests.mkdir(parents=True, exist_ok=True)
        (tests / "Added.swift").write_text(source)
        return os.path.join(self.root, "packages", package)

    def test_a_name_runs_in_every_package_that_defines_it(self):
        other = self.add_test("Other", "OtherTests", "final class PanelTests: XCTestCase {}")
        self.assertEqual(self.locate("PanelTests"), ({self.package: ["PanelTests"], other: ["PanelTests"]}, []))
        shared = self.add_test("Other", "ExampleTests", "")
        self.assertEqual(self.locate("ExampleTests"), ({self.package: ["ExampleTests"], shared: ["ExampleTests"]}, []))

    def test_target_does_not_hide_a_class_in_another_package(self):
        other = self.add_test("Other", "OtherTests", "final class ExampleTests: XCTestCase {}")
        self.add_test("Example", "ExampleTests", "final class ExampleTests: XCTestCase {}")
        self.assertEqual(self.locate("ExampleTests"), ({self.package: ["ExampleTests"], other: ["ExampleTests"]}, []))
        self.assertRegex("ExampleTests.PanelTests/testOpen", tgtest.selector(self.package, "ExampleTests"))
        self.assertRegex("OtherTests.ExampleTests/testOpen", tgtest.selector(other, "ExampleTests"))

    def test_locates_swift_testing_suites(self):
        for declaration in ("struct", "@Suite struct", '@Suite("Panel", .tags(.ui)) @MainActor struct', "public final class", "actor", "enum"):
            with self.subTest(declaration=declaration):
                package = self.add_test("Suites", "SuiteTests", "import Testing\n\n%s ScheduleTests {}\n" % declaration)
                self.assertEqual(self.locate("ScheduleTests"), ({package: ["ScheduleTests"]}, []))

    def test_ignores_helper_structs_and_comments(self):
        self.add_test("Suites", "SuiteTests", "import XCTest\n\nstruct Helper {}\n// class Commented\n")
        self.assertEqual(self.locate("Helper", "Commented"), ({}, ["Helper", "Commented"]))

    def test_custom_test_directory_respects_the_targets_source_list(self):
        package = Path(self.root, "packages", "Reports")
        tests = package / "Benchmarks" / "Layout" / "Tests"
        tests.mkdir(parents=True)
        (package / "Package.swift").write_text("""
        let package = Package(name: "Reports", targets: [
            .target(name: "Support", path: "Benchmarks/Support"),
            .testTarget(name: "LayoutTests", dependencies: ["Support"], path: "Benchmarks/Layout/Tests",
                        exclude: ["Skipped.swift"], sources: ["Cases.swift", "Skipped.swift"])
        ])
        """)
        (tests / "Cases.swift").write_text("final class SizingTests: XCTestCase {}")
        for name in ("Skipped", "Omitted"):
            (tests / (name + ".swift")).write_text("final class %s: XCTestCase {}" % name)
        names = ["SizingTests", "LayoutTests"]
        missing = ["Support", "Skipped", "Omitted"]
        self.assertEqual(self.locate(*names, *missing), ({str(package): names}, missing))

    def test_lowercase_tests_directory_survives_an_unsupported_manifest(self):
        package = Path(self.root, "packages", "Parts")
        tests = package / "tests" / "PartTests"
        tests.mkdir(parents=True)
        (package / "Package.swift").write_text("let package = makePackage()")
        (tests / "Cases.swift").write_text("final class PlaybackTests: XCTestCase {}")
        names = ["PlaybackTests", "PartTests"]
        self.assertEqual(self.locate(*names), ({str(package): names}, []))

    def test_multiple_names_share_discovery_and_keep_the_requested_order(self):
        source = 'import Testing\n@Suite struct First {}\nstruct Second {}\nlet text = "class NotATest {}"'
        other = self.add_test("Suites", "SuiteTests", source)
        self.add_test("Unused", "UnusedTests", "final class Unrelated: XCTestCase {}")
        with mock.patch.object(tgtest, "mask_source", wraps=tgtest.mask_source) as mask:
            found, missing = self.locate("Second", "ExampleTests", "First", "NotATest", "Second", "Missing")
        self.assertEqual(list(found.items()), [(other, ["Second", "First", "Second"]), (self.package, ["ExampleTests"])])
        self.assertEqual(missing, ["NotATest", "Missing"])
        mask.assert_called_once_with(source)

    @mock.patch.object(tgtest.subprocess, "call", return_value=0)
    @mock.patch.object(tgtest, "run_swift_test_build", return_value=(0, 0, "Suite.PanelTests/testOpen"))
    def test_incomplete_report_fails_the_package_and_keeps_running(self, build, bridge):
        other = self.add_test("Other", "OtherTests", "final class PanelTests: XCTestCase {}")
        ran = []

        def run(package, arguments, log):
            ran.append(package)
            report = Path(arguments[arguments.index("--xunit-output") + 1])
            report.write_text("<testsuite>" if package == self.package else "<testsuite/>")
            return 0, 0

        with mock.patch.object(tgtest, "ROOT", self.root), mock.patch.object(tgtest, "run_swift_test", run), \
                mock.patch.object(tempfile, "mkdtemp", return_value=self.root), contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(tgtest.main(["PanelTests"]), 1)
        self.assertEqual(ran, [self.package, other])
        self.assertIn("packages-Example.xml", output.getvalue())

    def test_xctest_retry_requires_the_failed_case_in_a_fresh_report(self):
        path = os.path.join(self.root, "retry")
        report = Path(path + ".xml")
        case = '<testcase classname="ExampleTests.Panel" name="testOpen"/>'

        def run(package, arguments, log):
            self.assertIn("--parallel", arguments)
            self.assertEqual(arguments[arguments.index("--num-workers") + 1], "1")
            self.assertEqual(arguments[arguments.index("--xunit-output") + 1], str(report))
            if content is not None:
                report.write_text("<testsuite>" if content == "truncated" else "<testsuite>%s</testsuite>" % content)
            return 0, 0

        for content, passed in [(None, False), ("", False), ("truncated", False), (case.replace("Open", "Other"), False),
                                (case.replace("/>", "><skipped/></testcase>"), False), (case, True)]:
            report.write_text("<testsuite>%s</testsuite>" % case)
            with self.subTest(content=content), mock.patch.object(tgtest, "run_swift_test", run), contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(tgtest.passes_alone(self.package, "ExampleTests.Panel", "testOpen", False, path), passed)

    @mock.patch.object(tgtest, "run_swift_test_build", return_value=(0, 0, ""))
    def test_swift_testing_failures_require_a_matching_retry(self, build):
        def run(package, arguments, log):
            Path(log).touch()
            report = Path(arguments[arguments.index("--xunit-output") + 1])
            swift = report.with_name(report.stem + "-swift-testing.xml")
            if "--parallel" in arguments:
                report.write_text('<testsuite><testcase classname="ExampleTests.Panel" name="testOK"/></testsuite>')
                swift.write_text('<testsuite><testcase classname="ExampleTests.Group" name="open()"><failure/></testcase></testsuite>')
                return 1, 0
            self.assertEqual(arguments[arguments.index("--filter") + 1], r"^ExampleTests\.Group/open\(\)")
            swift.write_text('<testsuite>%s</testsuite>' % retry)
            return 0, 0

        for retry, passed in [("", False), ('<testcase classname="ExampleTests.Group" name="open()"><skipped/></testcase>', False),
                              ('<testcase classname="ExampleTests.Group" name="open()"/>', True)]:
            with self.subTest(retry=retry), mock.patch.object(tgtest, "run_swift_test", run), contextlib.redirect_stdout(io.StringIO()) as output:
                self.assertEqual(tgtest.run_package(self.package, [], 2, False, True, self.root), passed)
                self.assertIn("2 tests", output.getvalue())

    @mock.patch.object(tgtest, "run_swift_test", return_value=(0, 0))
    def test_each_filter_must_match_a_discovered_test(self, run):
        listing = subprocess.CompletedProcess([], 0, stdout="OtherTests.Other/testA\nExampleTests.PanelTests/testOpen\n")
        with mock.patch.object(subprocess, "run", return_value=listing), contextlib.redirect_stdout(io.StringIO()) as output:
            for serial, names in [(True, ["MissingTests"]), (False, ["PanelTests", "MissingTests"])]:
                with self.subTest(serial=serial):
                    self.assertFalse(tgtest.run_package(self.package, names, 2, serial, False, self.root))
            self.assertIn("no tests matched MissingTests", output.getvalue())
            run.assert_not_called()
            self.assertTrue(tgtest.run_package(self.package, ["ExampleTests", "PanelTests"], 2, True, False, self.root))
            run.assert_called_once()

    def test_tgtest_logs_preserve_utf8_output(self):
        log_path = os.path.join(self.root, "build.log")
        listing = subprocess.CompletedProcess([], 0, stdout="Suite.ПроверкаTests/testOpen\n")
        with mock.patch.object(subprocess, "run", return_value=listing) as run:
            code, _, output = tgtest.run_swift_test_build(self.package, log_path, True)
        self.assertEqual(code, 0)
        self.assertEqual(run.call_args.kwargs.get("encoding"), "utf-8")
        self.assertEqual(run.call_args.kwargs.get("errors"), "replace")
        self.assertIn("ПроверкаTests", output)
        self.assertIn("ПроверкаTests", Path(log_path).read_text(encoding="utf-8"))
        Path(log_path).write_text("file.swift:1: error: Ошибка 例子\n", encoding="utf-8")
        self.assertEqual(tgtest.failure_lines(log_path), ["file.swift:1: error: Ошибка 例子"])


class TgcheckTests(unittest.TestCase):
    def test_resolves_files_packages_and_targets(self):
        owning, problem = tgcheck.resolve("packages/FeatureScreensUI/Sources/FeatureScreensUI/BoostUI/BoostHooks.swift")
        self.assertIsNone(problem)
        self.assertEqual([t["name"] for t in owning], ["FeatureScreensUI"])
        owning, problem = tgcheck.resolve("FeatureScreensUI")
        self.assertEqual(owning[0]["path"], "packages/FeatureScreensUI/Sources/FeatureScreensUI")
        owning, problem = tgcheck.resolve("NoSuchModuleAnywhere")
        self.assertIsNone(owning)
        self.assertIn("no package", problem)
        owning, problem = tgcheck.resolve("Telegram-Mac/app/main.swift")
        self.assertIn("not inside a Swift package", problem)

    def test_a_conditional_target_dependency_is_not_a_target(self):
        owning, problem = tgcheck.resolve("packages/TelegramXPC/Tests/AudioDecodeHelperCoreTests/PortableAudioDecoderTests.swift")
        self.assertIsNone(owning)
        self.assertIn("not in a library target", problem)

    def test_reads_each_targets_own_settings(self):
        targets = {t["name"]: t for t in tgcheck.targets_of(str(ROOT / "packages/TelegramTheme"))}
        for flavour in tgcheck.FLAVOURS:
            with self.subTest(flavour=flavour):
                self.assertNotIn("SHARE", tgcheck.swift_arguments(targets["TelegramTheme"], flavour))
                self.assertEqual(tgcheck.swift_arguments(targets["TelegramThemeShare"], flavour), ["-D", "SHARE"])

    def test_a_deleted_file_still_names_its_target(self):
        deleted = "packages/FeatureScreensUI/Sources/FeatureScreensUI/BoostUI/RemovedFile.swift"
        for path in {deleted, os.path.normpath(deleted)}:
            with self.subTest(path=path):
                owning, problem = tgcheck.resolve(path)
                self.assertIsNone(problem)
                self.assertEqual([t["name"] for t in owning], ["FeatureScreensUI"])

    def test_picks_derived_data_with_every_dependency(self):
        target = {"name": "FeatureScreensUI", "deps": ["LoomCore", "SharedCore", "Loom"], "path": "packages/FeatureScreensUI/Sources/FeatureScreensUI"}
        with tempfile.TemporaryDirectory() as directory:
            build = os.path.join(directory, "Build")
            os.makedirs(os.path.join(build, "Products", "Debug", "LoomCore.swiftmodule"))
            os.makedirs(os.path.join(build, "Intermediates.noindex", "GeneratedModuleMaps"))
            chosen, missing = tgcheck.pick_dd(target, build)
            self.assertEqual(missing, ["SharedCore"])
            Path(build, "Intermediates.noindex", "GeneratedModuleMaps", "SharedCore.modulemap").write_text("")
            chosen, missing = tgcheck.pick_dd(target, build)
            self.assertEqual((chosen, missing), (build, []))

    def test_typechecks_a_small_package_when_derived_data_exists(self):
        result = subprocess.run([sys.executable, "-B", str(ROOT / "tools/tgcheck"), "FeatureScreensUI"], cwd=str(ROOT), stdout=subprocess.PIPE, timeout=600)
        if result.returncode == 2:
            self.skipTest(result.stdout.decode().strip())
        self.assertEqual(result.returncode, 0, result.stdout.decode())
        self.assertIn("FeatureScreensUI: ok", result.stdout.decode())

    def test_skins_verify_reports_unavailable_desktop_runner(self):
        with tempfile.TemporaryDirectory() as directory:
            env = dict(os.environ, LOOM_DESKTOP_BIN=os.path.join(directory, "missing-LoomDesktop"))
            result = subprocess.run(
                [sys.executable, "-B", str(ROOT / "tools/skins/verify"), "builtin"],
                cwd=str(ROOT),
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
            )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("LoomDesktop runner is unavailable", result.stdout)


if __name__ == "__main__":
    unittest.main()
