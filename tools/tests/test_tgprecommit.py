import importlib.machinery
import importlib.util
import shlex
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

TOOL = Path(__file__).resolve().parents[1] / "tgprecommit"
loader = importlib.machinery.SourceFileLoader("tgprecommit_tool", str(TOOL))
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)


class TgprecommitRegressionTests(unittest.TestCase):
    def test_builds_keep_deleted_sources_only_for_live_targets(self):
        with tempfile.TemporaryDirectory() as root:
            tools = Path(root, "tools")
            tools.mkdir()
            shutil.copyfile(TOOL.with_name("tgcheck"), tools / "tgcheck")
            package = Path(root, "packages/Demo")
            (package / "Sources/Custom").mkdir(parents=True)
            (package / "Sources/Custom/Keep.swift").touch()
            (package / "Package.swift").write_text(
                'let package = Package(name: "Demo", targets: [.target(name: "Live", path: "Sources/Custom")])')
            old = "packages/Demo/Sources/Custom/Sub/Old.swift"
            removed = "packages/Demo/Sources/Gone/Old.swift"
            change = mod.Change("paths", None, [])
            change.entries = [{"status": "D", "path": path} for path in (old, removed)]
            with patch.object(sys, "path", sys.path.copy()), patch.object(mod, "HERE", str(tools)), patch.object(mod, "ROOT", root), \
                    patch.object(mod, "MACOS", True), patch.object(mod, "run_tool") as run:
                mod.typecheck_targets(change, mod.Report())
                mod.check_1013(change, mod.Report())
            self.assertEqual([[p for p in call.args[1] if p.endswith(".swift")] for call in run.call_args_list],
                             [[old], [old]])

    def test_added_lines_counts_context_in_combined_hunks(self):
        diff = "@@ -1 +1,3 @@\n+a\n x\n+b\n"
        with patch.object(mod, "git", side_effect=["", diff]):
            change = mod.Change("staged", None, [])
            self.assertEqual(change.added_lines("x.swift"), [(1, "a"), (3, "b")])

    def test_added_lines_reuses_untracked_paths_and_respects_the_index(self):
        with tempfile.TemporaryDirectory() as root, patch.object(mod, "ROOT", root):
            mod.git("init", "-q", check=True)
            mod.git("-c", "user.name=test", "-c", "user.email=test@example.com", "commit", "--no-gpg-sign", "--allow-empty", "-qm", "base", check=True)
            staged, intent, other = "Added.swift", "Intent.swift", "New [1].loom"
            Path(root, staged).write_bytes(b"staged\n")
            mod.git("add", staged, check=True)
            Path(root, staged).write_bytes(b"worktree\n")
            Path(root, intent).write_bytes(b"intent\n")
            mod.git("add", "-N", intent, check=True)
            Path(root, other).write_bytes(b"untracked\n")
            for mode in ("staged", "worktree", "base", "paths"):
                with self.subTest(mode=mode), patch.object(mod, "git", wraps=mod.git) as run:
                    change = mod.Change(mode, "HEAD", [staged, intent, other])
                    if mode == "staged":
                        self.assertEqual(change.added_lines(staged), [(1, "staged")])
                        self.assertNotIn(other, change.paths())
                    else:
                        tail = [(2, "")] if mode == "paths" else []
                        self.assertEqual(change.added_lines(staged), [(1, "worktree")] + tail)
                        self.assertEqual(change.added_lines(intent), [(1, "intent")] + tail)
                        self.assertEqual(change.added_lines(other), [(1, "untracked"), (2, "")])
                    lookups = [call.args for call in run.call_args_list if call.args[0] == "ls-files"]
                    self.assertEqual(len(lookups), int(mode in ("worktree", "base")))

    def test_tgtest_command_preserves_quoted_package_path(self):
        command = 'swift test --package-path "packages/A B" --filter ATests'
        tgtest = str(TOOL.parent / "tgtest")
        for windows in (False, True):
            with self.subTest(windows=windows), patch.object(mod, "WINDOWS", windows):
                prefix = [sys.executable, "-B", tgtest] if windows else [tgtest]
                result = mod.tgtest_command(command)
                self.assertEqual(result, prefix + ["--package", "packages/A B", "ATests"])

    def test_windows_package_paths_keep_backslashes_and_remove_quotes(self):
        command = r'swift test --package-path "C:\my repo\packages\A B" --filter "ATests|BTests"'
        with patch.object(mod, "WINDOWS", True):
            result = mod.tgtest_command(command)
        self.assertEqual(result[3:], ["--package", r"C:\my repo\packages\A B", "ATests", "BTests"])

    def test_windows_flow_commands_reach_tgtest_without_literal_quotes(self):
        command = '../loom-ui-refactoring/tools/testcache.sh "$PWD" -- --filter "ATests|BTests"'
        with patch.object(mod, "WINDOWS", True), patch.object(mod, "run_tool") as run:
            mod.run_tests([command], None)
        arguments = run.call_args.args[1]
        self.assertEqual(arguments, [sys.executable, "-B", str(TOOL.parent / "tgtest"), "ATests", "BTests"])
        self.assertFalse(run.call_args.kwargs["shell"])

    def test_run_tests_quotes_testcache_path_with_spaces(self):
        command = '../loom-ui-refactoring/tools/testcache.sh "$PWD" -- --filter "ATests"'
        with patch.object(mod, "WINDOWS", False), \
                patch.object(mod, "coordination_tool", return_value="/a b/testcache.sh"), \
                patch.object(mod, "run_tool") as run:
            mod.run_tests([command], None)
            arguments = run.call_args.args[1]
            self.assertEqual(shlex.split(arguments[-1])[0], "/a b/testcache.sh")


if __name__ == "__main__":
    unittest.main()
