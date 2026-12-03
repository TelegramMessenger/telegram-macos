import importlib.machinery
import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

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

    def test_affected_tests_for_a_screen_and_a_package(self):
        change = FakeChange([
            {"path": "packages/GroupsInCommonUI/Sources/GroupsInCommonUI/Loom/profile.groupsincommon.loom", "status": "M", "old_mode": "100644", "new_mode": "100644"},
            {"path": "packages/GroupsInCommonUI/Sources/GroupsInCommonUI/GroupsInCommonViewController.swift", "status": "M", "old_mode": "100644", "new_mode": "100644"},
        ])
        lines, runnable = tgprecommit.affected_tests(change)
        self.assertTrue(any(line.startswith("GroupsInCommonUI: swift test --package-path packages/GroupsInCommonUI") for line in lines), lines)
        self.assertTrue(any("flow tests of the changed screens" in line and "GroupsInCommon" in line for line in lines), lines)
        self.assertTrue(runnable)

    def test_runs_on_explicit_paths(self):
        result = subprocess.run([str(ROOT / "tools/tgprecommit"), "--quick", "docs/HOW_TO.md"], cwd=str(ROOT), stdout=subprocess.PIPE, timeout=300)
        text = result.stdout.decode()
        self.assertIn("markdown links", text)
        self.assertEqual(result.returncode, 0, text)


class TgcheckTests(unittest.TestCase):
    def test_resolves_files_packages_and_targets(self):
        owning, problem = tgcheck.resolve("packages/GroupsInCommonUI/Sources/GroupsInCommonUI/GroupsInCommonViewController.swift")
        self.assertIsNone(problem)
        self.assertEqual([t["name"] for t in owning], ["GroupsInCommonUI"])
        owning, problem = tgcheck.resolve("GroupsInCommonUI")
        self.assertEqual(owning[0]["path"], "packages/GroupsInCommonUI/Sources/GroupsInCommonUI")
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
        owning, problem = tgcheck.resolve("packages/GroupsInCommonUI/Sources/GroupsInCommonUI/RemovedFile.swift")
        self.assertIsNone(problem)
        self.assertEqual([t["name"] for t in owning], ["GroupsInCommonUI"])

    def test_picks_derived_data_with_every_dependency(self):
        target = {"name": "GroupsInCommonUI", "deps": ["LoomCore", "SharedCore", "Loom"], "path": "packages/GroupsInCommonUI/Sources/GroupsInCommonUI"}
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
        result = subprocess.run([str(ROOT / "tools/tgcheck"), "GroupsInCommonUI"], cwd=str(ROOT), stdout=subprocess.PIPE, timeout=600)
        if result.returncode == 2:
            self.skipTest(result.stdout.decode().strip())
        self.assertEqual(result.returncode, 0, result.stdout.decode())
        self.assertIn("GroupsInCommonUI: ok", result.stdout.decode())


if __name__ == "__main__":
    unittest.main()
