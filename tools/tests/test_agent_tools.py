import importlib.machinery
import importlib.util
import os
from pathlib import Path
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


class FakeChange:
    def __init__(self, entries, added=None):
        self.entries = entries
        self.added = added or {}
        self.mode = "paths"

    def paths(self, suffixes=None, include_deleted=False):
        return [e["path"] for e in self.entries if (include_deleted or e["status"] != "D") and (suffixes is None or e["path"].endswith(suffixes))]

    def added_lines(self, path):
        return self.added.get(path, [])


class SilentReport(tgprecommit.Report):
    def add(self, name, status, details=()):
        if status == "FAIL":
            self.failed = True
        self.rows.append((name, status, list(details)))


class PrecommitTests(unittest.TestCase):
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
                        rename = next(e for e in change.entries if e["path"] == new)
                        self.assertEqual((rename["status"], rename["old_path"]), ("R", old))
                        self.assertEqual(change.added_lines(new), [(3, "// added")])
                        report = SilentReport()
                        tgprecommit.check_forbidden(change, report)
                        self.assertTrue(report.failed)
                        self.assertIn(compiled, report.rows[0][2][0])

    def test_comment_detection_ignores_strings_and_markers(self):
        problem = tgprecommit.comment_problem
        self.assertEqual(problem("    let x = 1 // why", ".swift"), "comment")
        self.assertEqual(problem("// a note", ".loom"), "comment")
        self.assertEqual(problem("/* block */ let y = 2", ".swift"), "block comment")
        self.assertIsNone(problem('    let url = "https://telegram.org"', ".swift"))
        self.assertIsNone(problem("    text = \"a // b\" + c", ".swift"))
        self.assertIsNone(problem("    //TODOLANG", ".swift"))
        self.assertIsNone(problem("    label = \"Pin\" //TODOLOOM(chat.pin)", ".swift"))
        self.assertIsNone(problem("// swift-tools-version:5.9", ".swift"))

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

    def test_affected_tests_for_a_screen_and_a_package(self):
        change = FakeChange([
            {"path": "packages/SettingsUI/Sources/SettingsUI/Loom/passkeys.frozenaccount.loom", "status": "M", "old_mode": "100644", "new_mode": "100644"},
            {"path": "packages/PeerInfoUI/Sources/PeerInfoUI/GroupsInCommonUI/GroupsInCommonViewController.swift", "status": "M", "old_mode": "100644", "new_mode": "100644"},
        ])
        lines, runnable = tgprecommit.affected_tests(change)
        self.assertTrue(any(line.startswith("PeerInfoUI: packages/PeerInfoUI/Tests/run-tests.sh") for line in lines), lines)
        self.assertTrue(any("flow tests of the changed screens" in line and "FrozenAccountFlowTests" in line for line in lines), lines)
        self.assertTrue(runnable)

    def test_runs_on_explicit_paths(self):
        result = subprocess.run([str(ROOT / "tools/tgprecommit"), "--quick", "docs/HOW_TO.md"], cwd=str(ROOT), stdout=subprocess.PIPE, timeout=300)
        text = result.stdout.decode()
        self.assertIn("markdown links", text)
        self.assertEqual(result.returncode, 0, text)


class TgcheckTests(unittest.TestCase):
    def test_resolves_files_packages_and_targets(self):
        owning, problem = tgcheck.resolve("packages/FeatureScreensUI/Sources/FeatureScreensUI/BoostUI/BoostSubject.swift")
        self.assertIsNone(problem)
        self.assertEqual([t["name"] for t in owning], ["FeatureScreensUI"])
        owning, problem = tgcheck.resolve("FeatureScreensUI")
        self.assertEqual(owning[0]["path"], "packages/FeatureScreensUI/Sources/FeatureScreensUI")
        owning, problem = tgcheck.resolve("NoSuchModuleAnywhere")
        self.assertIsNone(owning)
        self.assertIn("no package", problem)
        owning, problem = tgcheck.resolve("Telegram-Mac/app/main.swift")
        self.assertIn("not inside a Swift package", problem)

    def test_reads_each_targets_own_settings(self):
        targets = {t["name"]: t for t in tgcheck.targets_of(str(ROOT / "packages/TelegramTheme"))}
        self.assertNotIn("SHARE", targets["TelegramTheme"]["defines"])
        self.assertIn("SHARE", targets.get("TelegramThemeShare", {"defines": ["SHARE"]})["defines"])

    def test_a_deleted_file_still_names_its_target(self):
        owning, problem = tgcheck.resolve("packages/FeatureScreensUI/Sources/FeatureScreensUI/BoostUI/RemovedFile.swift")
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
        result = subprocess.run([str(ROOT / "tools/tgcheck"), "FeatureScreensUI"], cwd=str(ROOT), stdout=subprocess.PIPE, timeout=600)
        if result.returncode == 2:
            self.skipTest(result.stdout.decode().strip())
        self.assertEqual(result.returncode, 0, result.stdout.decode())
        self.assertIn("FeatureScreensUI: ok", result.stdout.decode())


if __name__ == "__main__":
    unittest.main()
